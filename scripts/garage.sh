#!/usr/bin/env bash
# Deploy a 3-site (pve1/pve2/pve3) Garage S3 cluster on Alpine cloud VMs.
#   make garage            create templates 40001-40003, 3 VMs per PVE node,
#                          install Garage (Alpine package) and apply the layout
#   make garage-uninstall  destroy VMs and templates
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
TEMPLATE_BASE="${GARAGE_TEMPLATE_VMID_BASE:-40001}"
VMID_BASE="${GARAGE_VMID_BASE:-40101}"
VM_CORES="${GARAGE_VM_CORES:-1}"
VM_RAM_MB="${GARAGE_VM_RAM_MB:-1024}"
ROOT_DISK_GB="${GARAGE_ROOT_DISK_GB:-8}"
DATA_DISK_GB="${GARAGE_DATA_DISK_GB:-32}"
DATA_FS="${GARAGE_DATA_FS:-ext4}"
ALPINE_VERSION="${GARAGE_ALPINE_VERSION:-3.23.4}"
IMAGE_URL="${GARAGE_ALPINE_IMAGE_URL:-https://dl-cdn.alpinelinux.org/alpine/v3.23/releases/cloud/nocloud_alpine-3.23.4-x86_64-bios-cloudinit-r0.qcow2}"
BRIDGE="${GARAGE_BRIDGE:-vmbr2}"
DNS_SERVER="${GARAGE_DNS:-$(pve_nat_dns_ip)}"
IP_START="${GARAGE_NODE_IP_START:-$(bridge_ip vmbr2 31)}"
PREFIX_LEN="${GARAGE_NODE_PREFIX_LEN:-24}"
REPLICATION_FACTOR="${GARAGE_REPLICATION_FACTOR:-3}"
CAPACITY="${GARAGE_LAYOUT_CAPACITY:-30G}"
GARAGE_VERSION="${GARAGE_VERSION:-v2.6.0}"
GARAGE_BINARY_URL="${GARAGE_BINARY_URL:-https://garagehq.deuxfleurs.fr/_releases/${GARAGE_VERSION}/x86_64-unknown-linux-musl/garage}"
GARAGE_ADMIN_HOST="${GARAGE_ADMIN_HOST:-garage-admin.lab.home.arpa}"
AUTHORIZED_KEYS="${PROXMOX_AUTHORIZED_KEY:-${SSH_AUTHORIZED_KEY:-$HOME/.ssh/authorized_keys}}"
GARAGE_DIR="$root/storage/garage"
IMAGE_DIR="$GARAGE_DIR/images"
IMAGE_FILE="$IMAGE_DIR/$(basename "$IMAGE_URL")"
GARAGE_BIN="$GARAGE_DIR/bin/garage-${GARAGE_VERSION}"
SECRETS_FILE="$GARAGE_DIR/secrets.env"
SSH_KEY="${GARAGE_SSH_PRIVATE_KEY:-$HOME/.ssh/id_ed25519}"
[[ -f "$SSH_KEY" ]] || SSH_KEY="$HOME/.ssh/id_rsa"
LAB_CA_APK="$root/step-ca/public/lab-ca-certificates.apk"
SSH_OPTS=(-o BatchMode=yes -o StrictHostKeyChecking=accept-new -o UserKnownHostsFile=/dev/null -o ConnectTimeout=5 -o LogLevel=ERROR)
[[ -f "$SSH_KEY" ]] && SSH_OPTS+=(-i "$SSH_KEY")

log() { printf '==> %s\n' "$*"; }
die() { printf 'error: %s\n' "$*" >&2; exit 1; }

[[ -n "$DNS_SERVER" ]] || die "GARAGE_DNS is not set and the PVE NAT gateway was not found"
[[ -n "$IP_START" ]] || die "GARAGE_NODE_IP_START is not set and the vmbr2 Docker network was not found"

pve_exec() {
  local node="$1"; shift
  docker exec -i "$node" sh -c "$*"
}

ensure_state_dir() {
  [[ -d "$root/storage" ]] || die "missing storage/; run 'make up' first"
  if [[ ! -d "$GARAGE_DIR" ]]; then
    docker run --rm --user 0:0 \
      -v "$root/storage:/storage" \
      --entrypoint /bin/sh smallstep/step-ca:latest \
      -c "mkdir -p /storage/garage && chown $(id -u):$(id -g) /storage/garage" >/dev/null
  fi
  mkdir -p "$GARAGE_DIR"
}

