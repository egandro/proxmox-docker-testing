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

pve_nodes="${PVE_NODES:-pve1 pve2 pve3}"
read -r -a node_list <<< "$pve_nodes"
bootstrap="${node_list[0]:-pve1}"

cephfs_name="${CEPHFS_NAME:-cephfs}"
osd_size="${CEPH_OSD_SIZE:-8G}"
pg_num="${CEPHFS_PG_NUM:-32}"
ceph_version="${CEPH_VERSION:-tentacle}"
ceph_repository="${CEPH_REPOSITORY:-no-subscription}"
# shellcheck source=net-env.sh
. "$root/scripts/net-env.sh"
if [[ -n "${CEPH_NETWORK:-}" ]]; then
  ceph_network="$CEPH_NETWORK"
elif [[ -n "${VMBR2_SUBNET:-}" ]]; then
  ceph_network="$VMBR2_SUBNET"
else
  ceph_network="$(bridge_subnet vmbr2 || true)"
fi
[[ -n "$ceph_network" ]] || {
  echo "CEPH_NETWORK is not set and the vmbr2 Docker network was not found." >&2
  exit 1
}
pool_size="${CEPH_POOL_SIZE:-2}"
pool_min_size="${CEPH_POOL_MIN_SIZE:-1}"
rbd_pool="${CEPH_RBD_POOL:-vms}"
rbd_store="${CEPH_RBD_STORAGE:-ceph}"

ceph_release_major() {
  case "$1" in
    squid) echo 19 ;;
    tentacle) echo 20 ;;
    umbrella) echo 21 ;;
    *) echo "" ;;
  esac
}

node_loop_dev() {
  case "$1" in
    pve1) printf '%s\n' "${PVE1_CEPH_LOOP_DEV:-/dev/loop0}" ;;
    pve2) printf '%s\n' "${PVE2_CEPH_LOOP_DEV:-/dev/loop1}" ;;
    pve3) printf '%s\n' "${PVE3_CEPH_LOOP_DEV:-/dev/loop2}" ;;
    *)
      echo "Unknown PVE node: $1" >&2
      return 1
      ;;
  esac
}

for node in "${node_list[@]}"; do
  for i in $(seq 1 60); do
    if [ "$(docker inspect -f '{{.State.Running}}' "$node" 2>/dev/null || true)" = "true" ] \
      && docker exec "$node" pvesh get /version >/dev/null 2>&1; then
      break
    fi
    if [ "$i" -eq 60 ]; then
      echo "PVE API is not ready on $node." >&2
      exit 1
    fi
    sleep 2
  done
done

if ! cluster_status="$(docker exec "$bootstrap" pvecm status 2>/dev/null)" \
  || ! grep -Eq 'Quorate:[[:space:]]+Yes' <<< "$cluster_status"; then
  echo "CephFS requires a quorate PVE cluster; run 'make up' or 'make pve-cluster' first." >&2
  exit 1
fi

cluster_nodes="$(docker exec "$bootstrap" pvecm nodes 2>/dev/null)"
for node in "${node_list[@]}"; do
  if ! grep -Eq "[[:space:]]${node}([[:space:]]|$)" <<< "$cluster_nodes"; then
    echo "PVE node $node is not part of the cluster; run 'make up' or 'make pve-cluster' first." >&2
    exit 1
  fi
done

want_major="$(ceph_release_major "$ceph_version")"
for node in "${node_list[@]}"; do
  installed_major="$(docker exec "$node" sh -c \
    'ceph --version 2>/dev/null | sed -n "s/^ceph version \\([0-9]*\\)\\..*/\\1/p"' 2>/dev/null || true)"
  if [ -n "$installed_major" ] && [ "$installed_major" = "$want_major" ] \
    && docker exec "$node" sh -c \
      'command -v ceph >/dev/null 2>&1 && command -v ceph-volume >/dev/null 2>&1 && dpkg -s ceph-mon ceph-mgr ceph-osd ceph-mds >/dev/null 2>&1'; then
    continue
  fi

  echo "==> $node: installing Ceph $ceph_version packages"
  docker exec -e DEBIAN_FRONTEND=noninteractive "$node" sh -c \
    'yes | pveceph install --version "$1" --repository "$2"' \
    _ "$ceph_version" "$ceph_repository" >/dev/null
done

for node in "${node_list[@]}"; do
  docker exec "$node" sh -c '
    node="$1"
    if ! grep -q "udev_sync = 0" /etc/lvm/lvm.conf; then
      printf "\nactivation {\n    udev_sync = 0\n    udev_rules = 0\n}\n" >> /etc/lvm/lvm.conf
    fi
    for unit in ceph-volume@.service ceph-osd@.service; do
      mkdir -p "/etc/systemd/system/${unit}.d"
      cat > "/etc/systemd/system/${unit}.d/cephfs-loop.conf" <<EOF
