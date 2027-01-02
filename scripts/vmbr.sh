#!/usr/bin/env bash
set -Eeuo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
state_file="/etc/vmbr-bridges.conf"

usage() {
  cat >&2 <<EOF
Usage:
  $0 link <bridge> <docker-ip> [bridge-cidr]
  $0 all <bridge> <docker-ip> [bridge-cidr]
  $0 restore
  $0 host
EOF
  exit 1
}

find_dev() {
  local bridge="$1" ip="$2" mac="${3:-}" dev

  if [ -n "$mac" ]; then
    dev="$(ip -o link show | awk -v mac="$mac" '
      {
        name = $2
        sub(/:$/, "", name)
        sub(/@.*/, "", name)
        for (i = 1; i <= NF; i++) {
          if ($i == "link/ether" && $(i + 1) == mac) { print name; exit }
        }
      }')"
    if [ -n "$dev" ]; then
      printf '%s\n' "$dev"
      return 0
    fi
  fi

  ip -o -4 addr show |
    awk -v ip="$ip" -v br="$bridge" '
      {
        name = $2
        sub(/:$/, "", name)
        sub(/@.*/, "", name)
        if (name != br && name != "lo" && index($4, ip "/") == 1) { print name; exit }
      }'
}

find_bridge_port() {
  local bridge="$1"

  ip -o link show master "$bridge" 2>/dev/null |
    awk -F': ' '{ print $2 }' |
    cut -d@ -f1 |
    awk '!/^(tap|veth|fwbr|fwpr|fwln)/ { print; exit }'
}

has_addr() {
  local bridge="$1" cidr="$2"

  ip -o -4 addr show dev "$bridge" 2>/dev/null |
    awk -v cidr="$cidr" '$4 == cidr { found = 1 } END { exit !found }'
}

# Make the bridges rebuild themselves before Proxmox starts onboot VMs. This
# covers container restarts that bypass Compose post_start (host reboot, plain
# `docker restart`) and is recreated by post_start after a container recreate.
install_hook() {
  local dir="/etc/systemd/system/pve-guests.service.d"

  mkdir -p "$dir"
  rm -f "$dir/10-vmbr1.conf"
  cat > "$dir/10-vmbr.conf" <<EOF
[Service]
ExecStartPre=/bin/bash /usr/local/bin/scripts/vmbr.sh restore
EOF
}

fix_hosts() {
  local bridge="$1" ip="$2" fqdn short tmp

  [ "$bridge" = vmbr1 ] || return 0

  fqdn="$(hostname)"
  short="${fqdn%%.*}"
  tmp="$(mktemp)"
  awk -v fqdn="$fqdn" -v short="$short" -v ip="$ip" '
    BEGIN { done = 0 }
    /^[[:space:]]*#/ || NF == 0 { print; next }
    {
      match_host = 0
      for (i = 2; i <= NF; i++) {
        if ($i == fqdn || $i == short) { match_host = 1; break }
      }
      if (match_host) {
        if (!done) { print ip "\t" fqdn " " short; done = 1 }
        next
      }
      print
    }
    END { if (!done) print ip "\t" fqdn " " short }
  ' /etc/hosts > "$tmp"
  cat "$tmp" > /etc/hosts
  rm -f "$tmp"
}

save_spec() {
  local bridge="$1" ip="$2" cidr="${3:-}" mac="${4:-}" tmp

  tmp="$(mktemp)"
  if [ -f "$state_file" ]; then
    awk -v br="$bridge" '$1 != br { print }' "$state_file" > "$tmp"
  fi
  printf '%s %s %s %s\n' "$bridge" "$ip" "${cidr:--}" "${mac:--}" >> "$tmp"
  install -m 0644 "$tmp" "$state_file"
  rm -f "$tmp"
}

do_link() {
  local bridge="$1" ip="$2" cidr="${3:-}" mac="${4:-}" dev port

  dev="$(find_dev "$bridge" "$ip" "$mac")"
  if [ -z "$dev" ]; then
    echo "Could not find interface with $ip for $bridge." >&2
    return 1
  fi

  ip link add "$bridge" type bridge 2>/dev/null || true

  # Drop stale Docker uplinks from this bridge (keep VM taps/firewall ports).
  while read -r port; do
    [ -n "$port" ] || continue
    [ "$port" = "$dev" ] && continue
    case "$port" in
      eth*|net*) ip link set dev "$port" nomaster ;;
    esac
  done < <(ip -o link show master "$bridge" 2>/dev/null |
    awk -F': ' '{ print $2 }' | cut -d@ -f1)

  ip addr flush dev "$dev"
  ip link set dev "$dev" up
  ip link set dev "$dev" nomaster 2>/dev/null || true
  ip link set dev "$dev" master "$bridge"
  if [ -n "$cidr" ]; then
    ip addr replace "$cidr" dev "$bridge"
  fi
  ip link set "$bridge" up

  if [ -n "$cidr" ]; then
    echo "Linked $bridge to $dev with $cidr."
  else
    echo "Linked $bridge to $dev (no IP)."
  fi
}

