#!/usr/bin/env bash
# Create/remove the single HAProxy entrypoint VM for Garage.
# One Alpine VM, disk on shared Ceph RBD (ceph), endpoint on vmbr3
# (GARAGE_HAPROXY_HOST, GARAGE_HAPROXY_IP), managed by Proxmox HA.
set -Eeuo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$root"

if [ -f ./.env ]; then
  set -a
  # shellcheck disable=SC1091
  . ./.env
  set +a
fi

# shellcheck source=net-env.sh
. "$root/scripts/net-env.sh"

PVES="${GARAGE_PVES:-pve1 pve2 pve3}"
NODES_PER_PVE="${GARAGE_NODES_PER_PVE:-3}"
S3_BRIDGE="${GARAGE_HAPROXY_S3_BRIDGE:-vmbr3}"
ADMIN_BRIDGE="${GARAGE_ADMIN_BRIDGE:-vmbr1}"
FABRIC_BRIDGE="${GARAGE_BRIDGE:-vmbr2}"
DNS_SERVER="${GARAGE_DNS:-$(pve_nat_dns_ip)}"
IP_START="${GARAGE_NODE_IP_START:-$(bridge_ip vmbr2 31)}"
PREFIX_LEN="${GARAGE_NODE_PREFIX_LEN:-24}"
HAPROXY_NODE="${GARAGE_HAPROXY_NODE:-pve1}"
HAPROXY_TEMPLATE_VMID="${GARAGE_HAPROXY_TEMPLATE_VMID:-40010}"
HAPROXY_VMID="${GARAGE_HAPROXY_VMID:-40201}"
HAPROXY_STORAGE="${GARAGE_HAPROXY_STORAGE:-ceph}"
HAPROXY_IP="${GARAGE_HAPROXY_IP:-$(bridge_ip vmbr3 21)}"
HAPROXY_ADMIN_IP="${GARAGE_HAPROXY_ADMIN_IP:-$(bridge_ip vmbr1 21)}"
HAPROXY_FABRIC_IP="${GARAGE_HAPROXY_FABRIC_IP:-$(bridge_ip vmbr2 20)}"
HAPROXY_HOST="${GARAGE_HAPROXY_HOST:-garage.lab.home.arpa}"
UI_HOST="${GARAGE_ADMIN_HOST:-garage-admin.lab.home.arpa}"
HAPROXY_RAM_MB="${GARAGE_HAPROXY_RAM_MB:-512}"
HAPROXY_CORES="${GARAGE_HAPROXY_CORES:-1}"
HAPROXY_DISK_GB="${GARAGE_HAPROXY_ROOT_DISK_GB:-4}"
ALPINE_IMAGE_URL="${GARAGE_ALPINE_IMAGE_URL:-https://dl-cdn.alpinelinux.org/alpine/v3.23/releases/cloud/nocloud_alpine-3.23.4-x86_64-bios-cloudinit-r0.qcow2}"
AUTHORIZED_KEYS="${PROXMOX_AUTHORIZED_KEY:-${SSH_AUTHORIZED_KEY:-$HOME/.ssh/authorized_keys}}"
GARAGE_DIR="$root/storage/garage"
IMAGE_DIR="$GARAGE_DIR/images"
IMAGE_FILE="$IMAGE_DIR/$(basename "$ALPINE_IMAGE_URL")"
SSH_KEY="${GARAGE_SSH_PRIVATE_KEY:-$HOME/.ssh/id_ed25519}"
[[ -f "$SSH_KEY" ]] || SSH_KEY="$HOME/.ssh/id_rsa"
LAB_CA_APK="$root/step-ca/public/lab-ca-certificates.apk"
SSH_OPTS=(-o BatchMode=yes -o StrictHostKeyChecking=accept-new -o UserKnownHostsFile=/dev/null -o ConnectTimeout=5 -o LogLevel=ERROR)
[[ -f "$SSH_KEY" ]] && SSH_OPTS+=(-i "$SSH_KEY")

log() { printf '==> %s\n' "$*"; }
die() { printf 'error: %s\n' "$*" >&2; exit 1; }

