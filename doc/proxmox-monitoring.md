# Proxmox monitoring token

The Proxmox dashboard in the Talos test cluster uses
[prometheus-pve-exporter](https://github.com/prometheus-pve/prometheus-pve-exporter).
The exporter needs a read-only Proxmox VE API token.

## Create or refresh the token

```bash
make proxmox-monitoring-token
```

Equivalent to:

```bash
./scripts/create-token.sh pve1 monitoring
```

The script creates the `prometheus@pve` user if needed, assigns the
`PVEAuditor` role on `/`, and creates an API token named `proxmox-monitoring`
with `privsep 0`.

It prints values in this form:

```yaml
api_host: pve1.lab.home.arpa
api_user: prometheus@pve
api_token_id: proxmox-monitoring
api_token_secret: ...
```

In a cluster, run it on one node; the user and token are cluster-wide.

Rerunning the script removes and recreates the token, so the previous secret
stops working.

## Talos test cluster

The `talos-test` project can create and manage this token itself:

```bash
make proxmox-monitoring
```

That script connects over SSH, creates `prometheus@pve!proxmox-monitoring`,
stores the token in the `monitoring/proxmox-monitoring` Secret, and provisions
the Grafana dashboard. In that case you do not need to run
`make proxmox-monitoring-token` first.

If you create the token with this project instead, pass the printed secret to
`talos-test` and rerun its installer:

```bash
# In talos-test/.env (gitignored)
PROXMOX_MONITORING_TOKEN_VALUE=...
```

```bash
make proxmox-monitoring
```

Do not rotate the token in both projects independently. Either let
`make proxmox-monitoring` in `talos-test` own the token, or rotate it here and
update `PROXMOX_MONITORING_TOKEN_VALUE` there.
