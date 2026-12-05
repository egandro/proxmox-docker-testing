#!/usr/bin/env bash
set -Eeuo pipefail

cert="${CA_ROOT_CERT:-/etc/lab-ca/root_ca.crt}"
timeout="${CA_WAIT_TIMEOUT:-120}"
start="$(date +%s)"

while [ ! -s "$cert" ]; do
  now="$(date +%s)"
  if (( now - start >= timeout )); then
    echo "CA root certificate not found at $cert within ${timeout}s." >&2
    exit 1
  fi
  sleep 2
done

deb="/etc/lab-ca/lab-ca-certificates.deb"
apk="/etc/lab-ca/lab-ca-certificates.apk"

install_ca_package() {
  if [ -f "$deb" ] && command -v apt-get >/dev/null 2>&1; then
    if dpkg -s lab-ca-certificates >/dev/null 2>&1; then
      return 0
    fi
    # Recover from an interrupted dpkg run (e.g. container restarted mid-install).
    DEBIAN_FRONTEND=noninteractive dpkg --configure -a >/dev/null 2>&1 || true
    DEBIAN_FRONTEND=noninteractive apt-get update >/dev/null
    DEBIAN_FRONTEND=noninteractive apt-get install -y "$deb" >/dev/null && return 0
  elif [ -f "$apk" ] && command -v apk >/dev/null 2>&1; then
    if apk info -e lab-ca-certificates >/dev/null 2>&1; then
      return 0
    fi
    apk update >/dev/null
    apk add --allow-untrusted "$apk" >/dev/null && return 0
  fi
  return 1
}

if install_ca_package; then
  echo "Installed lab CA package."
elif command -v update-ca-certificates >/dev/null 2>&1; then
  mkdir -p /usr/local/share/ca-certificates
  cp "$cert" /usr/local/share/ca-certificates/lab-ca.crt
  update-ca-certificates >/dev/null
  echo "Imported CA root from $cert."
else
  bundle="/etc/ssl/certs/ca-certificates.crt"
  mkdir -p /etc/ssl/certs
  if [ -f "$bundle" ]; then
    if ! grep -qF "# lab-ca" "$bundle"; then
      {
        echo "# lab-ca"
        cat "$cert"
      } >> "$bundle"
    fi
  else
    cp "$cert" /etc/ssl/cert.pem
  fi
  echo "Imported CA root from $cert."
fi

chain="${CA_WILDCARD_CHAIN:-/etc/lab-ca/wildcard-fullchain.crt}"
key="${CA_WILDCARD_KEY:-/etc/lab-ca/wildcard.key}"

if [ -s "$chain" ] && [ -s "$key" ]; then
  if [ -d /etc/pve/local ]; then
    if command -v pvesh >/dev/null 2>&1 && pvesh get /version >/dev/null 2>&1; then
      pvesh create "/nodes/$(hostname -s)/certificates/custom" \
        --certificates "$(cat "$chain")" \
        --key "$(cat "$key")" \
        --force 1 --restart 1 >/dev/null
      echo "Installed wildcard certificate for PVE."
    else
      echo "PVE API not ready; skipping custom certificate." >&2
    fi
  elif [ -d /etc/proxmox-backup ]; then
    install -m 0640 -o root -g backup "$chain" /etc/proxmox-backup/proxy.pem
    install -m 0640 -o root -g backup "$key" /etc/proxmox-backup/proxy.key
    echo "Installed wildcard certificate for PBS."
  fi
fi
