# Omarchy Host Preparation

This guide covers the physical host only. Kubernetes nodes remain Ubuntu Server virtual machines, provisioned from one Ubuntu Noble cloud image each with their own cloud-init identity and seed.

## 1. Protect the lab before changing the host OS

The historical host used a dedicated ext4 filesystem mounted at `/mnt/k8s-lab`, recorded at the time as `/dev/nvme0n1p5` with approximately 173 GiB capacity. Device names and partition numbers can change. Treat the old device path as historical evidence, not an installation instruction.

Before booting the installer, save the current partition and VM inventory to a separate external device:

```bash
mkdir -p "$HOME/omarchy-migration-preflight"
lsblk -e7 -o NAME,SIZE,TYPE,FSTYPE,LABEL,UUID,MOUNTPOINTS | tee "$HOME/omarchy-migration-preflight/lsblk.txt"
findmnt / | tee "$HOME/omarchy-migration-preflight/root-mount.txt"
findmnt /mnt/k8s-lab | tee "$HOME/omarchy-migration-preflight/lab-mount.txt"
df -hT /mnt/k8s-lab | tee "$HOME/omarchy-migration-preflight/lab-space.txt"
sudo blkid | tee "$HOME/omarchy-migration-preflight/blkid.txt"
virsh -c qemu:///system list --all | tee "$HOME/omarchy-migration-preflight/domains.txt"
virsh -c qemu:///system net-dumpxml default > "$HOME/omarchy-migration-preflight/libvirt-default-network.xml"
virsh -c qemu:///system pool-dumpxml k8s-lab > "$HOME/omarchy-migration-preflight/libvirt-k8s-lab-pool.xml"
```

Back up the complete `/mnt/k8s-lab` filesystem and verify that the backup is readable. Include every VM root/data image and QCOW2 backing file, cloud-init user-data/meta-data/seed media, libvirt domain XML, network and storage-pool definitions, Kubespray checkout, Python dependency lock, inventory, and database/storage backups. Keep private keys, passwords, kubeconfigs, populated Kubernetes Secrets, and database dumps out of Git.

Do not proceed to disk selection until the external backup is verified. Do not infer the partition to preserve from the old `/dev/nvme0n1p5` name.

## 1.1 Shut down and verify the existing lab before backup

Stop new WorkSync requests and let stateful workloads settle. Then shut down the Kubernetes guests cleanly. Workers are stopped first and the control-plane/etcd VM last:

```bash
for vm in k8s-worker-01 k8s-worker-02 k8s-cp-01; do
  sudo virsh -c qemu:///system shutdown "$vm"
done

for vm in k8s-cp-01 k8s-worker-01 k8s-worker-02; do
  echo "========== $vm =========="
  sudo virsh -c qemu:///system domstate "$vm"
done
```

All three domains must report `shut off`. The backup script refuses to copy running VMs.

Mount a separate external disk using ext4, XFS, or Btrfs. Do not use another partition on the same NVMe device. Then run the repository backup gate:

```bash
sudo apt-get update
sudo apt-get install -y rsync

cd /mnt/k8s-lab/kubernetes-infrastructure-lab
BACKUP_ROOT="/media/$USER/EXTERNAL_BACKUP" \
  bash scripts/rebuild/backup-before-omarchy.sh
```

Replace `/media/$USER/EXTERNAL_BACKUP` with the external disk's actual mountpoint. The script verifies that the destination has a separate physical-device ancestor, checks free space, confirms all VM disk sources and QCOW2 backing-chain files are inside `/mnt/k8s-lab`, exports libvirt XML, copies the complete lab filesystem with ownership/ACL/xattr/sparse-file preservation, and performs a checksum comparison. Do not install Omarchy unless the script prints `PASS` and you have independently inspected the backup directory on the external disk.

## 2. Install Omarchy

