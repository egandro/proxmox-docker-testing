#!/usr/bin/env bash
set -Eeuo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
"$script_dir/wait-for-pve.sh" "${PVE_WAIT_TIMEOUT:-300}"

store="shared"
path="/shared"
content="iso,vztmpl,backup,images,rootdir,import,snippets"

if pvesm status --storage "$store" >/dev/null 2>&1; then
  echo "Storage '$store' already exists; ensuring content types."
  pvesm set "$store" --content "$content"
else
  pvesm add dir "$store" --path "$path" --shared 1 --content "$content"
fi

pvesm status --storage "$store"
