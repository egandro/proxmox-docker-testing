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

nodes="${PVE_NODES:-pve1 pve2 pve3}"

for name in $nodes; do
  until grep -q true < <(docker inspect -f '{{.State.Running}}' "$name" 2>/dev/null); do
    sleep 1
  done

  echo "==> $name"
  docker exec "$name" /bin/bash /usr/local/bin/scripts/add-shared-storage.sh
done
