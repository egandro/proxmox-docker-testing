#!/usr/bin/env bash
# Create/update the CephX user and key for ceph-csi (Kubernetes CephFS driver)
# and print a ready-to-apply Kubernetes Secret (data fields are base64-encoded).
#
# Usage: cephfs-k8s-key.sh [--rotate] [pve-node]
#
# The command runs `ceph fs authorize` in the first PVE container, restricting
# the user to CEPH_K8S_PATH inside CEPHFS_NAME. Existing keys are kept unless
# --rotate is given.
set -Eeuo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$root"

if [ -f ./.env ]; then
  set -a
  # shellcheck disable=SC1091
  . ./.env
  set +a
fi

rotate=false
node=""
while (($#)); do
  case "$1" in
    --rotate) rotate=true; shift ;;
    -h|--help)
      sed -n '2,9p' "$0" | sed 's/^# \{0,1\}//'
      exit 0
      ;;
    -*) echo "error: unknown option: $1" >&2; exit 1 ;;
    *)
      [[ -z "$node" ]] || { echo "error: only one PVE node may be given" >&2; exit 1; }
      node="$1"; shift
      ;;
  esac
done

pve_nodes="${PVE_NODES:-pve1 pve2 pve3}"
read -r default_node _ <<<"$pve_nodes"
node="${node:-$default_node}"

cephfs_name="${CEPHFS_NAME:-cephfs}"
ceph_user="${CEPH_K8S_USER:-kubernetes}"
ceph_path="${CEPH_K8S_PATH:-/}"
secret_name="${CEPH_K8S_SECRET:-cephfs-secret}"
secret_namespace="${CEPH_K8S_NAMESPACE:-default}"

if ! docker inspect "$node" >/dev/null 2>&1; then
  echo "error: container not found: $node" >&2
  exit 1
fi
if ! docker exec "$node" ceph -s >/dev/null 2>&1; then
  echo "error: Ceph is not reachable from $node (run 'make cephfs' first)" >&2
  exit 1
fi
if ! docker exec "$node" ceph fs ls 2>/dev/null | grep -qE "^name: ${cephfs_name},"; then
  echo "error: CephFS '$cephfs_name' not found (run 'make cephfs' first)" >&2
  exit 1
fi

if $rotate; then
  docker exec "$node" ceph auth del "client.${ceph_user}" >/dev/null 2>&1 || true
fi

if ! authorize_out="$(docker exec "$node" ceph fs authorize "$cephfs_name" "client.${ceph_user}" "$ceph_path" rw 2>&1)"; then
  printf '%s\n' "$authorize_out" >&2
  exit 1
fi
key="$(docker exec "$node" ceph auth get-key "client.${ceph_user}" | tr -d '\r\n')"
if [[ -z "$key" ]]; then
  echo "error: ceph auth get-key returned no key for client.${ceph_user}" >&2
  exit 1
fi

b64() { printf '%s' "$1" | base64 | tr -d '\n'; }

cat <<EOF
# CephX user client.${ceph_user} (CephFS ${cephfs_name}, path ${ceph_path})
# Apply with: kubectl apply -f -
apiVersion: v1
kind: Secret
metadata:
  name: ${secret_name}
  namespace: ${secret_namespace}
type: Opaque
data:
  adminID: $(b64 "$ceph_user")
  adminKey: $(b64 "$key")
  userID: $(b64 "$ceph_user")
  userKey: $(b64 "$key")
EOF
