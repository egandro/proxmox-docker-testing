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

if ! enabled "${PBS_STORAGE:-true}"; then
  echo "PBS_STORAGE is not enabled; skipping PBS storage assignment."
  exit 0
fi

LAB_DOMAIN="${LAB_DOMAIN:-lab.home.arpa}"
root_password="${ROOT_PASSWORD:?ROOT_PASSWORD is missing}"

pbs_node="${PBS_NODE:-pbs}"
pve_nodes="${PVE_NODES:-pve1 pve2 pve3}"
pbs_store="${PBS_STORAGE_ID:-pbs}"
pbs_datastore="${PBS_DATASTORE:-data}"
pbs_username="${PBS_USERNAME:-root@pam}"
pbs_password="${PBS_PASSWORD:-$root_password}"

for i in $(seq 1 60); do
  if [ "$(docker inspect -f '{{.State.Health.Status}}' "$pbs_node" 2>/dev/null || true)" = "healthy" ]; then
    break
  fi
  if [ "$i" -eq 60 ]; then
    echo "PBS is not healthy." >&2
    exit 1
  fi
  sleep 2
done

if ! docker exec "$pbs_node" proxmox-backup-manager datastore show "$pbs_datastore" >/dev/null 2>&1; then
  echo "PBS datastore '$pbs_datastore' does not exist." >&2
  exit 1
fi

for i in $(seq 1 60); do
  if docker exec pve1 pvesh get /version >/dev/null 2>&1; then
    break
  fi
  if [ "$i" -eq 60 ]; then
    echo "PVE API is not ready on pve1." >&2
    exit 1
  fi
  sleep 2
done

if docker exec pve1 pvecm status >/dev/null 2>&1; then
  echo "Detected a PVE cluster; assigning PBS storage once."
  nodes="pve1"
else
  echo "No PVE cluster detected; assigning PBS storage on all nodes."
  nodes="$pve_nodes"
fi

for node in $nodes; do
  until grep -q true < <(docker inspect -f '{{.State.Running}}' "$node" 2>/dev/null); do
    sleep 1
  done

  echo "==> $node"
  docker exec \
    -e "LAB_DOMAIN=$LAB_DOMAIN" \
    -e "ROOT_PASSWORD=$root_password" \
    -e "PBS_STORAGE_ID=$pbs_store" \
    -e "PBS_DATASTORE=$pbs_datastore" \
    -e "PBS_USERNAME=$pbs_username" \
    -e "PBS_PASSWORD=$pbs_password" \
    "$node" /bin/bash /usr/local/bin/scripts/add-pbs-storage.sh
done
