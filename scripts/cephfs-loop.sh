#!/usr/bin/env bash
set -Eeuo pipefail

if [ "${1:-}" = "attach" ]; then
  shift
fi
node="${1:-${CEPHFS_NODE:-${HOSTNAME%%.*}}}"
loop_dev="${CEPHFS_LOOP_DEV:-}"

if [ -z "$loop_dev" ]; then
  case "$node" in
    pve1) loop_dev="/dev/loop0" ;;
    pve2) loop_dev="/dev/loop1" ;;
    pve3) loop_dev="/dev/loop2" ;;
    *)
      echo "Unknown CephFS node: $node" >&2
      exit 1
      ;;
  esac
fi

img="/storage/fakeloops/osd-${node}.img"

# Not provisioned: do nothing on normal container starts.
[ -f "$img" ] || exit 0

# Load host kernel modules needed for loop devices and the CephFS mount.
for mod in loop libceph ceph; do
  modprobe "$mod" >/dev/null 2>&1 || true
done

if [[ ! "$loop_dev" =~ ^/dev/loop([0-9]+)$ ]]; then
  echo "CEPHFS_LOOP_DEV must be /dev/loopN, got: $loop_dev" >&2
  exit 1
fi
minor="${BASH_REMATCH[1]}"

if [ ! -e "$loop_dev" ]; then
  mknod "$loop_dev" b 7 "$minor"
  chmod 0660 "$loop_dev" 2>/dev/null || true
fi

attached="$(losetup -j "$img" 2>/dev/null | awk -F: 'NR==1 {print $1}')"
if [ -n "$attached" ] && [ "$attached" != "$loop_dev" ]; then
  echo "$img is attached to $attached, expected $loop_dev" >&2
  exit 1
fi

lvm_config="activation/udev_sync=0 activation/udev_rules=0"
loop_name="${loop_dev##*/}"
backing=""
if [ -r "/sys/block/${loop_name}/loop/backing_file" ]; then
  backing="$(cat "/sys/block/${loop_name}/loop/backing_file")"
fi

if [ -n "$backing" ]; then
  basename="${img##*/}"
  if [[ "$backing" == *"(deleted)" ]]; then
    # Deactivate any stale LVM volume group still holding the loop device.
    vg="$(pvs --config "$lvm_config" --noheadings -o vg_name "$loop_dev" 2>/dev/null \
      | head -1 | tr -d '[:space:]' || true)"
    if [ -n "$vg" ]; then
      vgchange -an --config "$lvm_config" "$vg" >/dev/null 2>&1 || true
    fi
    losetup -d "$loop_dev" || true
  elif [ "$backing" = "$img" ] || [ "$backing" = "/$basename" ] \
    || [ "$backing" = "$basename" ] || [[ "$backing" == *"/$basename" ]]; then
    attached="$loop_dev"
  else
    echo "Loop device $loop_dev is already attached to another file: $backing" >&2
    exit 1
  fi
fi

if [ "$attached" != "$loop_dev" ]; then
  losetup "$loop_dev" "$img"
fi

# The container has no udev; activate any existing LVM volume group and create
# its /dev nodes/links ourselves so ceph-volume can activate the OSD.
if command -v vgchange >/dev/null 2>&1; then
  vgchange -ay --config "$lvm_config" >/dev/null 2>&1 || true
  vgmknodes --config "$lvm_config" >/dev/null 2>&1 || true
fi
