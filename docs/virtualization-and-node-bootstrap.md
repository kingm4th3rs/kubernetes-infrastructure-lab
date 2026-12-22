# Virtualization and Node Bootstrap

This guide records how the lab VMs were created and prepared before Kubespray installed Kubernetes. It is based on the repository configuration and the uploaded host command history. Passwords, private keys, tokens, populated Kubernetes Secrets, and other security material are intentionally excluded.

## 1. Host virtualization stack

The lab uses KVM for hardware-assisted virtualization, QEMU to run guests, and libvirt to manage VM domains, storage, and networking. The host setup installed the KVM/libvirt packages, Virt Manager, OVMF for UEFI guests, and the utilities used to create and inspect disk images and VMs:

- `virt-install` — define and import VM domains.
- `qemu-img` — create and inspect QCOW2 images.
- `cloud-localds` — create cloud-init seed ISOs.
- `virt-manager` — graphical VM management.
- `virsh` — command-line libvirt management.

The host enabled the libvirt service and added the local account to the `libvirt` and `kvm` groups.

~~~bash
kvm-ok
virsh version
systemctl is-active libvirtd
virsh -c qemu:///system list --all
~~~

## 2. Dedicated lab storage

A separate ext4 filesystem was mounted at `/mnt/k8s-lab` and configured persistently through `/etc/fstab`. The directory layout separated images, installer media, cloud-init data, backups, and automation:

~~~text
/mnt/k8s-lab/
├── images/
│   ├── base/
│   ├── control-plane/
│   └── workers/
├── iso/
├── cloud-init/
│   ├── k8s-worker-01/
│   └── k8s-worker-02/
├── backups/
└── automation/
    └── kubespray/
~~~

A libvirt directory storage pool named `k8s-lab` was configured to use `/mnt/k8s-lab/images` and was set to autostart.

~~~bash
findmnt /mnt/k8s-lab
virsh -c qemu:///system pool-list --all
virsh -c qemu:///system pool-info k8s-lab
~~~

## 3. Important: the libvirt connection URI

The host's default URI is `qemu:///session`, but the three Kubernetes VMs were created under `qemu:///system`.

These are separate libvirt connections. A plain `virsh list --all` checks the session connection and can return an empty list even while the system-managed VMs are running. The lab domains appear when the system URI is specified:

~~~bash
virsh uri
virsh -c qemu:///system list --all
~~~

Use `-c qemu:///system` for the lab VMs. The user's command history confirms all three domains were registered with the system connection.

## 4. VM design and IP plan

The node design uses one control-plane VM and two workers:

| VM | Kubernetes role | vCPU | RAM | Virtual disk | Address |
|---|---|---:|---:|---:|---|
| k8s-cp-01 | Control plane + etcd | 2 | 4 GiB | 40 GiB | 192.168.122.11 |
| k8s-worker-01 | Worker | 2 | 4 GiB | 40 GiB | 192.168.122.21 |
| k8s-worker-02 | Worker | 2 | 4 GiB | 40 GiB | 192.168.122.22 |

All three creation commands used host-passthrough CPU mode, UEFI boot, and virtio networking. The 40 GiB disks are guest-visible virtual capacities; QCOW2 physical host consumption can be lower.

The IP allocation convention reserves 192.168.122.11–20 for control-plane VMs and addresses from 192.168.122.21 upward for workers.

## 5. Create the control-plane VM manually

The control-plane VM was installed manually from the Ubuntu Server 24.04.5 live-server ISO.

The creation command configured:

| Setting | Value |
|---|---|
| Domain | `k8s-cp-01` |
| vCPU | 2 |
| RAM | 4096 MiB |
| Disk | 40 GiB QCOW2 volume |
| CPU mode | host-passthrough |
| Disk bus | virtio |
| Network | libvirt `default` network |
| NIC model | virtio |
| Firmware | UEFI |
| Installer | Ubuntu Server 24.04.5 ISO |

The disk was created in the `k8s-lab` libvirt pool, and `virt-install` booted it from the installer ISO. The OS was installed through the interactive Ubuntu Server installer.

This was a manual OS installation, not a cloud-image import.

## 6. Prepare one common Ubuntu image for workers

Both worker VMs used the same Ubuntu Noble cloud image, stored under:

~~~text
/mnt/k8s-lab/images/base/noble-server-cloudimg-amd64.img
~~~

