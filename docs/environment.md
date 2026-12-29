# Lab Environment

This document records how the lab machines were provisioned and what was running in the Kubernetes cluster in the snapshot captured on 22 December 2026. It is historical runtime evidence, not the new desired-state rebuild profile. Start the Omarchy-first, Cilium-first rebuild with [REBUILD.md](../REBUILD.md) and the [version matrix](rebuild/version-matrix.md). The 22 December runtime details remain historical evidence, not a snapshot of the Omarchy target host.

## 1. Host and virtualization

The Kubernetes nodes run as Ubuntu virtual machines on a local KVM/QEMU host managed by libvirt.

| Layer | Configuration |
|---|---|
| Hypervisor | KVM |
| Virtual machine monitor | QEMU |
| VM management | libvirt |
| Guest operating system | Ubuntu Server 24.04.5 LTS |
| Guest network | libvirt NAT |
| Guest network CIDR | 192.168.122.0/24 |
| Host bridge | virbr0 |
| Host bridge address | 192.168.122.1/24 |

### 1.1 VM provisioning approach

The VM build used one common Ubuntu base image for the workers, but the initial OS provisioning process differed by node role:

1. The control-plane VM OS was installed manually from the Ubuntu Server 24.04.5 live-server ISO.
2. Worker VMs were created as QCOW2 overlays backed by the same Ubuntu Noble cloud image and initialized with a separate cloud-init seed ISO for each worker.

This section records the previous build only: a manually bootstrapped control-plane machine and two cloud-image workers. The seed ISOs supplied per-instance cloud-init metadata and user-data for those workers.

> **New rebuild requirement:** do not repeat that mixed provisioning model. The Omarchy rebuild creates **all three** VMs from one SHA-256-pinned Ubuntu Noble cloud image. Each VM gets its own root-disk overlay, hostname, instance ID, and NoCloud seed ISO. Cloud-init performs first-boot guest configuration on the control plane as well as both workers. See [the current VM and Kubespray rebuild guide](rebuild/vms-and-kubespray.md).

The historical sequence is documented step by step in [Virtualization and node bootstrap](virtualization-and-node-bootstrap.md).

### 1.2 IP allocation convention

The lab reserves IP ranges by node role:

| Reserved addresses | Intended role |
|---|---|
| 192.168.122.11–20 | Control-plane VMs |
| 192.168.122.21 onward | Worker VMs |

The current cluster uses:

| Hostname | Kubernetes role | Internal IP |
|---|---|---|
| k8s-cp-01 | Control plane + etcd | 192.168.122.11 |
| k8s-worker-01 | Worker | 192.168.122.21 |
| k8s-worker-02 | Worker | 192.168.122.22 |

### 1.3 VM resource allocation from the creation history

The host command history records the original virtual hardware allocation:

| VM | vCPU | Memory | Original system disk capacity |
|---|---:|---:|---:|
| k8s-cp-01 | 2 | 4096 MiB (4 GiB) | 40 GiB |
| k8s-worker-01 | 2 | 4096 MiB (4 GiB) | 40 GiB |
| k8s-worker-02 | 2 | 4096 MiB (4 GiB) | 40 GiB |

All three original definitions used host-passthrough CPU mode, UEFI boot, and virtio network interfaces. The control-plane disk was created as a QCOW2 volume. Each worker initially used a QCOW2 overlay backed by the common Ubuntu cloud image. These are historical creation values, not a complete inventory of the disks currently attached to each VM. QCOW2 physical host-space consumption can be lower than its virtual capacity.

### 1.4 Current libvirt domain and disk snapshot (22 December 2026)

A live inspection through qemu:///system confirmed that all three domains were running and persistent. Each currently has 2 vCPUs and a maximum memory allocation of 4,194,304 KiB (4 GiB). Libvirt reports autostart as disabled for all three domains.

