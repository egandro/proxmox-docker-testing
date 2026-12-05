#!/usr/bin/env bash
set -Eeuo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$root"

fail=0

echo "==> shellcheck"
mapfile -t files < <(grep -rlE '^#!.*(bash|sh)' scripts packaging 2>/dev/null | sort)
if [ "${#files[@]}" -eq 0 ]; then
  echo "no shell scripts found" >&2
  fail=1
else
  docker run --rm -v "$root:/mnt:ro" -w /mnt koalaman/shellcheck:stable \
    -x --source-path=scripts -e SC2317 "${files[@]}" || fail=1
fi

echo "==> hadolint"
docker run --rm -i hadolint/hadolint hadolint \
  --ignore DL3007 --ignore DL3008 --ignore DL3029 --ignore DL4001 \
  --ignore DL4006 --ignore DL3006 --ignore DL3064 - < jumphost/Dockerfile || fail=1

echo "==> yaml/json"
for f in compose.yml .github/dependabot.yml .github/workflows/*.yml; do
  docker run --rm -v "$root:/work:ro" -w /work mikefarah/yq:4 eval '.' "$f" >/dev/null || fail=1
done

echo "==> compose config"
ROOT_PASSWORD=test STEPCA_PASSWORD=test PROXMOX_AUTHORIZED_KEY=/dev/null \
  docker compose config -q || fail=1

exit "$fail"
