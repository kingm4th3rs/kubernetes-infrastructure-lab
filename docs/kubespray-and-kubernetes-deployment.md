# Kubespray and Kubernetes Deployment

This guide explains how the lab's Ubuntu nodes were prepared, how Kubespray and Ansible were used to build the first Kubernetes cluster, how the inventory describes the cluster, and how the original Calico-based deployment later transitioned to Cilium.

> **Historical reference:** this guide records the original Kubespray deployment and later Calico-to-Cilium transition. Runtime checks described here were captured on 22 December 2026. The repository now has a separate Cilium-first fresh-rebuild profile under `inventory/k8s-lab/` and `docs/rebuild/`; it is not an instruction to upgrade the previous live cluster in place. Start a clean rebuild with [REBUILD.md](../REBUILD.md).

Passwords, private keys, kubeconfig contents, generated certificate keys, populated Kubernetes Secrets, and database contents are deliberately omitted. The backup directory contains credential-bearing and data-bearing artifacts; it is not a documentation source to publish wholesale. For the chronological preparation process up to the point before running `cluster.yml`, see [Before Kubernetes: host, VM, and node preparation](pre-kubernetes-host-and-vm-preparation.md).

## 1. Why Kubespray?

Kubespray is an Ansible-based project for provisioning Kubernetes clusters. Instead of manually installing and wiring each Kubernetes control-plane and node component, an operator defines the inventory and configuration variables, then runs Ansible playbooks against the target machines.

In this lab, Kubespray was selected to:

- Automate Kubernetes installation across three Ubuntu VMs.
- Install and configure the container runtime.
- Configure the control plane, etcd, kubelet, networking prerequisites, and cluster services.
- Keep node roles and cluster-wide choices in version-controlled inventory files.
- Make repeatable deployment and later configuration changes possible through Ansible.

Ansible is the automation engine. Its inventory identifies the machines and their roles; group variables provide the configuration; Kubespray's `cluster.yml` playbook performs the deployment.