The command history shows the image and its checksum file were downloaded, the checksum was verified, and the image was inspected with `qemu-img`.

Rather than copying the full base image twice, each worker received an independent QCOW2 overlay backed by the common base image. The creation pattern was:

~~~bash
qemu-img create \
  -f qcow2 \
  -F qcow2 \
  -b /mnt/k8s-lab/images/base/noble-server-cloudimg-amd64.img \
  /mnt/k8s-lab/images/workers/k8s-worker-01.qcow2 \
  40G
~~~

Worker 02 used the same command pattern with its own output file.

~~~text
noble-server-cloudimg-amd64.img (shared base)
          │
          ├── k8s-worker-01.qcow2 (private overlay)
          └── k8s-worker-02.qcow2 (private overlay)
~~~

The base image contains the common starting filesystem. Each overlay stores worker-specific changed blocks. The workers therefore share the base image but retain independent guest disk state.

The `40G` parameter configures virtual disk capacity. It does not mean that 40 GiB of host disk space is immediately occupied by every QCOW2 overlay.

~~~bash
qemu-img info --backing-chain \
  /mnt/k8s-lab/images/workers/k8s-worker-01.qcow2
~~~

## 7. Initialize workers with cloud-init

Each worker had an independent cloud-init directory containing user-data, meta-data, and a generated seed ISO:

~~~text
/mnt/k8s-lab/cloud-init/k8s-worker-01/
/mnt/k8s-lab/cloud-init/k8s-worker-02/
~~~

The metadata assigned each instance a distinct instance ID and hostname. The per-worker user-data supplied the instance initialization. The original files also contained access configuration, so their full contents are not published here.

The two configuration files were packaged into a seed ISO using `cloud-localds`. The recorded command pattern for Worker 01 was:

~~~bash
cloud-localds \
  /mnt/k8s-lab/cloud-init/k8s-worker-01/seed.iso \
  /mnt/k8s-lab/cloud-init/k8s-worker-01/user-data \
  /mnt/k8s-lab/cloud-init/k8s-worker-01/meta-data
~~~

Worker 02 had its own meta-data, user-data, and seed ISO.

This was the key to turning one common cloud image into two different VMs: the root image was shared as a template, while cloud-init supplied unique first-boot identity and configuration to each worker.

## 8. Import worker VMs

Both worker VMs were imported from their prepared QCOW2 overlay rather than installed from an ISO.

| Setting | Value |
|---|---|
| vCPU | 2 |
| RAM | 4096 MiB |
| Root disk | 40 GiB QCOW2 overlay |
| Cloud-init media | Per-worker seed ISO |
| CPU mode | host-passthrough |
| Disk bus | virtio |
| Network | libvirt `default` network |
| NIC model | virtio |
| Firmware | UEFI |
| VM creation method | `virt-install --import` |

The seed ISO was attached to the VM for cloud-init initialization at boot. The imported domains were named `k8s-worker-01` and `k8s-worker-02`.

## 9. Configure stable DHCP reservations

The VMs use libvirt's `default` NAT network. The host-side bridge is `virbr0`, and the guest subnet is `192.168.122.0/24`.

The host command history records DHCP reservations matching the VM network-interface MAC addresses to fixed addresses:

| VM | Reserved address |
|---|---|
| k8s-cp-01 | 192.168.122.11 |
| k8s-worker-01 | 192.168.122.21 |
| k8s-worker-02 | 192.168.122.22 |

This is a DHCP reservation approach. It is not an arbitrary changing lease: libvirt's DHCP service consistently offers the reserved address to the corresponding virtual NIC. The interface MAC addresses are omitted from this public guide.

Inspect the current network configuration:

~~~bash
virsh -c qemu:///system net-list --all
virsh -c qemu:///system net-dumpxml default
virsh -c qemu:///system net-dhcp-leases default

for vm in k8s-cp-01 k8s-worker-01 k8s-worker-02; do
  echo "========== $vm =========="
  virsh -c qemu:///system domiflist "$vm"
done
~~~

## 10. Prepare the Ubuntu nodes for Kubernetes

The host history shows that the same preparation steps were applied across the control-plane VM and both workers.

### 10.1 Inspect swap and host information

The node preparation sequence inspected OS version, kernel, architecture, memory, and swap state. Swap was checked with:

~~~bash
swapon --show
free -h
~~~

