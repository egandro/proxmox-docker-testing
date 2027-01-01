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
- Official Garage Grafana dashboard (v2.1.0):
  <https://github.com/deuxfleurs-org/garage/blob/v2.1.0/script/telemetry/grafana-garage-dashboard-prometheus.json>
- Proxmox Ceph RBD storage: <https://pve.proxmox.com/wiki/Storage:_Ceph>
- Proxmox CephFS storage: <https://pve.proxmox.com/wiki/Storage:_CephFS>

## Garage cluster (make garage / make garage-uninstall)

- 3 PVE sites = 3 Garage zones (`GARAGE_PVES`: pve1, pve2, pve3), 3 Alpine
  VMs per site = 9 nodes (`GARAGE_NODES_PER_PVE`).
- Each VM: Alpine 3.23 cloud image, 1 GiB RAM, 8 GiB root disk, 32 GiB data disk
  (`/dev/sdb`, ext4, mounted on `/var/lib/garage/data`) on the node-local
  `local-zfs` Proxmox storage. Metadata stays on the root disk.
- Garage is installed on the VMs with Alpine's `garage` package
  (`apk add garage`, Garage 2.1) and runs as an OpenRC service
  (`/etc/garage/garage.toml`). The lab CA root is installed on every Alpine VM
  from the `lab-ca-certificates` apk package (`step-ca/public/lab-ca-certificates.apk`).
- All nodes share `rpc_secret`, `admin_token` and `metrics_token`; secrets are
  generated once in `storage/garage/secrets.env`.
- Cluster layout: each node is assigned to zone `pveX` with capacity
  `GARAGE_LAYOUT_CAPACITY`; `GARAGE_REPLICATION_FACTOR=3` replicates every chunk
  across all three zones. Layout v1 is applied with `garage layout apply`.
- VMs get static management IPs `GARAGE_NODE_IP_START`.. (+0..8) on `vmbr1` and a
  DHCP NIC on `vmbr0` for internet (package installation). Data path is `vmbr1`.

## HAProxy entrypoint (make garage-haproxy / make garage-haproxy-uninstall)

- One Alpine VM `garage-haproxy` (`40201`) with HAProxy and the lab CA package,
  started from the shared Alpine template `40010`.
- `https://garage.lab.home.arpa` resolves to `GARAGE_HAPROXY_IP`
  (`172.16.173.21`) on `vmbr1`. HAProxy terminates TLS with the lab wildcard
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