link() {
  local bridge="${1:-}" ip="${2:-}" cidr="${3:-}" dev mac

  [ -n "$bridge" ] && [ -n "$ip" ] || usage

  dev="$(find_dev "$bridge" "$ip" "")"
  if [ -z "$dev" ]; then
    mac="$(awk -v br="$bridge" '$1 == br { print $4; exit }' "$state_file" 2>/dev/null || true)"
    [ "$mac" = "-" ] && mac=""
    dev="$(find_dev "$bridge" "$ip" "$mac")"
  fi
  if [ -z "$dev" ]; then
    echo "Could not find interface with $ip for $bridge." >&2
    return 1
  fi
  mac="$(cat "/sys/class/net/$dev/address" 2>/dev/null || true)"

  install_hook
  fix_hosts "$bridge" "$ip"
  save_spec "$bridge" "$ip" "$cidr" "$mac"
  do_link "$bridge" "$ip" "$cidr" "$mac"
}

restore() {
  local bridge ip cidr mac dev

  if [ ! -f "$state_file" ]; then
    echo "Missing $state_file; run 'make network'." >&2
    return 1
  fi

  while read -r bridge ip cidr mac; do
    [ -n "$bridge" ] || continue
    [ "$cidr" = "-" ] && cidr=""
    [ "$mac" = "-" ] && mac=""
    dev="$(find_dev "$bridge" "$ip" "$mac")"
    if [ -z "$dev" ]; then
      echo "Could not find interface with $ip for $bridge." >&2
      return 1
    fi
    mac="$(cat "/sys/class/net/$dev/address" 2>/dev/null || true)"
    fix_hosts "$bridge" "$ip"
    save_spec "$bridge" "$ip" "$cidr" "$mac"
    do_link "$bridge" "$ip" "$cidr" "$mac"
  done < "$state_file"
}

lock() {
  exec 9>/run/vmbr.lock
  flock 9
}

comment_text() {
  case "$1" in
    vmbr0) echo "outbound NAT" ;;
    vmbr1) echo "management" ;;
    vmbr2) echo "fabric" ;;
    vmbr3) echo "private/office" ;;
    vmbr4) echo "public" ;;
  esac
}

