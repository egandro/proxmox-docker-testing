#!/usr/bin/env bash
set -Eeuo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$root"

command -v openssl >/dev/null 2>&1 || {
  echo "openssl is required to generate passwords." >&2
  exit 1
}

if [ ! -f .env ]; then
  cp env.example .env
  echo "Created .env from env.example."
fi

for key in ROOT_PASSWORD STEPCA_PASSWORD; do
  if ! grep -q "^${key}=" .env; then
    printf '%s=%s\n' "$key" "$(openssl rand -hex 16)" >> .env
    echo "Added $key."
    continue
  fi

  value="$(awk -F= -v k="$key" '$1 == k { print $2 }' .env)"
  case "$value" in
    ""|root|changeme|xxx|'***'|'...')
      sed -i "s|^${key}=.*|${key}=$(openssl rand -hex 16)|" .env
      echo "Generated $key."
      ;;
  esac
done

chmod 600 .env