ssh_vm() {
  local ip="$1"; shift
  ssh "${SSH_OPTS[@]}" "root@$ip" "$@"
}

read -r -a PVE_LIST <<<"$PVES"
[[ "$NODES_PER_PVE" =~ ^[0-9]+$ ]] && (( NODES_PER_PVE > 0 )) || die "GARAGE_NODES_PER_PVE must be > 0"
node_ip() {
  local index="$1" base last
  base="${IP_START%.*}"; last="${IP_START##*.}"
  printf '%s.%d' "$base" "$((last + index))"
}
node_name() { printf 'garage-%s-%s' "$1" "$2"; }
node_vmid() {
  local pve="$1" n="$2" p_idx=0 i
  for i in "${PVE_LIST[@]}"; do
    [[ "$i" == "$pve" ]] && break
    p_idx=$((p_idx + 1))
  done
  printf '%d' "$((VMID_BASE + p_idx * NODES_PER_PVE + n - 1))"
}
template_vmid() {
  local pve="$1" p_idx=0 i
  for i in "${PVE_LIST[@]}"; do
    [[ "$i" == "$pve" ]] && break
    p_idx=$((p_idx + 1))
  done
  printf '%d' "$((TEMPLATE_BASE + p_idx))"
}

load_secrets() {
  if [[ -f "$SECRETS_FILE" ]]; then
    set -a
    # shellcheck disable=SC1090
    . "$SECRETS_FILE"
    set +a
  fi
  GARAGE_RPC_SECRET="${GARAGE_RPC_SECRET:-}"
  GARAGE_ADMIN_TOKEN="${GARAGE_ADMIN_TOKEN:-}"
  GARAGE_METRICS_TOKEN="${GARAGE_METRICS_TOKEN:-}"
  mkdir -p "$GARAGE_DIR"
  if [[ -z "$GARAGE_RPC_SECRET" ]]; then GARAGE_RPC_SECRET="$(openssl rand -hex 32)"; fi
  if [[ -z "$GARAGE_ADMIN_TOKEN" ]]; then GARAGE_ADMIN_TOKEN="$(openssl rand -hex 32)"; fi
  if [[ -z "$GARAGE_METRICS_TOKEN" ]]; then GARAGE_METRICS_TOKEN="$(openssl rand -hex 32)"; fi
  umask 077
  cat > "$SECRETS_FILE" <<EOF2
GARAGE_RPC_SECRET=$GARAGE_RPC_SECRET
GARAGE_ADMIN_TOKEN=$GARAGE_ADMIN_TOKEN
GARAGE_METRICS_TOKEN=$GARAGE_METRICS_TOKEN
EOF2
  umask 022
}

ensure_image() {
  mkdir -p "$IMAGE_DIR"
  if [[ ! -s "$IMAGE_FILE" ]]; then
    log "downloading Alpine cloud image $(basename "$IMAGE_FILE")"
    curl -fL --retry 3 -o "$IMAGE_FILE.tmp" "$IMAGE_URL"
    mv "$IMAGE_FILE.tmp" "$IMAGE_FILE"
  fi
  mkdir -p "$GARAGE_DIR"
  cp -f "$AUTHORIZED_KEYS" "$GARAGE_DIR/authorized_keys"
  chmod 0644 "$GARAGE_DIR/authorized_keys" "$IMAGE_FILE"
  mkdir -p "$(dirname "$GARAGE_BIN")"
  if [[ ! -s "$GARAGE_BIN" ]]; then
    log "downloading Garage $GARAGE_VERSION binary"
    curl -fL --retry 3 -o "$GARAGE_BIN.tmp" "$GARAGE_BINARY_URL"
    mv "$GARAGE_BIN.tmp" "$GARAGE_BIN"
    chmod 0755 "$GARAGE_BIN"
  fi
}

