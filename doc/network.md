# Network and vmbr1

## Overview

1. Your workstation has an IP, for example `192.168.1.10`.
2. Docker Compose creates the internal service network for `pve1`, `pve2`,
   `pve3`, `dnsmasq`, `pbs`, `pdm`, `jumphost`, `step-ca`, `ntfy`, and
   `capmox-bugfix-registry`.
3. `pve1`, `pve2`, and `pve3` create `vmbr0` for NATed, isolated VMs. This is a
   feature of the PVE Docker image.
4. `vmbr1` is the `172.16.173.0/24` shared overlay across all PVE hosts. VMs can be
   created with a `vmbr1` NIC; DHCP serves `.100-.199` but injects no gateway.
   dnsmasq serves DNS, so the jumphost can resolve every `vmbr1` VM by name.
5. `vmbr1` is routed to your workstation, so your workstation can reach it.

```text
your workstation 192.168.1.10
  |
  | 172.16.173.0/24 routed
  v
docker compose
  |
  +-- internal service network + DNS (not routed):
        pve1  pve2  pve3  dnsmasq  pbs  pdm  jumphost  step-ca  ntfy
  |
  +-- pve1/2/3 create vmbr0 (NAT, isolated):
  |     pve1 +-- VMs   not reachable from your workstation
  |     pve2 +-- VMs   not reachable from your workstation
  |     pve3 +-- VMs   not reachable from your workstation
  |
  +-- vmbr1 (shared overlay across pve1/2/3)  <-- routed to your workstation
        pve1 .11  pve2 .12  pve3 .13  pbs .14  pdm .15
        step-ca .16  ntfy .17
        dnsmasq .10  jumphost .20  capmox-bugfix-registry .250
        VMs with a vmbr1 NIC: .100-.199 (DHCP; no gateway injected)
        dnsmasq serves DNS; jumphost resolves every vmbr1 VM by name
```

You can ping the `172.16.173.x` hosts from your workstation. By intention, we use
the Docker internal network and expose the services on `127.0.0.x` ports.
Different loopback IPs (`127.0.0.2`, `127.0.0.3`, ...) let every service keep
the default port, for example `8006`.

You can set the bind address to `0.0.0.0` to make `pve1`, `pve2`, `pve3`, `pbs`,
`pdm`, and `jumphost` available from outside your workstation, but then every
service needs its own port. We do not recommend it.

## Docker names

Inside Docker, services use these FQDNs:

| Service | FQDN |
|---|---|
| pve1 | `pve1.lab.home.arpa` |
| pve2 | `pve2.lab.home.arpa` |
| pve3 | `pve3.lab.home.arpa` |
| pbs | `pbs.lab.home.arpa` |
| pdm | `pdm.lab.home.arpa` |
| dnsmasq | `dnsmasq.lab.home.arpa` |
| step-ca | `ca.lab.home.arpa` |
| ntfy | `ntfy.lab.home.arpa` |
| jumphost | `jump.lab.home.arpa` |

`lab.home.arpa` is Docker-internal. It is not resolvable from the host or from
the outside network unless you add local DNS or `/etc/hosts` entries.

## Host access

The lab names resolve to the `vmbr1` management addresses. Add these to
`/etc/hosts` on every client that can route `172.16.173.0/24`:

```text
172.16.173.11 pve1.lab.home.arpa
172.16.173.12 pve2.lab.home.arpa
172.16.173.13 pve3.lab.home.arpa
172.16.173.14 pbs.lab.home.arpa
172.16.173.15 pdm.lab.home.arpa
172.16.173.16 ca.lab.home.arpa
172.16.173.17 ntfy.lab.home.arpa
172.16.173.20 jump.lab.home.arpa
172.16.173.21 garage.lab.home.arpa
172.16.173.21 garage-ui.lab.home.arpa
```

| Service | URL |
|---|---|
| pve1 | `https://pve1.lab.home.arpa:8006` |
| pve2 | `https://pve2.lab.home.arpa:8006` |
| pve3 | `https://pve3.lab.home.arpa:8006` |
| pbs | `https://pbs.lab.home.arpa:8007` |
| pdm | `https://pdm.lab.home.arpa:8443` |
| step-ca | `https://ca.lab.home.arpa:9000` |
| ntfy | `https://ntfy.lab.home.arpa` (see [ntfy.md](ntfy.md)) |

