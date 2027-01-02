# Garage S3 lab

Goals: a small S3-compatible object store spread across three Proxmox sites
without a shared filesystem for object data, exposed over HTTPS through one
HAProxy VM that can move between PVE nodes.

## Reference documentation

- Garage binary packages (Alpine `apk add garage`):
  <https://garagehq.deuxfleurs.fr/documentation/cookbook/binary-packages/>
- Garage multi-node / real-world cluster (zones, layout, `garage node connect`):
  <https://garagehq.deuxfleurs.fr/documentation/cookbook/real-world/>
- Garage reverse proxy (TLS, Host header, backend list):
  <https://garagehq.deuxfleurs.fr/documentation/cookbook/reverse-proxy/>
- Garage layout management:
  <https://garagehq.deuxfleurs.fr/documentation/operations/layout/>
- Garage server configuration reference:
  <https://garagehq.deuxfleurs.fr/documentation/reference-manual/configuration/>
- HAProxy documentation: <https://docs.haproxy.org/>
- Proxmox HA manager: <https://pve.proxmox.com/wiki/High_Availability>
- Garage monitoring cookbook (scrape `:3903/metrics` with `metrics_token`):
  <https://garagehq.deuxfleurs.fr/documentation/cookbook/monitoring/>
- Official Garage Grafana dashboard (v2.6.0):
  <https://github.com/deuxfleurs-org/garage/blob/v2.6.0/script/telemetry/grafana-garage-dashboard-prometheus.json>
- Proxmox Ceph RBD storage: <https://pve.proxmox.com/wiki/Storage:_Ceph>
- Proxmox CephFS storage: <https://pve.proxmox.com/wiki/Storage:_CephFS>

## Garage cluster (make garage / make garage-uninstall)

- 3 PVE sites = 3 Garage zones (`GARAGE_PVES`: pve1, pve2, pve3), 3 Alpine
  VMs per site = 9 nodes (`GARAGE_NODES_PER_PVE`).
- Each VM: Alpine 3.23 cloud image, 1 GiB RAM, 8 GiB root disk, 32 GiB data disk
  (`/dev/sdb`, ext4, mounted on `/var/lib/garage/data`) on the node-local
  `local-zfs` Proxmox storage. Metadata stays on the root disk.
- Garage is the upstream static musl binary **v2.6.0**
  (`GARAGE_BINARY_URL`, downloaded once to `storage/garage/bin/`), installed as
  `/usr/local/bin/garage` with a small OpenRC service
  (`/etc/garage/garage.toml`), not Alpine's older `garage` package. The lab CA
  root is installed on every Alpine VM from the `lab-ca-certificates` apk
  package (`step-ca/public/lab-ca-certificates.apk`).
- All nodes share `rpc_secret`, `admin_token` and `metrics_token`; secrets are
  generated once in `storage/garage/secrets.env`.
- Cluster layout: each node is assigned to zone `pveX` with capacity
  `GARAGE_LAYOUT_CAPACITY`; `GARAGE_REPLICATION_FACTOR=3` replicates every chunk
  across all three zones. Layout v1 is applied with `garage layout apply`.
- VMs get static fabric IPs `GARAGE_NODE_IP_START`.. (+0..8) on `vmbr2` and a
  DHCP NIC on `vmbr0` for internet (package installation). Data path is
  `vmbr2`.

## HAProxy entrypoint (make garage-haproxy / make garage-haproxy-uninstall)

- One Alpine VM `garage-haproxy` (`40201`) with HAProxy and the lab CA package,
  started from the shared Alpine template `40010`.
- `https://garage.lab.home.arpa` resolves to `GARAGE_HAPROXY_IP`
  (`172.16.175.21`) on `vmbr3` (office). `https://garage-admin.lab.home.arpa`
  resolves to `GARAGE_HAPROXY_ADMIN_IP` (`172.16.173.21`) on `vmbr1`
  (management) and is proxied by HAProxy to Garage's built-in web admin UI on
  the nodes' admin API `:3903`; log in with `GARAGE_ADMIN_TOKEN` from
  `storage/garage/secrets.env`. HAProxy terminates TLS with the lab wildcard
  certificate from step-ca (`make certs`) and proxies to all 9 Garage nodes on
  port `3900`, preserving the `Host` header for S3 SigV4, with HTTP health
  checks against Garage's admin API `/health` on port `3903` and retries.
- HTTP on port 80 redirects to HTTPS. Garage's `[s3_api] public_endpoint` points
  at `https://garage.lab.home.arpa`.
