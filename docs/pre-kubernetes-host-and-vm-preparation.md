# Before Kubernetes: Host, Virtual Machines, and Node Preparation

This guide records the preparation work completed before the first Kubespray Kubernetes installation in this homelab. It follows the actual sequence from the Ubuntu host through KVM/libvirt, VM creation, cloud-init, Ubuntu node preparation, Kubespray setup, and the final checks immediately before running the Kubernetes cluster playbook.

For the detailed VM and guest record, see [Virtualization and node bootstrap](virtualization-and-node-bootstrap.md). For the actual Kubernetes installation and the later Calico-to-Cilium migration, see [Kubespray and Kubernetes deployment](kubespray-and-kubernetes-deployment.md).

> Historical details are evidence-based. Some exact interactive installer choices, complete original virt-install command lines, guest network configuration, and the original Ansible error output were not retained. The guide distinguishes the verified resulting configuration from details that are not remembered.
>
> **Historical procedure only:** the manual control-plane installation below describes the old build. Do not repeat that mixed provisioning method for a fresh rebuild. The new Omarchy rebuild creates all three guests from the same SHA-256-pinned Ubuntu Noble cloud image and initializes each one with its own cloud-init seed. Start a new build with [REBUILD.md](../REBUILD.md).

## 1. Host and virtualization environment

The lab runs on an Ubuntu laptop using hardware-assisted virtualization.

| Item | Captured value |
|---|---|
| CPU | Intel Core i7-9750H, 6 cores / 12 threads |
| Memory | Approximately 24 GiB |
| Hypervisor | KVM |
| VM process | QEMU |
| VM management | libvirt |
| Libvirt version | 10.0.0 |
| QEMU version | 8.2.2 |
| Firmware | OVMF / UEFI |
| Dedicated lab filesystem | ext4 at /mnt/k8s-lab |
| Filesystem device | /dev/nvme0n1p5 |
| Filesystem capacity | Approximately 173 GiB |

The VM allocations are 2 vCPU and 4 GiB RAM per guest. Together, the three VMs are configured with 6 vCPUs and 12 GiB of memory. These are allocations from a finite host; they do not guarantee that the host can run arbitrary workloads without contention.

The host-side tools used by the lab include KVM, QEMU, libvirt, Virt Manager, OVMF, virt-install, qemu-img, cloud-localds, and virsh. The local account was added to the libvirt and kvm groups, and the libvirt service was enabled.

~~~bash
# Check hardware virtualization and host resources
kvm-ok
lscpu
free -h

# Check QEMU and libvirt
virsh version
systemctl is-active libvirtd
virt-install --version
qemu-img --version
cloud-localds --version

# Confirm the dedicated filesystem is mounted
findmnt /mnt/k8s-lab
df -hT /mnt/k8s-lab
lsblk -f
~~~

The lab uses a dedicated filesystem so VM images, installer media, cloud-init files, backups, and automation are kept together and separate from the host root filesystem. Before creating VMs, verify that the filesystem is actually mounted and has sufficient free capacity.

## 2. Use the system libvirt connection

The host's default libvirt URI reports as qemu:///session, but the Kubernetes VM domains were created under qemu:///system. These are separate libvirt connections.

A plain virsh list --all may show no lab VMs when it queries the session connection. Use the system URI for all lab VM and network operations:

~~~bash
virsh uri
virsh -c qemu:///system list --all
~~~

The directory storage pool named k8s-lab uses /mnt/k8s-lab/images and is configured to autostart.

~~~bash
virsh -c qemu:///system pool-list --all
virsh -c qemu:///system pool-info k8s-lab
virsh -c qemu:///system pool-dumpxml k8s-lab
~~~

## 3. VM topology and IP plan

The initial design uses one control-plane/etcd VM and two workers:

| VM | Intended role | vCPU | RAM | Initial system disk | Reserved address |
|---|---|---:|---:|---:|---|
| k8s-cp-01 | Control plane and etcd | 2 | 4 GiB | 40 GiB | 192.168.122.11 |
| k8s-worker-01 | Worker | 2 | 4 GiB | 40 GiB | 192.168.122.21 |
| k8s-worker-02 | Worker | 2 | 4 GiB | 40 GiB | 192.168.122.22 |