| VM | State | vCPU | Maximum memory | Persistent | Autostart |
|---|---|---:|---:|---|---|
| k8s-cp-01 | running | 2 | 4 GiB | yes | disabled |
| k8s-worker-01 | running | 2 | 4 GiB | yes | disabled |
| k8s-worker-02 | running | 2 | 4 GiB | yes | disabled |

The current disk attachments reported by virsh domblklist --details are:

| VM | Target | Device | Attached source |
|---|---|---|---|
| k8s-cp-01 | vda | disk | /mnt/k8s-lab/backups/snapshots/post-containerd-2.3.8-linstor-drbd/k8s-cp-01-vda.qcow2 |
| k8s-cp-01 | sda | cdrom | No media source shown |
| k8s-worker-01 | vda | disk | /mnt/k8s-lab/backups/snapshots/post-containerd-2.3.8-linstor-drbd/k8s-worker-01-vda.qcow2 |
| k8s-worker-01 | vdb | disk | /mnt/k8s-lab/backups/snapshots/post-containerd-2.3.8-linstor-drbd/k8s-worker-01-vdb.qcow2 |
| k8s-worker-01 | vdc | disk | /mnt/k8s-lab/backups/snapshots/post-containerd-2.3.8-linstor-drbd/k8s-worker-01-vdc.qcow2 |
| k8s-worker-01 | sda | cdrom | /mnt/k8s-lab/cloud-init/k8s-worker-01/seed.iso |
| k8s-worker-02 | vda | disk | /mnt/k8s-lab/backups/snapshots/post-containerd-2.3.8-linstor-drbd/k8s-worker-02-vda.qcow2 |
| k8s-worker-02 | vdb | disk | /mnt/k8s-lab/backups/snapshots/post-containerd-2.3.8-linstor-drbd/k8s-worker-02-vdb.qcow2 |
| k8s-worker-02 | vdc | disk | /mnt/k8s-lab/backups/snapshots/post-containerd-2.3.8-linstor-drbd/k8s-worker-02-vdc.qcow2 |
| k8s-worker-02 | sda | cdrom | /mnt/k8s-lab/cloud-init/k8s-worker-02/seed.iso |

All three vda sources, and the additional worker vdb/vdc sources, are currently attached from the directory named backups/snapshots/post-containerd-2.3.8-linstor-drbd. The worker seed ISOs remain attached as virtual CD-ROM devices; the control-plane CD-ROM has no media source in this capture.

Guest-side inspection over SSH on both workers confirmed the virtual disk layout:

| Guest device | Worker 01 | Worker 02 | Observed guest use |
|---|---:|---:|---|
| vda | 40 GiB | 40 GiB | Ubuntu system disk; roughly 39 GiB ext4 root partition, 106 MiB EFI partition, and 913 MiB ext4 /boot partition |
| vdb | 30 GiB | 30 GiB | 30 GiB partition (vdb1), an LVM physical volume assigned to the separate <code>openebs-vg</code> |
| vdc | 20 GiB | 20 GiB | Whole disk is an LVM physical volume assigned to <code>linstor_vg</code>; no partition table was shown |

LVM inspection with <code>pvs</code>, <code>vgs</code>, and <code>lvs</code> established the exact mapping on both workers:

| Worker | Physical volume | Volume group | PV size | Free in VG | Logical-volume count reported by vgs |
|---|---|---|---:|---:|---:|
| worker-01 | <code>/dev/vdc</code> | <code>linstor_vg</code> | 20 GiB | 4 GiB | 12 |
| worker-01 | <code>/dev/vdb1</code> | <code>openebs-vg</code> | 30 GiB | 30 GiB | 0 |
| worker-02 | <code>/dev/vdc</code> | <code>linstor_vg</code> | 20 GiB | 4 GiB | 12 |
| worker-02 | <code>/dev/vdb1</code> | <code>openebs-vg</code> | 30 GiB | 30 GiB | 0 |

