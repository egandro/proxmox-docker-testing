# CA and certificates

`step-ca` auto-initializes on first start and persists in `./storage/step-ca`.
`make start` prepares the `./storage/step-ca/certs` ownership before starting,
so it also works after `make clean`. The root certificate is:

```text
./storage/step-ca/certs/root_ca.crt
```

It is imported into `pve1`, `pve2`, `pve3`, `pbs`, and `dnsmasq` on start,
before `vmbr1` is configured.

- Container URL: `https://ca.lab.home.arpa:9000`
- Host URL: `https://127.0.0.1:9000`
- CA/provisioner password: `STEPCA_PASSWORD`
- Port: `STEPCA_PORT` (default `9000`)

ACME is not used. `make certs` issues a wildcard certificate with the step-ca
JWK provisioner and installs it:

- PVE: `/etc/pve/local/pveproxy-ssl.pem` and `.key`, then restarts `pveproxy`
- PBS: `/etc/proxmox-backup/proxy.pem` and `.key`, then restarts PBS

The wildcard covers `*.lab.home.arpa`, including `pve1`, `pve2`, `pve3`, and
`pbs`.

The certificate lifetime is `CERT_TTL` (default `8760h`, one year). Re-run
`make certs` to renew.

Browser access through the loopback IPs still shows a warning unless the host
trusts the lab CA.