Common virtual hardware settings:

- CPU mode: host-passthrough.
- Firmware: UEFI using OVMF.
- Disk bus: virtio.
- NIC model: virtio.
- Network: libvirt default NAT network.
- Initial guest system disk: 40 GiB virtual capacity.
- Guest OS: Ubuntu Server 24.04.5 LTS.

This is a single-control-plane design. It is appropriate for a resource-constrained learning lab, but it does not provide Kubernetes API server or etcd high availability.

The address convention reserves 192.168.122.11–20 for control-plane nodes and allocates worker addresses from 192.168.122.21 upward.

## 4. Create the control-plane VM manually

The control-plane VM was installed manually from the Ubuntu Server 24.04.5 installer ISO. It was not imported from the worker cloud image.

| Property | Value |
|---|---|
| Domain | k8s-cp-01 |
| Installer | Ubuntu Server 24.04.5 ISO |
| vCPU | 2 |
| RAM | 4096 MiB |
| System disk | 40 GiB QCOW2 |
| CPU mode | host-passthrough |
| Firmware | UEFI / OVMF |
| Disk bus | virtio |
| NIC | virtio |
| Network | libvirt default NAT |

The OS was installed through the interactive Ubuntu Server installer. The VM settings and resulting guest state are known, but every interactive installer choice and the exact original virt-install command were not preserved. This document therefore does not present an invented command as a verbatim historical transcript.

The required end state was a bootable Ubuntu guest reachable through the libvirt network and manageable over SSH.

## 5. Prepare one common cloud image for the workers

Both worker VMs were created from the same Ubuntu Noble cloud image:

<code>/mnt/k8s-lab/images/base/noble-server-cloudimg-amd64.img</code>

The history records downloading the image and checksum file, verifying the checksum, and inspecting the image with qemu-img.

Each worker received its own QCOW2 copy-on-write overlay:

~~~text
noble-server-cloudimg-amd64.img
             |
             +-- k8s-worker-01.qcow2
             |
             +-- k8s-worker-02.qcow2
~~~

The base image provides the shared starting filesystem. Each overlay stores that VM's own changes. The workers therefore share a template but not a writable root disk.

Recorded Worker 01 command pattern:

~~~bash
qemu-img create \
  -f qcow2 \
  -F qcow2 \
  -b /mnt/k8s-lab/images/base/noble-server-cloudimg-amd64.img \
  /mnt/k8s-lab/images/workers/k8s-worker-01.qcow2 \
  40G
~~~

Worker 02 used the same pattern with its own output file.

The 40G argument defines virtual capacity; it does not mean the host immediately reserves 40 GiB of physical storage for each sparse overlay.

~~~bash
qemu-img info --backing-chain \
  /mnt/k8s-lab/images/workers/k8s-worker-01.qcow2
~~~

Do not move or rename the shared base image without updating the backing-file paths used by the overlays.

## 6. Initialize workers with cloud-init

Each worker has its own cloud-init directory:

~~~text
/mnt/k8s-lab/cloud-init/k8s-worker-01/
/mnt/k8s-lab/cloud-init/k8s-worker-02/
~~~

Each directory contains user-data, meta-data, and a generated seed ISO. The metadata assigns a distinct instance identity and hostname; the user-data contains the worker's first-boot initialization.

Recorded Worker 01 seed-generation command:

~~~bash
cloud-localds \
  /mnt/k8s-lab/cloud-init/k8s-worker-01/seed.iso \
  /mnt/k8s-lab/cloud-init/k8s-worker-01/user-data \
  /mnt/k8s-lab/cloud-init/k8s-worker-01/meta-data
~~~

Worker 02 has its own files and seed ISO. Its instance identity must not be copied from Worker 01.

The original user-data is not published here because cloud-init files can contain account configuration, SSH access settings, and sensitive bootstrap information. Do not put real passwords, private keys, or credentials into Git.

