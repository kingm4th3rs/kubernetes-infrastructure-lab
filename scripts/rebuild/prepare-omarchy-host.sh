#!/usr/bin/env bash
set -euo pipefail

LAB_ROOT="${LAB_ROOT:-/mnt/k8s-lab}"
POOL_NAME="k8s-lab"
NETWORK_NAME="default"

die() {
    echo "ERROR: $*" >&2
    exit 1
}

[[ "$EUID" -ne 0 ]] || die "Run as your normal Omarchy desktop user; this script uses sudo."
command -v pacman >/dev/null 2>&1 || die "This script requires an Arch-based Omarchy host."
command -v systemctl >/dev/null 2>&1 || die "systemd is required."
command -v omarchy >/dev/null 2>&1 || die "The Omarchy CLI was not found. Confirm this is an Omarchy installation."

echo "========== OMARCHY UPDATE PREREQUISITE =========="
echo "Update Omarchy through the supported Omarchy workflow before continuing:"
echo "  omarchy update"
echo "The host bootstrap will not perform a system upgrade for you."
echo

echo "========== PRESERVE THE LAB FILESYSTEM =========="
mountpoint -q "$LAB_ROOT" || die "$LAB_ROOT is not a mounted filesystem. Refusing to create a replacement directory on the root filesystem."
findmnt --target "$LAB_ROOT"
[[ -d "$LAB_ROOT/kubernetes-infrastructure-lab" ]] || die "Repository not found under $LAB_ROOT. Restore the lab filesystem before continuing."

echo
echo "========== INSTALL HOST VIRTUALIZATION PACKAGES =========="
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
    kubectl
    helm
    podman
    rsync
)
sudo pacman -S --needed "${packages[@]}"

echo
echo "========== CONFIGURE USER GROUPS =========="
getent group libvirt >/dev/null 2>&1 || die "The libvirt group was not created by the installed libvirt packages."
getent group kvm >/dev/null 2>&1 || die "The kvm group was not created by the installed virtualization packages."
sudo usermod -aG libvirt,kvm "$USER"

echo
echo "========== ENABLE MODULAR LIBVIRT SERVICES =========="
if systemctl is-active --quiet libvirtd.service || systemctl is-active --quiet libvirtd.socket; then
    die "The legacy libvirtd service/socket is active. Stop and review the libvirt mode before enabling modular virtqemud/virtnetworkd services; do not mix both modes."
fi
if systemctl is-enabled --quiet libvirtd.service || systemctl is-enabled --quiet libvirtd.socket; then
    die "The legacy libvirtd service/socket is enabled for boot. Disable or review it before enabling modular libvirt services."
fi
sudo systemctl enable --now \
    virtqemud.service \
    virtnetworkd.service \
    virtstoraged.service \
    virtqemud.socket \
    virtnetworkd.socket \
    virtstoraged.socket \
    virtlogd.socket \
    virtlockd.socket

for unit in virtqemud.service virtnetworkd.service virtstoraged.service; do
    systemctl is-active --quiet "$unit" || die "Required modular libvirt service is not active: $unit"
    systemctl is-enabled --quiet "$unit" || die "Required modular libvirt service is not enabled at boot: $unit"
done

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
ip link show virbr0 >/dev/null 2>&1 || die "The default libvirt network is active but virbr0 is missing."

echo
echo "========== ALLOW LIBVIRT NAT THROUGH OMARCHY UFW =========="
if command -v ufw >/dev/null 2>&1 && sudo ufw status | grep -q "Status: active"; then
    # Omarchy enables UFW by default. Restrict host-side DHCP/DNS access to virbr0,
    # and permit forwarding only from the lab guest subnet.
    sudo ufw allow in on virbr0 to any port 67 proto udp comment "libvirt default DHCP"
    sudo ufw allow in on virbr0 to 192.168.122.1 port 53 proto udp comment "libvirt default DNS UDP"
    sudo ufw allow in on virbr0 to 192.168.122.1 port 53 proto tcp comment "libvirt default DNS TCP"
    sudo ufw route allow in on virbr0 from 192.168.122.0/24 to any comment "libvirt lab guest egress"
    # Cilium VXLAN node-to-node traffic uses UDP/8473 in this lab. Keep the rule scoped
    # to the private guest subnet and the libvirt bridge, not every host interface.
    sudo ufw route allow in on virbr0 out on virbr0 proto udp \
        from 192.168.122.0/24 to 192.168.122.0/24 port 8473 \
        comment "Cilium VXLAN between Kubernetes VMs"
    sudo ufw status verbose
else
    echo "UFW is not active; no UFW rules were changed."
fi

echo
echo "========== ENSURE LAB STORAGE POOL =========="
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
echo "========== ALLOW QEMU TO TRAVERSE THE LAB MOUNT =========="
# System libvirt may run QEMU under a restricted account. It needs search/execute
# permission on every parent directory, even when it dynamically adjusts image-file ownership.
# This does not grant directory listing or write permission to other users.
sudo chmod o+x /mnt "$LAB_ROOT"

echo
echo "========== HOST PREPARATION RESULT =========="
sudo virsh -c qemu:///system net-info "$NETWORK_NAME"
sudo virsh -c qemu:///system pool-info "$POOL_NAME"
echo
echo "PASS: Omarchy host packages, modular libvirt, default NAT, UFW integration, and k8s-lab pool are ready."
echo "IMPORTANT: log out and back in so the new libvirt/kvm group membership applies."
echo "Omarchy uses full-disk encryption; the host must be unlocked at boot before libvirt can start the lab VMs."
echo "No VM disks were created, formatted, deleted, or modified by this script."
