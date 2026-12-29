#!/usr/bin/env bash
set -euo pipefail

LAB_ROOT="${LAB_ROOT:-/mnt/k8s-lab}"
BACKUP_ROOT="${BACKUP_ROOT:-}"
BACKUP_NAME="${BACKUP_NAME:-k8s-lab-before-omarchy-$(date +%Y%m%d-%H%M%S)}"

die() {
    printf 'ERROR: %s\n' "$*" >&2
    exit 1
}

[[ "$EUID" -ne 0 ]] || die "Run as your normal desktop user; this script uses sudo."
[[ -n "$BACKUP_ROOT" ]] || die "Set BACKUP_ROOT to the mountpoint of a separate external backup disk."
[[ "$BACKUP_ROOT" != "/" ]] || die "BACKUP_ROOT must not be the host root filesystem."
[[ "$BACKUP_NAME" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]] || die "BACKUP_NAME may contain only letters, numbers, dot, underscore, and hyphen."
mountpoint -q "$LAB_ROOT" || die "$LAB_ROOT is not mounted."
mountpoint -q "$BACKUP_ROOT" || die "BACKUP_ROOT must be an actual mounted filesystem mountpoint: $BACKUP_ROOT"
[[ -d "$LAB_ROOT" ]] || die "Lab source directory does not exist: $LAB_ROOT"
command -v rsync >/dev/null 2>&1 || die "rsync is required. Install it on the current Ubuntu host with: sudo apt-get update && sudo apt-get install -y rsync"
command -v virsh >/dev/null 2>&1 || die "virsh is required."
command -v qemu-img >/dev/null 2>&1 || die "qemu-img is required."
command -v findmnt >/dev/null 2>&1 || die "findmnt is required."
command -v lsblk >/dev/null 2>&1 || die "lsblk is required."
command -v python3 >/dev/null 2>&1 || die "python3 is required."

source_device="$(findmnt -n -o MAJ:MIN --target "$LAB_ROOT")"
backup_device="$(findmnt -n -o MAJ:MIN --target "$BACKUP_ROOT")"
[[ -n "$source_device" && -n "$backup_device" ]] || die "Could not identify source and backup block devices."
source_ancestors="$(lsblk -s -n -o MAJ:MIN "/dev/block/$source_device" | sort -u)"
backup_ancestors="$(lsblk -s -n -o MAJ:MIN "/dev/block/$backup_device" | sort -u)"
while IFS= read -r device; do
    [[ -n "$device" ]] || continue
    if grep -Fxq "$device" <<<"$backup_ancestors"; then
        die "Backup filesystem shares a physical block-device ancestor ($device) with $LAB_ROOT. Use a separate physical drive."
    fi
done <<<"$source_ancestors"

backup_fs="$(findmnt -n -o FSTYPE --target "$BACKUP_ROOT")"
case "$backup_fs" in
    ext4|xfs|btrfs) ;;
    *) die "Backup filesystem '$backup_fs' is not approved for preserving Linux ownership, ACLs, and xattrs. Use ext4, XFS, or Btrfs." ;;
esac

VM_NAMES=(k8s-cp-01 k8s-worker-01 k8s-worker-02)
for vm in "${VM_NAMES[@]}"; do
    info="$(sudo virsh -c qemu:///system dominfo "$vm" 2>/dev/null)" || die "VM domain not found: $vm"
    state="$(awk -F: '/^State:/ {gsub(/^[ \t]+/, "", $2); print $2}' <<<"$info")"
    [[ "$state" == "shut off" ]] || die "$vm is '$state'. Shut down the Kubernetes guests cleanly before backing up their QCOW2 disks."
done

echo
echo "========== VERIFY VM DISKS AND QCOW2 BACKING CHAINS =========="
python3 - "$LAB_ROOT" "${VM_NAMES[@]}" <<'PY'
import json
import pathlib
import subprocess
import sys
import xml.etree.ElementTree as ET

lab_root = pathlib.Path(sys.argv[1]).resolve()
vm_names = sys.argv[2:]

for vm_name in vm_names:
    xml_text = subprocess.check_output(
        ["sudo", "virsh", "-c", "qemu:///system", "dumpxml", vm_name],
        text=True,
    )
    root = ET.fromstring(xml_text)
    for disk in root.findall("./devices/disk"):
        source = disk.find("source")
        if source is None:
            continue
        path_value = source.get("file") or source.get("dev")
        if not path_value:
            continue
        disk_path = pathlib.Path(path_value).resolve()
        try:
            disk_path.relative_to(lab_root)
        except ValueError:
            raise SystemExit(
                f"{vm_name}: disk source {disk_path} is outside {lab_root}; "
                "include it in a separate verified backup before migration."
            )

