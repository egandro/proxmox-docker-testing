# Grafana / Prometheus PVE token

The Proxmox dashboard in the Talos test cluster uses
[prometheus-pve-exporter](https://github.com/prometheus-pve/prometheus-pve-exporter).
The exporter needs a read-only Proxmox VE API token.

## Create or refresh the token

```bash
make grafana-token
```

Equivalent to:

```bash
./scripts/create-token.sh pve1 grafana
```

The script creates the `prometheus@pve` user if needed, assigns the
`PVEAuditor` role on `/`, and creates an API token named `grafana` with
`privsep 0`.

It prints values in this form:

```yaml
api_host: pve1.lab.home.arpa
api_user: prometheus@pve
api_token_id: grafana
api_token_secret: ...
```

In a cluster, run it on one node; the user and token are cluster-wide.

Rerunning the script removes and recreates the token, so the previous secret
stops working.

## Talos test cluster

The `talos-test` project can create and manage this token itself:

```bash
make proxmox
```

That script connects over SSH, creates `prometheus@pve!grafana`, stores the
token in the `monitoring/pve-exporter` Secret, and provisions the Grafana
dashboard. In that case you do not need to run `make grafana-token` first.

If you create the token with this project instead, pass the printed secret to
`talos-test` and rerun its installer:

```bash
# In talos-test/.env (gitignored)
PVE_EXPORTER_TOKEN_VALUE=...
```

```bash
make proxmox
```

Do not rotate the token in both projects independently. Either let `make
proxmox` in `talos-test` own the token, or rotate it here and update
`PVE_EXPORTER_TOKEN_VALUE` there.