Official references:
- [Kubespray repository](https://github.com/kubernetes-sigs/kubespray)
- [Kubespray v2.32.0 source tag](https://github.com/kubernetes-sigs/kubespray/tree/v2.32.0)
- [Kubespray documentation](https://kubespray.io/)

## 2. Cluster topology before installation

The cluster was designed as one control-plane/etcd VM and two workers.

| Node | Ansible/Kubernetes role | Address | vCPU | RAM |
|---|---|---:|---:|---:|
| `k8s-cp-01` | Control plane and etcd | `192.168.122.11` | 2 | 4 GiB |
| `k8s-worker-01` | Worker | `192.168.122.21` | 2 | 4 GiB |
| `k8s-worker-02` | Worker | `192.168.122.22` | 2 | 4 GiB |

All three VMs run Ubuntu Server 24.04.5 LTS. Each has a 40 GiB operating-system disk. The workers also have separate virtual disks for LVM-backed LINSTOR storage and a retained empty LVM volume group from the OpenEBS experiment. See [Virtualization and node bootstrap](virtualization-and-node-bootstrap.md) for the VM creation and guest disk layouts.

This is a small learning cluster, not a highly available Kubernetes control plane:
- There is one control-plane node.
- There is one etcd member, running on the control-plane VM.
- The two workers provide workload capacity, but they do not provide Kubernetes API server or etcd redundancy.
- The control-plane node is tainted with `node-role.kubernetes.io/control-plane:NoSchedule`; ordinary application workloads are scheduled on the workers.

The current node taints were checked directly:

| Node | Taints |
|---|---|
| `k8s-cp-01` | `node-role.kubernetes.io/control-plane:NoSchedule` |
| `k8s-worker-01` | None |
| `k8s-worker-02` | None |

## 3. Preparing the Ubuntu VMs

All three Ubuntu VMs were prepared before the Kubespray installation. The operating systems themselves were provisioned differently: the control-plane OS was installed manually, while the workers were created from a common Ubuntu Noble cloud image and initialized with cloud-init.

The preparation sequence included checking the operating-system version, kernel, architecture, memory and swap; loading required kernel modules; configuring network sysctls; and ensuring that SSH and privilege escalation worked.

### 3.1 Hostnames and addresses

The lab's current address plan is:

| Node | Address |
|---|---|
| Control plane | `192.168.122.11` |
| Worker 01 | `192.168.122.21` |
| Worker 02 | `192.168.122.22` |

The host-side libvirt command history confirms DHCP reservations on the `default` NAT network for these addresses. Worker cloud-init metadata assigned unique instance identities and hostnames. The control-plane OS was installed manually.

It is not established whether static addresses were also configured inside Ubuntu using Netplan. The documented, verified mechanism is the libvirt DHCP reservation. Do not describe the guest network as statically configured through Netplan without checking the actual Netplan files.

The inventory uses the same addresses for both `ansible_host` and the node `ip` variable. This ensures Ansible connects to the intended VM and Kubernetes components advertise the expected node address.

### 3.2 Swap and firewall observations

A live inspection on 22 December 2026 showed no active swap on any of the three nodes. The same inspection reported UFW as inactive on all three nodes.

These are observations of the current guest state; the exact swap and firewall state at the moment of the original Kubespray installation is not independently established. UFW being inactive also does not prove that every other Linux packet-filtering mechanism has no rules.

Check current state with:

~~~bash
swapon --show
free -h
sudo ufw status verbose
~~~

### 3.3 Kernel modules

The node preparation history records persistent loading of the `overlay` and `br_netfilter` modules:

~~~bash
sudo modprobe overlay
sudo modprobe br_netfilter

lsmod | grep -E '^(overlay|br_netfilter)'
cat /etc/modules-load.d/k8s.conf
~~~

The `overlay` module supports OverlayFS, which is commonly used by container image snapshotters. `br_netfilter` makes bridged network traffic visible to the relevant netfilter hooks.

### 3.4 Network sysctls

The recorded node preparation wrote these settings to `/etc/sysctl.d/99-kubernetes-cri.conf`:

~~~ini
net.ipv4.ip_forward = 1
net.bridge.bridge-nf-call-iptables = 1
net.bridge.bridge-nf-call-ip6tables = 1
~~~

They were applied and checked with:

~~~bash
sudo sysctl --system

sysctl net.ipv4.ip_forward
sysctl net.bridge.bridge-nf-call-iptables
sysctl net.bridge.bridge-nf-call-ip6tables
~~~

IPv4 forwarding allows the Linux node to route IPv4 packets. The bridge netfilter settings make bridged IPv4 and IPv6 traffic available to the corresponding filtering hooks.

### 3.5 SSH and privilege escalation

The Ansible inventory uses the `ubuntu` account and enables privilege escalation:

~~~ini
[k8s_cluster:vars]
ansible_user=ubuntu
ansible_become=true
~~~

This means Ansible connects as `ubuntu` and uses become (normally sudo) for tasks that require administrative privileges. The operator must be able to authenticate to each node and obtain elevated privileges.

The exact SSH key path and authentication material are intentionally not recorded here.

## 4. Install Kubespray and Ansible on the host

Kubespray was cloned at Git tag `v2.32.0` under:

~~~text
/mnt/k8s-lab/automation/kubespray
~~~

A dedicated Python virtual environment was created at:

~~~text
/mnt/k8s-lab/automation/kubespray-venv
~~~

The Kubespray requirements file was installed in that environment, and Ansible was installed there as well. The Python and Ansible versions reported by the current virtual environment on 22 December 2026 are:

| Tool | Version |
|---|---|
| Python | 3.12.3 |
| Ansible package | 12.3.0 |
| Ansible Core | 2.19.15 |
| Jinja | 3.1.6 |
| PyYAML | 6.0.4 |

These are the versions reported by the current virtual environment; they should not be assumed to be an immutable record of every package version present during the first deployment.

A representative setup sequence is:

~~~bash
# Clone the versioned Kubespray source
git clone --branch v2.32.0   https://github.com/kubernetes-sigs/kubespray.git   /mnt/k8s-lab/automation/kubespray

# Create the dedicated environment
python3 -m venv /mnt/k8s-lab/automation/kubespray-venv

# Activate it before installing or invoking Ansible
source /mnt/k8s-lab/automation/kubespray-venv/bin/activate

# Install the dependencies declared by this Kubespray checkout
cd /mnt/k8s-lab/automation/kubespray
python -m pip install --upgrade pip
python -m pip install -r requirements.txt

# Confirm the installed versions
python --version
ansible --version
ansible-playbook --version
~~~

The actual lab setup did use a dedicated virtual environment and Kubespray's `requirements.txt`. The commands above describe the reproducible setup pattern; they are not intended to claim every shell command was typed in precisely this order.

### 4.1 Why activating the virtual environment matters

Installing Ansible into a virtual environment does not automatically make its executables available in every terminal. The environment must be activated in the shell that runs Ansible:

~~~bash
source /mnt/k8s-lab/automation/kubespray-venv/bin/activate
command -v ansible
command -v ansible-playbook
~~~

Without activation, a shell may report `ansible: command not found` even though Ansible is installed in the Kubespray environment. This happened during a later inspection: the first version check was run outside the virtual environment, and the executable was found after activation.

## 5. Repository inventory design

The lab keeps its Kubespray inventory outside the Kubespray source tree, in the project repository:

~~~text
inventory/k8s-lab/
├── inventory.ini
└── group_vars/
    ├── all/
    │   ├── all.yml
    │   ├── containerd.yml
    │   └── etcd.yml
    ├── k8s_cluster/
    │   ├── addons.yml
    │   ├── k8s-cluster.yml
    │   ├── k8s-net-calico.yml
    │   └── k8s-net-cilium.yml
    └── kube_control_plane.yml
~~~

Kubespray also provides example variable files for other network plugins. The active inventory keeps only the Cilium profile inside `group_vars`; alternative CNI examples are archived under `inventory/archive/network-plugins/` so Ansible does not merge their unrelated variables into the active inventory.

### 5.1 Ansible inventory groups

The current inventory defines the three nodes as follows:

~~~ini
[kube_control_plane]
k8s-cp-01 ansible_host=192.168.122.11 ip=192.168.122.11

[etcd]
k8s-cp-01

[kube_node]
k8s-worker-01 ansible_host=192.168.122.21 ip=192.168.122.21
k8s-worker-02 ansible_host=192.168.122.22 ip=192.168.122.22

[k8s_cluster:children]
kube_control_plane
kube_node

[k8s_cluster:vars]
ansible_user=ubuntu
ansible_become=true
~~~

What the groups mean:

- `kube_control_plane`: nodes that run Kubernetes control-plane components.
- `etcd`: nodes that are members of the etcd cluster.
- `kube_node`: worker nodes that run ordinary application pods.
- `k8s_cluster:children`: the parent group containing both control-plane and worker groups.
- `k8s_cluster:vars`: variables shared by all nodes in the cluster.

In this lab, `k8s-cp-01` belongs to both `kube_control_plane` and `etcd`. The inventory therefore describes a stacked control-plane/etcd topology. It does not describe an external or multi-member etcd cluster.

The `ansible_host` value is the address Ansible connects to. The `ip` value is the node address supplied to Kubespray for Kubernetes networking and advertisement.

### 5.2 Inventory variables and their scope

Ansible group variables allow related configuration to be kept in separate files:

- `group_vars/all/`: settings shared by all inventory hosts, such as containerd and etcd details.
- `group_vars/k8s_cluster/`: Kubernetes-wide settings, network plugin, pod/service CIDRs, DNS and add-ons.
- `group_vars/kube_control_plane.yml`: settings specific to control-plane nodes.

This separation matters because a variable can be correct for one node group but wrong for another. Group membership determines which values apply to each VM.

## 6. Important Kubespray configuration choices

### 6.1 Container runtime: containerd

The cluster uses containerd rather than Docker Engine or CRI-O:

~~~yaml
container_manager: containerd
~~~

The lab pins containerd to version `2.3.8` in `inventory/k8s-lab/group_vars/all/containerd.yml` and records the matching archive checksum. This lets Kubespray install a known runtime version rather than relying on an unpinned default.

The live nodes report:

~~~text
containerd 2.3.8
~~~

#### Systemd cgroup driver

The effective runtime configuration on all three nodes contains:

~~~toml
SystemdCgroup = true
~~~

The current configuration was checked inside each VM on 22 December 2026. The project history suggests the default containerd configuration was inspected/generated and the systemd cgroup setting was enabled. The operator's recollection is that this may have been edited manually, but the exact attribution is not certain. Therefore, the reliable statement is that the running nodes use `SystemdCgroup = true`; the documentation does not claim with certainty whether Kubespray or a later manual edit produced that line.

The systemd cgroup driver makes containerd's cgroup management consistent with the systemd-based Ubuntu hosts. Verify the effective setting rather than assuming it from an old configuration file:

~~~bash
sudo containerd config dump | grep -n -A3 -B3 SystemdCgroup
sudo systemctl is-active containerd
containerd --version
~~~

### 6.2 etcd deployment

The lab configures:

~~~yaml
etcd_data_dir: /var/lib/etcd
etcd_deployment_type: host
~~~

The etcd member runs directly on the control-plane VM as a host process rather than as a container managed by the selected container runtime. There is only one etcd member in this topology.

This is appropriate for a small learning cluster, but it is not fault tolerant: loss of the control-plane VM also removes the cluster's only etcd member and API server.

### 6.3 Pod and service address ranges

The original Calico-era cluster network configuration is:

~~~yaml
kube_service_addresses: 10.233.0.0/18
kube_pods_subnet: 10.233.64.0/18
kube_network_node_prefix: 24
~~~

These are separate address spaces:

- **Service CIDR**: IP addresses used by Kubernetes ClusterIP Services.
- **Pod CIDR**: address pool used to allocate pod IP ranges to nodes.
- **Node prefix**: size of the per-node pod allocation carved out of the overall pod pool.

The original per-node allocation was `/24`. These values belong to the initial Calico configuration and are not the current Cilium pod pool. The live Cilium pool is `10.234.0.0/16`, also allocating `/24` per node.

### 6.4 Original CNI and kube-proxy mode

The original Kubespray configuration selected:

~~~yaml
kube_network_plugin: calico
kube_proxy_mode: ipvs
~~~

Calico was the first CNI used in the cluster and was selected for the initial application benchmark campaign. The original service forwarding implementation used kube-proxy in IPVS mode.

The checked-in Calico variables also set:

~~~yaml
calico_cni_name: k8s-pod-network
calico_pool_blocksize: 26
~~~

Calico was installed and verified as part of the initial cluster bring-up. The first benchmark campaign was run with Calico.

### 6.5 DNS

The inventory configures CoreDNS and enables NodeLocal DNS:

~~~yaml
dns_mode: coredns
enable_nodelocaldns: true
nodelocaldns_ip: 169.254.25.10
~~~

CoreDNS provides Kubernetes service discovery and cluster DNS. NodeLocal DNSCache runs on nodes and provides a local DNS caching path for pods, reducing the need for every pod DNS request to traverse the cluster-wide DNS Service.

### 6.6 Deliberately disabled Kubespray add-ons

The lab intentionally left several add-ons disabled in the initial Kubespray configuration so that platform components could be installed and studied individually later.

The checked-in `addons.yml` includes:

~~~yaml
helm_enabled: false
metrics_server_enabled: false
local_path_provisioner_enabled: false
local_volume_provisioner_enabled: false
cert_manager_enabled: false
metallb_enabled: false
argocd_enabled: false
kube_vip_enabled: false
~~~

This is a deliberate separation between Kubernetes bootstrap and later platform construction. It also makes it easier to observe which component installs which resources.

Helm was installed manually after the initial Kubernetes installation. Metrics Server was installed later as a separate platform component. The initial add-on settings should therefore not be mistaken for a statement that those components are permanently absent.

The current cluster also has a Helm release named `kubelet-csr-approver`, and the inventory contains custom values for approved node names and address prefixes. The exact original installation method and timing are not remembered, so this guide does not claim whether it was installed through Kubespray's add-on path or separately.

## 7. Kubernetes version selection

The first successful Kubespray deployment installed Kubernetes `v1.36.4`.

At the time of the original deployment, the lab inventory did not define an explicit `kube_version` override. In Kubespray `v2.32.0`, the default expression derived the version from the first entry in the architecture-specific checksum map:

~~~yaml
kube_version: "{{ (kubelet_checksums['amd64'] | dict2items)[0].key }}"
~~~

For the AMD64 version map in that Kubespray tag, the first listed version is `1.36.4`. This explains the observed initial version without requiring a custom `kube_version` setting in the lab's inventory.

The original version was a property of the selected Kubespray tag and its defaults. The new rebuild profile now pins `kube_version: 1.36.4` explicitly in `inventory/k8s-lab/group_vars/k8s_cluster/versions.yml`; see [the rebuild version matrix](rebuild/version-matrix.md) for why this is selected instead of the newest upstream Kubernetes patch.

The live cluster also reports Kubernetes v1.36.4 on the control-plane and both workers.

## 8. Validate Ansible connectivity before deployment

Before running the cluster playbook, validate that Ansible can parse the inventory and reach all nodes.

Activate the dedicated virtual environment first:

~~~bash
source /mnt/k8s-lab/automation/kubespray-venv/bin/activate
cd /mnt/k8s-lab/kubernetes-infrastructure-lab
~~~

Inspect the inventory graph:

~~~bash
ansible-inventory \
  -i inventory/k8s-lab/inventory.ini \
  --graph
~~~

Ping every inventory host:

~~~bash
ansible all \
  -i inventory/k8s-lab/inventory.ini \
  -m ping
~~~

The Ansible ping module is not an ICMP ping. It checks Ansible connectivity and module execution on the target host. A successful result establishes that Ansible can connect and run its basic module, but it does not prove that Kubernetes ports, container networking, DNS, or storage are working.

Because the inventory enables become, also verify that privilege escalation succeeds during the pre-deployment checks.

## 9. Run the Kubespray cluster playbook

The cluster is deployed with Kubespray's `cluster.yml` playbook. The user ran the `ansible-playbook` command manually for the original deployment; the repository's `scripts/deploy-cluster.sh` helper was not used for that first installation.

The current helper invokes the equivalent playbook with the project inventory, privilege escalation, and verbose output:

~~~bash
ansible-playbook \
  -i /mnt/k8s-lab/kubernetes-infrastructure-lab/inventory/k8s-lab/inventory.ini \
  -b -v \
  cluster.yml
~~~

Run it from the Kubespray checkout, with the virtual environment active:

~~~bash
source /mnt/k8s-lab/automation/kubespray-venv/bin/activate
cd /mnt/k8s-lab/automation/kubespray

ansible-playbook \
  -i /mnt/k8s-lab/kubernetes-infrastructure-lab/inventory/k8s-lab/inventory.ini \
  -b -v \
  cluster.yml
~~~

The command above is the invocation currently represented by the repository helper. The exact flags typed during the original manual runs are not retained in the user's recollection, so it should be treated as a reproducible equivalent rather than a verbatim transcript of the first command.

### 9.1 What the playbook does

At a high level, the Kubespray cluster playbook coordinates several phases:

1. Checks the target operating systems and prerequisites.
2. Installs and configures the selected container runtime.
3. Prepares the Kubernetes binaries and images.
4. Configures the etcd member(s).
5. Initializes the first control-plane node.
6. Joins any additional control-plane nodes, if present in the inventory.
7. Joins worker nodes.
8. Configures the selected CNI and cluster networking.
9. Deploys core cluster services such as DNS and other enabled components.
10. Applies the cluster configuration defined by the inventory and group variables.

The exact tasks and roles are version-dependent; consult the Kubespray `v2.32.0` source when following the process in detail.

### 9.2 Repeated runs and troubleshooting

The first successful deployment was achieved after running the Ansible playbook several times. The user remembers significant errors during the process but does not remember the exact failing tasks or their fixes. The available record is therefore sufficient to document that deployment required repeated runs, but not to attribute the failures to a particular package, network, container-runtime, or Kubernetes component.

VM snapshots were created as recovery points, including a `pre-kubespray` snapshot set. The user has clarified that no VM snapshot was restored during the initial Kubespray installation. The snapshots were available as a safety mechanism, but the recorded successful installation was not achieved by rolling the VMs back to those snapshots.

For a repeat deployment, capture the failed Ansible task, host, error output, and relevant service logs before retrying. A playbook failure can leave some successfully completed tasks in place; determine the failed phase and actual node state before deciding whether a retry or a clean rebuild is appropriate.

Useful checks include:

~~~bash
# Review node-level system state
hostnamectl
free -h
swapon --show
ip -br address
ip route

# Check containerd
systemctl status containerd --no-pager
containerd --version
sudo ctr plugins ls | grep -i cri

# Check kubelet after Kubernetes bootstrap begins
systemctl status kubelet --no-pager
journalctl -u kubelet -n 100 --no-pager

# Inspect Ansible inventory resolution
ansible-inventory -i /path/to/inventory.ini --graph
~~~

Do not blindly delete Kubernetes state directories, etcd data, CNI files, or runtime data to "fix" a failed deployment. Those actions can destroy cluster state or make a partially installed node harder to recover.

## 10. Kubeconfig and kubectl access

After Kubernetes became available, the user installed `kubectl` manually on the host laptop and believes they copied the kubeconfig from the control-plane VM to the host. Initially, cluster administration was also performed directly from the control-plane VM.

The current host context is:

~~~text
kubernetes-admin@cluster.local
~~~

The current API server endpoint in that context is:

~~~text
https://192.168.122.11:6443
~~~

The exact historical copy command and path are not recorded. A kubeconfig contains cluster connection details and authentication material, so do not publish its contents or commit the file to this repository.

Check the active context and endpoint without printing credentials:

~~~bash
kubectl config current-context
kubectl config view --minify -o jsonpath='{.clusters[0].cluster.server}{"\\n"}'
kubectl version
~~~

The Kubernetes API endpoint is the control-plane VM on port `6443`. This reflects the single-control-plane topology; there is no separate highly available API load balancer in this lab.

## 11. Post-installation verification

The repository contains `scripts/verify-cluster.sh`, which performs read-only checks for:

- Node readiness and addresses.
- System pods in `kube-system`.
- Cluster information.
- StorageClasses and PersistentVolumes.
- API server readiness using `/readyz?verbose`.

Run it after selecting the correct kubeconfig context:

~~~bash
cd /mnt/k8s-lab/kubernetes-infrastructure-lab
./scripts/verify-cluster.sh
~~~

Equivalent individual checks are:

~~~bash
# Kubernetes version and node state
kubectl version
kubectl get nodes -o wide

# Node roles and scheduling taints
kubectl get nodes -o custom-columns='NODE:.metadata.name,ROLES:.metadata.labels,TAINTS:.spec.taints'

# Core system pods
kubectl get pods -n kube-system -o wide

# API server readiness
kubectl get --raw='/readyz?verbose'

# Cluster endpoint
kubectl cluster-info
~~~

A node reaching `Ready` does not by itself prove every application, storage, or network feature is healthy. Verify those subsystems separately after installing them.

## 12. Install platform components separately

The initial deployment deliberately disabled add-ons such as Helm and Metrics Server. These were installed later as individual platform tasks rather than bundled into the initial Kubespray run.

The broad sequence was:

1. Bring up Kubernetes with Kubespray and the original Calico CNI.
2. Verify node readiness, system pods, DNS, and the API.
3. Install Helm manually.
4. Install and configure additional platform components individually.
5. Add storage, database, cache, and observability components as separate stages.

Calico was the first CNI installed and verified during the initial Kubernetes bring-up. The initial Calico benchmark campaign was run before the subsequent Cilium migration.

The separate component guides should cover the details of:
- Calico installation and the first network checks.
- Helm installation and release management.
- Piraeus Operator, LINSTOR, CSI, and DRBD storage.
- Patroni PostgreSQL and Redis Sentinel.
- Metrics Server and Cilium/Hubble observability.
- WorkSync deployment and benchmarking.

## 13. Calico-to-Cilium transition: what happened

Calico was selected initially for the first network and application benchmark work. Later, the main motivation for moving to Cilium was learning eBPF and comparing CNI performance.

The user recalls this high-level sequence:

1. The cluster was running with Calico.
2. Cilium was first attempted through Helm while Calico was still present.
3. That attempt encountered problems.
4. Kubespray was then used for the Cilium transition instead of continuing with the initial Helm-based attempt.
5. Calico remnants and kube-proxy were removed during the later cleanup.

This was not a clean "remove all Calico resources first, then install Cilium" sequence. It was an in-place transition with an initial Helm attempt and a subsequent Kubespray-based approach.

The exact temporary inventory edits, Kubespray command-line options, and individual cleanup commands used during the migration have not been reconstructed here. Do not infer them from the present-day checked-in Calico configuration.

### 13.1 Original inventory versus current Cilium state

The checked-in `k8s-cluster.yml` still records the original values:

~~~yaml
kube_network_plugin: calico
kube_service_addresses: 10.233.0.0/18
kube_pods_subnet: 10.233.64.0/18
kube_network_node_prefix: 24
kube_proxy_mode: ipvs
~~~

The Cilium migration changed the live environment. The current cluster snapshot reports:

| Setting | Current value |
|---|---|
| CNI | Cilium 1.20.2 |
| Routing | VXLAN tunnel |
| IPAM | cluster-pool |
| Pod CIDR pool | `10.234.0.0/16` |
| Per-node allocation | `/24` |
| kube-proxy replacement | Enabled |
| CNI config file on each node | `05-cilium.conflist` |

The node inspection on 22 December 2026 found the Cilium CNI configuration file on all three nodes. Kubernetes inspection showed Cilium DaemonSet pods and Cilium CRDs, with no Calico/Tigera pods, workloads, or CRDs in that captured result.

The kube-proxy component was removed during the Cilium transition because Cilium's kube-proxy replacement handles Kubernetes Service forwarding through its eBPF datapath. The old inventory value `kube_proxy_mode: ipvs` is therefore historical and must not be treated as the current datapath.

**Important rebuild boundary:** the historical Calico install and in-place transition are described here for learning and audit purposes. The new checked-in inventory is Cilium-first and is intended for a fresh cluster. Do not run the fresh-cluster `cluster.yml` deployment against the previous live cluster as though it were an ordinary in-place update; preserve the previous state and use a deliberate migration or restore plan.

The detailed eBPF datapath, VXLAN and IPAM design, kube-proxy replacement, Hubble components, migration backup, Helm inspection commands, and benchmark conditions are documented in [Cilium, eBPF, VXLAN, and Hubble](cilium-networking-and-hubble.md).

## 14. Recovery points and backup strategy

The lab has several dated backup stages. The directory structure shows that VM images and libvirt metadata were preserved before major changes:

| Backup stage | Recorded purpose |
|---|---|
| `pre-kubespray` | VM/domain recovery point from before Kubernetes bootstrap |
| `post-containerd-2.3.8-linstor-drbd` | VM disks after containerd and LINSTOR/DRBD storage preparation |
| `post-calico-setup-metrics-server-tls` | Later VM snapshot and domain metadata after Calico, Metrics Server, and TLS-related setup |
| `pre-cilium-migration-20261217` | VM disk and domain XML backup immediately before the Cilium migration |
| `cilium-migration-backup` | Exported Kubernetes resources and supporting migration data |

The Cilium migration backup includes exported node, workload, service, storage, network policy, ConfigMap, and Helm release information. It also contains sensitive and data-bearing backup files, which are intentionally excluded from this guide and must not be committed to a public repository.

The existence of these snapshots documents the recovery strategy, but it does not prove that a given snapshot was restored. In particular, no snapshot was restored during the initial Kubespray installation.

## 15. Current-state verification snapshot

The following facts were verified on 22 December 2026:

| Item | Observed state |
|---|---|
| Kubespray checkout | Tag `v2.32.0`, clean working tree at inspection |
| Python in dedicated venv | 3.12.3 |
| Ansible package | 12.3.0 |
| Ansible Core | 2.19.15 |
| Kubernetes | v1.36.4 |
| Nodes | Three Ready nodes in the captured cluster snapshot |
| Control plane | `k8s-cp-01`, one etcd member |
| Control-plane taint | `NoSchedule` |
| Workers | No taints |
| Container runtime | containerd 2.3.8 |
| Systemd cgroup setting | `SystemdCgroup = true` on all nodes |
| Active swap | None shown by `swapon --show` |
| UFW | Inactive on all three nodes |
| CNI configuration file | `05-cilium.conflist` on all nodes |
| Live CNI | Cilium 1.20.2 |
| kube-proxy | Removed as part of Cilium kube-proxy replacement |
| Host kubectl context | `kubernetes-admin@cluster.local` |
| API endpoint | `https://192.168.122.11:6443` |

Some of these are current observations and should be refreshed before repeating the deployment. In particular, live CNI, taints, runtime settings, and package versions can change independently of the source inventory.

## 16. Useful commands for future operators

Activate the environment and inspect Kubespray:

~~~bash
source /mnt/k8s-lab/automation/kubespray-venv/bin/activate

cd /mnt/k8s-lab/automation/kubespray
git describe --tags --always --dirty

python --version
ansible --version
ansible-playbook --version
~~~

Inspect the project inventory and test Ansible access:

~~~bash
cd /mnt/k8s-lab/kubernetes-infrastructure-lab

ansible-inventory \
  -i inventory/k8s-lab/inventory.ini \
  --graph

ansible all \
  -i inventory/k8s-lab/inventory.ini \
  -m ping
~~~

Inspect current Kubernetes health:

~~~bash
kubectl get nodes -o wide
kubectl get pods -A -o wide
kubectl get --raw='/readyz?verbose'
kubectl get storageclass
kubectl get pv
~~~

Inspect the current CNI rather than assuming it from the original Kubespray inventory:

~~~bash
kubectl get pods -n kube-system -o wide | grep -Ei 'cilium|calico|tigera'
kubectl get crds | grep -Ei 'cilium|calico|tigera'
sudo find /etc/cni/net.d -maxdepth 1 -type f -printf '%f\\n'
~~~

---

## 17. Lessons from this deployment

This cluster demonstrates several important infrastructure principles:

1. **Separate VM provisioning from Kubernetes provisioning.** KVM/QEMU/libvirt creates the machines; cloud-init initializes the worker guests; Kubespray configures the operating systems and installs Kubernetes.
2. **Keep the inventory under version control.** It records node roles, addresses, network ranges, runtime version, and add-on choices. It is also a snapshot of intent at a point in time, not automatically the live truth forever.
3. **Pin the automation source.** Selecting Kubespray tag `v2.32.0` makes the playbook and its defaults reproducible. The Kubernetes version can still follow that tag's defaults unless explicitly pinned.
4. **Validate access before running a large playbook.** Inventory parsing, SSH connectivity, and privilege escalation should be checked before cluster deployment.
5. **Distinguish bootstrap from platform services.** Installing Kubernetes first and adding Helm-managed services later makes their lifecycle and resource cost easier to understand.
6. **Treat CNI changes as infrastructure migrations.** Calico-to-Cilium was not just a Helm release change: it affected pod addressing, service forwarding, node CNI files, and kube-proxy.
7. **Keep snapshots and backups, but record what actually happened.** Creating a recovery point is different from restoring it. The pre-Kubespray snapshots were created, but the user did not restore them during the initial installation.
8. **Do not confuse the rebuild target with the old runtime snapshot.** The previous cluster used Cilium 1.20.2 after a Calico migration; the new fresh-cluster inventory pins Cilium 1.20.6 and Kubernetes 1.36.4.

The lab is a learning environment, not a production-ready reference design. Its single control-plane node, manually managed virtual infrastructure, and experimental CNI migration are intentional constraints that should be understood before adapting the configuration elsewhere.
