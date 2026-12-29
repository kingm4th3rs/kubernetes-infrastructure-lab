#!/usr/bin/env bash
set -euo pipefail

# Create fresh Ubuntu Server 24.04 guests for the Kubernetes lab.
# This script never partitions, formats, or wipes a physical disk.

LAB_ROOT="${LAB_ROOT:-/mnt/k8s-lab}"
IMAGE_ROOT="$LAB_ROOT/images/rebuild"
BASE_DIR="$IMAGE_ROOT/base"
GUEST_DIR="$IMAGE_ROOT/guests"
CLOUD_ROOT="$LAB_ROOT/cloud-init/rebuild"
NETWORK="default"
POOL="k8s-lab"
SSH_PUBLIC_KEY_FILE="${SSH_PUBLIC_KEY_FILE:-$HOME/.ssh/id_ed25519.pub}"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# The checked-in lock file pins the base guest image digest. Update it deliberately.
# shellcheck source=scripts/rebuild/ubuntu-cloud-image.lock
source "$SCRIPT_DIR/ubuntu-cloud-image.lock"
UBUNTU_IMAGE_URL="${UBUNTU_IMAGE_URL_OVERRIDE:-$UBUNTU_IMAGE_URL}"
UBUNTU_SUMS_URL="${UBUNTU_SUMS_URL_OVERRIDE:-$UBUNTU_SUMS_URL}"
BASE_IMAGE="$BASE_DIR/noble-server-cloudimg-amd64.img"
BASE_CHECKSUM_FILE="$BASE_DIR/noble-server-cloudimg-amd64.img.sha256"
BASE_MANIFEST="$BASE_DIR/rebuild-image-manifest.txt"

die() {
    printf 'ERROR: %s\n' "$*" >&2
    exit 1
}

as_root() {
    sudo "$@"
}

[[ "$EUID" -ne 0 ]] || die "Run as your normal desktop user, not root."
mountpoint -q "$LAB_ROOT" || die "$LAB_ROOT is not a mounted filesystem. Refusing to put VM disks on the host root filesystem."

for cmd in virsh virt-install qemu-img cloud-localds curl sha256sum ssh-keygen; do
    command -v "$cmd" >/dev/null 2>&1 || die "Required command not found: $cmd"
done

[[ -r "$SSH_PUBLIC_KEY_FILE" ]] || die "SSH public key not found: $SSH_PUBLIC_KEY_FILE"
SSH_PUBLIC_KEY="$(awk 'NF { print $1, $2; exit }' "$SSH_PUBLIC_KEY_FILE")"
[[ -n "$SSH_PUBLIC_KEY" ]] || die "SSH public key file is empty."
ssh-keygen -lf "$SSH_PUBLIC_KEY_FILE" >/dev/null 2>&1 || die "SSH public key file is not a valid OpenSSH public key."

VM_NAMES=(k8s-cp-01 k8s-worker-01 k8s-worker-02)
VM_IPS=(192.168.122.11 192.168.122.21 192.168.122.22)
VM_MACS=(52:54:00:12:20:11 52:54:00:12:20:21 52:54:00:12:20:22)
VM_ROLES=(control-plane worker worker)

echo "========== PREFLIGHT: LIBVIRT NETWORK AND STORAGE =========="
as_root virsh -c qemu:///system net-info "$NETWORK" >/dev/null 2>&1 || die "libvirt network '$NETWORK' is not defined."
network_info="$(as_root virsh -c qemu:///system net-info "$NETWORK")"
grep -Eq '^Active:[[:space:]]+yes$' <<<"$network_info" || die "libvirt network '$NETWORK' is not active. Run prepare-omarchy-host.sh first."
network_xml="$(as_root virsh -c qemu:///system net-dumpxml "$NETWORK")"
grep -q "192.168.122.1" <<<"$network_xml" || die "libvirt '$NETWORK' does not use the expected 192.168.122.1 gateway."

as_root virsh -c qemu:///system pool-info "$POOL" >/dev/null 2>&1 || die "libvirt storage pool '$POOL' is not defined."
pool_info="$(as_root virsh -c qemu:///system pool-info "$POOL")"
grep -Eq '^State:[[:space:]]+running$' <<<"$pool_info" || die "libvirt storage pool '$POOL' is not running."
pool_xml="$(as_root virsh -c qemu:///system pool-dumpxml "$POOL")"
grep -Fq "<path>$LAB_ROOT/images</path>" <<<"$pool_xml" || die "libvirt pool '$POOL' does not target $LAB_ROOT/images."

