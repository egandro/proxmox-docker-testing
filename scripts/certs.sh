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

LAB_DOMAIN="${LAB_DOMAIN:-lab.home.arpa}"

stepca_port="${STEPCA_PORT:-9000}"
ca_url="https://ca.${LAB_DOMAIN}:${stepca_port}"
wildcard="*.${LAB_DOMAIN}"
ttl="${CERT_TTL:-8760h}"
max_ttl="${CERT_MAX_TTL:-87600h}"
provisioner="${STEPCA_PROVISIONER:-admin}"
ca_container="${STEP_CA_CONTAINER:-step-ca}"
pve_nodes="${PVE_NODES:-pve1 pve2 pve3}"
pbs_node="${PBS_NODE:-pbs}"
pdm_node="${PDM_NODE:-pdm}"
ca_json="step-ca/config/ca.json"

if [ ! -f "$ca_json" ]; then
  echo "Missing $ca_json; start the CA first." >&2
  exit 1
fi

max="$(jq -r '.authority.provisioners[0].claims.maxTLSCertDuration // ""' "$ca_json")"
if [ "$max" != "$max_ttl" ]; then
  jq --arg max_ttl "$max_ttl" --arg default_ttl "$ttl" \
    '.authority.provisioners[0].claims.maxTLSCertDuration = $max_ttl | .authority.provisioners[0].claims.defaultTLSCertDuration = $default_ttl' \
    "$ca_json" > "$ca_json.tmp"
  mv "$ca_json.tmp" "$ca_json"
  docker compose restart "$ca_container"
fi

for i in $(seq 1 120); do
  if docker exec "$ca_container" step ca health --ca-url "$ca_url" --root /home/step/certs/root_ca.crt >/dev/null 2>&1; then
    break
  fi
  if [ "$i" -eq 120 ]; then
    echo "CA did not become healthy." >&2
    exit 1
  fi
  sleep 1
done

docker exec "$ca_container" step ca certificate "$wildcard" \
  /home/step/certs/wildcard.crt /home/step/certs/wildcard.key \
  --force \
  --provisioner "$provisioner" \
  --provisioner-password-file /home/step/secrets/password \
  --ca-url "$ca_url" \
  --root /home/step/certs/root_ca.crt \
  --san "$wildcard" --san "$LAB_DOMAIN" \
  --not-after "$ttl"

cat step-ca/certs/wildcard.crt step-ca/certs/intermediate_ca.crt > step-ca/certs/wildcard-fullchain.crt

./scripts/build-proxmox-web-cert.sh
./scripts/docker-deploy-ca.sh web

for n in $pve_nodes; do
  docker exec "$n" systemctl restart pveproxy
done

if [ "$(docker inspect -f '{{.State.Running}}' "$pdm_node" 2>/dev/null || true)" = "true" ]; then
  pdm_auth="/etc/proxmox-datacenter-manager/auth"
  docker exec "$pdm_node" mkdir -p "$pdm_auth"
  docker cp step-ca/certs/wildcard.key "$pdm_node:$pdm_auth/api.key"
  docker cp step-ca/certs/wildcard-fullchain.crt "$pdm_node:$pdm_auth/api.pem"
  docker exec "$pdm_node" chown root:www-data "$pdm_auth/api.key" "$pdm_auth/api.pem"
  docker exec "$pdm_node" chmod 0640 "$pdm_auth/api.key" "$pdm_auth/api.pem"
  echo "==> $pdm_node (web certificate)"
  docker restart "$pdm_node" >/dev/null
fi

if [ "$(docker inspect -f '{{.State.Running}}' ntfy 2>/dev/null || true)" != "" ]; then
  echo "==> ntfy (web certificate)"
  docker compose restart ntfy
fi

if [ "$(docker inspect -f '{{.State.Running}}' capmox-bugfix-registry 2>/dev/null || true)" = "true" ]; then
  echo "==> capmox-bugfix-registry (web certificate)"
  docker compose restart capmox-bugfix-registry
fi

docker compose restart "$pbs_node"

for i in $(seq 1 60); do
  status="$(docker inspect -f '{{.State.Health.Status}}' "$pbs_node" 2>/dev/null || true)"
  [ "$status" = "healthy" ] && break
  if [ "$i" -eq 60 ]; then
    echo "$pbs_node did not become healthy." >&2
    exit 1
  fi
  sleep 2
done