[[ -n "$DNS_SERVER" ]] || die "GARAGE_DNS is not set and the PVE NAT gateway was not found"
[[ -n "$IP_START" ]] || die "GARAGE_NODE_IP_START is not set and the vmbr2 Docker network was not found"
[[ -n "$HAPROXY_IP" ]] || die "GARAGE_HAPROXY_IP is not set and the vmbr3 Docker network was not found"
[[ -n "$HAPROXY_ADMIN_IP" ]] || die "GARAGE_HAPROXY_ADMIN_IP is not set and the vmbr1 Docker network was not found"
[[ -n "$HAPROXY_FABRIC_IP" ]] || die "GARAGE_HAPROXY_FABRIC_IP is not set and the vmbr2 Docker network was not found"
pve_exec() { local node="$1"; shift; docker exec -i "$node" sh -c "$*"; }
ssh_vm() { local ip="$1"; shift; ssh "${SSH_OPTS[@]}" "root@$ip" "$@"; }

node_ip() {
  local index="$1" base last
  base="${IP_START%.*}"; last="${IP_START##*.}"
  printf '%s.%d' "$base" "$((last + index))"
}

ensure_state_dir() {
  [[ -d "$root/storage" ]] || die "missing storage/; run 'make up' first"
  if [[ ! -d "$GARAGE_DIR" ]]; then
    docker run --rm --user 0:0 \
      -v "$root/storage:/storage" \
      --entrypoint /bin/sh smallstep/step-ca:latest \
      -c "mkdir -p /storage/garage && chown $(id -u):$(id -g) /storage/garage" >/dev/null
  fi
  mkdir -p "$GARAGE_DIR" "$IMAGE_DIR"
  if [[ ! -s "$IMAGE_FILE" ]]; then
    log "downloading Alpine cloud image $(basename "$IMAGE_FILE")"
    curl -fL --retry 3 -o "$IMAGE_FILE.tmp" "$ALPINE_IMAGE_URL"
    mv "$IMAGE_FILE.tmp" "$IMAGE_FILE"
  fi
  cp -f "$AUTHORIZED_KEYS" "$GARAGE_DIR/authorized_keys"
  chmod 0644 "$GARAGE_DIR/authorized_keys" "$IMAGE_FILE"
}

ensure_template() {
  local tpl="$HAPROXY_TEMPLATE_VMID" node="$HAPROXY_NODE"
  if pve_exec "$node" "qm config $tpl >/dev/null 2>&1" && pve_exec "$node" "qm config $tpl" | grep -q '^scsi0:'; then
    pve_exec "$node" "qm set $tpl --tags 'garage,haproxy,pinned-${node}'" >/dev/null 2>&1 || true
    return 0
  fi
  if pve_exec "$node" "qm config $tpl >/dev/null 2>&1"; then
    pve_exec "$node" "qm destroy $tpl --purge 1 --destroy-unreferenced-disks 1 --skiplock 1" >/dev/null 2>&1 || true
  fi
  log "$node: creating HAProxy Alpine template $tpl on $HAPROXY_STORAGE"
  pve_exec "$node" "cat > /storage/local-zfs/garage-alpine.qcow2" < "$IMAGE_FILE"
  pve_exec "$node" "qm create $tpl --name garage-haproxy-template --memory 512 --cores 1 --ostype l26 --scsihw virtio-scsi-single --net0 virtio,bridge=vmbr0 --net1 virtio,bridge=${S3_BRIDGE} --net2 virtio,bridge=${ADMIN_BRIDGE} --net3 virtio,bridge=${FABRIC_BRIDGE} --serial0 socket --vga serial0 --agent enabled=1 --onboot 0 --tags 'garage,haproxy,pinned-${node}'"
  local out volume
  out="$(pve_exec "$node" "qm disk import $tpl /storage/local-zfs/garage-alpine.qcow2 $HAPROXY_STORAGE --format raw" 2>&1)" || die "disk import to $HAPROXY_STORAGE failed: $out"
  pve_exec "$node" "rm -f /storage/local-zfs/garage-alpine.qcow2" >/dev/null 2>&1 || true
  volume="$(pve_exec "$node" "qm config $tpl" | awk -F': ' '/^unused[0-9]+:/ {print $2; exit}')"
  [[ -n "$volume" ]] || volume="$(sed -nE "s/.*as 'unused[0-9]+: ([^']+)'.*/\1/p" <<<"$out" | head -n1)"
  [[ -n "$volume" ]] || die "could not determine imported volume: $out"
  pve_exec "$node" "qm set $tpl --scsihw virtio-scsi-single --scsi0 '${volume},discard=on,ssd=1' --boot order=scsi0"
  pve_exec "$node" "qm resize $tpl scsi0 ${HAPROXY_DISK_GB}G" >/dev/null 2>&1 || true
  pve_exec "$node" "qm template $tpl"
}