[Service]
Environment=CEPH_VOLUME_ALLOW_LOOP_DEVICES=1
ExecStartPre=/bin/bash /usr/local/bin/scripts/cephfs-loop.sh attach $node
EOF
    done
    systemctl daemon-reload
  ' _ "$node"
done

if docker exec "$bootstrap" test -f /etc/pve/ceph.conf; then
  echo "==> Ceph configuration already exists; reusing it"
else
  echo "==> $bootstrap: initializing Ceph configuration"
  docker exec "$bootstrap" pveceph init \
    --network "$ceph_network" \
    --size "$pool_size" \
    --min_size "$pool_min_size"
fi

for node in "${node_list[@]}"; do
  docker exec "$node" sh -c \
    '[ -e /etc/ceph/ceph.conf ] || ln -s /etc/pve/ceph.conf /etc/ceph/ceph.conf'
done

# Re-enable and start persisted daemons after a container/image rebuild.
for node in "${node_list[@]}"; do
  docker exec "$node" sh -c '
    systemctl daemon-reload
    for type in mon mgr mds osd; do
      for d in /var/lib/ceph/$type/ceph-*; do
        [ -d "$d" ] || continue
        id="${d##*/ceph-}"
        systemctl enable "ceph-$type@$id.service" >/dev/null 2>&1 || true
      done
    done
    for type in mon mgr mds; do
      for d in /var/lib/ceph/$type/ceph-*; do
        [ -d "$d" ] || continue
        id="${d##*/ceph-}"
        systemctl start "ceph-$type@$id.service" >/dev/null 2>&1 || true
      done
    done
    for d in /var/lib/ceph/osd/ceph-*; do
      [ -d "$d" ] || continue
      id="${d##*/ceph-}"
      systemctl start "ceph-osd@$id.service" >/dev/null 2>&1 || true
    done
  '
done

mon_created=false
for node in "${node_list[@]}"; do
  if docker exec "$node" test -d "/var/lib/ceph/mon/ceph-$node"; then
    echo "==> $node: Ceph MON already exists"
    mon_created=true
    continue
  fi

  if [ "$mon_created" = true ]; then
    for i in $(seq 1 60); do
      if docker exec "$node" ceph -s >/dev/null 2>&1; then
        break
      fi
      if [ "$i" -eq 60 ]; then
        echo "Ceph is not reachable from $node before creating its MON." >&2
        exit 1
      fi
      sleep 2
    done
  fi

  echo "==> $node: creating Ceph MON"
  docker exec "$node" pveceph mon create
  mon_created=true

  for i in $(seq 1 60); do
    quorum="$(docker exec "$bootstrap" ceph quorum_status --format json 2>/dev/null || true)"
    if jq -e --arg node "$node" '.quorum_names | index($node)' >/dev/null 2>&1 <<< "$quorum"; then
      break
    fi
    if [ "$i" -eq 60 ]; then
      echo "Ceph MON $node did not join quorum." >&2
      exit 1
    fi
    sleep 2
  done
done

for i in $(seq 1 120); do
  if docker exec "$bootstrap" ceph quorum_status >/dev/null 2>&1; then
    break
  fi
  if [ "$i" -eq 120 ]; then
    echo "Ceph MON quorum did not become ready." >&2
    exit 1
  fi
  sleep 2
done

bootstrap_key="$(docker exec "$bootstrap" ceph auth get-or-create client.bootstrap-osd \
  mon 'allow profile bootstrap-osd')"
for node in "${node_list[@]}"; do
  if docker exec "$node" test -s /var/lib/ceph/bootstrap-osd/ceph.keyring; then
    continue
  fi

  printf '%s\n' "$bootstrap_key" | docker exec -i "$node" sh -c '
    umask 077
    mkdir -p /var/lib/ceph/bootstrap-osd
    cat > /var/lib/ceph/bootstrap-osd/ceph.keyring
    chown ceph:ceph /var/lib/ceph/bootstrap-osd/ceph.keyring
    chmod 0600 /var/lib/ceph/bootstrap-osd/ceph.keyring
  '
done

mgr_found=false
for node in "${node_list[@]}"; do
  if docker exec "$node" sh -c 'ls -d /var/lib/ceph/mgr/ceph-* >/dev/null 2>&1'; then
    mgr_found=true
    break
  fi
done
if [ "$mgr_found" = false ]; then
  echo "==> $bootstrap: creating Ceph MGR"
  docker exec "$bootstrap" pveceph mgr create