The addresses come from `PVE1_VMBR1_IP`, `PVE2_VMBR1_IP`, `PVE3_VMBR1_IP`,
`PBS_VMBR1_IP`, `PDM_VMBR1_IP`, and `JUMPHOST_VMBR1_IP`. The services listen on
all interfaces, so this path does not use host port publishing.

SSH goes to the container's sshd on `22` for PVE, PBS, and PDM. The jumphost
listens on `2222`:

```bash
ssh root@pve1.lab.home.arpa
ssh root@pbs.lab.home.arpa
ssh root@pdm.lab.home.arpa
ssh -p 2222 jump@jump.lab.home.arpa
```

The jumphost is the gateway to VMs on `vmbr1`:

```bash
ssh -J jump@jump.lab.home.arpa:2222 root@vm-name.lab.home.arpa
```

The names above use `LAB_DOMAIN` (default `lab.home.arpa`). If you change
`LAB_DOMAIN` in `.env`, update the `/etc/hosts` entries to match (for example
`pve1.lab.example.com`); the addresses stay the same. The wildcard certificate
is issued for `*.${LAB_DOMAIN}`, so run `make certs` after changing it.

The same names work inside the lab, where Docker DNS resolves them to the
default Docker network. Web ports are identical inside and outside. Two nodes
never share a hostname, so browser cookies (which ignore ports) do not collide.

The services are also published on the `127.0.0.x` loopback aliases for
host-local access. Override the bindings with `PVE1_BIND_IP`, `PVE2_BIND_IP`,
`PVE3_BIND_IP`, `PBS_BIND_IP`, `PDM_BIND_IP`, and `JUMPHOST_BIND_IP`; set one
to `0.0.0.0` to expose that service on all host interfaces. Multiple PVE nodes
cannot share `0.0.0.0:8006` or `0.0.0.0:2222`, so LAN exposure requires distinct
`*_HTTPS_PORT` and `*_SSH_PORT` values for `pve2`, `pve3`, `pbs`, and `pdm`.
The loopback and `vmbr1` paths are independent.

The CA listens on `127.0.0.1:9000` and on `172.16.173.16:9000` via `vmbr1`;
`ca.lab.home.arpa` resolves to `172.16.173.16` through dnsmasq.

Browser certificate warnings remain until the host trusts the lab CA. Install
the local CA package and run `/opt/lab-ca/install-browser-ca`; see
[ca.md](ca.md).

## vmbr1

The PVE nodes, PBS, PDM, the jumphost, step-ca, and ntfy share an isolated L2 segment
on `vmbr1`:

| Node | vmbr1 |
|---|---|
| `pve1` | `172.16.173.11/24` |
| `pve2` | `172.16.173.12/24` |
| `pve3` | `172.16.173.13/24` |
| `pbs` | `172.16.173.14/24` |
| `pdm` | `172.16.173.15/24` |
| `step-ca` | `172.16.173.16/24` |
| `ntfy` | `172.16.173.17/24` |
| `dnsmasq` | `172.16.173.10/24` |
| `jumphost` | `172.16.173.20/24` |
| `capmox-bugfix-registry` | `172.16.173.250/24` |

The subnet defaults to `172.16.173.0/24` (`VMBR1_SUBNET`). The addresses come from
`PVE1_VMBR1_IP`, `PVE2_VMBR1_IP`, `PVE3_VMBR1_IP`, `PBS_VMBR1_IP`,
`PDM_VMBR1_IP`, `STEPCA_VMBR1_IP`, `NTFY_VMBR1_IP`, `VMBR1_DNSMASQ_IP`, `JUMPHOST_VMBR1_IP`, and
`CAPMOX_REGISTRY_VMBR1_IP`.
They are defaults in `compose.yml`; the prefix comes from `VMBR1_PREFIX`.

On the PVE nodes, `post_start` runs `vmbr1.sh link` to build the runtime bridge,
so `docker compose stop pve2 && docker compose start pve2` restores it.
`make network` runs `vmbr1.sh all` (link plus the PVE UI stanza).

