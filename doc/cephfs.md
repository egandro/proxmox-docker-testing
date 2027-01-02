# CephFS

Experimental lab CephFS using sparse files as loop-backed OSDs. It requires a
running PVE cluster; create the cluster first with `make up` or `make pve-cluster`.

```bash
make cephfs
```

`make cephfs`:

- installs Ceph packages on all PVE nodes if needed,
- initializes Ceph (MON on each node, MGR, MDS active/standby),
- creates one sparse OSD image per node in `/storage/fakeloops`,
- attaches each image to a fixed loop device,
- creates the `cephfs` filesystem and registers PVE storage `cephfs`,
- creates the RBD pool `vms` (`CEPH_RBD_POOL`) and registers PVE storage `ceph`
  (`CEPH_RBD_STORAGE`, content `images,rootdir`) for VM/CT disks.

Settings live in `.env` (see `env.example`):

```bash
CEPHFS_NAME=cephfs
CEPH_OSD_SIZE=8G
CEPHFS_PG_NUM=32
CEPH_VERSION=tentacle
CEPH_REPOSITORY=no-subscription
CEPH_RBD_POOL=vms
CEPH_RBD_STORAGE=ceph
PVE1_CEPH_LOOP_DEV=/dev/loop0
PVE2_CEPH_LOOP_DEV=/dev/loop1
PVE3_CEPH_LOOP_DEV=/dev/loop2
```

The backing images live in `./storage/pveX/fakeloops` (mounted at `/storage/fakeloops` in each PVE node). The `pre_start` hook for each
PVE container reattaches existing images automatically on container start;
`make cephfs` does not run automatically from `make up`/`make start`.

The OSDs are on loop devices backed by files on one host filesystem. This is
for lab use only; it provides no real redundancy. `make clean` removes
`./storage/pveX/fakeloops` along with the rest of `./storage` state.

