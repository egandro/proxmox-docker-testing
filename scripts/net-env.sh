#!/usr/bin/env bash
# Resolve lab bridge networks and container addresses from Docker at runtime.
# Sourced by scripts; contains no lab IP defaults.

compose_bridge_network() {
  local bridge="$1"

  docker network ls --format '{{.Name}}' 2>/dev/null |
    awk -v br="$bridge" '$0 ~ ("_" br "$") { print; exit }'
}

container_bridge_ip() {
  local container="$1" bridge="$2"

  docker inspect -f '{{range $k, $v := .NetworkSettings.Networks}}{{printf "%s %s\n" $k $v.IPAddress}}{{end}}' "$container" 2>/dev/null |
    awk -v br="$bridge" '$1 ~ ("_" br "$") && $2 != "" { print $2; exit }'
}

bridge_subnet() {
  local bridge="$1" network

  network="$(compose_bridge_network "$bridge")"
  [[ -n "$network" ]] || return 1
  docker network inspect "$network" -f '{{range .IPAM.Config}}{{.Subnet}}{{end}}' 2>/dev/null
}

bridge_ip() {
  local bridge="$1" suffix="$2" subnet

  subnet="$(bridge_subnet "$bridge")" || return 1
  if [[ "$subnet" =~ ^([0-9]+\.[0-9]+\.[0-9]+)\.0/24$ ]]; then
    printf '%s.%s\n' "${BASH_REMATCH[1]}" "$suffix"
  fi
}

pve_nat_dns_ip() {
  local container="${1:-pve1}"

  docker exec "$container" ip -4 -o addr show dev vmbr0 2>/dev/null |
    awk '{ split($4, a, "/"); if (a[2] == 24) { print a[1]; exit } }'
}
