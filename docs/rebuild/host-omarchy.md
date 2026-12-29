# Omarchy Host Preparation

This guide covers the physical Omarchy host. Kubernetes guests remain Ubuntu Server 24.04 cloud-image VMs. This is a clean rebuild: the previous Ubuntu installation, old VM disks, old cluster, and old partition layout are intentionally disposable.

## 1. Prepare the installer

1. Push the rebuild branch to GitHub and confirm that the repository contains the latest changes.
2. Download the current stable x86-64 Omarchy ISO from [omarchy.org](https://omarchy.org/).
3. Verify the ISO using the checksum/signature published with that exact download.
4. Create the installation USB and boot it in UEFI mode.
5. Confirm that the installer sees the intended NVMe device and that the keyboard, network, display and suspend hardware work in the live environment.

**Destructive step:** choose the intended NVMe drive for Omarchy's full-disk installation only after confirming its model and capacity. The full-disk option erases the selected drive. Do not rely on historical device names such as `/dev/nvme0n1`; verify the actual drive in the live environment. Save the LUKS passphrase securely.

Use Omarchy's supported installer defaults for encrypted Btrfs and system snapshots. Do not manually create a custom root layout during installation. Omarchy creates and manages its own root/home/log/package subvolumes and update snapshots.

Official references: [Getting Started](https://omarchy.org/manual/getting-started/), [System Snapshots](https://omarchy.org/manual/system-snapshots/), [Updates](https://omarchy.org/manual/updates/).

## 2. First boot and update Omarchy

After installation, open a terminal and update through Omarchy's supported command:

```bash
omarchy update
uname -a
findmnt -T / -o SOURCE,TARGET,FSTYPE,FSROOT,OPTIONS
lsblk -f
```

Omarchy takes system snapshots as part of its update workflow. The lab data will live in its own Btrfs subvolume so normal root snapshots and rollbacks do not include large VM images.

Do not run a generic `pacman -Syu` as a replacement for Omarchy's update workflow.

## 3. Create the dedicated Btrfs lab subvolume

The lab will be a separate Btrfs subvolume on the encrypted Omarchy filesystem, mounted at `/mnt/k8s-lab`. This is not a separate partition and does not require repartitioning after installation.

Clone the bootstrap helper into your home directory first:

```bash
git clone --branch rebuild/ryoku-k8s-cilium \
  https://github.com/kingm4th3rs/kubernetes-infrastructure-lab.git \
  "$HOME/kubernetes-infrastructure-lab"

cd "$HOME/kubernetes-infrastructure-lab"
sudo bash scripts/rebuild/prepare-btrfs-lab-storage.sh
```

The script:

- verifies that Omarchy's root filesystem is Btrfs;
- creates or verifies the top-level Btrfs subvolume `@k8s-lab`;
- adds a UUID-based `/etc/fstab` entry and mounts it at `/mnt/k8s-lab`;
- mounts the subvolume with `noatime,compress=zstd:3`;
- creates the lab storage directories;
- sets the NOCOW attribute on the initially empty `/mnt/k8s-lab/images` directory before QEMU images are created.

The repository, automation files, manifests and ordinary data keep Btrfs CoW, data checksums and compression. The QEMU image directory uses NOCOW to avoid Btrfs CoW overhead on frequently updated VM images. NOCOW files do not receive Btrfs data checksums or compression. QEMU documents this trade-off and supports the `nocow=on` image-creation option.

Verify:

```bash
findmnt --mountpoint /mnt/k8s-lab -o SOURCE,TARGET,FSTYPE,FSROOT,OPTIONS
sudo btrfs subvolume show /mnt/k8s-lab
lsattr -d /mnt/k8s-lab/images
```

The `lsattr` output for `images` must contain an uppercase `C`. Do not create VM images before this attribute is set.

References: [Btrfs documentation](https://btrfs.readthedocs.io/en/stable/), [QEMU disk images](https://www.qemu.org/docs/master/system/images).

## 4. Clone the rebuild repository

```bash
git clone --branch rebuild/ryoku-k8s-cilium \
  https://github.com/kingm4th3rs/kubernetes-infrastructure-lab.git \
  /mnt/k8s-lab/kubernetes-infrastructure-lab
```

Generate a fresh SSH key for cloud-init. Only the public key will be injected into the guests:

```bash
install -d -m 0700 "$HOME/.ssh"
ssh-keygen -t ed25519 -a 100 -f "$HOME/.ssh/id_ed25519" -C "k8s-lab-omarchy"
```

## 5. Prepare KVM, libvirt and the host network

Run:

```bash
cd /mnt/k8s-lab/kubernetes-infrastructure-lab
bash scripts/rebuild/prepare-omarchy-host.sh
```

The script installs Btrfs tools, QEMU/KVM, libvirt, virt-manager, cloud-init image tooling, kubectl, Helm, Podman and the Kubespray controller prerequisites. It enables modular libvirt services and creates the `k8s-lab` storage pool.

The libvirt default NAT network is configured as follows:

| Setting | Value |
|---|---|
| Bridge | `virbr0` |
| Gateway | `192.168.122.1/24` |
| Dynamic DHCP range | `192.168.122.100–192.168.122.199` |
| Kubernetes VM addresses | `.11`, `.21`, `.22` |
| Cilium LoadBalancer range | `192.168.122.240–192.168.122.249` |

The script refuses to replace an existing default libvirt network with defined VMs. If a pre-existing network must be changed, inspect its users and change it manually before proceeding.

When UFW is active, the bootstrap adds rules scoped to `virbr0` for DHCP, DNS, guest egress, Cilium VXLAN (UDP/8472), WireGuard (UDP/51871), Cilium health (TCP/4240), and Gateway API HTTP/HTTPS traffic to the reserved LoadBalancer range. It does not disable the firewall or open these services on the physical LAN.

Log out and back in after the script adds your account to the `libvirt` and `kvm` groups.

## 6. Verify the host

```bash
test -c /dev/kvm
findmnt --mountpoint /mnt/k8s-lab -o SOURCE,TARGET,FSTYPE,FSROOT,OPTIONS
lsattr -d /mnt/k8s-lab/images
systemctl is-active virtqemud.service virtnetworkd.service virtstoraged.service
systemctl is-enabled virtqemud.service virtnetworkd.service virtstoraged.service
virsh -c qemu:///system net-info default
virsh -c qemu:///system pool-info k8s-lab
kubectl version --client
helm version
podman version
```

Proceed to [VM and Kubespray preparation](vms-and-kubespray.md) only when the Btrfs subvolume, NOCOW VM image directory, libvirt network, storage pool and KVM device all pass.

## 7. Clean rebuild policy

No backup of the old VM disks, Kubernetes cluster or old database contents is required for this learning rebuild. Keep any personal files or uncommitted material that exists only on the old host separately. The GitHub rebuild branch is the source of truth for the infrastructure project.