fi

for node in "${node_list[@]}"; do
  loop_dev="$(node_loop_dev "$node")"
  img="/storage/fakeloops/osd-${node}.img"

  echo "==> $node: preparing file-backed OSD $img"
  docker exec "$node" sh -c '
    img="$1"
    size="$2"
    mkdir -p /storage/fakeloops
    if [ ! -e "$img" ]; then
      truncate -s "$size" "$img"
    fi
  ' _ "$img" "$osd_size"

  docker exec "$node" /bin/bash /usr/local/bin/scripts/cephfs-loop.sh attach "$node"

  existing_osds="$(docker exec -e CEPH_VOLUME_ALLOW_LOOP_DEVICES=1 "$node" \
    ceph-volume lvm list --format json 2>/dev/null || true)"
  if grep -qF "\"$loop_dev\"" <<< "$existing_osds"; then
    echo "==> $node: OSD on $loop_dev already exists"
  else
    echo "==> $node: creating OSD on $loop_dev"
    docker exec -e CEPH_VOLUME_ALLOW_LOOP_DEVICES=1 "$node" \
      ceph-volume lvm create --objectstore bluestore --data "$loop_dev"
  fi
done

expected_osds="${#node_list[@]}"
for i in $(seq 1 180); do
  up_in="$(docker exec "$bootstrap" ceph osd dump --format json 2>/dev/null \
    | jq '[.osds[] | select(.up == 1 and .in == 1)] | length' 2>/dev/null || true)"
  if [ -n "$up_in" ] && [ "$up_in" -ge "$expected_osds" ]; then
    break
  fi
  if [ "$i" -eq 180 ]; then
    echo "Not all $expected_osds Ceph OSDs became up/in." >&2
    docker exec "$bootstrap" ceph -s || true
    exit 1
  fi
  sleep 2
done

mds_nodes=("${node_list[@]:0:2}")
for node in "${mds_nodes[@]}"; do
  if docker exec "$node" test -d "/var/lib/ceph/mds/ceph-$node"; then
    echo "==> $node: Ceph MDS already exists"
    continue
  fi

  echo "==> $node: creating Ceph MDS"
  docker exec "$node" pveceph mds create
done

for i in $(seq 1 120); do
  mds_ready="$(docker exec "$bootstrap" ceph mds stat --format json 2>/dev/null \
    | jq '[.fsmap.standbys[]? | select(.state == "up:standby")] | length' 2>/dev/null || echo 0)"
  if [ "$mds_ready" -ge 2 ]; then
    break
  fi
  if [ "$i" -eq 120 ]; then
    echo "Ceph MDS daemons did not become ready." >&2
    docker exec "$bootstrap" ceph mds stat || true
    exit 1
  fi
  sleep 2
done

ceph_fs_list="$(docker exec "$bootstrap" ceph fs ls 2>/dev/null || true)"
if grep -q "name: ${cephfs_name}," <<< "$ceph_fs_list"; then
  echo "==> CephFS $cephfs_name already exists"
else
  echo "==> creating CephFS $cephfs_name"
  docker exec "$bootstrap" pveceph fs create \
    --name "$cephfs_name" \
    --pg_num "$pg_num" \
    --add-storage 1
fi

for pool in "${cephfs_name}_data" "${cephfs_name}_metadata"; do
  docker exec "$bootstrap" ceph osd pool set "$pool" size "$pool_size" >/dev/null
  docker exec "$bootstrap" ceph osd pool set "$pool" min_size "$pool_min_size" >/dev/null
done

rbd_pools="$(docker exec "$bootstrap" ceph osd pool ls 2>/dev/null || true)"
if grep -Fxq "$rbd_pool" <<< "$rbd_pools"; then
  echo "==> RBD pool $rbd_pool already exists"
else
  echo "==> creating RBD pool $rbd_pool"
  docker exec "$bootstrap" pveceph pool create "$rbd_pool" \
    --size "$pool_size" --min_size "$pool_min_size" --pg_num "$pg_num"
fi

if docker exec "$bootstrap" pvesm status --storage "$rbd_store" >/dev/null 2>&1; then
  echo "==> PVE storage $rbd_store already exists"
else
  echo "==> adding PVE RBD storage $rbd_store (pool $rbd_pool)"
  docker exec "$bootstrap" pvesm add rbd "$rbd_store" --pool "$rbd_pool" --content images,rootdir
fi

docker exec "$bootstrap" ceph -s
docker exec "$bootstrap" ceph fs status "$cephfs_name" || true
docker exec "$bootstrap" pvesm status --storage "$cephfs_name" || true
docker exec "$bootstrap" pvesm status --storage "$rbd_store" || true
