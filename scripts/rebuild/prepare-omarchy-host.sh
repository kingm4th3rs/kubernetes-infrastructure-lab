#!/usr/bin/env bash
set -euo pipefail

LAB_ROOT="${LAB_ROOT:-/mnt/k8s-lab}"
POOL_NAME="k8s-lab"
NETWORK_NAME="default"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
NETWORK_XML="$SCRIPT_DIR/libvirt-default-network.xml"

die() {
    echo "ERROR: $*" >&2
    exit 1
}

[[ "$EUID" -ne 0 ]] || die "Run as your normal Omarchy desktop user; this script uses sudo."
command -v pacman >/dev/null 2>&1 || die "This script requires an Arch-based Omarchy host."
command -v systemctl >/dev/null 2>&1 || die "systemd is required."
command -v omarchy >/dev/null 2>&1 || die "The Omarchy CLI was not found. Confirm this is an Omarchy installation."

echo "========== OMARCHY UPDATE PREREQUISITE =========="
echo "Update Omarchy through its supported workflow before continuing:"
echo "  omarchy update"
echo

echo "========== VERIFY BTRFS LAB SUBVOLUME =========="
mountpoint -q "$LAB_ROOT" || die "$LAB_ROOT is not mounted. Run scripts/rebuild/prepare-btrfs-lab-storage.sh first."
lab_fstype="$(findmnt -nro FSTYPE --mountpoint "$LAB_ROOT")"
[[ "$lab_fstype" == "btrfs" ]] || die "$LAB_ROOT must be the dedicated Btrfs subvolume; found $lab_fstype."
lab_root="$(findmnt -nro FSROOT --mountpoint "$LAB_ROOT")"
[[ "$lab_root" == *"@k8s-lab" ]] || die "$LAB_ROOT must mount the @k8s-lab subvolume; found '$lab_root'."
[[ -d "$LAB_ROOT/kubernetes-infrastructure-lab" ]] || die "Repository not found under $LAB_ROOT. Clone the rebuild branch before running this script."
[[ -d "$LAB_ROOT/images" ]] || die "Btrfs lab images directory is missing. Run the Btrfs storage preparation first."
image_attrs="$(lsattr -d "$LAB_ROOT/images" | awk '{print $1}')"
[[ "$image_attrs" == *C* ]] || die "$LAB_ROOT/images must have the NOCOW attribute before QEMU images are created."

