# TODO

Replace dnsmasq with Technitium DNS Server.
Disk health / SMART monitoring for real Proxmox hosts: install `node_exporter`
(:9100) and `smartctl_exporter` (:9633, smartmontools) on the PVE nodes, scrape
them from the Talos Prometheus (ScrapeConfigs), and provision the Node Exporter
Full (1860) + smartctl_exporter (20204) Grafana dashboards with SMART/disk-error
alerts. Existing prometheus-pve-exporter has no SMART/disk-health metrics.