ensure_template() {
  local pve="$1" tpl
  tpl="$(template_vmid "$pve")"
  if pve_exec "$pve" "qm config $tpl >/dev/null 2>&1" && pve_exec "$pve" "qm config $tpl" | grep -q '^scsi0:'; then
    pve_exec "$pve" "qm set $tpl --tags 'garage,pinned-${pve}'" >/dev/null 2>&1 || true
    return 0
  fi
  if pve_exec "$pve" "qm config $tpl >/dev/null 2>&1"; then
    pve_exec "$pve" "qm destroy $tpl --purge 1 --destroy-unreferenced-disks 1 --skiplock 1" >/dev/null 2>&1 || true
  fi
  log "$pve: creating Garage Alpine template $tpl"
  pve_exec "$pve" "qm create $tpl --name garage-alpine-template --memory 512 --cores 1 --ostype l26 --scsihw virtio-scsi-single --net0 virtio,bridge=vmbr0 --net1 virtio,bridge=${BRIDGE} --serial0 socket --vga serial0 --agent enabled=1 --onboot 0 --tags 'garage,pinned-${pve}'"
  pve_exec "$pve" "cat > /storage/local-zfs/garage-alpine.qcow2" < "$IMAGE_FILE"
  local out volume
  out="$(pve_exec "$pve" "qm disk import $tpl /storage/local-zfs/garage-alpine.qcow2 local-zfs --format qcow2" 2>&1)" || die "disk import failed on $pve: $out"
  pve_exec "$pve" "rm -f /storage/local-zfs/garage-alpine.qcow2" >/dev/null 2>&1 || true
  volume="$(pve_exec "$pve" "qm config $tpl" | awk -F': ' '/^unused[0-9]+:/ {print $2; exit}')"
  [[ -n "$volume" ]] || volume="$(sed -nE "s/.*as 'unused[0-9]+: ([^']+)'.*/\1/p" <<<"$out" | head -n1)"
  [[ -n "$volume" ]] || die "could not determine imported volume on $pve: $out"
  pve_exec "$pve" "qm set $tpl --scsihw virtio-scsi-single --scsi0 '${volume},discard=on,ssd=1' --boot order=scsi0"
  pve_exec "$pve" "qm resize $tpl scsi0 ${ROOT_DISK_GB}G" >/dev/null 2>&1 || true
  pve_exec "$pve" "qm template $tpl"
}


ensure_vm() {
  local pve="$1" n="$2" vmid tpl name ip site
  vmid="$(node_vmid "$pve" "$n")"
  tpl="$(template_vmid "$pve")"
  name="$(node_name "$pve" "$n")"
  ip="$(node_ip "$(( $(idx_of "$pve") * NODES_PER_PVE + n - 1 ))")"
  if ! pve_exec "$pve" "qm config $vmid >/dev/null 2>&1"; then
    log "$pve: creating $name (VM $vmid, $ip, ${VM_RAM_MB} MiB, ${ROOT_DISK_GB}G root, ${DATA_DISK_GB}G data)"
    pve_exec "$pve" "qm clone $tpl $vmid --name $name --full 1 --storage local-zfs"
    pve_exec "$pve" "qm set $vmid --memory $VM_RAM_MB --cores $VM_CORES --onboot 1"
  fi
  pve_exec "$pve" "qm set $vmid --tags 'garage,pinned-${pve}'" >/dev/null
  if ! pve_exec "$pve" "qm config $vmid" | grep -q '^ide2:'; then
    pve_exec "$pve" "qm set $vmid --ide2 local-zfs:cloudinit --boot order=scsi0 --ciuser root --sshkeys /storage/local-zfs/garage-authorized_keys --ipconfig0 ip=dhcp --ipconfig1 'ip=${ip}/${PREFIX_LEN}' --nameserver ${DNS_SERVER}"
  fi
  if pve_exec "$pve" "qm config $vmid" | grep -q '^cicustom:'; then
    pve_exec "$pve" "qm set $vmid --delete cicustom --ciuser root --sshkeys /storage/local-zfs/garage-authorized_keys --ipconfig0 ip=dhcp --ipconfig1 'ip=${ip}/${PREFIX_LEN}' --nameserver ${DNS_SERVER}" >/dev/null
    pve_exec "$pve" "qm cloudinit update $vmid" >/dev/null
    if pve_exec "$pve" "qm status $vmid" | grep -q running; then
      pve_exec "$pve" "qm stop $vmid --timeout 20 >/dev/null 2>&1 || true; qm start $vmid >/dev/null"
    fi
  fi
  if ! pve_exec "$pve" "qm config $vmid" | grep -q '^scsi1:'; then
    pve_exec "$pve" "qm set $vmid --scsihw virtio-scsi-single --scsi1 'local-zfs:${DATA_DISK_GB},discard=on,ssd=1'"
  fi
  if ! pve_exec "$pve" "qm status $vmid" | grep -q running; then
    pve_exec "$pve" "qm start $vmid" >/dev/null
  fi
}