A plain `docker restart pve2` bypasses Compose `post_start`, and a host reboot
starts containers through Docker's restart policy. To cover both, `vmbr1.sh
link` writes a `pve-guests.service` drop-in that runs it again before onboot
VMs start, so the bridge is rebuilt without running `make network`.

PBS and PDM use the Docker network directly and do not run `vmbr1.sh`.

The CA root is imported before `vmbr1` is configured. `make network` still
refreshes the PVE UI network stanza after a fresh container creation or an
address change.

## DHCP and DNS

`vmbr1` runs an IP-only DHCP server (`dnsmasq`) for `172.16.173.100–199`.
The range is `VMBR1_DHCP_RANGE` (default
`172.16.173.100,172.16.173.199,255.255.255.0,12h`); change it together with
`VMBR1_SUBNET`.

- DHCP options 3 and 6 are suppressed: no default route and no DNS server are
  advertised, so VMs keep the gateway and DNS they get from `vmbr0`.
- `dnsmasq` also serves VM names. Compose passes
  `--domain=${LAB_DOMAIN}` and `--server=${DNS_UPSTREAM:-127.0.0.11}`.
- `DNS_UPSTREAM` defaults to Docker's embedded DNS, so dnsmasq can resolve PVE,
  PBS, CA, and external names.
- `filter-AAAA` avoids IPv4-only lab lookups failing on AAAA `NXDOMAIN` in
  Alpine/musl clients.

### Custom DNS records

Static names can be added without touching Compose. Put `/etc/hosts`-style
records in any file under `dnsmasq/hosts.d/`:

```text
# dnsmasq/hosts.d/extra.hosts
172.16.173.30  talos-api.lab.home.arpa
172.16.173.222 nginx.lab.home.arpa
172.16.173.16  ca.lab.home.arpa
```

The directory is optional and gitignored: an empty directory serves no extra
records and dnsmasq starts normally. dnsmasq runs with
`--hostsdir=/etc/dnsmasq-hosts.d`, so added or edited files are picked up live
without a restart. The path is `DNSMASQ_HOSTS_DIR` (default
`./dnsmasq/hosts.d`). Use `docker compose up -d dnsmasq` once after adding the
mount; only `dnsmasq/dnsmasq.conf` changes need
`docker compose restart dnsmasq`.

Keep these addresses outside `VMBR1_DHCP_RANGE` (`.100-.199`). The examples
above are static services such as a Talos API endpoint and an ingress or load
balancer.

Leases are persisted at:

```text
./dnsmasq/leases/dnsmasq.leases
```

The hostname field is the fourth column. A `*` means the DHCP client did not
send a hostname (DHCP option 12).

For a VM to be resolvable:

- its DHCP client must send a hostname,
- the lease must be current,
- the name is available as both `vm-name` and `vm-name.lab.home.arpa`,
- clients that need VM names must use `VMBR1_DNSMASQ_IP` as DNS.

Do not use MAC-specific reservations. A recreated VM with a new MAC still works
if its DHCP client sends the hostname. If a VM cannot send a hostname, give it a
static management IP in cloud-init instead.

The jumphost uses `VMBR1_DNSMASQ_IP` as its DNS upstream and `LAB_DOMAIN` as its
search domain with `ndots:1`.

VMs should be reached over their `172.16.173.x` management address. Docker DNS does
not know about VM DHCP leases.

## Kubernetes

VMs on `vmbr1` can also run a Kubernetes cluster. With MetalLB, give the load
balancer an address from `172.16.173.0/24` outside the DHCP range, for example
`172.16.173.200`. MetalLB announces it on `vmbr1`, so your workstation can reach it
like any other lab host.

Add the exposed services to `/etc/hosts` on your workstation:

```text
172.16.173.200 gitlab.lab.home.arpa
172.16.173.201 registry.lab.home.arpa
172.16.173.223 cnpg-rw.lab.home.arpa
172.16.173.224 cnpg-ro.lab.home.arpa
172.16.173.225 valkey-ha.lab.home.arpa
```

Keep the MetalLB range outside `VMBR1_DHCP_RANGE` (default `.100-.199`).
