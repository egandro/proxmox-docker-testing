#!/usr/bin/env bash
set -Eeuo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$root"

if [ -f ./.env ]; then
  set -a
  # shellcheck disable=SC1091
  . ./.env
  set +a
fi

enabled() {
  case "${1:-}" in
    Y|y|YES|yes|TRUE|true|1|ON|on) return 0 ;;
    *) return 1 ;;
  esac
}

if ! enabled "${CLUSTER_MODE:-true}"; then
  echo "CLUSTER_MODE is not enabled; skipping cluster creation."
  exit 0
fi

cluster="${CLUSTER_NAME:-lab}"
pve_nodes="${PVE_NODES:-pve1 pve2 pve3}"

# shellcheck source=net-env.sh
. "$root/scripts/net-env.sh"

node_ip() {
  local var ip
  case "$1" in
    pve1) var=PVE1_VMBR1_IP ;;
    pve2) var=PVE2_VMBR1_IP ;;
    pve3) var=PVE3_VMBR1_IP ;;
    *) echo "Unknown node: $1" >&2; return 1 ;;
  esac
  ip="${!var:-}"
  if [ -z "$ip" ]; then
    ip="$(container_bridge_ip "$1" vmbr1)"
  fi
  [ -n "$ip" ] || { echo "Could not resolve $var for $1." >&2; return 1; }
  printf '%s\n' "$ip"
}

for node in $pve_nodes; do
  for i in $(seq 1 60); do
    if docker exec "$node" pvesh get /version >/dev/null 2>&1; then
      break
    fi
    if [ "$i" -eq 60 ]; then
      echo "PVE API not ready on $node." >&2
      exit 1
    fi
    sleep 2
  done
done

for src in $pve_nodes; do
  key="$(docker exec "$src" cat /root/.ssh/id_rsa.pub)"
  for dst in $pve_nodes; do
    [ "$src" = "$dst" ] && continue
    if ! docker exec "$dst" grep -qF "$key" /etc/pve/priv/authorized_keys 2>/dev/null; then
      printf '%s\n' "$key" | docker exec -i "$dst" sh -c 'cat >> /etc/pve/priv/authorized_keys'
    fi
  done
done

for src in $pve_nodes; do
  for dst in $pve_nodes; do
    [ "$src" = "$dst" ] && continue
    ip="$(node_ip "$dst")"
    docker exec "$src" sh -c "ssh-keyscan -H '$ip' >> /root/.ssh/known_hosts 2>/dev/null || true"
  done
done

for src in $pve_nodes; do
  for dst in $pve_nodes; do
    [ "$src" = "$dst" ] && continue
    ip="$(node_ip "$dst")"
    if ! docker exec "$src" ssh \
      -o BatchMode=yes \
      -o StrictHostKeyChecking=no \
      -o UserKnownHostsFile=/dev/null \
      -o ConnectTimeout=5 \
      "root@$ip" hostname >/dev/null 2>&1; then
      echo "SSH check failed: $src -> $dst ($ip)" >&2
      exit 1
    fi
  done
done

pve1_ip="$(node_ip pve1)"

if docker exec pve1 test -f /etc/pve/corosync.conf; then
  echo "pve1 already has a corosync configuration; skipping create."
else
  docker exec pve1 pvecm create "$cluster" --link0 "$pve1_ip"
fi

# Wait for pmxcfs quorum, not just corosync quorum. pvecm status reports the
# latter earlier; pmxcfs marks /etc/pve/local writable only once it is ready.
for i in $(seq 1 60); do
  mode="$(docker exec pve1 stat -c '%a' /etc/pve/local 2>/dev/null || true)"
  if [ -n "$mode" ] \
    && (( (8#$mode & 0200) != 0 )) \
    && docker exec pve1 grep -Eq '"quorate"[[:space:]]*:[[:space:]]*1' /etc/pve/.members 2>/dev/null; then
    break
  fi
  if [ "$i" -eq 60 ]; then
    echo "pve1 did not become quorate." >&2
    docker exec pve1 pvecm status || true
    exit 1
  fi
  sleep 1
done

for node in $pve_nodes; do
  [ "$node" = "pve1" ] && continue
  if docker exec "$node" test -f /etc/pve/corosync.conf; then
    echo "$node already has a corosync configuration; skipping add."
    continue
  fi
  ip="$(node_ip "$node")"
  docker exec "$node" pvecm add "$pve1_ip" --link0 "$ip" --use_ssh 1
done

for i in $(seq 1 30); do
  nodes="$(docker exec pve1 pvecm nodes 2>/dev/null || true)"
  missing=0
  for node in $pve_nodes; do
    if ! grep -Eq "[[:space:]]$node([[:space:]]|$)" <<< "$nodes"; then
      missing=1
      break
    fi
  done
  [ "$missing" -eq 0 ] && break
  if [ "$i" -eq 30 ]; then
    echo "Not all nodes joined cluster $cluster:" >&2
    printf '%s\n' "$nodes" >&2
    exit 1
  fi
  sleep 1
done

docker exec pve1 pvecm status
docker exec pve1 pvecm nodes