After boot, check cloud-init from inside a guest:

~~~bash
cloud-init status --long
sudo journalctl -u cloud-init -u cloud-config -u cloud-final --no-pager
~~~

The worker domains were imported from their overlays using virt-install --import. Each VM received its own cloud-init seed ISO as virtual CD-ROM media. The imported guest configuration matches the compute and device settings in the VM topology table.

## 7. Configure the libvirt NAT network and DHCP reservations

The guests use libvirt's default NAT network. The host bridge is virbr0 at 192.168.122.1/24, and the guest subnet is 192.168.122.0/24.

The host command history records DHCP reservations matching each virtual NIC's MAC address to a stable IPv4 address:

| VM | Reserved address |
|---|---|
| k8s-cp-01 | 192.168.122.11 |
| k8s-worker-01 | 192.168.122.21 |
| k8s-worker-02 | 192.168.122.22 |

This is a libvirt DHCP reservation, not an address that changes arbitrarily with each lease. MAC addresses are omitted from this public guide.

~~~bash
virsh -c qemu:///system net-list --all
virsh -c qemu:///system net-dumpxml default
virsh -c qemu:///system net-dhcp-leases default

for vm in k8s-cp-01 k8s-worker-01 k8s-worker-02; do
  echo "========== $vm NIC =========="
  virsh -c qemu:///system domiflist "$vm"
done
~~~

The network topology is:

~~~text
Ubuntu host
  |
  +-- libvirt default NAT
        |
        +-- virbr0: 192.168.122.1/24
        |
        +-- k8s-cp-01:      192.168.122.11
        +-- k8s-worker-01:  192.168.122.21
        +-- k8s-worker-02:  192.168.122.22
~~~

## 8. Prepare Ubuntu on all three guests

The control-plane VM and both workers received the same pre-Kubernetes OS preparation steps.

### 8.1 Confirm operating system, hostname, addresses, and resources

~~~bash
hostnamectl
hostname -f
cat /etc/os-release
uname -r
uname -m
ip -br address
ip route
free -h
~~~

Expected hostnames are k8s-cp-01, k8s-worker-01, and k8s-worker-02. The captured guest OS is Ubuntu Server 24.04.5 LTS.

### 8.2 Check swap

Swap was checked during node preparation. The 22 December 2026 snapshot showed no active swap on any guest:

~~~bash
swapon --show
free -h
~~~

The exact historical method used to make swap disabled persistently is not preserved. On a fresh installation, check both active swap and persistent swap configuration before running Kubespray. An empty swapon listing alone does not prove swap will remain disabled after reboot.

### 8.3 Load kernel modules

The following modules were configured to load persistently and loaded immediately:

- overlay
- br_netfilter

The persistent file is:

<code>/etc/modules-load.d/k8s.conf</code>

~~~bash
sudo modprobe overlay
sudo modprobe br_netfilter

lsmod | grep -E '^(overlay|br_netfilter)'
cat /etc/modules-load.d/k8s.conf
~~~

Overlay supports layered container filesystems. br_netfilter allows bridged network traffic to pass through the relevant Linux netfilter hooks.

### 8.4 Configure networking sysctls

The history records the following values in:

<code>/etc/sysctl.d/99-kubernetes-cri.conf</code>

~~~ini
net.ipv4.ip_forward = 1
net.bridge.bridge-nf-call-iptables = 1
net.bridge.bridge-nf-call-ip6tables = 1
~~~

Apply and verify:

~~~bash
sudo sysctl --system

sysctl net.ipv4.ip_forward
sysctl net.bridge.bridge-nf-call-iptables
sysctl net.bridge.bridge-nf-call-ip6tables
~~~

These settings enable IPv4 forwarding and make bridged IPv4/IPv6 traffic available to filtering hooks used by common Kubernetes networking implementations.

### 8.5 SSH, privilege escalation, and firewall observations

The Kubespray inventory uses the ubuntu SSH account and privilege escalation. Verify SSH access from the host and Ansible become before starting the cluster playbook.

