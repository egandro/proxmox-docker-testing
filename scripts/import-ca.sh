#!/usr/bin/env bash
set -Eeuo pipefail

mode="${1:-ca}"
ca_dir="${CA_DIR:-/etc/lab-ca}"
cert="${CA_ROOT_CERT:-$ca_dir/root_ca.crt}"
timeout="${CA_WAIT_TIMEOUT:-120}"
start="$(date +%s)"

case "$mode" in
  ca|web) ;;
  *)
    echo "Usage: $0 ca|web" >&2
    exit 1
    ;;
esac

install_package() {
  local name="$1" deb="$ca_dir/$1.deb" apk="$ca_dir/$1.apk"
  if [ -f "$deb" ] && command -v apt-get >/dev/null 2>&1; then
    DEBIAN_FRONTEND=noninteractive dpkg --configure -a >/dev/null 2>&1 || true
    DEBIAN_FRONTEND=noninteractive apt-get update >/dev/null
    DEBIAN_FRONTEND=noninteractive apt-get install -y "$deb" >/dev/null
  elif [ -f "$apk" ] && command -v apk >/dev/null 2>&1; then
    apk update >/dev/null
    apk add --allow-untrusted "$apk" >/dev/null
  else
    return 1
  fi
}

case "$mode" in
  ca)
    while [ ! -s "$cert" ]; do
      now="$(date +%s)"
      if (( now - start >= timeout )); then
        echo "CA root certificate not found at $cert within ${timeout}s." >&2
        exit 1
      fi
      sleep 2
    done

    if dpkg -s lab-ca-certificates >/dev/null 2>&1 || apk info -e lab-ca-certificates >/dev/null 2>&1; then
      echo "Lab CA package already installed."
    elif install_package lab-ca-certificates; then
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
    ;;

  web)
    pkg="$ca_dir/lab-proxmox-web-certificates.deb"
    if [ ! -f "$pkg" ] || ! command -v dpkg >/dev/null 2>&1; then
      echo "Missing $pkg or dpkg." >&2
      exit 1
    fi
    DEBIAN_FRONTEND=noninteractive dpkg --configure -a >/dev/null 2>&1 || true
    DEBIAN_FRONTEND=noninteractive dpkg -i "$pkg" >/dev/null
    echo "Installed lab Proxmox web certificate package."
    ;;
esac
