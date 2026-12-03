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

if command -v update-ca-certificates >/dev/null 2>&1; then
  mkdir -p /usr/local/share/ca-certificates
  cp "$cert" /usr/local/share/ca-certificates/lab-ca.crt
  update-ca-certificates >/dev/null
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
fi

echo "Imported CA root from $cert."