The current snapshot reported UFW inactive on all three guests. This is an observed state, not proof of the exact historical command used to change firewall settings. Do not disable a firewall blindly on another environment; review the required network ports and security policy.

## 9. Prepare Kubespray and Ansible on the host

Kubespray is run from the host, not installed as a component inside each guest.

The checkout path is:

<code>/mnt/k8s-lab/automation/kubespray</code>

The pinned tag is:

<code>v2.32.0</code>

A dedicated Python virtual environment is stored at:

<code>/mnt/k8s-lab/automation/kubespray-venv</code>

Recorded versions:

| Component | Version |
|---|---|
| Python | 3.12.3 |
| Ansible package | 12.3.0 |
| Ansible Core | 2.19.15 |
| Kubespray | v2.32.0 |

The virtual environment keeps Kubespray's Ansible/Python dependencies separate from system Python packages.

~~~bash
source /mnt/k8s-lab/automation/kubespray-venv/bin/activate
cd /mnt/k8s-lab/automation/kubespray

python --version
ansible --version
ansible-playbook --version
git describe --tags --always --dirty
~~~

To prepare a new checkout's dependencies:

~~~bash
python -m pip install --upgrade pip
python -m pip install -r requirements.txt
~~~

Record the selected Kubespray tag and the installed Python package versions when repeating the process.

## 10. Review the Ansible inventory

The lab inventory is version-controlled in:

<code>inventory/k8s-lab/</code>

It defines one control-plane/etcd VM and two worker VMs. Ansible connects using the ubuntu account and privilege escalation.

The initial inventory selected Calico and IPVS:

~~~yaml
kube_network_plugin: calico
kube_proxy_mode: ipvs
kube_service_addresses: 10.233.0.0/18
kube_pods_subnet: 10.233.64.0/18
kube_network_node_prefix: 24
~~~

These were the original Calico bootstrap settings. The new rebuild inventory instead selects Cilium, uses the `10.234.0.0/16` Pod pool, and enables kube-proxy replacement. See [REBUILD.md](../REBUILD.md) for the fresh-cluster target; this historical preparation record is not itself the new build procedure.

The initial Kubespray add-on configuration deliberately disabled Helm, Metrics Server, Local Path Provisioner, Local Volume Provisioner, cert-manager, MetalLB, Argo CD, and kube-vip. These components were treated as separate platform tasks after initial Kubernetes bootstrap.

Review the inventory graph and full resolved variables:

~~~bash
cd /mnt/k8s-lab/kubernetes-infrastructure-lab

ansible-inventory \
  -i inventory/k8s-lab/inventory.ini \
  --graph

ansible-inventory \
  -i inventory/k8s-lab/inventory.ini \
  --list
~~~

## 11. Validate SSH and Ansible before deployment

From the host, check that all three VM addresses respond:

~~~bash
ping -c 3 192.168.122.11
ping -c 3 192.168.122.21
ping -c 3 192.168.122.22
~~~

Then activate the Kubespray environment and verify every inventory host:

~~~bash
source /mnt/k8s-lab/automation/kubespray-venv/bin/activate
cd /mnt/k8s-lab/kubernetes-infrastructure-lab

ansible all \
  -i inventory/k8s-lab/inventory.ini \
  -m ping

ansible all \
  -i inventory/k8s-lab/inventory.ini \
  -b -m command \
  -a 'hostnamectl --static'
~~~

The Ansible ping module is not an ICMP ping. It checks SSH connectivity and remote Python module execution. The second command checks the inventory hostnames with privilege escalation.

A successful Ansible ping does not prove that Kubernetes ports, CNI routing, DNS, storage, or the container runtime are ready. Those are checked during and after the Kubespray installation.

## 12. Recovery point before Kubernetes installation

A VM snapshot stage named:

<code>pre-kubespray</code>

was created before the first Kubernetes installation.

Other later backup stages include:

- post-containerd-2.3.8-linstor-drbd
- post-calico-setup-metrics-server-tls
- pre-cilium-migration-20261217

