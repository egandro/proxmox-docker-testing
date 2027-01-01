# PVE test cluster

Three Proxmox VE nodes in Docker, plus Proxmox Backup Server, Proxmox Datacenter
Manager, a jump host, and a local `step-ca`.

> **Temporary:** Until our upstream PRs are merged, build the images first:
>
> ```bash
> make images
> ```
>
> This builds PVE, PBS, and PDM from our fork/PR branches. Use
> `make -f Makefile.images build` to build PVE, PBS, PDM, and PMG.

## Quick start

```bash
make images
make up
```

`make up` enforces `.env` and generates strong passwords when empty.

`make up` runs `deploy-ca`, `network`, `cluster` (PVE cluster + `local-zfs` local
folder storage), `certs`, `pbs`, and `pdm`.
Then `make cephfs` creates the CephFS storage `cephfs` and RBD storage `ceph`.

## Access

For the network layout, see [network topology](doc/network.md#overview).

Add the lab names to `/etc/hosts` once (on each client that can route
`172.16.173.0/24`):

```text
172.16.173.11 pve1.lab.home.arpa
172.16.173.12 pve2.lab.home.arpa
172.16.173.13 pve3.lab.home.arpa
172.16.173.14 pbs.lab.home.arpa
172.16.173.15 pdm.lab.home.arpa
172.16.173.20 jump.lab.home.arpa
```

| Service | Web | SSH |
|---|---|---|
| pve1 | `https://pve1.lab.home.arpa:8006` | `ssh root@pve1.lab.home.arpa` |
| pve2 | `https://pve2.lab.home.arpa:8006` | `ssh root@pve2.lab.home.arpa` |
| pve3 | `https://pve3.lab.home.arpa:8006` | `ssh root@pve3.lab.home.arpa` |
| pbs | `https://pbs.lab.home.arpa:8007` | `ssh root@pbs.lab.home.arpa` |
| pdm | `https://pdm.lab.home.arpa:8443` | `ssh root@pdm.lab.home.arpa` |
| jumphost | — | `ssh -p 2222 jump@jump.lab.home.arpa` (VMs) |
| step-ca | `https://127.0.0.1:9000` | — |

The same names work inside the lab, where Docker DNS resolves them. Web ports
are identical inside and outside; SSH is `22` for PVE, PBS, and PDM and `2222`
for the jumphost. Compose also publishes the loopback aliases `127.0.0.2`–`127.0.0.7`
as a host-local fallback; through that path SSH is `2222` because the host's own
sshd owns `22`. Distinct hostnames also keep browser cookies separate (cookies
ignore ports). The jumphost is the gateway to VMs on `vmbr1`.

`lab.home.arpa` is Docker-internal and is not resolvable without the
`/etc/hosts` block above. A local `step-ca` issues a wildcard certificate for
all lab hosts. See [doc/network.md](doc/network.md) for the address details.

Browser access still warns until the lab CA is trusted locally. Install the CA
package for your OS and run:

```bash
/opt/lab-ca/install-browser-ca
```

See [doc/ca.md](doc/ca.md) for package install, browser refresh, and uninstall
instructions.

SSH is enabled by default. The host's `$HOME/.ssh/authorized_keys` is mounted
unless `PROXMOX_AUTHORIZED_KEY` is set in `.env`. The jumphost can use a
separate file via `JUMPHOST_AUTHORIZED_KEY`. See [doc/ssh.md](doc/ssh.md).

Hint: an SSH config for lab hosts is in [doc/ssh.md](doc/ssh.md#hint).

A local TLS registry container, `capmox-bugfix-registry`, listens on `vmbr1`
at `172.16.173.250:5000`. It serves the CAPMOX bugfix image for `talos-test`;
TLS uses the lab wildcard certificate from `make certs`.

## Defaults

Cluster creation and PBS storage assignment are enabled by default. To disable
either, set it in `.env`:

```bash
CLUSTER_MODE=false
PBS_STORAGE=false
```

Proxmox Datacenter Manager always starts with the stack. Automatic
registration with PVE and PBS is enabled by default; to skip it:

```bash
PDM_ENABLE=N
```

Other settings (domain, ports, SSH key, node addresses) are in `env.example`.
Copy it to `.env` and set the required passwords:

```bash
cp env.example .env
```

## Common commands

| Command | Purpose |
|---|---|
| `make up` | Start the stack and run the default setup steps |
| `make start` / `make stop` | Start or stop the Compose stack |
| `make ps` / `make logs` | Inspect containers |
| `make check` | Run shellcheck, hadolint, YAML, and Compose checks in Docker |
| `make network` | Configure `vmbr1` on the PVE nodes |
| `make pve-cluster` | Create/join the PVE cluster and add `local-zfs` folder storage |
| `make certs` | Issue and install the wildcard certificate |
| `make renew` | Renew the wildcard certificate |
| `make ca-packages` | Rebuild the CA `.deb` and `.apk` packages (skipped automatically by `make up`/`make deploy-ca` when current) |
| `make proxmox-monitoring-token` | Create/refresh the read-only PVE token for Proxmox monitoring |
| `make pbs` | Assign PBS storage |
| `make cephfs` | Create experimental file-backed CephFS (requires a PVE cluster) |
| `make pdm` | Register PDM with the PVE cluster/PBS |
| `sudo make clean` | Remove PVE/PDM/jumphost/ntfy state, `fakeloops`, and `local-zfs-pve*` (keeps PBS and Talos images) |
| `sudo make mrproper` | Remove `./storage` and `./step-ca` entirely |

## Documentation

- [Network topology](doc/network.md#overview)
- [Network and vmbr1](doc/network.md)
- [Technitium DNS/DHCP](doc/technitium.md)
- [Custom DNS records](doc/network.md#custom-dns-records)
- [Cluster](doc/cluster.md)
- [Storage](doc/storage.md)
- [ntfy notifications](doc/ntfy.md)
- [PBS](doc/pbs.md)
- [CephFS](doc/cephfs.md)
- [Proxmox Datacenter Manager](doc/pdm.md)
- [CA and certificates](doc/ca.md)
- [Jump host](doc/jumphost.md)
- [SSH keys](doc/ssh.md)
- [Ansible token](doc/ansible.md)
- [Proxmox monitoring token](doc/proxmox-monitoring.md)
