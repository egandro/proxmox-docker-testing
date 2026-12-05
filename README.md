# PVE test cluster

Three Proxmox VE nodes running in Docker.

The stack also includes Proxmox Backup Server (`pbs`), a `jumphost`, and a local
`step-ca`.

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

`make clean` removes `./storage`, `./shared/images`, and `./shared/import`, but
keeps shared templates, ISOs, and `./shared/pbs` intact.

For a full reset, run `sudo make mrproper`; it removes `./storage` and
`./shared` entirely.

After the containers are up:

```bash
make network
make cluster
make shared
```

Or just run `make up`, which does `start` + `network` + `cluster` + `shared` +
`certs` + `pbs`. Cluster creation is opt-in through `CLUSTER_MODE` (default
`false`); PBS assignment is opt-in through `PBS_STORAGE` (default `false`).

`make start` prepares `./storage/step-ca` ownership before starting, so it also
works after `make clean`.

`make network` waits for PVE on each node and configures `vmbr1`.
`make shared` waits for PVE and adds the shared storage.

## Domain

`LAB_DOMAIN` in `.env` is `lab.home.arpa`. Inside Docker, services use their
FQDNs:

| Service | FQDN |
|---|---|
| pve1 | `pve1.lab.home.arpa` |
| pve2 | `pve2.lab.home.arpa` |
| pve3 | `pve3.lab.home.arpa` |
| pbs | `pbs.lab.home.arpa` |
| dnsmasq | `dnsmasq.lab.home.arpa` |
| step-ca | `ca.lab.home.arpa` |

The host does not resolve `lab.home.arpa`; use the loopback IPs below for
browser access.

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
| pbs | `https://127.0.0.5:10480` |
| step-ca | `https://127.0.0.1:9000` |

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

The addresses come from `.env` (`PVE1_VMBR1_IP`, `PVE2_VMBR1_IP`, `PVE3_VMBR1_IP`)
with the prefix from `VMBR1_PREFIX`.
`post_start` recreates `vmbr1` immediately on every Compose start/restart, so
`docker compose stop pve2 && docker compose start pve2` restores the bridge.
The CA root is imported before `vmbr1` is configured.
`make network` additionally updates the PVE UI stanza after boot.

Use Compose commands (`stop`/`start`, `restart`) so the hook runs. A plain
`docker restart pve2` bypasses `post_start`.

`vmbr1` runs an IP-only DHCP server (`dnsmasq`) for `10.50.0.100–199`.
It suppresses DHCP options 3 and 6, so it provides no gateway or DNS; VMs keep
the default route and DNS they get from `vmbr0`.

## Cluster

Cluster creation is disabled by default. Enable it in `.env`:

```bash
CLUSTER_MODE=true
CLUSTER_NAME=lab
```

The node list defaults to `PVE_NODES="pve1 pve2 pve3"`; set it only when your
nodes differ.

Then run `make cluster`, or let `make up` run it after `make network`. The script:

- waits for the PVE API on each node,
- exchanges the nodes' root SSH keys,
- creates the `CLUSTER_NAME` cluster on `pve1` using its `vmbr1` address,
- joins the remaining `PVE_NODES` over `vmbr1`,
- prints `pvecm status` and `pvecm nodes`.

It is safe to re-run: nodes that already have a corosync configuration are
skipped.

## DHCP leases

The `dnsmasq` DHCP leases are persisted on the host at:

```
./dnsmasq/leases/dnsmasq.leases
```

The `dnsmasq` service mounts `./dnsmasq/leases` at `/var/lib/dnsmasq`, and the
config sets `dhcp-leasefile=/var/lib/dnsmasq/dnsmasq.leases`. Leases therefore
survive container restarts and recreation.

## VM name resolution

The intended resolution model is that VMs on `vmbr1` are named and resolved
through the management network by the dnsmasq host at `VMBR1_DNSMASQ_IP`
(default `10.50.0.10`), not through Docker's embedded DNS. Docker DNS only
knows about Docker containers; it does not know about VM DHCP leases.

For a VM to be resolvable:

- its DHCP client must send a hostname (DHCP option 12),
- dnsmasq receives `--domain=${LAB_DOMAIN}` from Compose, so the name is also
  available as `vm-name.lab.home.arpa`,
- the lease must be current; a `*` in the hostname field of
  `dnsmasq.leases` means the client did not send a name,
- clients that need VM names must use `VMBR1_DNSMASQ_IP` as their DNS server.

The Compose service passes `--domain=${LAB_DOMAIN}` and
`--server=${DNS_UPSTREAM:-127.0.0.11}` directly to dnsmasq. There is no config
template. `DNS_UPSTREAM` defaults to Docker's embedded DNS, so dnsmasq can
resolve PVE, PBS, CA, and external names.

