# CephFS

Experimental lab CephFS using sparse files as loop-backed OSDs. It requires a
running PVE cluster; create the cluster first with `make up` or `make cluster`.

```bash
make cephfs
```

`make cephfs`:

- installs Ceph packages on all PVE nodes if needed,
- initializes Ceph (MON on each node, MGR, MDS active/standby),
- creates one sparse OSD image per node in `/fakeloops`,
- attaches each image to a fixed loop device,
- creates the `cephfs` filesystem and registers PVE storage `cephfs`.

Settings live in `.env` (see `env.example`):

```bash
CEPHFS_NAME=cephfs
CEPH_OSD_SIZE=8G
CEPHFS_PG_NUM=32
CEPH_VERSION=tentacle
CEPH_REPOSITORY=no-subscription
PVE1_CEPH_LOOP_DEV=/dev/loop0
PVE2_CEPH_LOOP_DEV=/dev/loop1
PVE3_CEPH_LOOP_DEV=/dev/loop2
```

The backing images live in `./shared/fakeloops`. The `pre_start` hook for each
PVE container reattaches existing images automatically on container start;
`make cephfs` does not run automatically from `make up`/`make start`.

The OSDs are on loop devices backed by files on one host filesystem. This is
for lab use only; it provides no real redundancy. `make clean` removes
`./shared/fakeloops` along with `./storage`.

## Kubernetes (ceph-csi) key

ceph-csi mounts CephFS directly from the pods/nodes; it needs a CephX user/key,
not a Proxmox API token. `make cephfs-k8s-key` runs inside the first PVE
container:

```bash
make cephfs-k8s-key
# optionally: make cephfs-k8s-key ROTATE=1 NODE=pve2
```

It runs `ceph fs authorize cephfs client.kubernetes / rw` (override with
`CEPHFS_NAME`, `CEPH_K8S_USER`, `CEPH_K8S_PATH`; use `/` for dynamic
provisioning or a path such as `/foo` to restrict it) and prints a Kubernetes
Secret with base64 `data` fields `adminID`/`adminKey` and `userID`/`userKey`
(`CEPH_K8S_SECRET` / `CEPH_K8S_NAMESPACE`, defaults `cephfs-secret`/`default`):

```bash
make cephfs-k8s-key | kubectl apply -f -
```

`make cephfs-k8s-key ROTATE=1` deletes and recreates the CephX key before
printing the updated Secret (re-apply it and restart ceph-csi pods if it is
already in use).
