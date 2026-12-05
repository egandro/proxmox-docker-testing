# Network and vmbr1

## Docker names

Inside Docker, services use these FQDNs:

| Service | FQDN |
|---|---|
| pve1 | `pve1.lab.home.arpa` |
| pve2 | `pve2.lab.home.arpa` |
| pve3 | `pve3.lab.home.arpa` |
| pbs | `pbs.lab.home.arpa` |
| dnsmasq | `dnsmasq.lab.home.arpa` |
| step-ca | `ca.lab.home.arpa` |
| jumphost | `jump.lab.home.arpa` |

`lab.home.arpa` is Docker-internal. It is not resolvable from the host or from
the outside network unless you add local DNS or `/etc/hosts` entries.

## Host access

The Compose port mappings publish on all host interfaces. For browser access,
use distinct loopback addresses:

| Service | URL |
|---|---|
| pve1 | `https://127.0.0.2:10180` |
| pve2 | `https://127.0.0.3:10280` |
| pve3 | `https://127.0.0.4:10380` |
| pbs | `https://127.0.0.5:10480` |
| step-ca | `https://127.0.0.1:9000` |

Do not use `https://localhost:...` for all PVE nodes. Browser cookies ignore
ports, so the authentication cookie from one node is sent to the others and the
sessions interfere.

Alternatives:

- `https://pve1.localhost:10180`, `https://pve2.localhost:10280`,
  `https://pve3.localhost:10380` — modern browsers resolve `*.localhost`.
- Use a separate browser profile per node.
- Add optional `/etc/hosts` entries and use the FQDNs.

Browser certificate warnings remain until the host trusts the lab CA. Install
the local CA package and run `/opt/lab-ca/install-browser-ca`; see
[ca.md](ca.md).

Optional `/etc/hosts`:

```text
127.0.0.2 pve1.lab.home.arpa
127.0.0.3 pve2.lab.home.arpa
127.0.0.4 pve3.lab.home.arpa
127.0.0.5 pbs.lab.home.arpa
127.0.0.1 ca.lab.home.arpa
```

| Service | With `/etc/hosts` | Without `/etc/hosts` |
|---|---|---|
| pve1 | [https://pve1.lab.home.arpa:10180](https://pve1.lab.home.arpa:10180) | [https://127.0.0.2:10180](https://127.0.0.2:10180) |
| pve2 | [https://pve2.lab.home.arpa:10280](https://pve2.lab.home.arpa:10280) | [https://127.0.0.3:10280](https://127.0.0.3:10280) |
| pve3 | [https://pve3.lab.home.arpa:10380](https://pve3.lab.home.arpa:10380) | [https://127.0.0.4:10380](https://127.0.0.4:10380) |
| pbs | [https://pbs.lab.home.arpa:10480](https://pbs.lab.home.arpa:10480) | [https://127.0.0.5:10480](https://127.0.0.5:10480) |
| step-ca | [https://ca.lab.home.arpa:9000](https://ca.lab.home.arpa:9000) | [https://127.0.0.1:9000](https://127.0.0.1:9000) |

## vmbr1

The PVE nodes share an isolated L2 segment on `vmbr1`:

| Node | vmbr1 |
|---|---|
| `pve1` | `10.50.0.11/24` |
| `pve2` | `10.50.0.12/24` |
| `pve3` | `10.50.0.13/24` |
| `dnsmasq` | `10.50.0.10/24` |
| `jumphost` | `10.50.0.20/24` |

The subnet defaults to `10.50.0.0/24` (`VMBR1_SUBNET`). The addresses come from
`PVE1_VMBR1_IP`, `PVE2_VMBR1_IP`, `PVE3_VMBR1_IP`, `VMBR1_DNSMASQ_IP`, and
`JUMPHOST_VMBR1_IP`. They are defaults in `compose.yml`; the prefix comes from
`VMBR1_PREFIX`.

`post_start` recreates `vmbr1` immediately on every Compose start/restart, so:

```bash
docker compose stop pve2 && docker compose start pve2
```

restores the bridge. A plain `docker restart pve2` bypasses `post_start`.

The CA root is imported before `vmbr1` is configured. `make network` also
updates the PVE UI network stanza after boot.

## DHCP and DNS

`vmbr1` runs an IP-only DHCP server (`dnsmasq`) for `10.50.0.100–199`.

- DHCP options 3 and 6 are suppressed: no default route and no DNS server are
  advertised, so VMs keep the gateway and DNS they get from `vmbr0`.
- `dnsmasq` also serves VM names. Compose passes
  `--domain=${LAB_DOMAIN}` and `--server=${DNS_UPSTREAM:-127.0.0.11}`.
- `DNS_UPSTREAM` defaults to Docker's embedded DNS, so dnsmasq can resolve PVE,
  PBS, CA, and external names.
- `filter-AAAA` avoids IPv4-only lab lookups failing on AAAA `NXDOMAIN` in
  Alpine/musl clients.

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

VMs should be reached over their `10.50.0.x` management address. Docker DNS does
not know about VM DHCP leases.
