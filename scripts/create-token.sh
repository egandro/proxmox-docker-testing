#!/usr/bin/env bash
set -Eeuo pipefail

node="${1:-}"
if [ -z "$node" ]; then
  echo "Usage: $0 <pve-node>" >&2
  exit 1
fi

user="${PVE_USER:-ansible@pve}"
token="${TOKEN_ID:-ansible}"
role="${ROLE:-Administrator}"
comment="${COMMENT:-Ansible}"

if ! docker inspect "$node" >/dev/null 2>&1; then
  echo "Container not found: $node" >&2
  exit 1
fi

for i in $(seq 1 60); do
  if docker exec "$node" pvesh get /version >/dev/null 2>&1; then
    break
  fi
  if [ "$i" -eq 60 ]; then
    echo "PVE API not ready on $node." >&2
    exit 1
  fi
  sleep 2
done

if ! grep -qF "$user" < <(docker exec "$node" pveum user list); then
  docker exec "$node" pveum user add "$user" --comment "$comment"
fi

docker exec "$node" pveum acl modify / --users "$user" --roles "$role" >/dev/null

if grep -qF "$token" < <(docker exec "$node" pveum user token list "$user"); then
  docker exec "$node" pveum user token remove "$user" "$token"
fi

json="$(docker exec "$node" pveum user token add "$user" "$token" --privsep 0 --output-format json)"
secret="$(printf '%s' "$json" | jq -r '.value')"

if [ -z "$secret" ] || [ "$secret" = "null" ]; then
  echo "Failed to parse token secret." >&2
  exit 1
fi

host="$(docker exec "$node" hostname -f)"

cat <<EOF
api_host: $host
api_user: $user
api_token_id: $token
api_token_secret: $secret
EOF
