# Storage

Everything the lab persists lives under `./storage` (gitignored):

```text
./storage/pve1/              pve1 container state (/var/lib/vz, pmxcfs, corosync)
./storage/pve2/              pve2 container state
./storage/pve3/              pve3 container state
./storage/fakeloops/         Ceph OSD backing files (osd-pveX.img)
./storage/local-zfs-pve1/      local folder storage for pve1
./storage/local-zfs-pve2/      local folder storage for pve2
./storage/local-zfs-pve3/      local folder storage for pve3
./storage/talos-images/      downloaded Talos images (TALOS_TEMPLATE_IMAGE_DIR)
./storage/pbs/{config,data}  Proxmox Backup Server config + datastore
./storage/pdm/               Proxmox Datacenter Manager state
./storage/jumphost/          jump host config
./storage/ntfy/              ntfy cache
```

Each PVE node mounts `./storage/fakeloops` at `/storage/fakeloops`,
`./storage/talos-images` at `/storage/talos-images`, and its own
`./storage/local-zfs-pveX` at `/storage/local-zfs`.

## Per-PVE folder storage

`/storage/local-zfs` inside each PVE node is a plain local directory bind-mounted
from `./storage/local-zfs-pveX` (no ZFS/loop device). `make cluster` registers it
as Proxmox directory storage `local-zfs` (`images,rootdir,backup,iso,vztmpl,snippets`).
Talos VM boot disks clone here and stay local to that node; it can also hold
backups, ISOs, and container templates.

## CephFS + RBD backing files

The file-backed Ceph OSDs live in `./storage/fakeloops/osd-pveX.img`, attached
to `/dev/loop0`–`/dev/loop2` inside the nodes. `make cephfs` creates CephFS
storage `cephfs` (ISOs/templates/backups) and the shared RBD pool `vms`
exposed to Proxmox as storage `ceph` (`images,rootdir`) for VM disks. See
[cephfs.md](cephfs.md).

## PBS

PBS config and data live under `./storage/pbs` so they survive `make clean`:

```text
./storage/pbs/config
./storage/pbs/data
```

The datastore is named `data`. See [pbs.md](pbs.md).

## Cleanup

`sudo make clean`:

- stops the Compose stack and disconnects/removes `pve-cluster_vmbr1`,
- removes `./storage/pve1`, `pve2`, `pve3`, `pdm`, `jumphost`, `ntfy`,
  `fakeloops`, and `local-zfs-pve*`,
- keeps `./step-ca`, `./storage/pbs`, and `./storage/talos-images`.

For a full reset:

```bash
sudo make mrproper
```

This removes `./storage` and `./step-ca` entirely, including PBS data and the
root CA.