echo
echo "========== INSTALL HOST PACKAGES =========="
packages=(
    btrfs-progs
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
    die "The legacy libvirtd service/socket is active. Review the libvirt mode before enabling modular services."
fi
if systemctl is-enabled --quiet libvirtd.service || systemctl is-enabled --quiet libvirtd.socket; then
    die "The legacy libvirtd service/socket is enabled. Review it before enabling modular services."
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
echo "========== CONFIGURE LIBVIRT NAT NETWORK =========="
[[ -r "$NETWORK_XML" ]] || die "Repository network XML not found: $NETWORK_XML"
if sudo virsh -c qemu:///system net-info "$NETWORK_NAME" >/dev/null 2>&1; then
    network_xml="$(sudo virsh -c qemu:///system net-dumpxml "$NETWORK_NAME")"
    if ! grep -Fq "start='192.168.122.100' end='192.168.122.199'" <<<"$network_xml"; then
        domains="$(sudo virsh -c qemu:///system list --all --name | sed '/^[[:space:]]*$/d')"
        [[ -z "$domains" ]] || die "The existing default network has an unexpected DHCP pool and VM domains exist. Review it manually; refusing to replace it."
        if sudo virsh -c qemu:///system net-info "$NETWORK_NAME" | grep -q "Active:.*yes"; then
            sudo virsh -c qemu:///system net-destroy "$NETWORK_NAME"
        fi
        sudo virsh -c qemu:///system net-undefine "$NETWORK_NAME"
        sudo virsh -c qemu:///system net-define "$NETWORK_XML"
    fi
else
    sudo virsh -c qemu:///system net-define "$NETWORK_XML"
fi

network_xml="$(sudo virsh -c qemu:///system net-dumpxml "$NETWORK_NAME")"
grep -q "192.168.122.1" <<<"$network_xml" || die "The default network does not use the expected 192.168.122.1 gateway."
grep -Fq "start='192.168.122.100' end='192.168.122.199'" <<<"$network_xml" || die "The default network DHCP range must be 192.168.122.100-199 so the Cilium LoadBalancer pool stays reserved."
sudo virsh -c qemu:///system net-autostart "$NETWORK_NAME"
if ! sudo virsh -c qemu:///system net-info "$NETWORK_NAME" | grep -q "Active:.*yes"; then
    sudo virsh -c qemu:///system net-start "$NETWORK_NAME"
fi
ip link show virbr0 >/dev/null 2>&1 || die "The default network is active but virbr0 is missing."

echo
echo "========== CONFIGURE UFW FOR CILIUM =========="
if command -v ufw >/dev/null 2>&1 && sudo ufw status | grep -q "Status: active"; then
    # Limit guest DHCP/DNS and node-to-node encapsulation to the lab bridge.
    sudo ufw allow in on virbr0 to any port 67 proto udp comment "libvirt default DHCP"
    sudo ufw allow in on virbr0 to 192.168.122.1 port 53 proto udp comment "libvirt default DNS UDP"
    sudo ufw allow in on virbr0 to 192.168.122.1 port 53 proto tcp comment "libvirt default DNS TCP"
    sudo ufw route allow in on virbr0 from 192.168.122.0/24 to any comment "libvirt lab guest egress"
    sudo ufw route allow in on virbr0 out on virbr0 proto udp from 192.168.122.0/24 to 192.168.122.0/24 port 8472 comment "Cilium VXLAN"
    sudo ufw route allow in on virbr0 out on virbr0 proto udp from 192.168.122.0/24 to 192.168.122.0/24 port 51871 comment "Cilium WireGuard"
    sudo ufw route allow in on virbr0 out on virbr0 proto tcp from 192.168.122.0/24 to 192.168.122.0/24 port 4240 comment "Cilium health"
    sudo ufw allow in on virbr0 from 192.168.122.0/24 to 192.168.122.240/29 port 80 proto tcp comment "Cilium Gateway HTTP"
    sudo ufw allow in on virbr0 from 192.168.122.0/24 to 192.168.122.240/29 port 443 proto tcp comment "Cilium Gateway HTTPS"
    sudo ufw status verbose
else
    echo "UFW is not active; no UFW rules were changed."
fi

echo
echo "========== ENSURE LIBVIRT STORAGE POOL =========="
if sudo virsh -c qemu:///system pool-info "$POOL_NAME" >/dev/null 2>&1; then
    pool_xml="$(sudo virsh -c qemu:///system pool-dumpxml "$POOL_NAME")"
    grep -Fq "<path>$LAB_ROOT/images</path>" <<<"$pool_xml" || die "Pool '$POOL_NAME' exists but does not target $LAB_ROOT/images."
else
    sudo virsh -c qemu:///system pool-define-as "$POOL_NAME" dir --target "$LAB_ROOT/images"
fi
sudo virsh -c qemu:///system pool-autostart "$POOL_NAME"
if ! sudo virsh -c qemu:///system pool-info "$POOL_NAME" | grep -q "State:.*running"; then
    sudo virsh -c qemu:///system pool-start "$POOL_NAME"
fi

echo
echo "========== ALLOW QEMU TO TRAVERSE THE LAB MOUNT =========="
sudo chmod o+x /mnt "$LAB_ROOT"

echo
echo "========== HOST PREPARATION RESULT =========="
findmnt --mountpoint "$LAB_ROOT" -o SOURCE,TARGET,FSTYPE,FSROOT,OPTIONS
lsattr -d "$LAB_ROOT/images"
sudo virsh -c qemu:///system net-info "$NETWORK_NAME"
sudo virsh -c qemu:///system pool-info "$POOL_NAME"
echo
echo "PASS: Omarchy, Btrfs lab storage, modular libvirt, NAT networking, UFW, and the k8s-lab pool are prepared."
echo "IMPORTANT: log out and back in so the new libvirt/kvm group membership applies."
echo "No physical partitions or disks were modified by this script."
