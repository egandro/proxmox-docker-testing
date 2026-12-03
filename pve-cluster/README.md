# PVE test cluster

Three Proxmox VE nodes running in Docker.

| Node | HTTPS | SSH | Data |
|---|---|---|---|
| `pve1` | 10180 | 10122 | `./storage/pve1` |
| `pve2` | 10280 | 10222 | `./storage/pve2` |
| `pve3` | 10380 | 10322 | `./storage/pve3` |

## Start / stop

```bash
make start
make stop
```

`make clean` removes `./storage` but intentionally leaves `./shared` intact.

## Integrate storage and use it

`./shared` is mounted at `/shared` on all three nodes.

```bash
pvesm add dir shared --path /shared --shared 1 --content iso,vztmpl,backup,images,rootdir
```

Use `shared` as the storage when creating VM disks, uploading ISOs, creating
container templates, or writing backups.