- The HAProxy VM disk is on shared Ceph **RBD** (`GARAGE_HAPROXY_STORAGE=ceph`,
  pool `vms`), not CephFS: Proxmox's CephFS storage plugin only supports
  `vztmpl,iso,backup,snippets`, not `images`, so a VM disk cannot live on
  CephFS. Ceph RBD `ceph` is accessible from pve1/pve2/pve3, which lets the VM
  start or migrate on any PVE node.
- T
  start or migrate on any PVE node.
- The VM is registered with the Proxmox HA manager (`ha-manager add vm:40201`,
  `state started`, `max_relocate 2`, `max_restart 2`) so it can restart/migrate
  on another PVE node when its node fails. Note: inside the Docker-based PVE
  lab `ha-manager status` currently shows `vm:40201 (pve1, queued)` and
  `fencing standby (CRM watchdog standby)` because the watchdog/fencing stack
  cannot arm inside the containers; the VM is running normally and will be
  picked up by HA on a real PVE cluster. Do not start `watchdog-mux` in the
  containers (they share the host watchdog device).

## Known limitations / next ideas

- CephFS is used for backups/ISO/templates only; object data is on Garage's
  local per-VM disks with Garage's own replication, not on CephFS.
- HAProxy is a single VM (PVE HA restart/migration, not active/active); two
  HAProxy VMs with keepalived would remove the restart gap if needed later.

## Using Garage as S3 endpoint for Proxmox Backup Server (PBS)

PBS 4.2+ supports S3-backed datastores (`Configuration > Remotes > S3
Endpoints`, then a datastore with type S3 plus a local cache path). PBS does
not create the bucket or the access key, so create both in Garage first.

### 1. Create bucket and S3 key in Garage

The CLI tool is **`garage`** (`/usr/bin/garage`), the Garage admin CLI shipped
by Alpine's `garage` package on every Garage VM. You do not install anything
on the host or on PBS: SSH into any Garage VM and run `garage` there with its
config file `/etc/garage/garage.toml`.

```bash
ssh root@172.16.174.31
garage -c /etc/garage/garage.toml bucket create pbs-backups
garage -c /etc/garage/garage.toml key create pbs-key
garage -c /etc/garage/garage.toml bucket allow \
  --read --write --owner pbs-backups --key pbs-key
garage -c /etc/garage/garage.toml key info --show-secret pbs-key
```

Or from the host in one line:

```bash
ssh root@172.16.174.31 'garage -c /etc/garage/garage.toml bucket create pbs-backups'
```

The S3 endpoint itself is `https://garage.lab.home.arpa` (HAProxy,
`172.16.175.21:443`), region `garage`. Garage's own documentation for these
steps:

- Garage CLI reference (bucket/key/node/layout commands):
  <https://garagehq.deuxfleurs.fr/documentation/reference-manual/cli/>
- Creating buckets and keys (Quick Start):
  <https://garagehq.deuxfleurs.fr/documentation/quick-start/#creating-buckets-and-keys>
- Garage Admin API (alternative to SSH + CLI):
  <https://garagehq.deuxfleurs.fr/documentation/reference-manual/admin-api/>
- PBS S3 datastore documentation:
  <https://pbs.proxmox.com/docs/storage.html#datastores-with-s3-backend>
- PBS command syntax (`s3 endpoint create`, `datastore create`):
  <https://pbs.proxmox.com/docs/command-syntax.html>

The `key info --show-secret` output gives the **Key ID** (access key,
`GK...`) and **Secret key**; the secret is not shown again by `key list`.

### 2. Register the S3 endpoint in PBS

TLS fingerprint of the HAProxy wildcard certificate (PBS pins the certificate
instead of trusting the lab CA):

```bash
openssl s_client -connect 172.16.175.21:443 \
  -servername garage.lab.home.arpa </dev/null 2>/dev/null |
  openssl x509 -noout -fingerprint -sha256
```

In the PBS UI: **Configuration → Remotes → S3 Endpoints → Add**:

| Field | Value |
| --- | --- |
| ID | `garage` |
| Endpoint | `172.16.175.21` (or `garage.lab.home.arpa` if PBS resolves lab DNS) |
| Port | `443` |
| Path Style | enabled |
| Region | `garage` |
| Access Key | Key ID (`GK...`) from step 1 |
| Secret Key | Secret key from step 1 |
| Fingerprint | output of the `openssl` command above |

Equivalent CLI (run on the PBS host/container):

```bash
proxmox-backup-manager s3 endpoint create garage \
  --endpoint 172.16.175.21 --port 443 \
  --access-key 'GK...' --secret-key '...' \
  --region garage --path-style true \
  --fingerprint 'XX:XX:...'
```

Renewing the lab wildcard certificate (`make certs`) changes this fingerprint;
update the PBS endpoint afterwards (or trust the lab CA in PBS).