The jumphost uses `VMBR1_DNSMASQ_IP` as its DNS upstream and `LAB_DOMAIN` as its
search domain with `ndots:1`, so a short name such as `vm-name` is tried as
`vm-name.lab.home.arpa` first.

A recreated VM with a new MAC still works if its DHCP client sends the hostname.
Do not use MAC-specific reservations. If a VM cannot send a hostname, give it a
static management IP in cloud-init instead.

VMs should be reached over their `10.50.0.x` management address. Do not rely on
Docker DNS or the default Docker network for VM name resolution.

## step-ca

`step-ca` auto-initializes on first start and persists in `./storage/step-ca`.
The root certificate is `./storage/step-ca/certs/root_ca.crt`.

It is imported into `pve1`, `pve2`, `pve3`, `pbs`, and `dnsmasq` on start,
before `vmbr1` is configured.

- Container URL: `https://ca.lab.home.arpa:9000`
- Host URL: `https://127.0.0.1:9000`
- CA/provisioner password: `STEPCA_PASSWORD` in `.env`

ACME is not used; `make certs` installs a wildcard certificate instead.

## Certificates

`make certs` issues `*.lab.home.arpa` with the step-ca JWK provisioner — no
ACME, no DNS-01 — and installs it:

- PVE: `/etc/pve/local/pveproxy-ssl.pem` + `.key`, then restarts `pveproxy`
- PBS: `/etc/proxmox-backup/proxy.pem` + `.key`, then restarts PBS

The wildcard covers `pve1/pve2/pve3/pbs.lab.home.arpa`. Host browser access via
loopback IPs will still warn unless the host trusts the CA.

The certificate lifetime is `CERT_TTL` (default `8760h`, one year); re-run
`make certs` to renew.

## Ansible API token

```bash
./scripts/create-token.sh pve1
```

Creates/refreshes `ansible@pve` with the `Administrator` role and an API token
(`ansible`, `privsep 0`), then prints:

```yaml
api_host: pve1.lab.home.arpa
api_user: ansible@pve
api_token_id: ansible
api_token_secret: ...
validate_certs: false
```

Rerunning it removes and recreates the token, so the previous secret stops
working. In a cluster, run it on one node; before clustering, each node has its
own token. Set `validate_certs: true` only if the Ansible host trusts the lab CA.

## PBS

Proxmox Backup Server runs alongside the cluster:

- Container/FQDN: `pbs` / `pbs.lab.home.arpa`
- URL: `https://127.0.0.5:10480`
- HTTPS port: `PBS_HTTPS_PORT` in `.env`
- SSH: `ssh -p 10422 root@127.0.0.1` (host) or `ssh root@pbs.lab.home.arpa` (inside Docker)
- SSH port: `PBS_SSH_PORT` in `.env`
- Not attached to `vmbr1`; it only uses the default Docker network
- Data and config live in `./shared/pbs` and survive `make clean`
- Datastore: `data`

`PBS_STORAGE=true` in `.env` assigns the `data` datastore to PVE as storage
`pbs` with `backup` content:

```bash
make pbs
```

The datastore is accessed through the PBS API; it is not mounted into the PVE
nodes.

- In a cluster, the script adds it once on `pve1`; the storage configuration is
  shared.
- Without a cluster, it adds it to every node in `PVE_NODES`.

`make pbs` is idempotent and is also part of `make up`.

## Jump host

The `jumphost` service runs `lscr.io/linuxserver/openssh-server` on both the
default Docker network and `vmbr1`:

- Container/FQDN: `jumphost` / `jump.lab.home.arpa`
- `vmbr1`: `10.50.0.20` (outside the DHCP range)
- SSH from the host: `ssh -p 10522 jump@127.0.0.1`
- SSH port/user/IP: `JUMPHOST_SSH_PORT`, `JUMPHOST_USER`, `JUMPHOST_VMBR1_IP`
- Authentication: `SSH_AUTHORIZED_KEY` mounted at `/authorized_keys` and read via `PUBLIC_KEY_FILE`
- Config: `./storage/jumphost`
- The `jumphost/Dockerfile` is a thin wrapper around the official image; it only enables `AllowTcpForwarding` for `ProxyJump`

Use it as a jump target without storing a PVE key on the jump host:

```bash
ssh -J jump@127.0.0.1:10522 root@10.50.0.11
```

The jump host can resolve the PVE FQDNs and reach the `10.50.0.0/24` network.

## Integrate storage and use it

`./shared` is mounted at `/shared` on all three nodes.

```bash
make shared
```

The target waits until PVE is up on each node, then adds the shared directory
storage with VM disk, ISO, template and backup content.

Use `shared` as the storage when creating VM disks, uploading ISOs, creating
container templates, or writing backups.
