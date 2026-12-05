#!/usr/bin/env bash
set -Eeuo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$root"

certs="step-ca/certs"
out="step-ca/web"
chain="$certs/wildcard-fullchain.crt"
key="$certs/wildcard.key"
version="1.0.0"
pkg="lab-proxmox-web-certificates"

for f in "$chain" "$key"; do
  if [ ! -s "$f" ]; then
    echo "Missing $f; run 'make certs' first." >&2
    exit 1
  fi
done

mkdir -p "$out"
chmod 700 "$out"

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

deb="$tmp/deb"
mkdir -p "$deb/DEBIAN" "$deb/opt/lab-ca"
cp "$chain" "$deb/opt/lab-ca/wildcard-fullchain.crt"
cp "$key" "$deb/opt/lab-ca/wildcard.key"
cp packaging/lab-proxmox-web/debian-postinst "$deb/DEBIAN/postinst"
cp packaging/lab-proxmox-web/debian-prerm "$deb/DEBIAN/prerm"
cp packaging/lab-proxmox-web/debian-postrm "$deb/DEBIAN/postrm"

cat > "$deb/DEBIAN/control" <<EOF
Package: $pkg
Version: $version
Section: misc
Priority: optional
Architecture: all
Maintainer: Harald Fielker <harald.fielker@gmail.com>
Description: Lab wildcard web certificate for Proxmox VE/Backup Server
EOF

chmod 0755 "$deb/DEBIAN/postinst" "$deb/DEBIAN/prerm" "$deb/DEBIAN/postrm"
chmod 0644 "$deb/opt/lab-ca/wildcard-fullchain.crt"
chmod 0600 "$deb/opt/lab-ca/wildcard.key"

rm -f "$out/$pkg.deb"
docker run --rm \
  --user "$(id -u):$(id -g)" \
  -v "$deb:/work:ro" \
  -v "$root/$out:/out" \
  debian:trixie-slim \
  dpkg-deb --build --root-owner-group /work "/out/$pkg.deb"
chmod 0600 "$out/$pkg.deb"

echo "$out/$pkg.deb"