These are recovery points, not proof that a VM was restored. The user confirmed that **no snapshot was restored during the initial Kubespray installation**.

Before creating or restoring a snapshot on another environment, check its domain XML, virtual disk backing chains, and snapshot metadata. Do not infer a restore workflow from the existence of a backup directory.

## 13. Additional disks were a later storage stage

The initial VM design table describes each VM's 40 GiB system disk. The current worker guests also have auxiliary storage devices:

| Worker device | Capacity | Current LVM use |
|---|---:|---|
| vda | 40 GiB | Ubuntu system disk |
| vdb | 30 GiB | vdb1 in an empty openebs-vg |
| vdc | 20 GiB | Whole disk PV in linstor_vg |

These additional disks belong to later storage preparation. They are not prerequisites for the initial Kubernetes control plane or worker installation.

On each worker, vdb1 belongs to a separate 30 GiB openebs-vg with zero logical volumes and all space free. It remains from the earlier OpenEBS LVM experiment. The 20 GiB vdc backs the active linstor_vg thin pool. The control-plane guest does not participate in either storage pool.

The exact LINSTOR/Piraeus disk, volume group, and DRBD design is documented in [Persistent storage with Piraeus, LINSTOR, and DRBD](persistent-storage-piraeus-linstor-drbd.md).

## 14. Final pre-install checklist

At the end of this guide, Kubernetes has not yet been installed by the cluster playbook.

| Area | Expected state |
|---|---|
| KVM / QEMU / libvirt | Working on the Ubuntu host |
| Lab storage | /mnt/k8s-lab mounted and has enough free space |
| Libvirt URI | Lab VMs visible through qemu:///system |
| Libvirt network | Default NAT and DHCP reservations active |
| Control-plane VM | Ubuntu Server guest running and reachable |
| Worker VMs | Two independent cloud-image guests running |
| VM addresses | .11, .21, and .22 in 192.168.122.0/24 |
| SSH | Host can connect to every guest |
| Guest OS | Ubuntu 24.04.x on all nodes |
| Kernel modules | overlay and br_netfilter loaded persistently |
| Sysctls | IPv4 forwarding and bridge netfilter settings applied |
| Swap | No active swap; persistent setting reviewed |
| Ansible | Can execute against every guest and use become |
| Kubespray | Checkout pinned to v2.32.0 |
| Python environment | Dedicated venv active with required packages |
| Inventory | Control-plane/etcd and both workers resolve correctly |
| Recovery | pre-kubespray snapshot exists |
| Initial CNI | Calico selected in the original bootstrap inventory |

A compact final check:

~~~bash
# Libvirt resources
virsh -c qemu:///system list --all
virsh -c qemu:///system net-list --all
virsh -c qemu:///system pool-list --all

# Ansible inventory and access
ansible-inventory -i inventory/k8s-lab/inventory.ini --graph
ansible all -i inventory/k8s-lab/inventory.ini -m ping

# Guest preconditions
ansible all -i inventory/k8s-lab/inventory.ini -b -m shell \
  -a 'hostnamectl --static; swapon --show; sysctl net.ipv4.ip_forward'
~~~

## 15. Hand-off to Kubespray

The first Kubernetes installation used Kubespray's cluster.yml playbook with the project inventory. The user ran the original command manually; the repository helper scripts/deploy-cluster.sh was not used for the first successful installation.

The deployment required multiple playbook runs before success. The user remembers errors but not the exact messages or task-level fixes. The snapshots were available as recovery points, but no snapshot was restored during that initial installation.

Kubespray installed and configured containerd as part of its deployment. The current cluster uses containerd 2.3.8. The effective SystemdCgroup = true setting was verified later; whether it was manually edited after Kubespray installed containerd is uncertain.

For the cluster.yml command, playbook phases, Calico bootstrap, verification, and migration history, continue with [Kubespray and Kubernetes deployment](kubespray-and-kubernetes-deployment.md). This guide intentionally stops before running that playbook.
