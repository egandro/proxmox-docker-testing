# Network and bridges

## Addressing convention

- Third octet = plane: `10` management, `20` fabric, `30` office, `40` public.
- Last octet = role:

| Suffix | Role |
| --- | --- |
| `.1` | gateway |
| `.10` | DNS/DHCP (Technitium) |
| `.11-.13` | PVE hosts `pve1-pve3` |
| `.14-.17` | PBS, PDM, step-ca, ntfy |
| `.20-.21` | jumphost/HAProxy, Garage endpoint |
| `.30` | Talos API VIP |
| `.31-.39` | fabric Garage nodes |
| `.40-.99` | Talos node IPAM |
| `.100-.199` | DHCP (office only) |
| `.200` | primary ingress VIP per plane |
| `.201-.203` | DB RW/RO, Valkey HA VIPs |
| `.200-.249` | MetalLB VIP block |
| `.250` | local CAPMOX registry |

## Planes

| Bridge | Plane | Subnet | DHCP | Services |
| --- | --- | --- | --- | --- |
| `vmbr0` | NAT egress | `172.30.0.0/24` | no | per-PVE outbound internet |
| `vmbr1` | management | `172.16.10.0/24` | no | PVE API/SSH, PBS, CA, ntfy, jumphost, Technitium admin, Garage admin UI, `capmox-bugfix-registry` |
| `vmbr2` | fabric | `172.16.20.0/24` | no | Ceph, Garage nodes `.31-.39`, HAProxy backend `.20`, VM/CNI east-west |
| `vmbr3` | private/office | `172.16.30.0/24` | yes `.100-.199` | Technitium DNS/DHCP `.10`, PBS `.14`, jumphost `.20`, Garage S3 `.21`, office ingress VIPs |
| `vmbr4` | public | `172.16.40.0/24` | no | public ingress VIPs |

Each `vmbrN` (N=1–4) is a Docker Compose `internal: true` network plus a Linux
bridge inside `pve1`–`pve3`; all PVE nodes share the same L2 segment. The host
PC routes directly to the Compose subnets.

## Access

- Docker service aliases resolve on `vmbr1` to the management addresses:
  `pve1`–`pve3`, `pbs`, `ca`, `ntfy`, `jump`, `technitium`, `dns`.
- The complete host `/etc/hosts` block is in
  [Technitium DNS/DHCP](technitium.md#etchosts).
- Services listen on all interfaces; host fallback loopback ports still exist
  (`127.0.0.x`).

| Service | URL |
| --- | --- |
| pve1/2/3 | `https://pveN.lab.home.arpa:8006` |
| pbs | `https://pbs.lab.home.arpa:8007` |
| pdm | `https://pdm.lab.home.arpa:8443` |
| step-ca | `https://ca.lab.home.arpa:9000` |
| ntfy | `https://ntfy.lab.home.arpa` |
| Technitium | `http://172.16.10.10:5380` |

SSH is `22` on PVE/PBS/PDM; the jumphost listens on `2222`.

## Bridge setup

- `compose.yml` defines `vmbr1`–`vmbr4` with fixed subnets and pinned MAC
  addresses for `pve1`–`pve3`. The MACs make each Docker uplink identifiable
  even when Docker reorders `eth0`–`eth4` across container restarts.
- `post_start` runs `scripts/vmbr.sh link` for each bridge; `make network` runs
  `scripts/vmbr.sh host` to create the runtime bridges. Bridge ports and IPs
  are applied at runtime only; `/etc/network/interfaces` keeps name-only manual
  stanzas and must never contain `bridge-ports ethN` (interface names are not
  stable across restarts).
- `scripts/vmbr.sh` stores the specs and installs an early `vmbr-restore.service`
  (ordered before `networking`, `corosync`, `pve-cluster` and `pve-guests`) so
  the bridges come back on container restart or host reboot without depending
  on cluster quorum. It also pins the PVE hostname to the `vmbr1` management
  address in `/etc/hosts`.
- `vmbr2` PVE addresses are `172.16.20.11`–`.13`; Ceph uses
  `172.16.20.0/24` (`CEPH_NETWORK`).
- `make teardown` disconnects and removes all four Compose networks.

### Defaults (`env.example`)

```dotenv
VMBR1_SUBNET=172.16.10.0/24
VMBR2_SUBNET=172.16.20.0/24
VMBR3_SUBNET=172.16.30.0/24
VMBR4_SUBNET=172.16.40.0/24
TECHNITIUM_VMBR1_IP=172.16.10.10
TECHNITIUM_VMBR3_IP=172.16.30.10
GARAGE_HAPROXY_IP=172.16.30.21
GARAGE_HAPROXY_ADMIN_IP=172.16.10.21
GARAGE_HAPROXY_FABRIC_IP=172.16.20.20
GARAGE_NODE_IP_START=172.16.20.31
```

## DNS / DHCP

Technitium runs on `vmbr1` (`172.16.10.10`, admin/API) and `vmbr3`
(`172.16.30.10`, private DNS/DHCP). The only DHCP scope is on `vmbr3`:
`172.16.30.100–199`, DNS `172.16.30.10`, no router option. `vmbr1`, `vmbr2`,
and `vmbr4` have no DHCP. See [technitium.md](technitium.md).

## VMs

- `vmbr0`: per-PVE NAT, internet egress.
- `vmbr2`: fabric/backend traffic; no gateway/DHCP.
- `vmbr3`: office/private services and office ingress VIPs; DHCP for clients.
- `vmbr4`: public ingress VIPs only; no gateway/DHCP.