The active LINSTOR volume group is backed only by <code>/dev/vdc</code> on each worker. Its <code>thinpool</code> data logical volume is 15.96 GiB, and approximately 4 GiB remains free in the volume group. Each worker has two 5 GiB and nine 2 GiB thin-provisioned PVC logical volumes (28 GiB aggregate virtual size). Their aggregate virtual size exceeds the thin-pool data capacity because the volumes are thin-provisioned; this does not mean 28 GiB of physical data is currently stored.

The 30 GiB <code>/dev/vdb1</code> partition belongs to a separate <code>openebs-vg</code>. That group contains zero logical volumes and has all 30 GiB free on both workers. It is a retained LVM configuration from the earlier OpenEBS experiment, not an active OpenEBS installation. OpenEBS pods, its StorageClass, and operator components were removed; the underlying PV signature and empty volume group were not removed.

The control-plane VM uses a separate Ubuntu LVM layout: <code>/dev/vda3</code> is the sole physical volume in <code>ubuntu-vg</code> (36.95 GiB). The group contains <code>ubuntu-lv</code> (30.47 GiB) and has 6.47 GiB free. Its disk also contains a 1 GiB EFI partition and a 2 GiB ext4 <code>/boot</code> partition. No LINSTOR or OpenEBS volume group was reported on the control-plane node.

virsh domblklist reports attachment paths, not guest-visible sizes or QCOW2 backing relationships. Use qemu-img info --backing-chain IMAGE_PATH or virsh domblkinfo DOMAIN TARGET to inspect hypervisor-side image metadata. Use lsblk and LVM inspection commands inside each guest to inspect the guest-side storage stack.

### 1.5 Libvirt connection: session versus system

The host's default URI is qemu:///session, but the Kubernetes VMs are registered under qemu:///system. These are separate libvirt connections. A plain virsh list --all queries the session connection and can return no lab domains even while the system-managed VMs are running.

Use the explicit system connection for VM management and inspection:

~~~bash
virsh uri
virsh -c qemu:///system list --all
~~~

To refresh the current resource and disk snapshot:

~~~bash
for vm in k8s-cp-01 k8s-worker-01 k8s-worker-02; do
  echo "========== $vm =========="
  virsh -c qemu:///system dominfo "$vm"
  virsh -c qemu:///system domblklist "$vm" --details
  virsh -c qemu:///system domiflist "$vm"
done
~~~

The VM creation and node preparation sequence—including the common worker cloud image, cloud-init seed images, and libvirt system connection—is documented in [Virtualization and node bootstrap](virtualization-and-node-bootstrap.md).

## 2. Kubernetes node topology

The captured cluster reports Kubernetes v1.36.4 on all nodes.

| Node | Status | Role | OS | Kernel | Runtime |
|---|---|---|---|---|---|
| k8s-cp-01 | Ready | control-plane | Ubuntu 24.04.5 | 6.8.0-155-generic | containerd 2.3.8 |
| k8s-worker-01 | Ready | worker | Ubuntu 24.04.5 | 6.8.0-155-generic | containerd 2.3.8 |
| k8s-worker-02 | Ready | worker | Ubuntu 24.04.5 | 6.8.0-155-generic | containerd 2.3.8 |

There is one control-plane node and one etcd member. This is a single-control-plane cluster: worker redundancy does not make the Kubernetes API server or etcd highly available.

## 3. Kubernetes and provisioning versions

| Component | Captured value |
|---|---|
| kubectl client | v1.36.4 |
| Kubernetes API server | v1.36.4 |
| Kustomize | v5.8.1 |
| Kubespray | v2.32.0 (repository environment record) |
| Container runtime | containerd 2.3.8 |
| Guest OS | Ubuntu 24.04.5 LTS |
| Guest kernel | 6.8.0-155-generic |

Kubespray and Ansible are used to configure the machines and install Kubernetes. The initial deployment, inventory design, version selection, and CNI transition are covered in [Kubespray and Kubernetes deployment](kubespray-and-kubernetes-deployment.md). The repository contains:

