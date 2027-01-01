# TODO

Replace dnsmasq with Technitium DNS Server.
Disk health / SMART monitoring for real Proxmox hosts: install `node_exporter`
(:9100) and `smartctl_exporter` (:9633, smartmontools) on the PVE nodes, scrape
them from the Talos Prometheus (ScrapeConfigs), and provision the Node Exporter
Full (1860) + smartctl_exporter (20204) Grafana dashboards with SMART/disk-error
alerts. Existing prometheus-pve-exporter has no SMART/disk-health metrics.

Storage-type detection and monitoring ideas (real Proxmox hosts):
- Detect each node's storage types (ZFS pool vs directory/local-zfs, CephFS,
  Ceph RBD, LVM/LVM-thin, PBS) and expose which one backs VM disks.
- ZFS: `zpool status` health, ARC statistics, scrub/resilver state, read/write/
  checksum errors, capacity and dataset usage; node_exporter ZFS collector or
  zfs_exporter; alert on DEGRADED/FAULTED, scrub errors, pool >80%.
- CephFS/Ceph: enable Ceph mgr prometheus module (:9283); scrape health, MON/
  OSD/MDS states, PG states, pools, capacity and CephFS clients; alert on
  HEALTH_WARN/ERR, OSD down, PG degraded, capacity.
- LVM/LVM-thin: `pvs`/`vgs`/`lvs`, thin-pool data/metadata usage (alert near
  full), PV missing/errors; node_exporter textfile collector or lvm_exporter.

Garage Grafana dashboard (official v2.1.0): works; metrics are lazy-emitted.
- Disk I/O (`block_bytes_read`/`block_bytes_written`) appears only after real
  block I/O (e.g. the PBS sync wrote 65 chunks); before that the panel is empty.
- Web requests/errors appear only after requests to Garage's web endpoint on
  port 3902; S3 API traffic is covered by `api_s3_request_counter` /
  `api_s3_error_counter`. No dashboard fix needed.
- Host-level node_exporter is for general OS/hardware monitoring (see above),
  not needed for the Garage dashboard.
