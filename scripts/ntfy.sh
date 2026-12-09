#!/usr/bin/env bash
# Configure ntfy as a webhook notification target in PVE (cluster-wide) and PBS.
set -Eeuo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$root"

ntfy_enable="${NTFY_ENABLE:-}"
if [ -f ./.env ]; then
  set -a
  # shellcheck disable=SC1091
  . ./.env
  set +a
fi
NTFY_ENABLE="${ntfy_enable:-${NTFY_ENABLE:-Y}}"

case "$NTFY_ENABLE" in
  Y|y|YES|yes|TRUE|true|1|ON|on) ;;
  *) echo "NTFY_ENABLE is not enabled; skipping ntfy webhook setup."; exit 0 ;;
esac

LAB_DOMAIN="${LAB_DOMAIN:-lab.home.arpa}"
pve_nodes="${PVE_NODES:-pve1 pve2 pve3}"
pbs_node="${PBS_NODE:-pbs}"
bootstrap="${pve_nodes%% *}"
url="https://ntfy.${LAB_DOMAIN}/"
name="ntfy"
matcher="ntfy-all"

b64() { printf '%s' "$1" | base64 -w0; }

body() { # topic
  printf '{"topic":"%s","title":{{ json title }},"message":{{ json message }},"tags":["{{ severity }}"]}' "$1"
}

for i in $(seq 1 60); do
  [ "$(docker inspect -f '{{.State.Health.Status}}' ntfy 2>/dev/null || true)" = "healthy" ] && break
  if [ "$i" -eq 60 ]; then
    echo "ntfy is not healthy; run 'make certs' first, then retry." >&2
    exit 1
  fi
  sleep 2
done

ctype="name=Content-Type,value=$(b64 application/json)"

echo "==> $bootstrap (PVE webhook, cluster-wide)"
docker exec "$bootstrap" pvesh delete "/cluster/notifications/matchers/$matcher" >/dev/null 2>&1 || true
docker exec "$bootstrap" pvesh delete "/cluster/notifications/endpoints/webhook/$name" >/dev/null 2>&1 || true
docker exec "$bootstrap" pvesh create /cluster/notifications/endpoints/webhook \
  --name "$name" --method post --url "$url" \
  --header "$ctype" \
  --body "$(b64 "$(body "${NTFY_TOPIC_PVE:-pve}")")" \
  --comment "ntfy.${LAB_DOMAIN}"
docker exec "$bootstrap" pvesh create /cluster/notifications/matchers \
  --name "$matcher" --target "$name" --comment "All notifications to ntfy"

echo "==> $pbs_node (PBS webhook)"
docker exec "$pbs_node" proxmox-backup-manager notification matcher remove "$matcher" >/dev/null 2>&1 || true
docker exec "$pbs_node" proxmox-backup-manager notification endpoint webhook remove "$name" >/dev/null 2>&1 || true
docker exec "$pbs_node" proxmox-backup-manager notification endpoint webhook create "$name" \
  --method post --url "$url" \
  --header "$ctype" \
  --body "$(b64 "$(body "${NTFY_TOPIC_PBS:-pbs}")")" \
  --comment "ntfy.${LAB_DOMAIN}"
docker exec "$pbs_node" proxmox-backup-manager notification matcher create "$matcher" \
  --target "$name" --comment "All notifications to ntfy"

echo "Done. Test with: docker exec $bootstrap pvesh create /cluster/notifications/targets/$name/test"
