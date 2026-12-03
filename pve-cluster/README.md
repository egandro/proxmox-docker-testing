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

## Multiple nodes on localhost

All three nodes map the web UI to different host ports. Do **not** use
`https://localhost:...` for all of them: browser cookies ignore ports, so the
PVE auth cookie from one node is sent to the others and the sessions interfere.

Use distinct loopback addresses instead:

| Node | URL |
|---|---|
| pve1 | `https://127.0.0.2:10180` |
| pve2 | `https://127.0.0.3:10280` |
| pve3 | `https://127.0.0.4:10380` |

The port mappings already listen on `0.0.0.0`, so no compose change is needed.
Cookies are scoped per IP.

Alternatives that also avoid `/etc/hosts`:

- `https://pve1.localhost:10180`, `https://pve2.localhost:10280`,
  `https://pve3.localhost:10380` — modern browsers resolve `*.localhost`.
- Use a separate browser profile per node.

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

`vmbr1` runs an IP-only DHCP server (`dnsmasq`) for `10.50.0.100–199`.
It deliberately provides no gateway or DNS, so VMs keep the default route and
DNS they get from `vmbr0`.

## Integrate storage and use it

`./shared` is mounted at `/shared` on all three nodes.

```bash
make shared
```

The target waits until PVE is up on each node, then adds the shared directory
storage with VM disk, ISO, template and backup content.

Use `shared` as the storage when creating VM disks, uploading ISOs, creating
container templates, or writing backups.
