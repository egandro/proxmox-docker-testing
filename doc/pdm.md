# Proxmox Datacenter Manager

The `pdm` service runs Proxmox Datacenter Manager in Docker using
`dockurr/proxmox-dm:latest`.

## Registration

PDM always starts with the stack. Automatic registration with PVE and PBS is
enabled by default. To skip it while keeping PDM running:

```bash
PDM_ENABLE=N
```

Register manually at any time with:

```bash
make pdm
```

## Access

| What | Value |
|---|---|
| Web | `https://pdm.lab.home.arpa:8443` |
| SSH | `ssh root@pdm.lab.home.arpa` (port `22`) |
| vmbr1 | `PDM_VMBR1_IP` (default `172.16.173.15`) |
| Host bind fallback | `PDM_BIND_IP` (default `127.0.0.7`), SSH port `2222` (`PDM_SSH_PORT`) |
| HTTPS port | `PDM_HTTPS_PORT` (default `8443`) |

The login is `root` with `ROOT_PASSWORD`. SSH uses `SSH_ENABLE` and
`PROXMOX_AUTHORIZED_KEY`, like PVE and PBS.

Add the host entry once:

```text
172.16.173.15 pdm.lab.home.arpa
```

## Data

PDM state lives under:

```text
./storage/pdm/config
./storage/pdm/data
```

`sudo make clean` removes it together with `./storage`.

## Auto-registration

`make up` and `make pdm` register remotes automatically after PDM is
reachable:

- **With a PVE cluster:** one PVE remote with the ID from `CLUSTER_NAME`
  (default `lab`). All `PVE_NODES` are added as endpoints for failover. The API
  token is cluster-wide, so it is created once on the first node.
- **Without a cluster:** one PVE remote per node in `PVE_NODES`.
- **PBS:** a separate `pbs` remote when the PBS container is running.

The script creates dedicated tokens:

```text
pdm@pve!pdm
pdm@pbs!pdm
```

Tokens are recreated on every `make pdm` run, so a stale secret never blocks
registration. Remotes that already exist are updated instead of re-added.

`make deploy-ca` (and `make up` / `make pdm`) installs the lab CA package in PDM,
like on PVE and PBS. `make certs` also installs the wildcard certificate as PDM's
web certificate and restarts PDM.

## Disable

Set `PDM_ENABLE=N` to skip automatic registration. To stop the container as
part of the stack, run `make stop`.