- <code>inventory/k8s-lab/inventory.ini</code> — node inventory and SSH user.
- <code>inventory/k8s-lab/group_vars/</code> — Kubernetes and networking variables.
- <code>scripts/deploy-cluster.sh</code> — runs the Kubespray cluster playbook.
- <code>scripts/verify-cluster.sh</code> — performs post-deployment checks.

The inventory defines <code>k8s-cp-01</code> as both control-plane and etcd, with <code>k8s-worker-01</code> and <code>k8s-worker-02</code> as workers. Ansible connects as <code>ubuntu</code> and uses privilege escalation.

## 4. Cluster networking

### 4.1 Service network

The service CIDR configured in the Kubespray inventory is:

- Service CIDR: <code>10.233.0.0/18</code>

This range is used for Kubernetes ClusterIP services. It is distinct from the pod network and the VM network.

### 4.2 Original Calico configuration

The original Kubespray group variables record:

- Pod subnet: <code>10.233.64.0/18</code>
- Per-node allocation prefix: <code>/24</code>
- kube-proxy mode: <code>ipvs</code>
- CNI selection: <code>calico</code>

Calico was installed through Kubespray and used for the first application benchmark campaign. Those results are archived under the employee benchmark project.

### 4.3 Current Cilium configuration

The cluster was later migrated from Calico to Cilium. The live Cilium Helm release is version 1.20.2.

The captured live configuration uses:

| Setting | Current value |
|---|---|
| Cilium version | 1.20.2 |
| Helm chart | cilium 1.20.2 |
| Routing mode | tunnel |
| Tunnel protocol | VXLAN |
| IPAM mode | cluster-pool |
| Pod CIDR pool | 10.234.0.0/16 |
| Per-node allocation | /24 |
| kube-proxy replacement | enabled |

The pod IPs in the captured output (including 10.234.0.x and 10.234.2.x) match the previous runtime Cilium pool. The old Calico subnet is retained in the historical Calico variables file; the new rebuild inventory explicitly uses the Cilium pool. The datapath, IPAM design, migration history, and Hubble setup are explained in [Cilium, eBPF, VXLAN, and Hubble](cilium-networking-and-hubble.md).

Cilium kube-proxy replacement handles Kubernetes service forwarding through Cilium's eBPF datapath. Consequently, the old <code>kube_proxy_mode: ipvs</code> inventory value is not evidence that kube-proxy is currently running.

**Important rebuild warning:** some older database manifests still contain Calico-era pod CIDR allow-lists. The Patroni configuration, for example, includes PostgreSQL host rules for <code>10.233.64.0/18</code>. Reconcile those rules with the new Cilium pool (<code>10.234.0.0/16</code>) before restoring Patroni or deploying from those manifests.

### 4.4 Hubble

Hubble is enabled in the current Cilium installation. The captured pod list showed:

- Cilium agents on all three nodes.
- Hubble Relay running.
- Hubble UI running with both containers ready.

Hubble provides visibility into network flows observed by Cilium. It helps inspect source and destination endpoints, service communication, and dropped/forwarded traffic.

For benchmark runs, Hubble was temporarily disabled to reduce observability overhead; it was enabled again after the tests. The test reports therefore need to be read with this procedure in mind.

## 5. Installed platform components

The following Helm releases were reported deployed in the 22 December 2026 snapshot:

| Release | Namespace | Chart | Chart version | App version |
|---|---|---|---|---|
| cilium | kube-system | cilium | 1.20.2 | 1.20.2 |
| employee-management | employee-benchmark | employee-management | 1.0.0 | 1.0.0 |
| kubelet-csr-approver | kube-system | kubelet-csr-approver | 1.1.0 | v1.1.0 |
| linstor-cluster | piraeus-datastore | linstor-cluster | 1.3.2 | v2.10.0 |
| metrics-server | kube-system | metrics-server | 3.14.0 | 0.9.0 |
| piraeus-operator | piraeus-datastore | piraeus | 2.12.1 | v2.12.1 |
| redis-ha | databases | redis | 28.3.17 | 8.10.3 |

