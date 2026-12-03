#!/usr/bin/env bash
set -Eeuo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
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
  docker exec "$name" /bin/bash /usr/local/bin/scripts/setup-vmbr1.sh "$ip"
done