for image in lab_root.rglob("*.qcow2"):
    result = subprocess.check_output(
        ["qemu-img", "info", "--backing-chain", "--output=json", str(image)],
        text=True,
    )
    records = json.loads(result)
    if isinstance(records, dict):
        records = [records]
    for record in records:
        path_value = record.get("filename")
        if not path_value:
            continue
        image_path = pathlib.Path(path_value).resolve()
        try:
            image_path.relative_to(lab_root)
        except ValueError:
            raise SystemExit(
                f"QCOW2 backing-chain file {image_path} is outside {lab_root}; "
                "copy it separately and update the VM/backing-chain recovery plan."
            )
print("PASS: VM disk sources and all QCOW2 backing-chain files are inside the lab filesystem.")
PY
source_bytes="$(du -sx --block-size=1 "$LAB_ROOT" | awk '{print $1}')"
backup_available="$(df -B1 --output=avail "$BACKUP_ROOT" | tail -n 1 | tr -d ' ')"
required_bytes=$((source_bytes + 1073741824))
(( backup_available >= required_bytes )) || die "External backup disk lacks space: need at least $required_bytes bytes; available $backup_available bytes."

BACKUP_DIR="$BACKUP_ROOT/$BACKUP_NAME"
[[ ! -e "$BACKUP_DIR" ]] || die "Backup destination already exists: $BACKUP_DIR"
sudo install -d -m 0700 "$BACKUP_DIR/libvirt/domains" "$BACKUP_DIR/libvirt/networks" "$BACKUP_DIR/libvirt/pools"

echo "========== RECORD HOST AND DISK INVENTORY =========="
{
    date -Is
    uname -a
    findmnt "$LAB_ROOT"
    lsblk -e7 -o NAME,SIZE,TYPE,FSTYPE,LABEL,UUID,MOUNTPOINTS
    df -hT "$LAB_ROOT" "$BACKUP_ROOT"
} | sudo tee "$BACKUP_DIR/host-and-disk-inventory.txt" >/dev/null

echo
echo "========== EXPORT LIBVIRT DEFINITIONS =========="
for vm in "${VM_NAMES[@]}"; do
    sudo virsh -c qemu:///system dumpxml "$vm" > "$BACKUP_DIR/libvirt/domains/$vm.xml"
done
sudo virsh -c qemu:///system net-dumpxml default > "$BACKUP_DIR/libvirt/networks/default.xml"
sudo virsh -c qemu:///system pool-dumpxml k8s-lab > "$BACKUP_DIR/libvirt/pools/k8s-lab.xml"
sudo virsh -c qemu:///system list --all > "$BACKUP_DIR/libvirt/domain-list.txt"
sudo virsh -c qemu:///system net-list --all > "$BACKUP_DIR/libvirt/network-list.txt"
sudo virsh -c qemu:///system pool-list --all > "$BACKUP_DIR/libvirt/pool-list.txt"

echo
echo "========== COPY THE COMPLETE LAB FILESYSTEM =========="
sudo rsync -aHAXS --numeric-ids --info=progress2 "$LAB_ROOT/" "$BACKUP_DIR/k8s-lab/"

echo
echo "========== VERIFY EXTERNAL COPY =========="
# --checksum reads regular files on both sides to verify content, not only size/mtime.
sudo rsync -aHAXSn --checksum --numeric-ids --delete "$LAB_ROOT/" "$BACKUP_DIR/k8s-lab/" \
    > "$BACKUP_DIR/verification-differences.txt"
if [[ -s "$BACKUP_DIR/verification-differences.txt" ]]; then
    cat "$BACKUP_DIR/verification-differences.txt" >&2
    die "External copy verification found differences. Do not install Omarchy."
fi

echo "========== BACKUP RESULT =========="
sudo du -sh "$BACKUP_DIR/k8s-lab"
echo "PASS: lab filesystem copied to a separate $backup_fs filesystem and content-verified."
echo "Backup location: $BACKUP_DIR"
echo "Do not format or repartition the original lab device until this backup is independently readable."