idx_of() {
  local pve="$1" i idx=0
  for i in "${PVE_LIST[@]}"; do
    if [[ "$i" == "$pve" ]]; then printf '%d' "$idx"; return 0; fi
    idx=$((idx + 1))
  done
  die "PVE node $pve not in GARAGE_PVES"
}

provision_vm() {
  local pve="$1" n="$2" ip site name vmid
  ip="$(node_ip "$(( $(idx_of "$pve") * NODES_PER_PVE + n - 1 ))")"
  site="$pve"
  name="$(node_name "$pve" "$n")"
  vmid="$(node_vmid "$pve" "$n")"
  log "$pve: waiting for SSH on $name ($ip)"
  local i
  for i in $(seq 1 300); do
    if ssh_vm "$ip" true >/dev/null 2>&1; then break; fi
    if [[ "$i" -eq 300 ]]; then die "timeout waiting for $name ($ip) SSH"; fi
    sleep 2
  done
  log "$pve: provisioning Garage $GARAGE_VERSION on $name ($ip, site $site)"
  [[ -s "$LAB_CA_APK" ]] || die "missing $LAB_CA_APK; run 'make ca-packages' first"
  [[ -s "$GARAGE_BIN" ]] || die "missing Garage binary $GARAGE_BIN"
  ssh_vm "$ip" 'cat > /tmp/garage.new && chmod 0755 /tmp/garage.new' < "$GARAGE_BIN"
  ssh_vm "$ip" 'sh -s' <<EOF2
set -eu
# cloud-init/boot may still hold the apk database lock right after SSH opens
retry_apk() {
  tries=0
  while [ "\$tries" -lt 60 ]; do
    if "\$@"; then
      return 0
    fi
    tries=\$((tries + 1))
    sleep 2
  done
  return 1
}
retry_apk apk update >/dev/null
retry_apk apk add --no-cache e2fsprogs util-linux openssl ca-certificates >/dev/null
if ! blkid /dev/sdb >/dev/null 2>&1; then
  mkfs.ext4 -F -L garage-data /dev/sdb >/dev/null
fi
mkdir -p /var/lib/garage/data /var/lib/garage/meta /etc/garage
grep -q '^LABEL=garage-data ' /etc/fstab || echo 'LABEL=garage-data /var/lib/garage/data ${DATA_FS} defaults,noatime 0 2' >> /etc/fstab
mountpoint -q /var/lib/garage/data || mount /var/lib/garage/data
cat > /etc/garage/garage.toml <<'TOML'
metadata_dir = "/var/lib/garage/meta"
data_dir = "/var/lib/garage/data"
db_engine = "lmdb"

replication_factor = ${REPLICATION_FACTOR}

rpc_bind_addr = "[::]:3901"
rpc_public_addr = "${ip}:3901"
rpc_secret = "${GARAGE_RPC_SECRET}"

[s3_api]
s3_region = "garage"
api_bind_addr = "[::]:3900"
public_endpoint = "https://${GARAGE_HAPROXY_HOST:-garage.lab.home.arpa}"
root_domain = ".s3.garage.local"

[s3_web]
bind_addr = "[::]:3902"
root_domain = ".web.garage.local"
index = "index.html"

[admin]
api_bind_addr = "[::]:3903"
admin_token = "${GARAGE_ADMIN_TOKEN}"
metrics_token = "${GARAGE_METRICS_TOKEN}"
TOML
rc-service garage stop >/dev/null 2>&1 || true
rm -f /run/garage.pid
rc-service garage zap >/dev/null 2>&1 || true
addgroup -S garage 2>/dev/null || true
adduser -S -D -H -G garage -s /sbin/nologin garage 2>/dev/null || true
install -m 0755 /tmp/garage.new /usr/local/bin/garage
rm -f /tmp/garage.new /usr/bin/garage
cat > /etc/init.d/garage <<'INIT'
#!/sbin/openrc-run

name="Garage"
description="S3-compatible object store"
command="/usr/local/bin/garage"
command_args="-c /etc/garage/garage.toml server"
command_background="yes"
command_user="garage"
pidfile="/run/garage.pid"
required_files="/etc/garage/garage.toml"

depend() {
	need localmount net
	after firewall
}

start_pre() {
	export RUST_LOG="$${RUST_LOG:-garage=info,netapp=info}"
}
INIT
chmod 0755 /etc/init.d/garage
chown -R garage:garage /var/lib/garage /etc/garage
chmod 0640 /etc/garage/garage.toml
rc-update add garage default >/dev/null 2>&1 || true
rc-service garage start >/dev/null
EOF2
  local ca_ok=0
  for i in $(seq 1 30); do
    if ssh_vm "$ip" 'cat > /tmp/lab-ca-certificates.apk && apk add --allow-untrusted /tmp/lab-ca-certificates.apk >/dev/null && rm -f /tmp/lab-ca-certificates.apk' < "$LAB_CA_APK" 2>/dev/null; then
      ca_ok=1
      break
    fi
    sleep 2
  done
  [[ "$ca_ok" -eq 1 ]] || die "could not install lab-ca apk on $ip"
}

