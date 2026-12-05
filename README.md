# PVE test cluster

Three Proxmox VE nodes in Docker, plus Proxmox Backup Server, a jump host, and a
local `step-ca`.

> **Temporary:** Until our upstream PRs are merged, build the images first:
>
> ```bash
> make images
> ```
>
> This builds PVE and PBS from our fork/PR branches. Use
> `make -f Makefile.images build-all` to build PVE, PBS, PDM, and PMG.

## Quick start

```bash
make images
cp env.example .env   # optional
make up
```

`make up` runs `start`, `network`, `cluster`, `shared`, `certs`, and `pbs`.

## Access

| Service | Web | SSH |
|---|---|---|
| pve1 | `https://127.0.0.2:10180` | `ssh -p 10122 root@127.0.0.1` |
| pve2 | `https://127.0.0.3:10280` | `ssh -p 10222 root@127.0.0.1` |
| pve3 | `https://127.0.0.4:10380` | `ssh -p 10322 root@127.0.0.1` |
| pbs | `https://127.0.0.5:10480` | `ssh -p 10422 root@127.0.0.1` |
| step-ca | `https://127.0.0.1:9000` | — |
| jumphost | — | `ssh -p 10522 jump@127.0.0.1` |

The `127.0.0.x` addresses are intentional: browser cookies ignore ports, so
using `localhost` for all PVE nodes mixes their sessions.

`lab.home.arpa` is Docker-internal and is not resolvable from the host or the
outside network. A local `step-ca` issues a wildcard certificate for all lab
hosts. Use the loopback addresses above. Optional `/etc/hosts` entries and
Docker DNS details are in [doc/network.md](doc/network.md).

Browser access still warns until the lab CA is trusted locally. Install the CA
package for your OS and run:

```bash
/opt/lab-ca/install-browser-ca
```

See [doc/ca.md](doc/ca.md) for package install, browser refresh, and uninstall
instructions.

SSH is enabled by default. The host's `$HOME/.ssh/authorized_keys` is mounted
unless `SSH_AUTHORIZED_KEY` is set in `.env`. See [doc/ssh.md](doc/ssh.md).

## Defaults

Cluster creation and PBS storage assignment are enabled by default. To disable
either, set it in `.env`:

```bash
CLUSTER_MODE=false
PBS_STORAGE=false
```

Other defaults (domain, passwords, ports, SSH key, node addresses) are in
`env.example`. Copy it to `.env` to override them:

```bash
cp env.example .env
```

## Common commands

| Command | Purpose |
|---|---|
| `make up` | Start the stack and run the default setup steps |
| `make start` / `make stop` | Start or stop the Compose stack |
| `make ps` / `make logs` | Inspect containers |
| `make network` | Configure `vmbr1` on the PVE nodes |
| `make cluster` | Create/join the PVE cluster |
| `make shared` | Add the shared directory storage |
| `make certs` | Issue and install the wildcard certificate |
| `make renew` | Renew the wildcard certificate |
| `make ca-packages` | Rebuild the CA `.deb` and `.apk` packages |
| `make pbs` | Assign PBS storage |
| `sudo make clean` | Remove `./storage`, `./shared/images`, and `./shared/import` |
| `sudo make mrproper` | Remove `./storage` and `./shared` entirely |

## Documentation

- [Network and vmbr1](doc/network.md)
- [Cluster](doc/cluster.md)
- [Storage](doc/storage.md)
- [PBS](doc/pbs.md)
- [CA and certificates](doc/ca.md)
- [Jump host](doc/jumphost.md)
- [SSH keys](doc/ssh.md)
- [Ansible token](doc/ansible.md)