echo
echo "========== PREFLIGHT: EXISTING DOMAINS =========="
for name in "${VM_NAMES[@]}"; do
    if as_root virsh -c qemu:///system dominfo "$name" >/dev/null 2>&1; then
        die "A libvirt domain named '$name' already exists. This script will not undefine or replace it."
    fi
done

echo
echo "========== PREFLIGHT: DESTINATION FILES =========="
for name in "${VM_NAMES[@]}"; do
    for file in "$GUEST_DIR/$name-vda.qcow2" "$CLOUD_ROOT/$name/user-data" "$CLOUD_ROOT/$name/meta-data" "$CLOUD_ROOT/$name/seed.iso"; do
        [[ ! -e "$file" ]] || die "Destination already exists: $file. Inspect it manually; no files will be overwritten."
    done
done

for worker in k8s-worker-01 k8s-worker-02; do
    [[ ! -e "$GUEST_DIR/$worker-vdb-unused.qcow2" ]] || die "Worker data disk already exists: $GUEST_DIR/$worker-vdb-unused.qcow2"
    [[ ! -e "$GUEST_DIR/$worker-vdc-linstor.qcow2" ]] || die "Worker data disk already exists: $GUEST_DIR/$worker-vdc-linstor.qcow2"
done

echo
echo "========== PREFLIGHT: ALL DHCP RESERVATIONS =========="
preflight_network_xml="$network_xml"
preflight_leases="$(as_root virsh -c qemu:///system net-dhcp-leases "$NETWORK")"
for i in "${!VM_NAMES[@]}"; do
    name="${VM_NAMES[$i]}"
    ip="${VM_IPS[$i]}"
    mac="${VM_MACS[$i]}"
    if grep -Fqi "$mac" <<<"$preflight_network_xml"; then
        grep -Fq "$ip" <<<"$preflight_network_xml" || die "MAC $mac is already reserved to a different IP."
    else
        grep -Fq "$ip" <<<"$preflight_network_xml" && die "IP $ip is already reserved to a different MAC."
    fi
    if grep -Fq "$ip" <<<"$preflight_leases" && ! grep -Fqi "$mac" <<<"$preflight_leases"; then
        die "IP $ip has an active DHCP lease for another MAC address."
    fi
done
echo "PASS: all fixed DHCP reservations are free or already match the intended VMs."

echo
echo "========== CREATE REBUILD DIRECTORIES =========="
install -d -m 0755 "$BASE_DIR" "$GUEST_DIR" "$CLOUD_ROOT"

echo
echo "========== DOWNLOAD AND VERIFY UBUNTU NOBLE CLOUD IMAGE =========="
if [[ -f "$BASE_IMAGE" ]]; then
    [[ -f "$BASE_CHECKSUM_FILE" ]] || die "Existing base image has no saved checksum file: $BASE_CHECKSUM_FILE"
    (cd "$BASE_DIR" && sha256sum --check --status "$(basename "$BASE_CHECKSUM_FILE")") || die "Existing base image checksum mismatch."
    actual_sha256="$(sha256sum "$BASE_IMAGE" | awk '{print $1}')"
    [[ "$actual_sha256" == "$UBUNTU_IMAGE_SHA256" ]] || die "Existing image SHA256 does not match the checked-in Ubuntu image lock. Review/update the lock deliberately."
    echo "Using the pinned checksum-verified image: $BASE_IMAGE"