Swap configuration must be consistent with the Kubernetes and Kubespray configuration used for the deployment.

### 10.2 Load kernel modules

The following modules were configured to load persistently and loaded immediately:

- `overlay`
- `br_netfilter`

~~~bash
sudo modprobe overlay
sudo modprobe br_netfilter

lsmod | grep -E '^(overlay|br_netfilter)'
cat /etc/modules-load.d/k8s.conf
~~~

The overlay module supports filesystem layering for container images. The bridge netfilter module makes bridged network traffic available to the Linux netfilter hooks.

### 10.3 Configure networking sysctls

The history shows the following entries written to `/etc/sysctl.d/99-kubernetes-cri.conf`:

~~~ini
net.ipv4.ip_forward = 1
net.bridge.bridge-nf-call-iptables = 1
net.bridge.bridge-nf-call-ip6tables = 1
~~~

The settings were loaded using `sysctl --system` and checked:

~~~bash
sudo sysctl --system

sysctl net.ipv4.ip_forward
sysctl net.bridge.bridge-nf-call-iptables
sysctl net.bridge.bridge-nf-call-ip6tables
~~~

IPv4 forwarding allows the guest host to route IPv4 packets. The bridge netfilter settings allow bridged IPv4 and IPv6 traffic to traverse the relevant filtering hooks.

### 10.4 Install and configure containerd

Containerd was installed on all three nodes. The default containerd configuration was generated, then the systemd cgroup driver was enabled:

~~~bash
sudo mkdir -p /etc/containerd

containerd config default | \
  sudo tee /etc/containerd/config.toml > /dev/null

sudo sed -i \
  's/SystemdCgroup = false/SystemdCgroup = true/' \
  /etc/containerd/config.toml

sudo systemctl restart containerd
~~~

The systemd cgroup driver aligns containerd's cgroup resource management with the systemd-based host. The command history also shows verification of the CRI plugins and effective configuration after restart.

~~~bash
containerd --version
systemctl is-active containerd
sudo ctr plugins ls | grep -i cri
sudo containerd config dump | grep -i SystemdCgroup
~~~

The live Kubernetes node snapshot from 22 December 2026 reports containerd 2.3.8 on all three machines.

## 11. Prepare Kubespray and Ansible

Kubespray was cloned at tag `v2.32.0` under:

~~~text
/mnt/k8s-lab/automation/kubespray
~~~

A Python virtual environment was created for the Kubespray dependencies, and the packages in Kubespray's `requirements.txt` were installed.

The project inventory is maintained separately in this repository:

~~~text
inventory/k8s-lab/
├── inventory.ini
└── group_vars/
~~~

It describes the control-plane/etcd VM and the two workers. SSH reachability and Ansible privilege escalation were checked before running the cluster playbook.

~~~bash
ansible-inventory \
  -i inventory/k8s-lab/inventory.ini \
  --graph

ansible all \
  -i inventory/k8s-lab/inventory.ini \
  -m ping
~~~

The history also records pre-Kubespray VM snapshots. These snapshots provided recovery points before Kubernetes bootstrap changed the node operating systems.

The repository helper `scripts/deploy-cluster.sh` invokes Kubespray's `cluster.yml` playbook using the lab inventory. See [Lab environment](environment.md) for the original Calico bootstrap variables and their difference from the current Cilium networking state.

## 12. Historical creation values and current guest state

The vCPU, RAM, and disk capacities above come from the original `virt-install` and `qemu-img` commands in the uploaded history. The current libvirt domain definitions should still be checked through `qemu:///system` before assuming no later resizing or hardware edits were made.

The captured Kubernetes node state reports:

| Node | Address | Guest OS | Kernel | Kubernetes | Runtime |
|---|---|---|---|---|---|
| k8s-cp-01 | 192.168.122.11 | Ubuntu 24.04.5 LTS | 6.8.0-155-generic | v1.36.4 | containerd 2.3.8 |
| k8s-worker-01 | 192.168.122.21 | Ubuntu 24.04.5 LTS | 6.8.0-155-generic | v1.36.4 | containerd 2.3.8 |
| k8s-worker-02 | 192.168.122.22 | Ubuntu 24.04.5 LTS | 6.8.0-155-generic | v1.36.4 | containerd 2.3.8 |

This table represents guest/Kubernetes state, not a replacement for inspecting the current VM definitions.
