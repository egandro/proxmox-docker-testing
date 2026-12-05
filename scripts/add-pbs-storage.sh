#!/usr/bin/env bash
set -Eeuo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
"$script_dir/wait-for-pve.sh" "${PVE_WAIT_TIMEOUT:-300}"

store="${PBS_STORAGE_ID:-pbs}"
server="${PBS_SERVER:-pbs.${LAB_DOMAIN:?LAB_DOMAIN is missing}}"
datastore="${PBS_DATASTORE:-data}"
username="${PBS_USERNAME:-root@pam}"
password="${PBS_PASSWORD:-${ROOT_PASSWORD:?PBS_PASSWORD or ROOT_PASSWORD is missing}}"
content="${PBS_CONTENT:-backup}"

if pvesm status --storage "$store" >/dev/null 2>&1; then
  echo "Storage '$store' already exists; updating credentials and content."
  pvesm set "$store" \
    --username "$username" \
    --password "$password" \
    --content "$content"
else
  pvesm add pbs "$store" \
    --server "$server" \
    --datastore "$datastore" \
    --username "$username" \
    --password "$password" \
    --content "$content"
fi

pvesm status --storage "$store"
