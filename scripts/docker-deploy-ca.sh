#!/usr/bin/env bash
# Host-side: deploys either the CA trust package or the web certificate package.
set -Eeuo pipefail

mode="${1:-}"
case "$mode" in
  ca|web) ;;
  *)
    echo "Usage: $0 ca|web" >&2
    exit 1
    ;;
esac

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$root"

if [ -f ./.env ]; then
  set -a
  # shellcheck disable=SC1091
  . ./.env
  set +a
fi

public="step-ca/public"
web="step-ca/web"
nodes="${PVE_NODES:-pve1 pve2 pve3}"
pbs="${PBS_NODE:-pbs}"
pdm="${PDM_NODE:-pdm}"
targets="$nodes $pbs"

if [ "$mode" = ca ]; then
  targets="$targets $pdm"
fi

if [ "$mode" = ca ]; then
  if [ ! -s "$public/root_ca.crt" ]; then
    echo "Missing $public/root_ca.crt; run 'make ca-packages' first." >&2
    exit 1
  fi
elif [ ! -f "$web/lab-proxmox-web-certificates.deb" ]; then
  echo "Missing $web/lab-proxmox-web-certificates.deb; run 'make certs' first." >&2
  exit 1
fi

active_services="$(docker compose config --services 2>/dev/null || true)"
for n in $targets; do
  if ! grep -qx "$n" <<<"$active_services"; then
    echo "==> $n (not in compose; skipping)"
    continue
  fi
  for i in $(seq 1 60); do
    if [ "$(docker inspect -f '{{.State.Running}}' "$n" 2>/dev/null || true)" = "true" ]; then
      break
    fi
    if [ "$i" -eq 60 ]; then
      echo "Container $n is not running." >&2
      exit 1
    fi
    sleep 1
  done

  echo "==> $n ($mode)"
  dir="/root/lab-ca"
  docker exec "$n" rm -rf "$dir"
  docker exec "$n" mkdir -p "$dir"
  if [ "$mode" = ca ]; then
    docker cp "$public/root_ca.crt" "$n:$dir/root_ca.crt"
    if [ -f "$public/lab-ca-certificates.deb" ]; then
      docker cp "$public/lab-ca-certificates.deb" "$n:$dir/lab-ca-certificates.deb"
    fi
  else
    docker cp "$web/lab-proxmox-web-certificates.deb" "$n:$dir/lab-proxmox-web-certificates.deb"
  fi
  docker exec -e CA_DIR="$dir" "$n" /bin/bash /usr/local/bin/scripts/import-ca.sh "$mode"
  docker exec "$n" rm -rf "$dir"
done
