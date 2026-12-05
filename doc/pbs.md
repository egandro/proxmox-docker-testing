# PBS

Proxmox Backup Server runs alongside the PVE nodes.

- Container/FQDN: `pbs` / `pbs.lab.home.arpa`
- URL: `https://127.0.0.5:10480`
- HTTPS port: `PBS_HTTPS_PORT` (default `10480`)
- SSH: `ssh -p 10422 root@127.0.0.1` from the host, or
  `ssh root@pbs.lab.home.arpa` from inside Docker
- SSH port: `PBS_SSH_PORT` (default `10422`)
- Network: default Docker network only; not attached to `vmbr1`
- Data and config: `./shared/pbs`
- Datastore: `data`

The datastore is accessed through the PBS API. It is not mounted into the PVE
nodes.

## Assigning PBS storage to PVE

PBS storage assignment is enabled by default. To skip it, set:

```bash
PBS_STORAGE=false
```

Then run:

```bash
make pbs
```

The script adds the datastore as PVE storage `pbs` with `backup` content. It is
idempotent and also runs as part of `make up`.

- With a cluster, it adds the storage once on `pve1`; `/etc/pve/storage.cfg` is
  shared.
- Without a cluster, it adds the storage on every node in `PVE_NODES`.

The storage script waits for PBS to become healthy and verifies that the
datastore exists before adding it.

`PBS_PASSWORD` can override the PBS root password. Otherwise `ROOT_PASSWORD` is
used.
