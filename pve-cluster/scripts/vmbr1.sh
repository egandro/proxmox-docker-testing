#!/usr/bin/env bash
set -Eeuo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
bridge="vmbr1"

usage() {
  cat >&2 <<EOF
Usage:
  $0 host
  $0 link <ipv4-cidr>
  $0 all <ipv4-cidr>
EOF
  exit 1
}

detect_dev() {
  local i dev=""

  while IFS= read -r i; do
    case "$i" in
      lo|eth0|"$bridge"|tap*|vmbr*) continue ;;
      *) dev="$i"; break ;;
    esac
  done < <(ip -o link show | awk -F': ' '{print $2}' | cut -d@ -f1)

  if [ -z "$dev" ]; then
    echo "Could not find the second network interface for $bridge." >&2
    return 1
  fi

  printf '%s\n' "$dev"
}

link() {
  local cidr="${1:-}"
  local dev

  [ -n "$cidr" ] || usage
  dev="$(detect_dev)"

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
  dev="$(detect_dev)"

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
  local root name ip spec

  root="$(cd "$script_dir/.." && pwd)"
  cd "$root"

  set -a
  # shellcheck disable=SC1091
  . ./.env
  set +a

  for spec in "pve1 ${PVE1_VMBR1_IP}" "pve2 ${PVE2_VMBR1_IP}" "pve3 ${PVE3_VMBR1_IP}"; do
    name="${spec%% *}"
    ip="${spec#* }"

    until grep -q true < <(docker inspect -f '{{.State.Running}}' "$name" 2>/dev/null); do
      sleep 1
    done

    echo "==> $name ($ip)"
    docker exec "$name" /bin/bash /usr/local/bin/scripts/vmbr1.sh all "$ip"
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
