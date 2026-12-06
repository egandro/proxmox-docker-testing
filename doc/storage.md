# Storage

## Shared directory storage

`./shared` is mounted at `/shared` on all three PVE nodes.

```bash
make shared
```

The target waits for PVE on each node, then adds the `shared` directory storage
with:

```text
iso,vztmpl,backup,images,rootdir,import,snippets
```

It is idempotent: if the storage exists, the content types are updated.

Use `shared` for VM disks, ISOs, container templates, imports, backups, and
snippets.

## PVE local state

The PVE node data and local PVE state live under:

```text
./storage/pve1
./storage/pve2
./storage/pve3
```

This includes each node's local `local` storage and PVE cluster state.

The jumphost config lives under `./storage/jumphost`.
Proxmox Datacenter Manager state lives under `./storage/pdm`.
The step-ca state lives under `./step-ca`. Public artifacts are in
`./step-ca/public`; the wildcard certificate/key are in `./step-ca/certs`; the
Debian web certificate package is in `./step-ca/web` (private).

```text
./step-ca/public/root_ca.crt
./step-ca/public/lab-ca-certificates.deb
./step-ca/public/lab-ca-certificates.apk
./step-ca/public/lab-ca-certificates.pkg.tar.zst
./step-ca/web/lab-proxmox-web-certificates.deb
```

## PBS data

PBS config and data live under `./shared/pbs` so they survive `make clean`:

```text
./shared/pbs/config
./shared/pbs/data
```

The datastore is named `data`. See [pbs.md](pbs.md).

## Cleanup

`sudo make clean`:

- stops the Compose stack,
- removes `./storage`,
- removes `./shared/images`,
- removes `./shared/import`,
- keeps `./step-ca`, shared templates, ISOs, and `./shared/pbs`.

`sudo make clean` therefore removes PDM state along with `./storage` and keeps
the root CA, wildcard, CA packages, PBS datastore, and shared ISO/template
content. Use `sudo` because `./storage` and
some shared directories are root-owned.

For a full reset:

```bash
sudo make mrproper
```

This removes `./storage`, `./shared`, and `./step-ca` entirely, including PBS
data and the root CA.