ensure_vm() {
  local node="$HAPROXY_NODE" vmid="$HAPROXY_VMID" tpl="$HAPROXY_TEMPLATE_VMID"
  pve_exec "$node" "cat > /storage/local-zfs/garage-authorized_keys && chmod 0644 /storage/local-zfs/garage-authorized_keys" < "$GARAGE_DIR/authorized_keys"
  if ! pve_exec "$node" "qm config $vmid >/dev/null 2>&1"; then
    log "$node: cloning HAProxy VM $vmid on $HAPROXY_STORAGE (shared Ceph RBD)"
    pve_exec "$node" "qm clone $tpl $vmid --name garage-haproxy --full 1 --storage $HAPROXY_STORAGE"
    pve_exec "$node" "qm set $vmid --memory $HAPROXY_RAM_MB --cores $HAPROXY_CORES --onboot 1"
    pve_exec "$node" "qm set $vmid --ide2 ${HAPROXY_STORAGE}:cloudinit --boot order=scsi0 --ciuser root --sshkeys /storage/local-zfs/garage-authorized_keys --ipconfig0 ip=dhcp --ipconfig1 'ip=${HAPROXY_IP}/${PREFIX_LEN}' --ipconfig2 'ip=${HAPROXY_ADMIN_IP}/${PREFIX_LEN}' --ipconfig3 'ip=${HAPROXY_FABRIC_IP}/${PREFIX_LEN}' --nameserver ${DNS_SERVER}"
    pve_exec "$node" "qm set $vmid --net0 virtio,bridge=vmbr0 --net1 virtio,bridge=${S3_BRIDGE} --net2 virtio,bridge=${ADMIN_BRIDGE} --net3 virtio,bridge=${FABRIC_BRIDGE}"
  fi
  pve_exec "$node" "qm set $vmid --tags 'garage,haproxy,pinned-${node}'" >/dev/null
  if ! pve_exec "$node" "qm status $vmid" | grep -q running; then
    pve_exec "$node" "qm start $vmid" >/dev/null
  fi
}

provision() {
  local node="$HAPROXY_NODE" ip="$HAPROXY_IP" i
  log "$node: waiting for SSH on garage-haproxy ($ip)"
  for i in $(seq 1 300); do
    ssh_vm "$ip" true >/dev/null 2>&1 && break
    if [[ "$i" -eq 300 ]]; then die "timeout waiting for HAProxy VM SSH ($ip)"; fi
    sleep 2
  done
  log "$node: installing lab CA, HAProxy and TLS certificate on $ip"
  [[ -s "$LAB_CA_APK" ]] || die "missing $LAB_CA_APK; run 'make ca-packages' first"
  local apk_ok=0
  for i in $(seq 1 30); do
    if ssh_vm "$ip" 'sh -c "set -eu; apk update >/dev/null 2>&1; apk add --no-cache haproxy ca-certificates openssl >/dev/null; mkdir -p /etc/haproxy/certs"' 2>/dev/null; then
      apk_ok=1
      break
    fi
    sleep 2
  done
  [[ "$apk_ok" -eq 1 ]] || die "could not install haproxy packages on $ip"
  local ca_ok=0
  for i in $(seq 1 30); do
    if ssh_vm "$ip" 'cat > /tmp/lab-ca-certificates.apk && apk add --allow-untrusted /tmp/lab-ca-certificates.apk >/dev/null && rm -f /tmp/lab-ca-certificates.apk' < "$LAB_CA_APK" 2>/dev/null; then
      ca_ok=1
      break
    fi
    sleep 2
  done
  [[ "$ca_ok" -eq 1 ]] || die "could not install lab-ca apk on $ip"
  { cat step-ca/certs/wildcard-fullchain.crt step-ca/certs/wildcard.key; } | ssh_vm "$ip" 'cat > /etc/haproxy/certs/garage.pem && chmod 0600 /etc/haproxy/certs/garage.pem'

  local servers="" ui_servers="" pve n idx=0
  for pve in $PVES; do
    for n in $(seq 1 "$NODES_PER_PVE"); do
      servers+="    server garage-${pve}-${n} $(node_ip "$idx"):3900"$'\n'
      ui_servers+="    server garage-admin-${pve}-${n} $(node_ip "$idx"):3903"$'\n'
      idx=$((idx + 1))
    done
  done

  ssh_vm "$ip" 'cat > /etc/haproxy/haproxy.cfg' <<EOF2
global
    maxconn 4096
    log stdout format raw local0

defaults
    mode http
    option httplog
    option dontlognull
    timeout connect 5s
    timeout client 5m
    timeout server 5m
    timeout http-request 10s
    timeout http-keep-alive 30s
    retries 2
    option redispatch 1

frontend garage_s3_https
    bind ${HAPROXY_IP}:443 ssl crt /etc/haproxy/certs/garage.pem alpn h2,http/1.1
    default_backend garage_s3

frontend garage_admin_https
    bind ${HAPROXY_ADMIN_IP}:443 ssl crt /etc/haproxy/certs/garage.pem alpn h2,http/1.1
    default_backend garage_ui

frontend garage_http
    bind ${HAPROXY_IP}:80
    bind ${HAPROXY_ADMIN_IP}:80
    http-request redirect scheme https code 301

backend garage_s3
    balance roundrobin
    option httpchk GET /health
    http-check expect status 200
    default-server check port 3903 inter 2s fall 3 rise 2
${servers}

backend garage_ui
    balance roundrobin
    option httpchk GET /health
    http-check expect status 200
    default-server check inter 2s fall 3 rise 2
${ui_servers}
EOF2
  ssh_vm "$ip" 'rc-update add haproxy default >/dev/null 2>&1 || true; rc-service haproxy restart >/dev/null 2>&1 || rc-service haproxy start'
  ssh_vm "$ip" 'rc-service haproxy status'
}