This is a dated live snapshot, not a declaration that versions will remain unchanged.

### 5.1 Metrics Server

Metrics Server is installed in <code>kube-system</code>. Its APIService was verified available, and <code>kubectl top nodes</code> returned CPU and memory usage.

Metrics Server exposes recent resource metrics to Kubernetes consumers. It is not a long-term metrics database or a replacement for a monitoring stack such as Prometheus.

## 6. Persistent storage

For the full storage architecture—including worker disk layout, Piraeus components, LINSTOR CSI provisioning, DRBD replication, LVM thin-pool capacity, and safe troubleshooting commands—see [Persistent storage with Piraeus, LINSTOR, and DRBD](persistent-storage-piraeus-linstor-drbd.md).

The active StorageClass is <code>linstor-replicated</code>.

| Property | Value |
|---|---|
| Provisioner | linstor.csi.linbit.com |
| Reclaim policy | Retain |
| Volume binding | WaitForFirstConsumer |
| Volume expansion | Enabled |
| Filesystem | ext4 |
| LINSTOR storage pool | linstor-pool |
| Replica placement count | 2 |

The Piraeus/LINSTOR configuration selects nodes labelled <code>piraeus.io/storage-node=true</code>. Its LVM thin pool is configured as volume group <code>linstor_vg</code> and thin pool <code>thinpool</code>.

The PVC snapshot showed:

- Two 5 GiB Patroni PVCs.
- Three 2 GiB Redis Sentinel PVCs.
- Six 2 GiB PVCs named for the former Redis Cluster StatefulSet.

The six Redis Cluster claims are retained storage remnants, not active Redis Cluster pods. Because the StorageClass uses <code>Retain</code>, deleting a claim does not automatically mean its backing data is discarded. Inspect PV reclaim state and LINSTOR resources before deleting retained data.

OpenEBS LVM was installed and tested as an alternative local storage solution, then its Kubernetes components and test workload were removed to reduce resource usage. The captured live cluster has only the LINSTOR StorageClass and no OpenEBS pods. The worker LVM inspection nevertheless found an empty <code>openebs-vg</code> on each worker, backed by <code>/dev/vdb1</code> (30 GiB, zero logical volumes, all space free). This is residual guest disk/LVM configuration, not a running OpenEBS storage provisioner.

## 7. PostgreSQL and Patroni

For the detailed PostgreSQL and Redis architecture, failover behavior, application connection paths, and operational checks, see [PostgreSQL HA with Patroni and Redis Sentinel](database-ha-patroni-redis-sentinel.md).

PostgreSQL is managed by a two-replica Patroni StatefulSet in namespace <code>databases</code>. Each pod requests a 5 GiB LINSTOR-backed volume. Required pod anti-affinity spreads the two members across different Kubernetes nodes.

The Patroni configuration uses Kubernetes endpoints as its distributed configuration store. It configures a 30-second DCS TTL, 10-second loop wait, 10-second retry timeout, a maximum failover lag threshold of 16 MiB, WAL replication, and SCRAM-SHA-256 authentication.

The captured Patroni membership was:

| Member | Patroni role | Pod IP | Kubernetes node | Kubernetes readiness |
|---|---|---|---|---|
| patroni-0 | Leader | 10.234.0.156 | k8s-worker-02 | 1/1 |
| patroni-1 | Replica | 10.234.2.218 | k8s-worker-01 | 0/1 |

The <code>postgres-primary</code> Service selected <code>patroni-0</code> at <code>10.234.0.156:5432</code>.

### Benchmark placement versus current placement

The benchmark methodology deliberately aimed to place the PostgreSQL primary on Worker 01 to match the Calico benchmark topology. That placement is part of the historical benchmark design and should be described as intentional.

The latest captured state does **not** show that arrangement: Patroni currently reports <code>patroni-0</code> as Leader on Worker 02 and <code>patroni-1</code> as Replica on Worker 01. Record the actual placement at each benchmark run rather than assuming the desired placement remained unchanged.

