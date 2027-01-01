# CA and certificates

`step-ca` auto-initializes on first start and persists in `./step-ca`.
`make start` prepares `./step-ca/certs`, `./step-ca/public`, and
`./step-ca/web`, starts `step-ca`, builds the CA packages, then starts the
rest of the stack.

- Root certificate: `./step-ca/public/root_ca.crt`
- step-ca's own copy: `./step-ca/certs/root_ca.crt`
- Container URL: `https://ca.lab.home.arpa:9000`
- Host URL: `https://127.0.0.1:9000`
- CA/provisioner password: `STEPCA_PASSWORD`
- Port: `STEPCA_PORT` (default `9000`)

ACME is not used.

## CA packages

`make start` builds three root-CA packages in `./step-ca/public`:

```text
lab-ca-certificates.deb
lab-ca-certificates.apk
lab-ca-certificates.pkg.tar.zst
```

`./step-ca/public` holds the material that should be shared: the root CA and
the packages. `./step-ca/certs` holds step-ca's own root copy and the wildcard
certificate/key.

The packages install the root CA and the browser helper scripts:

```text
/opt/lab-ca/root_ca.crt
/opt/lab-ca/install-browser-ca
/opt/lab-ca/uninstall-browser-ca
```

- Debian PVE/PBS: installed with `apt-get`
- Alpine hosts/VMs: installed with `apk`
- Arch host: installed with `pacman`
- The jumphost and Technitium do not install the CA
- Package dependency: `ca-certificates`. `install-browser-ca` installs
  `libnss3-tools` / `nss-tools` / `nss` when `certutil` is missing.

`./scripts/docker-deploy-ca.sh` runs on the host:

- `ca` copies `public/root_ca.crt` and `public/lab-ca-certificates.deb` into
  PVE/PBS and runs `import-ca.sh ca`.
- `web` copies `web/lab-proxmox-web-certificates.deb` and runs
  `import-ca.sh web`.

`import-ca.sh ca` installs the trust package or falls back to the file-copy
method. `import-ca.sh web` installs the Proxmox web certificate package.

Manual install:

```bash
apt install ./step-ca/public/lab-ca-certificates.deb
apk add --allow-untrusted ./step-ca/public/lab-ca-certificates.apk
sudo pacman -U ./step-ca/public/lab-ca-certificates.pkg.tar.zst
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

`make up` and `make deploy-ca` skip this step when the packages are newer than
the CA certificate and the packaging inputs; `make ca-packages` always rebuilds
them. To force a rebuild from the script directly, pass `--force`:

```bash
./scripts/build-ca-packages.sh --force
```

## Proxmox web certificate

`make certs` builds `lab-proxmox-web-certificates.deb` in `./step-ca/web` from
the issued wildcard. It is Debian-only, because it is installed on PVE/PBS.

```text
./step-ca/web/lab-proxmox-web-certificates.deb
```

The package installs `/opt/lab-ca/wildcard-fullchain.crt` and
`/opt/lab-ca/wildcard.key`; its `postinst` installs them as the PVE/PBS web
certificate. The directory and package are `0700`/`0600` because they contain
the private key. Do not serve `./step-ca/web`.

`make certs` rebuilds and deploys the package.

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