ensure_ha() {
  local node="$HAPROXY_NODE" vmid="$HAPROXY_VMID"
  if pve_exec "$node" "ha-manager config" 2>/dev/null | grep -q "vm:${vmid}"; then
    log "Proxmox HA already configured for vm:${vmid}"
  else
    log "adding vm:${vmid} to Proxmox HA manager"
    pve_exec "$node" "ha-manager add vm:${vmid} --state started --max_relocate 2 --max_restart 2" >/dev/null
  fi
  pve_exec "$node" "ha-manager config | sed -n '/^vm:${vmid}/,/^$/p'" || true
}

uninstall() {
  local node="$HAPROXY_NODE" vmid="$HAPROXY_VMID" tpl="$HAPROXY_TEMPLATE_VMID"
  log "removing vm:${vmid} from Proxmox HA (if present)"
  pve_exec "$node" "ha-manager remove vm:${vmid}" >/dev/null 2>&1 || true
  log "$node: destroying HAProxy VM $vmid"
  pve_exec "$node" "qm stop $vmid --skiplock 1 >/dev/null 2>&1 || true; qm destroy $vmid --purge 1 --destroy-unreferenced-disks 1 --skiplock 1" >/dev/null 2>&1 || true
  log "$node: destroying HAProxy template $tpl"
  pve_exec "$node" "qm destroy $tpl --purge 1 --destroy-unreferenced-disks 1 --skiplock 1" >/dev/null 2>&1 || true
  pve_exec "$node" "rm -f /storage/local-zfs/garage-authorized_keys" >/dev/null 2>&1 || true
  echo "Garage HAProxy VM and template removed (shared RBD disks purged)."
}

mode="${1:-install}"
case "$mode" in
  install)
    command -v docker >/dev/null 2>&1 || die "docker not found"
    for pve in $PVES; do
      docker inspect -f '{{.State.Running}}' "$pve" 2>/dev/null | grep -q true || die "PVE container $pve is not running"
    done
    docker exec "$HAPROXY_NODE" pvesm status --storage "$HAPROXY_STORAGE" >/dev/null 2>&1 || die "shared storage $HAPROXY_STORAGE not active"
    ensure_state_dir
    ensure_template
    ensure_vm
    provision
    ensure_ha
    node_count=$(( $(wc -w <<<"$PVES") * NODES_PER_PVE ))
    cat <<EOF2

Garage HAProxy is ready.

  Endpoint:  https://${HAPROXY_HOST} (${HAPROXY_IP}:443 on ${S3_BRIDGE})
  UI:        https://${UI_HOST} (${HAPROXY_ADMIN_IP}:443 on ${ADMIN_BRIDGE}; Garage webadmin :3903; token = GARAGE_ADMIN_TOKEN)
  Backend:   ${HAPROXY_FABRIC_IP} on ${FABRIC_BRIDGE}
  VM:        ${HAPROXY_VMID} on ${HAPROXY_NODE}, disk on shared ${HAPROXY_STORAGE} (Ceph RBD)
  Backends:  $(node_ip 0) .. $(node_ip $((node_count - 1)))
  HA:        Proxmox HA resource vm:${HAPROXY_VMID}
  TLS:       step-ca wildcard certificate (make certs)

Destroy with:

  make garage-haproxy-uninstall
EOF2
    ;;
  uninstall|remove)
    uninstall
    ;;
  *)
    die "usage: $0 [install|uninstall]"
    ;;
esac
