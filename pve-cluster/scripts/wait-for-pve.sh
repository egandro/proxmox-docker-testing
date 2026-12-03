#!/usr/bin/env bash
set -Eeuo pipefail

timeout="${1:-300}"
interval="${2:-5}"
start="$(date +%s)"

while true; do
  if curl -ksf https://localhost:8006/ >/dev/null 2>&1 && pvesm status >/dev/null 2>&1; then
    exit 0
  fi

  now="$(date +%s)"
  if (( now - start >= timeout )); then
    echo "PVE did not become ready within ${timeout}s." >&2
    exit 1
  fi

  sleep "$interval"
done
