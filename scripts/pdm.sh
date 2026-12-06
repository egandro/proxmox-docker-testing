#!/usr/bin/env bash
set -Eeuo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$root"

# Preserve an explicit PDM_ENABLE so it wins over .env.
pdm_enable="${PDM_ENABLE:-}"

if [ -f ./.env ]; then
  set -a
  # shellcheck disable=SC1091
  . ./.env
  set +a
fi

PDM_ENABLE="${pdm_enable:-${PDM_ENABLE:-Y}}"

enabled() {
  case "${1:-}" in
    Y|y|YES|yes|TRUE|true|1|ON|on) return 0 ;;
    *) return 1 ;;
  esac
}

if ! enabled "${PDM_ENABLE:-Y}"; then
  echo "PDM_ENABLE is not enabled; skipping PDM registration."
  exit 0
fi

LAB_DOMAIN="${LAB_DOMAIN:-lab.home.arpa}"
pdm_node="${PDM_NODE:-pdm}"
pbs_node="${PBS_NODE:-pbs}"
pve_nodes="${PVE_NODES:-pve1 pve2 pve3}"
cluster_name="${CLUSTER_NAME:-lab}"
remote_cli="/usr/sbin/proxmox-datacenter-manager-admin"

pve_user="${PDM_PVE_USER:-pdm@pve}"
pve_token="${PDM_PVE_TOKEN_ID:-pdm}"
pbs_user="${PDM_PBS_USER:-pdm@pbs}"
pbs_token="${PDM_PBS_TOKEN_ID:-pdm}"

bootstrap="${pve_nodes%% *}"
[ -n "$bootstrap" ] || bootstrap="pve1"

for i in $(seq 1 60); do
  if docker exec "$pdm_node" curl -kLfSs https://localhost:8443/ >/dev/null 2>&1; then
    break
  fi
  if [ "$i" -eq 60 ]; then
    echo "PDM API is not ready on $pdm_node." >&2
    exit 1
  fi
  sleep 2
done

for i in $(seq 1 60); do
  if docker exec "$bootstrap" pvesh get /version >/dev/null 2>&1; then
    break
  fi
  if [ "$i" -eq 60 ]; then
    echo "PVE API is not ready on $bootstrap." >&2
    exit 1
  fi
  sleep 2
done

pve_secret() {
  local node="$1" out
  out="$(PVE_USER="$pve_user" TOKEN_ID="$pve_token" ROLE=Administrator COMMENT=PDM \
    ./scripts/create-token.sh "$node")"
  printf '%s\n' "$out" | awk -F': ' '/^api_token_secret:/{print $2; exit}'
}

register_remote() {
  local id="$1" type="$2" authid="$3" secret="$4" web_url="$5"
  local nodes=("${@:6}")
  local args=("$remote_cli" remote)

  if docker exec "$pdm_node" "$remote_cli" remote show "$id" >/dev/null 2>&1; then
    args+=(update "$id")
  else
    args+=(add --id "$id" --type "$type")
  fi

  args+=(--authid "$authid" --token "$secret")

  local node
  for node in "${nodes[@]}"; do
    args+=(--nodes "hostname=$node")
  done

  args+=(--web-url "$web_url")

  echo "==> PDM remote $id ($type)"
  docker exec "$pdm_node" "${args[@]}"
}

clustered=false
if enabled "${CLUSTER_MODE:-true}" && docker exec "$bootstrap" pvecm status >/dev/null 2>&1; then
  clustered=true
fi

if [ "$clustered" = true ]; then
  secret="$(pve_secret "$bootstrap")"
  [ -n "$secret" ] || { echo "Failed to create the PVE token." >&2; exit 1; }

  nodes=()
  for node in $pve_nodes; do
    nodes+=("$node.$LAB_DOMAIN")
  done

  register_remote "$cluster_name" pve "$pve_user!$pve_token" "$secret" \
    "https://$bootstrap.$LAB_DOMAIN:8006" "${nodes[@]}"
else
  for node in $pve_nodes; do
    secret="$(pve_secret "$node")"
    [ -n "$secret" ] || { echo "Failed to create the PVE token on $node." >&2; exit 1; }

    register_remote "$node" pve "$pve_user!$pve_token" "$secret" \
      "https://$node.$LAB_DOMAIN:8006" "$node.$LAB_DOMAIN"
  done
fi

if [ "$(docker inspect -f '{{.State.Running}}' "$pbs_node" 2>/dev/null || true)" = "true" ]; then
  for i in $(seq 1 60); do
    if [ "$(docker inspect -f '{{.State.Health.Status}}' "$pbs_node" 2>/dev/null || true)" = "healthy" ]; then
      break
    fi
    if [ "$i" -eq 60 ]; then
      echo "$pbs_node did not become healthy." >&2
      exit 1
    fi
    sleep 2
  done

  docker exec "$pbs_node" proxmox-backup-manager user create "$pbs_user" >/dev/null 2>&1 || true
  docker exec "$pbs_node" proxmox-backup-manager acl update / Admin --auth-id "$pbs_user" >/dev/null
  docker exec "$pbs_node" proxmox-backup-manager user delete-token "$pbs_user" "$pbs_token" >/dev/null 2>&1 || true

  pbs_out="$(docker exec "$pbs_node" \
    proxmox-backup-manager user generate-token "$pbs_user" "$pbs_token")"
  pbs_secret="$(printf '%s\n' "$pbs_out" | awk -F'"' '/"value"/{print $4; exit}')"
  [ -n "$pbs_secret" ] || { echo "Failed to create the PBS token." >&2; exit 1; }

  # PBS tokens are privilege-separated; the token needs its own ACL entry.
  docker exec "$pbs_node" proxmox-backup-manager acl update / Admin \
    --auth-id "$pbs_user!$pbs_token" >/dev/null

  register_remote "pbs" pbs "$pbs_user!$pbs_token" "$pbs_secret" \
    "https://$pbs_node.$LAB_DOMAIN:8007" "$pbs_node.$LAB_DOMAIN"
fi

echo "PDM registration complete."
