#!/usr/bin/env bash
set -Eeuo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$root"

cert="step-ca/certs/root_ca.crt"
out="step-ca/public"
version="1.0.0"
apk_version="1.0.0-r0"

force=0
case "${1:-}" in
  -f|--force) force=1 ;;
  "") ;;
  *)
    echo "Usage: $0 [--force]" >&2
    exit 1
    ;;
esac

# Rebuild an artifact only when it is missing or older than its inputs.
inputs=(
  "$cert"
  "$root/scripts/build-ca-packages.sh"
  "$root"/packaging/lab-ca/*
  "$root"/packaging/arch/*
)

is_stale() {
  local out="$1" f
  [ "$force" -eq 1 ] && return 0
  [ -f "$out" ] || return 0
  for f in "${inputs[@]}"; do
    [ "$f" -nt "$out" ] && return 0
  done
  return 1
}

for i in $(seq 1 60); do
  [ -s "$cert" ] && break
  if [ "$i" -eq 60 ]; then
    echo "CA certificate not found at $cert." >&2
    exit 1
  fi
  sleep 2
done

mkdir -p "$out"
cp "$cert" "$out/root_ca.crt"
chmod 0644 "$out/root_ca.crt"

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

deb="$tmp/deb"
mkdir -p "$deb/DEBIAN" "$deb/usr/share/ca-certificates/lab" "$deb/opt/lab-ca"
cp "$cert" "$deb/usr/share/ca-certificates/lab/lab-ca.crt"
cp "$cert" "$deb/opt/lab-ca/root_ca.crt"
cp packaging/lab-ca/install-browser-ca "$deb/opt/lab-ca/install-browser-ca"
cp packaging/lab-ca/uninstall-browser-ca "$deb/opt/lab-ca/uninstall-browser-ca"
cp packaging/lab-ca/debian-postinst "$deb/DEBIAN/postinst"
cp packaging/lab-ca/debian-prerm "$deb/DEBIAN/prerm"
cp packaging/lab-ca/debian-postrm "$deb/DEBIAN/postrm"

cat > "$deb/DEBIAN/control" <<EOF
Package: lab-ca-certificates
Version: $version
Section: misc
Priority: optional
Architecture: all
Depends: ca-certificates
Maintainer: Harald Fielker <harald.fielker@gmail.com>
Description: Lab root CA certificate and browser trust helpers
EOF

chmod 0755 "$deb/DEBIAN/postinst" "$deb/DEBIAN/prerm" "$deb/DEBIAN/postrm"
chmod 0755 "$deb/opt/lab-ca/install-browser-ca" "$deb/opt/lab-ca/uninstall-browser-ca"
chmod 0644 "$deb/usr/share/ca-certificates/lab/lab-ca.crt" "$deb/opt/lab-ca/root_ca.crt"

if is_stale "$out/lab-ca-certificates.deb"; then
  rm -f "$out/lab-ca-certificates.deb"
  docker run --rm \
    --user "$(id -u):$(id -g)" \
    -v "$deb:/work:ro" \
    -v "$root/$out:/out" \
    debian:trixie-slim \
    dpkg-deb --build --root-owner-group /work "/out/lab-ca-certificates.deb"
else
  echo "$out/lab-ca-certificates.deb is up to date; skipping (--force rebuilds)"
fi

apkdir="$tmp/apk"
mkdir -p "$apkdir/usr/local/share/ca-certificates" "$apkdir/opt/lab-ca"
cp "$cert" "$apkdir/usr/local/share/ca-certificates/lab-ca.crt"
cp "$cert" "$apkdir/opt/lab-ca/root_ca.crt"
cp packaging/lab-ca/install-browser-ca "$apkdir/opt/lab-ca/install-browser-ca"
cp packaging/lab-ca/uninstall-browser-ca "$apkdir/opt/lab-ca/uninstall-browser-ca"
chmod 0755 "$apkdir/opt/lab-ca/install-browser-ca" "$apkdir/opt/lab-ca/uninstall-browser-ca"
chmod 0644 "$apkdir/usr/local/share/ca-certificates/lab-ca.crt" "$apkdir/opt/lab-ca/root_ca.crt"

if is_stale "$out/lab-ca-certificates.apk"; then
  rm -f "$out/lab-ca-certificates.apk"
  docker run --rm \
    -e "HOST_UID=$(id -u)" \
    -e "HOST_GID=$(id -g)" \
    -e "APK_VERSION=$apk_version" \
    -v "$apkdir:/pkg" \
    -v "$root/packaging/lab-ca:/assets:ro" \
    -v "$root/$out:/out" \
    alpine:latest \
    sh -c '
      chown -R 0:0 /pkg
      apk mkpkg \
        --info name:lab-ca-certificates \
        --info version:"$APK_VERSION" \
        --info description:"Lab root CA certificate and browser trust helpers" \
        --info url:https://github.com/egandro/proxmox-docker-testing \
        --info license:MIT \
        --info arch:x86_64 \
        --info depends:"ca-certificates" \
        --files /pkg \
        --script post-install:/assets/apk-post-install \
        --script post-deinstall:/assets/apk-post-deinstall \
        --output "/out/lab-ca-certificates.apk"
      chown "$HOST_UID:$HOST_GID" "/out/lab-ca-certificates.apk"
      chown -R "$HOST_UID:$HOST_GID" /pkg
    '
else
  echo "$out/lab-ca-certificates.apk is up to date; skipping (--force rebuilds)"
fi

archdir="$tmp/arch"
mkdir -p "$archdir"
cp packaging/arch/PKGBUILD "$archdir/PKGBUILD"
cp packaging/arch/lab-ca-certificates.install "$archdir/lab-ca-certificates.install"
cp "$cert" "$archdir/root_ca.crt"
cp packaging/lab-ca/install-browser-ca "$archdir/install-browser-ca"
cp packaging/lab-ca/uninstall-browser-ca "$archdir/uninstall-browser-ca"
chmod 0644 "$archdir/root_ca.crt"
chmod 0755 "$archdir/install-browser-ca" "$archdir/uninstall-browser-ca"

if is_stale "$out/lab-ca-certificates.pkg.tar.zst"; then
  rm -f "$out/lab-ca-certificates.pkg.tar.zst"
  docker run --rm \
    -e "HOST_UID=$(id -u)" \
    -e "HOST_GID=$(id -g)" \
    -v "$archdir:/build" \
    archlinux:latest \
    bash -c '
      pacman -Sy --noconfirm --needed base-devel >/dev/null
      id build >/dev/null 2>&1 || useradd -m -u "$HOST_UID" build
      chown -R build:build /build
      runuser -u build -- bash -c "cd /build && makepkg --noconfirm --nodeps --force"
      chown "$HOST_UID:$HOST_GID" /build/*.pkg.tar.zst
    '
  mv "$archdir"/lab-ca-certificates-*.pkg.tar.zst "$out/lab-ca-certificates.pkg.tar.zst"
else
  echo "$out/lab-ca-certificates.pkg.tar.zst is up to date; skipping (--force rebuilds)"
fi

echo "$out/lab-ca-certificates.deb"
echo "$out/lab-ca-certificates.apk"
echo "$out/lab-ca-certificates.pkg.tar.zst"
