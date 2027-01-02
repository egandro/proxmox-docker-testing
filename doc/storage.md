# Storage

Everything the lab persists lives under `./storage` (gitignored):

```text
./storage/pve1/              pve1 container state (/var/lib/vz, pmxcfs, corosync)
./storage/pve1/zfs-local/    local folder storage for pve1 (/storage/local-zfs)
./storage/pve1/fakeloops/    Ceph OSD backing file for pve1 (osd-pve1.img)
./storage/pve2/              pve2 container state
./storage/pve2/zfs-local/    local folder storage for pve2 (/storage/local-zfs)
./storage/pve2/fakeloops/    Ceph OSD backing file for pve2 (osd-pve2.img)
./storage/pve3/              pve3 container state
./storage/pve3/zfs-local/    local folder storage for pve3 (/storage/local-zfs)
./storage/pve3/fakeloops/    Ceph OSD backing file for pve3 (osd-pve3.img)
./storage/talos-images/      downloaded Talos images (TALOS_TEMPLATE_IMAGE_DIR)
./storage/pbs/{config,data}  Proxmox Backup Server config + datastore
./storage/pdm/               Proxmox Datacenter Manager state
./storage/jumphost/          jump host config
./storage/ntfy/              ntfy cache
```

Each PVE node mounts `./storage/talos-images` at `/storage/talos-images`, and
its own `./storage/pveX/zfs-local` at `/storage/local-zfs` and
`./storage/pveX/fakeloops` at `/storage/fakeloops`.

## Per-PVE folder storage

`/storage/local-zfs` inside each PVE node is a plain local directory bind-mounted
from `./storage/pveX/zfs-local` (no ZFS/loop device). `make pve-cluster` registers it
as Proxmox directory storage `local-zfs` (`images,rootdir,backup,iso,vztmpl,snippets`).
Talos VM boot disks clone here and stay local to that node; it can also hold
backups, ISOs, and container templates.

## CephFS + fakeloop backing files

The file-backed Ceph OSDs live in `./storage/pveX/fakeloops/osd-pveX.img`, attached
to `/dev/loop0`–`/dev/loop2` inside the nodes. `make cephfs` creates CephFS
storage `cephfs` (ISOs/templates/backups) and RBD storage `ceph` (pool `vms`,
VM/CT disks). See [cephfs.md](cephfs.md).

## PBS

PBS config and data live under `./storage/pbs` so they survive `make clean`:

```text
./storage/pbs/config
./storage/pbs/data
```

The datastore is named `data`. See [pbs.md](pbs.md).

## Cleanup

`sudo make clean`:

- stops the Compose stack and disconnects/removes `pve-cluster_vmbr1`–`vmbr4`,
- removes `./storage/pve1`, `pve2`, `pve3` (including their `zfs-local` and
  `fakeloops` storage), `pdm`, `jumphost`, and `ntfy`,
- keeps `./step-ca`, `./storage/pbs`, and `./storage/talos-images`.

For a full reset:

```bash
sudo make mrproper
```

This removes `./storage` and `./step-ca` entirely, including PBS data and the
root CA.