### Readiness and replication caveat

The latest Patroni output reported the replica as <code>running</code> with zero reported replication lag, but Kubernetes still showed it as <code>0/1 Ready</code>. Earlier logs from that pod showed a failed local replication connection: PostgreSQL rejected a connection from <code>127.0.0.1</code> for user <code>replicator</code> because no matching <code>pg_hba.conf</code> entry existed.

These are distinct health signals. A zero lag value in <code>patronictl</code> does not explain why the readiness endpoint fails. The error must be investigated and readiness rechecked before describing both members as fully healthy.

The repository's Patroni configuration also has a Calico-era pod CIDR rule. Verify the full active configuration and generated <code>pg_hba.conf</code> rather than assuming the checked-in file is identical to the active database configuration.

## 8. Redis Sentinel

The active Redis release is <code>redis-ha</code> in namespace <code>databases</code>, installed from chart 28.3.17 (application version 8.10.3).

The checked-in values configure Redis replication and Sentinel:

- One master and three replicas in the chart values.
- Sentinel master set <code>mymaster</code>.
- Sentinel quorum 2.
- Password authentication using the existing Secret <code>redis-credentials</code>.
- AOF enabled and RDB snapshots disabled.
- Maximum memory 128 MB with <code>allkeys-lru</code> eviction.
- 2 GiB LINSTOR-backed persistent storage per Redis data pod.

Three Redis pods were Running and all their containers were Ready in the captured output. The exact currently elected master and replica roles should be queried from Sentinel before documenting those roles as a current fact.

## 9. Removed and historical experiments

Keeping the cluster lightweight is a deliberate design choice. Technologies were installed and tested, but not all are kept running at the same time.

| Technology | What was explored | Captured current state |
|---|---|---|
| Calico | Original CNI and first benchmark environment | Replaced by Cilium |
| Cilium | eBPF CNI, VXLAN, kube-proxy replacement, Hubble | Active |
| OpenEBS LVM | Alternative local persistent storage | Software and StorageClass removed; empty <code>openebs-vg</code> remains on both workers |
| CloudNativePG | PostgreSQL operator experiment | Removed; CNPG CRDs and operator pods absent |
| Redis Cluster | Redis Cluster topology | Not running; six old PVCs remain Bound |
| Redis Sentinel | Redis replication and failover coordination | Active |
| Patroni | PostgreSQL HA using Kubernetes DCS | Active; replica readiness issue noted above |
| RustFS | S3-compatible storage manifest for CNPG object-store integration | Manifest exists; current deployment not verified |

These manifests are retained as learning and experiment records. The uploaded command history adds important context: OpenEBS LVM passed a persistence-marker check across pod recreation; CloudNativePG was deployed with one instance alongside the Barman Cloud plugin and a RustFS ObjectStore; and Redis Cluster was installed as a six-node experiment before being uninstalled. See [Experiment history](experiments.md) for the full test and cleanup sequence. Before reapplying any of these components, check namespace assumptions, image references, CRDs, storage classes, network policies, PVC retention, and compatibility with the current cluster.

## 10. Commands to refresh the environment snapshot

~~~bash
# Kubernetes version and node topology
kubectl version
kubectl get nodes -o wide

# Helm releases and pod placement
helm list -A
kubectl get pods -A -o wide

# Storage
kubectl get storageclass
kubectl get pvc -A
kubectl get pv

# Resource metrics (requires Metrics Server)
kubectl top nodes
kubectl top pods -A

# Cilium / Hubble
cilium status -n kube-system
kubectl get pods -n kube-system | grep -E 'cilium|hubble'

# Removed operator remnants
kubectl get crds | grep -Ei 'cnpg|cloudnative|openebs' || true
kubectl get pods -A | grep -Ei 'cloudnative|openebs' || true

# Patroni membership, with its configuration file
kubectl exec -n databases patroni-0 -- patronictl -c /etc/patroni/patroni.yaml list
~~~