connect_nodes() {
  local first_ip="$1" ip id
  declare -A ids
  for pve in "${PVE_LIST[@]}"; do
    for n in $(seq 1 "$NODES_PER_PVE"); do
      ip="$(node_ip "$(( $(idx_of "$pve") * NODES_PER_PVE + n - 1 ))")"
      for i in $(seq 1 60); do
        id="$(ssh_vm "$ip" 'garage -c /etc/garage/garage.toml node id' 2>/dev/null | head -n1 | tr -d '[:space:]' || true)"
        [[ -n "$id" ]] && break
        sleep 2
      done
      [[ -n "$id" ]] || die "could not read Garage node id on $ip"
      ids["$ip"]="${id%@*}"
    done
  done
  # connect every node to every other node (idempotent)
  for pve in "${PVE_LIST[@]}"; do
    for n in $(seq 1 "$NODES_PER_PVE"); do
      ip="$(node_ip "$(( $(idx_of "$pve") * NODES_PER_PVE + n - 1 ))")"
      for other_pve in "${PVE_LIST[@]}"; do
        for other_n in $(seq 1 "$NODES_PER_PVE"); do
          other_ip="$(node_ip "$(( $(idx_of "$other_pve") * NODES_PER_PVE + other_n - 1 ))")"
          [[ "$ip" == "$other_ip" ]] && continue
          ssh_vm "$ip" "garage -c /etc/garage/garage.toml node connect '${ids[$other_ip]}@${other_ip}:3901'" >/dev/null 2>&1 || true
        done
      done
    done
  done
}

