# CA and certificates

`step-ca` auto-initializes on first start and persists in `./step-ca`.
`make start` prepares `./step-ca/certs` ownership, starts `step-ca`,
builds the CA packages, then starts the rest of the stack.

- Root certificate: `./step-ca/certs/root_ca.crt`
- Container URL: `https://ca.lab.home.arpa:9000`
- Host URL: `https://127.0.0.1:9000`
- CA/provisioner password: `STEPCA_PASSWORD`
- Port: `STEPCA_PORT` (default `9000`)

ACME is not used.

## CA packages

`make start` builds three root-CA packages in `./step-ca/certs`:

```text
lab-ca-certificates.deb
lab-ca-certificates.apk
lab-ca-certificates.pkg.tar.zst
```

That whole directory is mounted once at `/etc/lab-ca`; there are no separate
package mounts.

The packages install the root CA and the browser helper scripts:

```text
/opt/lab-ca/root_ca.crt
/opt/lab-ca/install-browser-ca
/opt/lab-ca/uninstall-browser-ca
```

- Debian PVE/PBS: installed with `apt-get`
- Alpine dnsmasq: installed with `apk`
- Arch host: installed with `pacman`
- The jumphost does not install the CA package
- Package dependencies: `ca-certificates` plus `libnss3-tools` / `nss-tools` / `nss`

`./scripts/import-ca.sh` installs the package during `post_start`; it falls back
to the old file-copy method if the package is unavailable.

Manual install:

```bash
apt install ./step-ca/certs/lab-ca-certificates.deb
apk add --allow-untrusted ./step-ca/certs/lab-ca-certificates.apk
sudo pacman -U ./step-ca/certs/lab-ca-certificates.pkg.tar.zst
```

Uninstall:

```bash
apt remove --purge lab-ca-certificates
apk del lab-ca-certificates
sudo pacman -R lab-ca-certificates
```

The package uninstall removes the system trust entry, `/opt/lab-ca`, and
refreshes the system trust store. Debian uses `update-ca-certificates --fresh`;
Arch uses `update-ca-trust`.

Rebuild the packages manually:

```bash
make ca-packages
```

## Local browser trust

The browser scripts are manual. No Makefile touches `$HOME/.pki`.

Install or refresh:

```bash
/opt/lab-ca/install-browser-ca
```

Uninstall:

```bash
/opt/lab-ca/uninstall-browser-ca
```

The default NSS database is `$HOME/.pki/nssdb`. Override it for another profile:

```bash
NSSDB="$HOME/.mozilla/firefox/xxxx.default" /opt/lab-ca/install-browser-ca
```

The browser scripts detect `apt`, `apk`, `pacman`, or `dnf` and install the
required certutil package if it is missing.

## Wildcard certificate

`make certs` issues the wildcard certificate with the step-ca JWK provisioner:

```text
*.lab.home.arpa
```

It installs:

- PVE: `/etc/pve/local/pveproxy-ssl.pem` and `.key`, then restarts `pveproxy`
- PBS: `/etc/proxmox-backup/proxy.pem` and `.key`, then restarts PBS

The wildcard covers `pve1`, `pve2`, `pve3`, and `pbs`. It is not part of the CA
packages.

The certificate lifetime is `CERT_TTL` (default `8760h`, one year).

Renew the wildcard:

```bash
make renew
```

`make renew` reissues and reinstalls the wildcard. The root CA is long-lived and
is not renewed by this command.