else
    image_tmp="$BASE_IMAGE.part"
    sums_tmp="$BASE_DIR/SHA256SUMS.part"
    trap 'rm -f "$image_tmp" "$sums_tmp"' EXIT

    curl --fail --silent --show-error --location --retry 3 "$UBUNTU_IMAGE_URL" --output "$image_tmp"
    curl --fail --silent --show-error --location --retry 3 "$UBUNTU_SUMS_URL" --output "$sums_tmp"

    (
        cd "$BASE_DIR"
        grep -E '[[:space:]][*]?noble-server-cloudimg-amd64[.]img
    mv "$sums_tmp" "$BASE_DIR/SHA256SUMS"
    (cd "$BASE_DIR" && sha256sum "$(basename "$BASE_IMAGE")" > "$(basename "$BASE_CHECKSUM_FILE")")
    chmod 0444 "$BASE_IMAGE"
    chmod 0644 "$BASE_CHECKSUM_FILE" "$BASE_DIR/SHA256SUMS"
    trap - EXIT
fi

qemu-img info "$BASE_IMAGE" | grep -q "file format: qcow2" || die "The downloaded Ubuntu image is not QCOW2."
IMAGE_SHA256="$(sha256sum "$BASE_IMAGE" | awk '{print $1}')"
{
    printf 'image_url=%s\n' "$UBUNTU_IMAGE_URL"
    printf 'image_sha256=%s\n' "$IMAGE_SHA256"
    printf 'guest_os=Ubuntu Server 24.04 Noble\n'
    printf 'captured_at_utc=%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
} > "$BASE_MANIFEST"
chmod 0644 "$BASE_MANIFEST"

create_cloud_init() {
    local name="$1"
    local dir="$CLOUD_ROOT/$name"

    install -d -m 0755 "$dir"

    cat > "$dir/user-data" <<EOF
#cloud-config
hostname: $name
manage_etc_hosts: true
ssh_pwauth: false
disable_root: true
package_update: true
package_upgrade: false
users:
  - name: ubuntu
    gecos: Kubernetes automation account
    groups: [adm, sudo]
    shell: /bin/bash
    sudo: ["ALL=(ALL) NOPASSWD:ALL"]
    lock_passwd: true
    ssh_authorized_keys:
      - $SSH_PUBLIC_KEY
packages:
  - openssh-server
  - python3
  - python3-apt
  - qemu-guest-agent
  - curl
  - ca-certificates
  - chrony
runcmd:
  - [systemctl, enable, --now, qemu-guest-agent.service]
EOF

    cat > "$dir/meta-data" <<EOF
instance-id: $name-rebuild-01
local-hostname: $name
EOF

    chmod 0644 "$dir/user-data" "$dir/meta-data"
    cloud-localds "$dir/seed.iso" "$dir/user-data" "$dir/meta-data"
    chmod 0644 "$dir/seed.iso"
}

create_guest_disks() {
    local name="$1"
    local role="$2"
    local root_disk="$GUEST_DIR/$name-vda.qcow2"

    qemu-img create -f qcow2 -F qcow2 -b "$BASE_IMAGE" "$root_disk" 40G

    if [[ "$role" == "worker" ]]; then
        # Preserve historical block-device ordering: vdb stays unused, LINSTOR is vdc.
        # Both disks are blank and unformatted; only /dev/vdc is a LINSTOR candidate.
        qemu-img create -f qcow2 "$GUEST_DIR/$name-vdb-unused.qcow2" 30G
        qemu-img create -f qcow2 "$GUEST_DIR/$name-vdc-linstor.qcow2" 20G
    fi
}

ensure_dhcp_reservation() {
    local name="$1"
    local ip="$2"
    local mac="$3"
    local xml
    local leases

    xml="$(as_root virsh -c qemu:///system net-dumpxml "$NETWORK")"
    leases="$(as_root virsh -c qemu:///system net-dhcp-leases "$NETWORK")"

    if grep -Fq "$ip" <<<"$leases" && ! grep -Fqi "$mac" <<<"$leases"; then
        die "IP $ip currently has an active DHCP lease for another MAC address."
    fi

    if grep -Fqi "$mac" <<<"$xml"; then
        grep -Fq "$ip" <<<"$xml" || die "MAC $mac already has a different DHCP reservation."
        echo "DHCP reservation already present: $name $ip $mac"
        return
    fi

    if grep -Fq "$ip" <<<"$xml"; then
        die "IP $ip is already reserved by another MAC address."
    fi

    as_root virsh -c qemu:///system net-update "$NETWORK" add ip-dhcp-host "<host mac='$mac' name='$name' ip='$ip'/>" --live --config
}

create_domain() {
    local name="$1"
    local mac="$2"
    local role="$3"
    local args=(
        --connect qemu:///system
        --name "$name"
        --memory 4096
        --vcpus 2
        --cpu host-passthrough
        --import
        --os-variant ubuntu24.04
        --boot uefi
        --graphics none
        --console pty,target_type=serial
        --disk "path=$GUEST_DIR/$name-vda.qcow2,format=qcow2,bus=virtio"
        --disk "path=$CLOUD_ROOT/$name/seed.iso,device=cdrom"
        --network "network=$NETWORK,model=virtio,mac=$mac"
        --noautoconsole
    )

    if [[ "$role" == "worker" ]]; then
        args+=(
            --disk "path=$GUEST_DIR/$name-vdb-unused.qcow2,format=qcow2,bus=virtio,serial=UNUSED-$name"
            --disk "path=$GUEST_DIR/$name-vdc-linstor.qcow2,format=qcow2,bus=virtio,serial=LINSTOR-$name"
        )
    fi

    echo "Creating $name ($mac)"
    virt-install "${args[@]}"
    as_root virsh -c qemu:///system autostart "$name"
}

echo
echo "========== PREPARE CLOUD-INIT AND VM DISKS =========="
for i in "${!VM_NAMES[@]}"; do
    name="${VM_NAMES[$i]}"
    role="${VM_ROLES[$i]}"
    create_cloud_init "$name"
    create_guest_disks "$name" "$role"
    ensure_dhcp_reservation "$name" "${VM_IPS[$i]}" "${VM_MACS[$i]}"
done

echo
echo "========== CREATE AND START UBUNTU VMS =========="
for i in "${!VM_NAMES[@]}"; do
    create_domain "${VM_NAMES[$i]}" "${VM_MACS[$i]}" "${VM_ROLES[$i]}"
done

echo
echo "========== VM CREATION RESULT =========="
as_root virsh -c qemu:///system list --all
echo
echo "Guest addresses:"
printf '  %-16s %s\n' "${VM_NAMES[0]}" "${VM_IPS[0]}"
printf '  %-16s %s\n' "${VM_NAMES[1]}" "${VM_IPS[1]}"
printf '  %-16s %s\n' "${VM_NAMES[2]}" "${VM_IPS[2]}"
echo
echo "Next: wait for cloud-init, test SSH, then run scripts/validate-infrastructure-config.sh."
echo "Worker /dev/vdb is a blank, unused 30 GiB disk; /dev/vdc is the blank 20 GiB LINSTOR candidate."
echo "This script does not run pvcreate, vgcreate, wipefs, mkfs, or any storage initialisation."
echo "The Ubuntu base image is a backing file for all three root overlays. Do not move or delete it."
 "$(basename "$sums_tmp")" | sha256sum --check -
    ) || die "Canonical SHA256SUMS verification failed for the downloaded Noble cloud image."
    downloaded_sha256="$(sha256sum "$image_tmp" | awk '{print $1}')"
    [[ "$downloaded_sha256" == "$UBUNTU_IMAGE_SHA256" ]] || die "Downloaded Noble image SHA256 ($downloaded_sha256) differs from the checked-in lock ($UBUNTU_IMAGE_SHA256). Update the lock only after verifying Canonical's new published checksum."

    mv "$image_tmp" "$BASE_IMAGE"
    mv "$sums_tmp" "$BASE_DIR/SHA256SUMS"
    (cd "$BASE_DIR" && sha256sum "$(basename "$BASE_IMAGE")" > "$(basename "$BASE_CHECKSUM_FILE")")
    chmod 0444 "$BASE_IMAGE"
    chmod 0644 "$BASE_CHECKSUM_FILE" "$BASE_DIR/SHA256SUMS"
    trap - EXIT
