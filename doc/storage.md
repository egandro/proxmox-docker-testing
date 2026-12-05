# Storage

## Shared directory storage

`./shared` is mounted at `/shared` on all three PVE nodes.

```bash
make shared
```

The target waits for PVE on each node, then adds the `shared` directory storage
with:

```text
iso,vztmpl,backup,images,rootdir,import
```

It is idempotent: if the storage exists, the content types are updated.

Use `shared` for VM disks, ISOs, container templates, imports, and backups.

## PVE local state

The PVE node data and local PVE state live under:

```text
./storage/pve1
./storage/pve2
./storage/pve3
```

This includes each node's local `local` storage and PVE cluster state.

The jumphost config lives under `./storage/jumphost`.
The step-ca state lives under `./storage/step-ca`.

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
- keeps shared templates, ISOs, and `./shared/pbs`.

`sudo make clean` therefore keeps the PBS datastore and the shared ISO/template
content. Use `sudo` because `./storage` and some shared directories are
root-owned.

For a full reset:

```bash
sudo make mrproper
```

This removes `./storage` and `./shared` entirely, including PBS data.