### 3. Create the S3-backed datastore

PBS requires a local cache for an S3 datastore (directory or dedicated disk,
64–128 GiB recommended for larger backups), separate from the bucket. In the
PBS UI: **Add Datastore** with Type `S3`, Local Cache path, S3 Endpoint
`garage`, Bucket `pbs-backups`.

CLI equivalent (the path is the local cache, not the data location):

```bash
proxmox-backup-manager datastore create pbs-s3 /mnt/datastore/pbs-s3-cache \
  --backend 'type=s3,client=garage,bucket=pbs-backups'
```

The datastore name (`pbs-s3`) is also the object prefix inside the bucket, so
multiple datastores can share `pbs-backups`. Permissions needed on the key:
get, put, list and delete objects (the `--read --write --owner` grant above).

### 4. Sync existing local backups to the S3 datastore

A same-PBS sync job copies snapshots from the existing local datastore
(`data`) into the S3-backed datastore (`pbs-s3`). It is a local-to-local job:
**leave `--remote` empty** (the UI "Remote" fields stay empty; those are for
syncing to/from another PBS instance). `--store` is the target (S3) datastore,
`--remote-store` is the source (local) datastore:

```bash
proxmox-backup-manager sync-job create pbs-s3-sync \
  --store pbs-s3 \
  --remote-store data \
  --schedule daily \
  --remove-vanished false \
  --comment 'copy local data datastore to S3 (Garage)'

proxmox-backup-manager sync-job run pbs-s3-sync
```

`--remove-vanished false` keeps S3 copies when snapshots are deleted locally
(ransomware/prune safety); prune the S3 datastore separately with its own
prune job. `sync-job list` / `sync-job show pbs-s3-sync` verify the job; the
run output ends with `TASK OK`.

## rclone (S3 CLI/GUI client)

rclone uses a Garage **S3 key** (Key ID + Secret key), not the web admin
`admin_token` (that token is only for the Garage web admin UI/Admin API).

Create a key and grant it access to a bucket (on any Garage node), or reuse an
existing key such as `pbs-key`:

```bash
ssh root@172.16.174.31
garage -c /etc/garage/garage.toml key create rclone
garage -c /etc/garage/garage.toml key info --show-secret rclone   # Key ID + Secret key
garage -c /etc/garage/garage.toml bucket allow \
  --read --write --owner pbs-backups --key rclone
```

Configure a local rclone remote (non-interactive):

```bash
rclone config create garage s3 \
  provider Other \
  access_key_id 'GK...' \
  secret_access_key '...' \
  endpoint 'https://garage.lab.home.arpa' \
  region garage \
  force_path_style true
```

- Plain HTTP via a Garage node instead of HAProxy TLS:
  `endpoint 'http://172.16.174.31:3900'`.
- Interactive setup: `rclone config` → `n` (new remote) → `s3` → provider
  `Other` → enter Access Key ID / Secret Access Key → endpoint
  `https://garage.lab.home.arpa` (or node `http://...:3900`) → region `garage`
  → force path style `true`.
- `https://garage.lab.home.arpa` uses the step-ca wildcard certificate; point
  rclone at the lab root CA (`rclone --ca-cert step-ca/public/root_ca.crt ...`)
  or use the plain HTTP node endpoint.

Usage examples:

```bash
rclone ls garage:pbs-backups
rclone lsd garage:
rclone copy ./file.txt garage:pbs-backups/
rclone mount garage:pbs-backups /mnt/garage --vfs-cache-mode writes
```

Optional web UI for rclone: `rclone rcd --rc-web-gui` (https://rclone.org/gui/).

Notes:
- Garage runs on Alpine VMs inside Proxmox, not in a Docker container, so the
  `garage` CLI is not a `docker exec` command. From the host run it over SSH:

  ```bash
  ssh root@172.16.174.31 'garage -c /etc/garage/garage.toml key create rclone'
  ssh root@172.16.174.31 'garage -c /etc/garage/garage.toml key info --show-secret rclone'
  ssh root@172.16.174.31 'garage -c /etc/garage/garage.toml bucket allow --read --write --owner pbs-backups --key rclone'
  ```

- rclone itself can be run from the host (above) or via its Docker image, with
  the same S3 key/secret (not the Garage admin token):

  ```bash
  docker run --rm -v ~/.config/rclone:/config/rclone \
    rclone/rclone config create garage s3 \
    provider Other access_key_id 'GK...' secret_access_key '...' \
    endpoint 'https://garage.lab.home.arpa' region garage force_path_style true
  docker run --rm -v ~/.config/rclone:/config/rclone rclone/rclone ls garage:pbs-backups
  ```