Use the official [Omarchy download page](https://omarchy.org/) and the [Getting Started manual](https://omarchy.org/manual/getting-started/). This Intel x86-64 host needs the x86 ISO, not the ARM or Snapdragon image.

The official manual currently offers two installation modes:

- **Full-disk install:** takes over and erases the selected drive. Do not choose this for the existing lab disk unless you have intentionally backed up everything and plan to restore it.
- **Free-space install:** installs into unallocated space. It does not mean “reuse an existing data partition”. Confirm the installer sees sufficient unallocated space and that the separate `/mnt/k8s-lab` partition is not selected for formatting.

If the installer does not show enough unallocated space, **cancel and reboot the existing Ubuntu system**. Do not guess a partition to delete or format. After the external backup is verified, the remaining options are to shrink only the old Ubuntu system partition using an appropriate offline partitioning workflow, or deliberately choose the full-disk installation and restore the entire lab filesystem from the verified external backup afterwards. Never shrink or format the lab data partition as a shortcut.

Omarchy enables full-disk encryption with LUKS. Save the encryption passphrase securely. The host must be unlocked at boot before the desktop and libvirt services can start. This means VM autostart can happen only after the host's encrypted volume has been unlocked.

Verify the ISO using the current SHA-256 and signature links published by Omarchy. The current stable x86 release shown on the official site on 29 December 2026 is 4.6.3; re-check the official download page at installation time rather than relying on a version number copied into this repository.

Before committing to the installation, you can boot the ISO's live environment and check Wi-Fi, graphics, keyboard, and hardware support. Do not start partitioning until the separate lab filesystem has been identified by UUID and the external backup has been verified.

## 3. First boot and restore the lab filesystem

After installation, identify the lab filesystem by UUID:

```bash
lsblk -f
sudo blkid
findmnt /mnt/k8s-lab
```

Mount the existing filesystem at `/mnt/k8s-lab` using its verified UUID and actual filesystem type. Add the UUID to `/etc/fstab`, then test the entry:

```bash
sudo mount -a
findmnt /mnt/k8s-lab
df -hT /mnt/k8s-lab
test -d /mnt/k8s-lab/kubernetes-infrastructure-lab
test -d /mnt/k8s-lab/images
test -d /mnt/k8s-lab/backups
```

If the separate lab partition was not preserved, restore it from the verified external backup before running any repository script. The host scripts deliberately refuse to use an unmounted `/mnt/k8s-lab` path.

## 4. Update Omarchy and record the base host

Omarchy is Arch-based, but it manages its release and package updates through its own workflow. Use the supported Omarchy update command/menu rather than treating this like a generic Arch installation:

```bash
omarchy update
uname -a
mkdir -p /mnt/k8s-lab/backups
pacman -Qqe > /mnt/k8s-lab/backups/omarchy-explicit-packages.txt
```

The stable channel is the intended baseline for this lab. Do not switch to edge or dev for the rebuild unless there is a specific compatibility reason and the changed host state is recorded.

## 5. Prepare KVM and libvirt

Run the repository's host bootstrap after the lab filesystem is mounted and Omarchy has been updated:

```bash
cd /mnt/k8s-lab/kubernetes-infrastructure-lab
bash scripts/rebuild/prepare-omarchy-host.sh
```

The script installs the host-side virtualization and automation packages:

- `qemu-full`
- `libvirt`, `virt-manager`, `virt-install`, and `virt-viewer`
- `edk2-ovmf` for UEFI virtual machines
- `dnsmasq`, `iptables-nft`, and `bridge-utils` for the libvirt NAT network
- `swtpm` and `cloud-utils` for virtual TPM support and cloud-init seed ISO creation
- `openssh`, `git`, and `uv` for host-side access and automation
- `kubectl` and `helm` for Kubernetes inspection and Helm releases (the Arch `helm` package is Helm 4.3.0 in the 29 December 2026 snapshot)
- `podman` for building the Patroni image and other local OCI images without a Docker daemon

It enables the modular QEMU, network, and storage driver services at boot as well as their sockets, checks KVM, ensures the default NAT network uses the expected `192.168.122.1` gateway, and creates/verifies the `k8s-lab` directory pool at `/mnt/k8s-lab/images`. Enabling the driver services is deliberate: libvirt recommends starting these services at boot when persistent domains, networks, and pools use autostart. It does not format partitions or create, delete, or modify VM disks.

### Omarchy firewall

Omarchy enables UFW by default. The bootstrap adds narrow rules when UFW is active: DHCP and DNS requests are allowed only on `virbr0`, forwarding is allowed from the lab's `192.168.122.0/24` guest subnet, and Cilium's VXLAN UDP/8473 is explicitly allowed only between addresses in that subnet over `virbr0`. It does not disable UFW or open SSH to the LAN.

After the network is prepared, inspect:

```bash
sudo ufw status verbose
ip -brief address show virbr0
sudo virsh -c qemu:///system net-info default
sudo virsh -c qemu:///system net-dhcp-leases default
```

The host does not need an inbound SSH server for Kubespray. The host only initiates SSH connections to the Ubuntu guests. Keep Omarchy's SSH server disabled unless there is a separate, deliberate remote-management requirement.

### System libvirt connection

The lab uses the system libvirt connection, not the per-user session:

```bash
virsh -c qemu:///system uri
virsh -c qemu:///system list --all
virsh -c qemu:///system net-list --all
virsh -c qemu:///system pool-list --all
```

Log out and back in after the script adds your account to the `libvirt` and `kvm` groups.

## 6. Prepare the Kubespray controller

Use the repo helper to create an isolated Python 3.12 environment and preserve an exact dependency resolution alongside the lab automation files:

```bash
cd /mnt/k8s-lab/kubernetes-infrastructure-lab
bash scripts/rebuild/prepare-kubespray-controller.sh
```

The script checks out exactly Kubespray `v2.32.0`, resolves its Python dependencies into a lock file under `/mnt/k8s-lab/automation` on first run, and synchronizes the dedicated virtual environment from that lock on later runs. Back up this lock file with the Kubespray checkout.

Do not install Ansible's Kubespray dependencies into Omarchy's system Python.

## 7. Host validation checklist

Before creating VMs, confirm:

```bash
test -c /dev/kvm
systemctl is-enabled virtqemud.service virtnetworkd.service virtstoraged.service
systemctl is-active virtqemud.service virtnetworkd.service virtstoraged.service
systemctl is-active virtqemud.socket virtnetworkd.socket virtstoraged.socket
virsh -c qemu:///system net-info default
virsh -c qemu:///system pool-info k8s-lab
kubectl version --client
helm version
podman version
findmnt /mnt/k8s-lab
```

Do not proceed if a legacy `libvirtd.service` or `libvirtd.socket` is enabled, any modular libvirt service/socket is inactive, the default network does not use the inventory subnet, the firewall blocks guest DHCP/DNS/egress, or the lab filesystem is not mounted.

The Omarchy host is the hypervisor and Kubernetes controller environment. All Kubernetes VM operating systems remain Ubuntu Server cloud-image guests; see [VM and Kubespray preparation](vms-and-kubespray.md).