apply_layout() {
  local first_ip="$1" ip id line
  first_ip="$(node_ip 0)"
  log "waiting for all Garage nodes to see each other"
  local expected=$(( ${#PVE_LIST[@]} * NODES_PER_PVE )) healthy
  for i in $(seq 1 60); do
    healthy="$(ssh_vm "$first_ip" 'garage -c /etc/garage/garage.toml status' 2>/dev/null | grep -c ':3901' || true)"
    [[ "$healthy" -ge "$expected" ]] && break
    sleep 3
  done
  [[ "${healthy:-0}" -ge "$expected" ]] || die "only $healthy/$expected Garage nodes visible"
  ssh_vm "$first_ip" 'garage -c /etc/garage/garage.toml status'
  local staged=0
  for pve in "${PVE_LIST[@]}"; do
    for n in $(seq 1 "$NODES_PER_PVE"); do
      ip="$(node_ip "$(( $(idx_of "$pve") * NODES_PER_PVE + n - 1 ))")"
      id="$(ssh_vm "$ip" 'garage -c /etc/garage/garage.toml node id' 2>/dev/null | head -n1 | awk -F@ '{print $1}' | tr -d '[:space:]')"
      line="$(ssh_vm "$first_ip" 'garage -c /etc/garage/garage.toml status' 2>/dev/null | grep -F "${ip}:3901" | head -n1 || true)"
      [[ -n "$line" ]] || die "node $ip not in cluster status"
      if ssh_vm "$first_ip" 'garage -c /etc/garage/garage.toml layout show' 2>/dev/null | grep -q "${id:0:16}"; then
        continue
      fi
      log "layout assign $ip -> site=$pve capacity=$CAPACITY"
      ssh_vm "$first_ip" "garage -c /etc/garage/garage.toml layout assign -z '${pve}' -c '${CAPACITY}' '${id}'" >/dev/null
      staged=1
    done
  done
  if (( staged )); then
    local ver
    ver="$(ssh_vm "$first_ip" 'garage -c /etc/garage/garage.toml layout show' 2>/dev/null | sed -nE 's/.*Current cluster layout version: ([0-9]+).*/\1/p' | head -n1)"
    ver="${ver:-0}"
    log "applying Garage layout version $((ver + 1))"
    ssh_vm "$first_ip" "garage -c /etc/garage/garage.toml layout apply --version $((ver + 1))"
  else
    log "Garage layout already applied"
  fi
  ssh_vm "$first_ip" 'garage -c /etc/garage/garage.toml layout show'
}

uninstall() {
  local pve tpl vmid name
  for pve in "${PVE_LIST[@]}"; do
    tpl="$(template_vmid "$pve")"
    for n in $(seq 1 "$NODES_PER_PVE"); do
      vmid="$(node_vmid "$pve" "$n")"
      log "$pve: destroying VM $vmid"
      pve_exec "$pve" "qm stop $vmid --skiplock 1 >/dev/null 2>&1 || true; qm destroy $vmid --purge 1 --destroy-unreferenced-disks 1 --skiplock 1" >/dev/null 2>&1 || true
      pve_exec "$pve" "rm -f /storage/local-zfs/snippets/garage-$(node_name "$pve" "$n").yaml" >/dev/null 2>&1 || true
    done
    log "$pve: destroying template $tpl"
    pve_exec "$pve" "qm stop $tpl --skiplock 1 >/dev/null 2>&1 || true; qm destroy $tpl --purge 1 --destroy-unreferenced-disks 1 --skiplock 1" >/dev/null 2>&1 || true
  done
  rm -rf "$GARAGE_DIR/secrets.env"
  echo "Garage VMs and templates removed (image cache kept in storage/garage/images)."
}

mode="${1:-install}"
case "$mode" in
  install)
    command -v docker >/dev/null 2>&1 || die "docker not found"
    for pve in "${PVE_LIST[@]}"; do
      docker inspect -f '{{.State.Running}}' "$pve" 2>/dev/null | grep -q true || die "PVE container $pve is not running"
    done
    ensure_state_dir
    load_secrets
    ensure_image
    for pve in "${PVE_LIST[@]}"; do
      pve_exec "$pve" "cat > /storage/local-zfs/garage-authorized_keys && chmod 0644 /storage/local-zfs/garage-authorized_keys" < "$GARAGE_DIR/authorized_keys"
      ensure_template "$pve"
    done
    for pve in "${PVE_LIST[@]}"; do
      for n in $(seq 1 "$NODES_PER_PVE"); do ensure_vm "$pve" "$n"; done
    done
    for pve in "${PVE_LIST[@]}"; do
      for n in $(seq 1 "$NODES_PER_PVE"); do provision_vm "$pve" "$n"; done
    done
    connect_nodes "$(node_ip 0)"
    apply_layout "$(node_ip 0)"
    cat <<EOF2

Garage cluster is ready.

  Sites/zones:  ${PVES}  (${NODES_PER_PVE} nodes each)
  Replication:  ${REPLICATION_FACTOR} (layout across sites, capacity ${CAPACITY}/node)
  Nodes:        $(node_ip 0) .. $(node_ip "$(( ${#PVE_LIST[@]} * NODES_PER_PVE - 1 ))")
  S3 API:       http://<node-ip>:3900 (no TLS/HAProxy yet)
  SSH:          ssh root@$(node_ip 0)
  Secrets:      ${SECRETS_FILE}

Destroy with:

  make garage-uninstall
EOF2
    ;;
  uninstall|remove)
    uninstall
    ;;
  *)
    die "usage: $0 [install|uninstall]"
    ;;
esac
