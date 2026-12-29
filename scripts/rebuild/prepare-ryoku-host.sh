#!/usr/bin/env bash
set -euo pipefail

LAB_ROOT="${LAB_ROOT:-/mnt/k8s-lab}"
POOL_NAME="k8s-lab"
NETWORK_NAME="default"

die() {
    echo "ERROR: $*" >&2
    exit 1
}

[[ "$EUID" -ne 0 ]] || die "Run as your normal desktop user; the script uses sudo."

command -v pacman >/dev/null 2>&1 || die "This script is for Arch-based Ryoku systems."
command -v systemctl >/dev/null 2>&1 || die "systemd is required."

echo "========== PRESERVE THE LAB FILESYSTEM =========="
mountpoint -q "$LAB_ROOT" || die "$LAB_ROOT is not a mounted filesystem. Refusing to create a replacement directory on the root filesystem."

findmnt --target "$LAB_ROOT"

echo
echo "========== INSTALL HOST VIRTUALIZATION PACKAGES =========="
echo "Run a full system update first if this is a new Ryoku installation:"
echo "  sudo pacman -Syu"
echo

packages=(
    qemu-full
    libvirt
    virt-manager
    virt-install
    virt-viewer
    edk2-ovmf
    dnsmasq
    iptables-nft
    swtpm
    cloud-utils
    bridge-utils
    openssh
    git
    uv
)

sudo pacman -S --needed "${packages[@]}"

echo
echo "========== CONFIGURE USER GROUPS =========="
sudo usermod -aG libvirt,kvm "$USER"

echo
echo "========== ENABLE MODULAR LIBVIRT SOCKETS =========="
if systemctl is-active --quiet libvirtd.service; then
    die "The legacy libvirtd.service is active. Do not mix it with modular virtqemud/virtnetworkd services; review the host guide before switching."
fi

sudo systemctl enable --now \
    virtqemud.socket \
    virtnetworkd.socket \
    virtstoraged.socket \
    virtlogd.socket \
    virtlockd.socket

echo
echo "========== CHECK KVM =========="
[[ -c /dev/kvm ]] || die "/dev/kvm is missing. Check firmware virtualization settings and the kvm_intel kernel module."
ls -l /dev/kvm

echo
echo "========== ENSURE LIBVIRT DEFAULT NAT NETWORK =========="
if ! sudo virsh -c qemu:///system net-info "$NETWORK_NAME" >/dev/null 2>&1; then
    default_xml="/usr/share/libvirt/networks/default.xml"
    [[ -r "$default_xml" ]] || die "Default libvirt network XML not found: $default_xml"
    sudo virsh -c qemu:///system net-define "$default_xml"
fi

network_xml="$(sudo virsh -c qemu:///system net-dumpxml "$NETWORK_NAME")"
grep -q "192.168.122.1" <<<"$network_xml" || die "The default network does not use the expected 192.168.122.1 gateway. Review it manually; this script will not overwrite it."

sudo virsh -c qemu:///system net-autostart "$NETWORK_NAME"
if ! sudo virsh -c qemu:///system net-info "$NETWORK_NAME" | grep -q "Active:.*yes"; then
    sudo virsh -c qemu:///system net-start "$NETWORK_NAME"
fi

echo
echo "========== ENSURE LAB STORAGE POOL =========="
pool_xml=""
if sudo virsh -c qemu:///system pool-info "$POOL_NAME" >/dev/null 2>&1; then
    pool_xml="$(sudo virsh -c qemu:///system pool-dumpxml "$POOL_NAME")"
    grep -Fq "<path>$LAB_ROOT/images</path>" <<<"$pool_xml" || die "Pool '$POOL_NAME' exists but does not target $LAB_ROOT/images. Review the pool manually."
else
    sudo install -d -m 0755 "$LAB_ROOT/images"
    sudo virsh -c qemu:///system pool-define-as "$POOL_NAME" dir --target "$LAB_ROOT/images"
fi

sudo virsh -c qemu:///system pool-autostart "$POOL_NAME"
if ! sudo virsh -c qemu:///system pool-info "$POOL_NAME" | grep -q "State:.*running"; then
    sudo virsh -c qemu:///system pool-start "$POOL_NAME"
fi

echo
echo "========== HOST PREPARATION RESULT =========="
sudo virsh -c qemu:///system net-info "$NETWORK_NAME"
sudo virsh -c qemu:///system pool-info "$POOL_NAME"
echo
echo "PASS: host virtualization packages, modular libvirt sockets, default NAT network, and k8s-lab pool are ready."
echo "IMPORTANT: log out and back in so the new libvirt/kvm group membership applies."
echo "No VM disks were created, formatted, deleted, or modified by this script."