fi

qemu-img info "$BASE_IMAGE" | grep -q "file format: qcow2" || die "The downloaded Ubuntu image is not QCOW2."
IMAGE_SHA256="$(sha256sum "$BASE_IMAGE" | awk '{print $1}')"
{
    printf 'image_url=%s\n' "$UBUNTU_IMAGE_URL"
    printf 'image_sha256=%s\n' "$IMAGE_SHA256"
    printf 'guest_os=Ubuntu Server 24.04 Noble\n'
    printf 'captured_at_utc=%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
} > "$BASE_MANIFEST"
chmod 0644 "$BASE_MANIFEST"

create_cloud_init() {
    local name="$1"
    local dir="$CLOUD_ROOT/$name"

    install -d -m 0755 "$dir"

    cat > "$dir/user-data" <<EOF
#cloud-config
hostname: $name
manage_etc_hosts: true
ssh_pwauth: false
disable_root: true
package_update: true
package_upgrade: false
users:
  - name: ubuntu
    gecos: Kubernetes automation account
    groups: [adm, sudo]
    shell: /bin/bash
    sudo: ["ALL=(ALL) NOPASSWD:ALL"]
    lock_passwd: true
    ssh_authorized_keys:
      - $SSH_PUBLIC_KEY
packages:
  - openssh-server
  - python3
  - python3-apt
  - qemu-guest-agent
  - curl
  - ca-certificates
  - chrony
runcmd:
  - [systemctl, enable, --now, qemu-guest-agent.service]
EOF

    cat > "$dir/meta-data" <<EOF
instance-id: $name-rebuild-01
local-hostname: $name
EOF

    chmod 0644 "$dir/user-data" "$dir/meta-data"
    cloud-localds "$dir/seed.iso" "$dir/user-data" "$dir/meta-data"
    chmod 0644 "$dir/seed.iso"
}

