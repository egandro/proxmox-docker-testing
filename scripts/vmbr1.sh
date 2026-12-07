#!/usr/bin/env bash
set -Eeuo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
bridge="vmbr1"

usage() {
  cat >&2 <<EOF
Usage:
  $0 host
  $0 link [ipv4-cidr]
  $0 all <ipv4-cidr>
EOF
  exit 1
}

find_dev() {
  local ip="$1"

  ip -o -4 addr show |
    awk -v ip="$ip" -v br="$bridge" '$2 != br && index($4, ip "/") == 1 { print $2; exit }' |
    cut -d@ -f1
}

find_bridge_port() {
  ip -o link show master "$bridge" |
    awk -F': ' '{ print $2; exit }' |
    cut -d@ -f1
}

# Make the bridge rebuild itself before Proxmox starts onboot VMs. This covers
# container restarts that bypass Compose post_start (host reboot, plain
# `docker restart`) and is recreated by post_start after a container recreate.
install_hook() {
  local dir="/etc/systemd/system/pve-guests.service.d"

  mkdir -p "$dir"
  cat > "$dir/10-vmbr1.conf" <<EOF
[Service]
ExecStartPre=/bin/bash /usr/local/bin/scripts/vmbr1.sh link
EOF
}

link() {
  local cidr="${1:-}"
  local ip dev

  install_hook

  if [ -z "$cidr" ] && grep -q ' inet ' < <(ip -o -4 addr show dev "$bridge" 2>/dev/null); then
    echo "$bridge is already up."
    return 0
  fi

  if [ -z "$cidr" ]; then
    cidr="$(ip -o -4 addr show |
      awk -v d="$(ip -o -4 route show default 2>/dev/null | awk '{ print $5; exit }')" \
          -v br="$bridge" '$2 != d && $2 != br && $2 != "lo" && $2 !~ /^(vmbr|tap)/ && $3 == "inet" { print $4; exit }')"
    if [ -z "$cidr" ]; then
      echo "Could not detect the $bridge address." >&2
      return 1
    fi
  fi

  ip="${cidr%%/*}"

  if grep -q "inet $ip/" < <(ip -o -4 addr show dev "$bridge" 2>/dev/null); then
    echo "$bridge already has $cidr."
    return 0
  fi

  dev="$(find_dev "$ip")"
  if [ -z "$dev" ]; then
    echo "Could not find interface with $ip." >&2
    return 1
  fi

  ip addr flush dev "$dev"
  ip link set "$dev" up
  ip link add "$bridge" type bridge 2>/dev/null || true
  ip link set "$dev" master "$bridge"
  ip addr replace "$cidr" dev "$bridge"
  ip link set "$bridge" up

  echo "Linked $bridge to $dev with $cidr."
}

config() {
  local cidr="${1:-}"
  local dev tmp

  [ -n "$cidr" ] || usage

  dev="$(find_bridge_port)"
  if [ -z "$dev" ]; then
    echo "Could not find the $bridge port." >&2
    return 1
  fi

  # Remove any previously generated stanza for the bridge.
  tmp="$(mktemp)"
  awk -v br="$bridge" '
    $0 == "auto " br { skip = 1; next }
    $0 ~ "^iface " br "[[:space:]]" { skip = 1; next }
    skip && /^[[:space:]]/ { next }
    skip && /^[[:space:]]*$/ { skip = 0 }
    { print }
  ' /etc/network/interfaces > "$tmp"
  cat "$tmp" > /etc/network/interfaces
  rm -f "$tmp"

  # Ensure the bridge port is declared.
  if ! grep -q "^iface $dev " /etc/network/interfaces; then
    cat >> /etc/network/interfaces <<EOF

auto $dev
iface $dev inet manual
EOF
  fi

  # Add the static bridge so the PVE UI lists it.
  cat >> /etc/network/interfaces <<EOF

auto $bridge
iface $bridge inet static
    address $cidr
    bridge-ports $dev
    bridge-stp off
    bridge-fd 0
EOF

  echo "Configured $bridge in /etc/network/interfaces."
}

all() {
  local cidr="${1:-}"

  [ -n "$cidr" ] || usage
  "$script_dir/wait-for-pve.sh" "${PVE_WAIT_TIMEOUT:-300}"
  link "$cidr"
  config "$cidr"
}

host() {
  local root name ip upper var

  root="$(cd "$script_dir/.." && pwd)"
  cd "$root"

  if [ -f ./.env ]; then
    set -a
    # shellcheck disable=SC1091
    . ./.env
    set +a
  fi

  : "${VMBR1_PREFIX:=24}"
  : "${PVE_NODES:=pve1 pve2 pve3}"
  : "${PVE1_VMBR1_IP:=172.16.173.11}"
  : "${PVE2_VMBR1_IP:=172.16.173.12}"
  : "${PVE3_VMBR1_IP:=172.16.173.13}"

  for name in $PVE_NODES; do
    upper="$(printf '%s' "$name" | tr '[:lower:]' '[:upper:]')"
    var="${upper}_VMBR1_IP"
    ip="${!var:-}"

    if [ -z "$ip" ]; then
      echo "Missing ${var} for ${name}." >&2
      exit 1
    fi

    until grep -q true < <(docker inspect -f '{{.State.Running}}' "$name" 2>/dev/null); do
      sleep 1
    done

    echo "==> $name ($ip)"
    docker exec "$name" /bin/bash /usr/local/bin/scripts/vmbr1.sh all "$ip/${VMBR1_PREFIX}"
  done
}

case "${1:-}" in
  host)
    host
    ;;
  link)
    shift
    link "${1:-}"
    ;;
  all)
    shift
    all "${1:-}"
    ;;
  *)
    usage
    ;;
esac