ensure_comment() {
  local bridge="$1" text="$2" tmp

  [ -n "$text" ] || return 0
  tmp="$(mktemp)"
  awk -v br="$bridge" -v text="$text" '
    { lines[NR] = $0 }
    END {
      start = 0
      for (i = 1; i <= NR; i++) {
        if (lines[i] == "iface " br || lines[i] ~ "^iface " br " ") { start = i; break }
      }
      if (!start) {
        for (i = 1; i <= NR; i++) print lines[i]
        exit
      }
      end = start
      while (end < NR && (lines[end + 1] ~ /^[[:space:]]/ || lines[end + 1] ~ /^#/)) end++
      for (i = 1; i <= NR; i++) {
        if (i >= start && i <= end && lines[i] ~ /^[[:space:]]*#/) {
          if (i == end) print "#" text
          continue
        }
        print lines[i]
        if (i == end) print "#" text
      }
    }
  ' /etc/network/interfaces > "$tmp"
  cat "$tmp" > /etc/network/interfaces
  rm -f "$tmp"
}

config() {
  local bridge="$1" cidr="${2:-}" dev tmp comment

  dev="$(find_bridge_port "$bridge")"
  if [ -z "$dev" ]; then
    echo "Could not find the $bridge port." >&2
    return 1
  fi

  comment="$(comment_text "$bridge")"
  tmp="$(mktemp)"
  awk -v br="$bridge" '
    $0 == "auto " br { skip = 1; next }
    $0 ~ "^iface " br "([[:space:]]|$)" { skip = 1; next }
    skip && /^[[:space:]]/ { next }
    skip && /^#/ { next }
    skip && /^$/ { next }
    skip { skip = 0 }
    { print }
  ' /etc/network/interfaces > "$tmp"
  cat "$tmp" > /etc/network/interfaces
  rm -f "$tmp"

  if ! grep -q "^iface $dev " /etc/network/interfaces; then
    cat >> /etc/network/interfaces <<EOF

auto $dev
iface $dev inet manual
EOF
  fi

  {
    echo
    echo "auto $bridge"
    if [ -n "$cidr" ]; then
      echo "iface $bridge inet static"
      echo "    address $cidr"
    else
      echo "iface $bridge inet manual"
    fi
    echo "    bridge-ports $dev"
    echo "    bridge-stp off"
    echo "    bridge-fd 0"
    [ -n "$comment" ] && echo "#$comment"
  } >> /etc/network/interfaces

  if [ -n "$cidr" ]; then
    echo "Configured $bridge ($cidr) in /etc/network/interfaces."
  else
    echo "Configured $bridge (no IP) in /etc/network/interfaces."
  fi
}

all() {
  local bridge="${1:-}" ip="${2:-}" cidr="${3:-}"

  [ -n "$bridge" ] && [ -n "$ip" ] || usage
  "$script_dir/wait-for-pve.sh" "${PVE_WAIT_TIMEOUT:-300}"
  link "$bridge" "$ip" "$cidr"
  config "$bridge" "$cidr"
}

default_ip() {
  case "$1:$2" in
    vmbr1:pve1) echo 172.16.173.11 ;;
    vmbr1:pve2) echo 172.16.173.12 ;;
    vmbr1:pve3) echo 172.16.173.13 ;;
    vmbr2:pve1) echo 172.16.174.11 ;;
    vmbr2:pve2) echo 172.16.174.12 ;;
    vmbr2:pve3) echo 172.16.174.13 ;;
    vmbr3:pve1) echo 172.16.175.11 ;;
    vmbr3:pve2) echo 172.16.175.12 ;;
    vmbr3:pve3) echo 172.16.175.13 ;;
    vmbr4:pve1) echo 172.16.176.11 ;;
    vmbr4:pve2) echo 172.16.176.12 ;;
    vmbr4:pve3) echo 172.16.176.13 ;;
  esac
}

host() {
  local root name upper bridge bridge_upper var ip prefix_var prefix cidr args

  root="$(cd "$script_dir/.." && pwd)"
  cd "$root"

  if [ -f ./.env ]; then
    set -a
    # shellcheck disable=SC1091
    . ./.env
    set +a
  fi

  : "${PVE_NODES:=pve1 pve2 pve3}"

  for name in $PVE_NODES; do
    until grep -q true < <(docker inspect -f '{{.State.Running}}' "$name" 2>/dev/null); do
      sleep 1
    done

    upper="$(printf '%s' "$name" | tr '[:lower:]' '[:upper:]')"
    for bridge in vmbr1 vmbr2 vmbr3 vmbr4; do
      bridge_upper="$(printf '%s' "$bridge" | tr '[:lower:]' '[:upper:]')"
      var="${upper}_${bridge_upper}_IP"
      ip="${!var:-$(default_ip "$bridge" "$name")}"

      if [ -z "$ip" ]; then
        echo "Missing ${var} for ${name}." >&2
        exit 1
      fi

      cidr=""
      case "$bridge" in
        vmbr1|vmbr2)
          prefix_var="${bridge_upper}_PREFIX"
          prefix="${!prefix_var:-24}"
          cidr="$ip/$prefix"
          ;;
      esac

      args=("$bridge" "$ip")
      [ -n "$cidr" ] && args+=("$cidr")

      echo "==> $name $bridge${cidr:+ ($cidr)}"
      docker exec "$name" /bin/bash /usr/local/bin/scripts/vmbr.sh all "${args[@]}"
    done
    docker exec "$name" /bin/bash /usr/local/bin/scripts/vmbr.sh comment vmbr0 "$(comment_text vmbr0)"
  done
}

case "${1:-}" in
  host)
    host
    ;;
  link)
    shift
    lock
    link "${1:-}" "${2:-}" "${3:-}"
    ;;
  all)
    shift
    lock
    all "${1:-}" "${2:-}" "${3:-}"
    ;;
  restore)
    lock
    restore
    ;;
  comment)
    shift
    lock
    ensure_comment "${1:-}" "${2:-}"
    ;;
  *)
    usage
    ;;
esac
