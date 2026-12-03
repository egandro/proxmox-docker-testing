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

After the containers are up:

```bash
make network
make shared
```

`make network` waits for PVE on each node and configures `vmbr1`.
`make shared` waits for PVE and adds the shared storage.

## vmbr1 network

The three nodes share an isolated L2 segment on `vmbr1`:

| Node | vmbr1 |
|---|---|
| `pve1` | `10.50.0.11/24` |
| `pve2` | `10.50.0.12/24` |
| `pve3` | `10.50.0.13/24` |

The addresses come from `.env` (`PVE1_VMBR1_IP`, `PVE2_VMBR1_IP`, `PVE3_VMBR1_IP`).
`make network` waits for PVE on each node, creates the bridge and registers it
in `/etc/network/interfaces` so it shows up in the PVE UI.

There is no DHCP on `vmbr1`: give VMs static addresses in `10.50.0.0/24`,
outside `.11–.13`.

## Integrate storage and use it

`./shared` is mounted at `/shared` on all three nodes.

```bash
make shared
```

The target waits until PVE is up on each node, then adds the shared directory
storage with VM disk, ISO, template and backup content.

Use `shared` as the storage when creating VM disks, uploading ISOs, creating
container templates, or writing backups.
