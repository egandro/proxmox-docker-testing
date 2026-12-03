#!/usr/bin/env bash
set -Eeuo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
"$script_dir/wait-for-pve.sh" "${PVE_WAIT_TIMEOUT:-300}"

cidr="${1:-}"
bridge="vmbr1"

if [ -z "$cidr" ]; then
  echo "Usage: $0 <ipv4-cidr>" >&2
  exit 1
fi

# Docker attaches the second network interface as eth1; find it by exclusion.
dev=""
while IFS= read -r i; do
  case "$i" in
    lo|eth0|"$bridge"|tap*|vmbr*) continue ;;
    *) dev="$i"; break ;;
  esac
done < <(ip -o link show | awk -F': ' '{print $2}' | cut -d@ -f1)

if [ -z "$dev" ]; then
  echo "Could not find the second network interface for $bridge." >&2
  exit 1
fi

ip addr flush dev "$dev"
ip link set "$dev" up
ip link add "$bridge" type bridge 2>/dev/null || true
ip link set "$dev" master "$bridge"
ip addr replace "$cidr" dev "$bridge"
ip link set "$bridge" up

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

echo "Configured $bridge on $dev with $cidr."