create_guest_disks() {
    local name="$1"
    local role="$2"
    local root_disk="$GUEST_DIR/$name-vda.qcow2"

    qemu-img create -f qcow2 -F qcow2 -b "$BASE_IMAGE" "$root_disk" 40G

    if [[ "$role" == "worker" ]]; then
        # Blank data device. It is not formatted or initialised here.
        qemu-img create -f qcow2 "$GUEST_DIR/$name-vdb-linstor.qcow2" 20G
    fi
}

ensure_dhcp_reservation() {
    local name="$1"
    local ip="$2"
    local mac="$3"
    local xml
    local leases

    xml="$(as_root virsh -c qemu:///system net-dumpxml "$NETWORK")"
    leases="$(as_root virsh -c qemu:///system net-dhcp-leases "$NETWORK")"

    if grep -Fq "$ip" <<<"$leases" && ! grep -Fqi "$mac" <<<"$leases"; then
        die "IP $ip currently has an active DHCP lease for another MAC address."
    fi

    if grep -Fqi "$mac" <<<"$xml"; then
        grep -Fq "$ip" <<<"$xml" || die "MAC $mac already has a different DHCP reservation."
        echo "DHCP reservation already present: $name $ip $mac"
        return
    fi

    if grep -Fq "$ip" <<<"$xml"; then
        die "IP $ip is already reserved by another MAC address."
    fi

    as_root virsh -c qemu:///system net-update "$NETWORK" add ip-dhcp-host "<host mac='$mac' name='$name' ip='$ip'/>" --live --config
}

create_domain() {
    local name="$1"
    local mac="$2"
    local role="$3"
    local args=(
        --connect qemu:///system
        --name "$name"
        --memory 4096
        --vcpus 2
        --cpu host-passthrough
        --import
        --os-variant ubuntu24.04
        --boot uefi
        --graphics none
        --console pty,target_type=serial
        --disk "path=$GUEST_DIR/$name-vda.qcow2,format=qcow2,bus=virtio"
        --disk "path=$CLOUD_ROOT/$name/seed.iso,device=cdrom"
        --network "network=$NETWORK,model=virtio,mac=$mac"
        --noautoconsole
    )

    if [[ "$role" == "worker" ]]; then
        args+=(--disk "path=$GUEST_DIR/$name-vdb-linstor.qcow2,format=qcow2,bus=virtio,serial=LINSTOR-$name")
    fi

    echo "Creating $name ($mac)"
    virt-install "${args[@]}"
    as_root virsh -c qemu:///system autostart "$name"
}

echo
echo "========== PREPARE CLOUD-INIT AND VM DISKS =========="
for i in "${!VM_NAMES[@]}"; do
    name="${VM_NAMES[$i]}"
    role="${VM_ROLES[$i]}"
    create_cloud_init "$name"
    create_guest_disks "$name" "$role"
    ensure_dhcp_reservation "$name" "${VM_IPS[$i]}" "${VM_MACS[$i]}"
done

echo
echo "========== CREATE AND START UBUNTU VMS =========="
for i in "${!VM_NAMES[@]}"; do
    create_domain "${VM_NAMES[$i]}" "${VM_MACS[$i]}" "${VM_ROLES[$i]}"
done

echo
echo "========== VM CREATION RESULT =========="
as_root virsh -c qemu:///system list --all
echo
echo "Guest addresses:"
printf '  %-16s %s\n' "${VM_NAMES[0]}" "${VM_IPS[0]}"
printf '  %-16s %s\n' "${VM_NAMES[1]}" "${VM_IPS[1]}"
printf '  %-16s %s\n' "${VM_NAMES[2]}" "${VM_IPS[2]}"
echo
echo "Next: wait for cloud-init, test SSH, then run scripts/validate-infrastructure-config.sh."
echo "Worker data disks are blank QCOW2 devices. This script does not run pvcreate, vgcreate, wipefs, mkfs, or any storage initialisation."
echo "The Ubuntu base image is a backing file for all three root overlays. Do not move or delete it."
