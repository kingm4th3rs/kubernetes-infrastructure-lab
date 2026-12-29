# Ryoku / Arch Host Preparation

This guide covers the physical host only. Kubernetes nodes remain Ubuntu Server virtual machines.

## 1. Before installing Ryoku

The historical host used a dedicated ext4 filesystem at `/mnt/k8s-lab`, recorded as `/dev/nvme0n1p5` with approximately 173 GiB capacity. Re-check the current device map before installation; device names and partition numbers can change.

From the existing Ubuntu installation, record:

```bash
lsblk -e7 -o NAME,SIZE,TYPE,FSTYPE,LABEL,UUID,MOUNTPOINTS
findmnt /
findmnt /mnt/k8s-lab
df -hT /mnt/k8s-lab
virsh -c qemu:///system list --all
virsh -c qemu:///system pool-list --all
```

Create and verify an external backup of the entire lab filesystem. Include VM disk files and every QCOW2 backing image, cloud-init user-data and meta-data, libvirt domain XML, network and pool XML, Kubespray source/version, inventory, and storage/database backups. Never publish private keys, passwords, kubeconfigs, populated Secrets, or database dumps to Git.

### Partitioning decision

Ryoku's whole-disk installation erases the selected disk. Since the lab data historically lived on a partition of the same NVMe device, do not select whole-disk installation unless the external backup is verified and you intend to restore the lab filesystem afterwards.

Use the installer strategy that preserves the lab data partition, or deliberately restore the data from the external backup after installation. Do not guess partition numbers in the installer.

## 2. Install Ryoku

Use the official [Ryoku download page](https://ryoku.dev) and verify the ISO using the publisher's verification instructions. Check the current installation hardware requirements before booting.

The host's Intel Core i7-9750H supports hardware virtualization when VT-x is enabled in firmware. Check from the live environment or installed system:

```bash
lscpu | grep -E 'Model name|Virtualization'
grep -m1 -Eo 'vmx|svm' /proc/cpuinfo
ls -l /dev/kvm
```

Ryoku is the desktop/host operating system; it is not installed inside the Kubernetes VMs.

## 3. Restore the dedicated lab filesystem

After first boot, identify the filesystem by UUID and mount it at `/mnt/k8s-lab`. Do not rely on the previous `/dev/nvme0n1p5` device name without checking it.

```bash
lsblk -f
sudo blkid
findmnt /mnt/k8s-lab
df -hT /mnt/k8s-lab
```

Add the verified UUID to `/etc/fstab` using the actual filesystem type and mount options. Then test the entry:

```bash
sudo mount -a
findmnt /mnt/k8s-lab
```

Before continuing, confirm the expected repository and data directories exist:

```bash
test -d /mnt/k8s-lab/kubernetes-infrastructure-lab
test -d /mnt/k8s-lab/images
test -d /mnt/k8s-lab/backups
```

## 4. Prepare KVM and libvirt

Update Ryoku first:

```bash
sudo pacman -Syu
```

Then run the repository's host bootstrap script:

```bash
cd /mnt/k8s-lab/kubernetes-infrastructure-lab
bash scripts/rebuild/prepare-ryoku-host.sh
```

The script installs these Arch packages:

- `qemu-full`
- `libvirt`
- `virt-manager` and `virt-install`
- `edk2-ovmf`
- `dnsmasq`, `iptables-nft`, and `swtpm`
- `cloud-utils` for `cloud-localds`
- `bridge-utils`, `virt-viewer`, `openssh`, `git`, and `uv`

It enables the modular libvirt QEMU, network, storage, log, and lock sockets. It checks that the default NAT network uses the expected `192.168.122.1` gateway and creates/verifies the `k8s-lab` storage pool at `/mnt/k8s-lab/images`.

The script does not format partitions or create, delete, or modify VM disks. It deliberately refuses to create the lab directory on the host root filesystem if `/mnt/k8s-lab` is not mounted.

The libvirt host uses the system connection, not a per-user session:

```bash
virsh -c qemu:///system uri
virsh -c qemu:///system list --all
virsh -c qemu:///system net-list --all
virsh -c qemu:///system pool-list --all
```

Log out and back in after the script adds your account to the `libvirt` and `kvm` groups.

## 5. Host-side tools

The Kubespray control environment is isolated in a Python virtual environment. Do not install Kubespray's Ansible dependencies into Ryoku's system Python.

The repository rebuild scripts use `uv` to create a Python 3.12 environment from Kubespray's own `requirements.txt`. That avoids relying on whichever Python version Ryoku currently ships.

Install application-side tools as needed after the host is prepared: `kubectl`, Helm, Docker Buildx or another OCI image builder, and k6. These are separate from the KVM/libvirt package set.

## 6. Host validation checklist

Before creating VMs, confirm:

```bash
test -c /dev/kvm
systemctl is-active virtqemud.socket
systemctl is-active virtnetworkd.socket
systemctl is-active virtstoraged.socket
virsh -c qemu:///system net-info default
virsh -c qemu:///system pool-info k8s-lab
findmnt /mnt/k8s-lab
```

Do not proceed if the default network CIDR differs from the inventory's node addresses or if the lab filesystem is not mounted.
