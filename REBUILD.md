# Full Lab Rebuild

This is a **clean rebuild** of the physical host and Kubernetes lab. The previous Ubuntu installation, old partition layout, VM disks and Kubernetes state are intentionally disposable. The new host is Omarchy with encrypted Btrfs; all Kubernetes guests remain Ubuntu Server VMs provisioned through cloud-init.

> **Destructive-operation warning:** Omarchy's full-disk installation erases the selected NVMe drive. Confirm the physical drive model and capacity in the installer before selecting it. No old partition is being preserved as part of this learning rebuild. Keep only personal files or other irreplaceable material that is not stored in GitHub.

## Target architecture

| Layer | Target |
|---|---|
| Physical host | Omarchy x86-64, stable channel |
| Host filesystem | LUKS-encrypted Btrfs |
| Lab filesystem | Dedicated Btrfs subvolume `@k8s-lab`, mounted at `/mnt/k8s-lab` |
| Lab data | Btrfs CoW + Zstandard compression |
| VM image directory | Btrfs NOCOW at `/mnt/k8s-lab/images` |
| Hypervisor | KVM / QEMU |
| VM management | libvirt system connection |
| Guest OS | Ubuntu Server 24.04 Noble cloud image |
| Guest provisioning | cloud-init for all three VMs |
| Kubernetes topology | 1 control-plane + etcd, 2 workers |
| Kubespray | `v2.32.0` |
| Kubernetes | `1.36.4` initial compatibility pin |
| Container runtime | containerd `2.3.8` |
| CNI | Cilium `1.20.6` only |
| Cilium datapath | eBPF, kube-proxy replacement, VXLAN, BPF masquerading |
| Cilium security | NetworkPolicy, host firewall capability, WireGuard |
| Cilium observability | Hubble, Relay, UI, agent/operator metrics and Hubble metrics |
| Cilium services | LoadBalancer IPAM, L2 announcements, Gateway API, BGP control-plane |
| Cilium traffic features | Bandwidth Manager and BBR |
| Storage | Piraeus Operator / LINSTOR / DRBD |
| PostgreSQL and cache | Patroni PostgreSQL / Redis Sentinel |
| Application | WorkSync Helm chart |

Cilium is the only CNI installed in the new cluster. The historical Calico configuration and migration are retained as documentation only.

## Phase 0 — Preserve only irreplaceable files and repository changes

1. Confirm the rebuild branch is pushed to GitHub and CI is green.
2. Check whether personal files or uncommitted work exist outside the repository.
3. Push any wanted repository changes. Do not put credentials, private keys, kubeconfigs or populated Kubernetes Secrets into Git.

There is no mandatory VM, Kubernetes, database or old-partition backup for this clean rebuild. The previous cluster is disposable.

## Phase 1 — Install Omarchy

Follow [Omarchy Host Preparation](docs/rebuild/host-omarchy.md).

Use the official x86-64 installer and its supported encrypted Btrfs defaults. Confirm the intended NVMe device by model and capacity before choosing full-disk installation. Save the LUKS passphrase securely.

After first boot:

```bash
omarchy update
uname -a
findmnt -T / -o SOURCE,TARGET,FSTYPE,FSROOT,OPTIONS
lsblk -f
```

## Phase 2 — Prepare Btrfs lab storage

Clone the repository temporarily from GitHub, then create the dedicated lab subvolume:

```bash
git clone --branch rebuild/ryoku-k8s-cilium \
  https://github.com/kingm4th3rs/kubernetes-infrastructure-lab.git \
  "$HOME/kubernetes-infrastructure-lab"

cd "$HOME/kubernetes-infrastructure-lab"
sudo bash scripts/rebuild/prepare-btrfs-lab-storage.sh
```

The script creates the `@k8s-lab` Btrfs subvolume and mounts it at `/mnt/k8s-lab` using its UUID. It sets the NOCOW attribute on the empty VM image directory before any QEMU images are created. Source files and automation remain CoW and compressed.

Then clone the working branch into the lab volume:

```bash
git clone --branch rebuild/ryoku-k8s-cilium \
  https://github.com/kingm4th3rs/kubernetes-infrastructure-lab.git \
  /mnt/k8s-lab/kubernetes-infrastructure-lab
```

## Phase 3 — Prepare Omarchy for KVM/libvirt

```bash
cd /mnt/k8s-lab/kubernetes-infrastructure-lab
bash scripts/rebuild/prepare-omarchy-host.sh
```

The host bootstrap installs virtualization and automation packages, enables modular libvirt services, configures the default NAT network and creates the `k8s-lab` storage pool.

The libvirt DHCP range is `192.168.122.100–199`; the Cilium LoadBalancer IP pool is reserved separately at `192.168.122.240–249`.

Log out and back in after the script adds the account to the `libvirt` and `kvm` groups.

## Phase 4 — Prepare Kubespray and create cloud-init VMs

Prepare the isolated controller environment:

```bash
cd /mnt/k8s-lab/kubernetes-infrastructure-lab
bash scripts/rebuild/prepare-kubespray-controller.sh
```

Generate a new SSH key if one does not exist:

```bash
install -d -m 0700 "$HOME/.ssh"
ssh-keygen -t ed25519 -a 100 -f "$HOME/.ssh/id_ed25519" -C "k8s-lab-omarchy"
```

VM layout:

| VM | Role | Address | vCPU | RAM |
|---|---|---:|---:|---:|
| `k8s-cp-01` | Control plane + etcd | `192.168.122.11` | 2 | 4 GiB |
| `k8s-worker-01` | Worker | `192.168.122.21` | 2 | 4 GiB |
| `k8s-worker-02` | Worker | `192.168.122.22` | 2 | 4 GiB |

Create the guests:

```bash
SSH_PUBLIC_KEY_FILE="$HOME/.ssh/id_ed25519.pub" bash scripts/rebuild/create-vms.sh
bash scripts/rebuild/wait-for-cloud-init.sh
```

All three guests use the same checksum-pinned Ubuntu Noble cloud image, separate QCOW2 overlays, independent cloud-init instance IDs and seed ISOs. The workers receive two blank data disks: unused 30 GiB `/dev/vdb` and 20 GiB `/dev/vdc` for LINSTOR.

Verify SSH and Ansible inventory reachability:

```bash
source /mnt/k8s-lab/automation/kubespray-venv/bin/activate
ansible -i inventory/k8s-lab/inventory.ini all -m ping
```

## Phase 5 — Deploy Kubernetes with Cilium only

Validate and deploy:

```bash
bash scripts/validate-infrastructure-config.sh \
  /mnt/k8s-lab/automation/kubespray \
  /mnt/k8s-lab/automation/kubespray-venv

bash scripts/deploy-cluster.sh

# Kubespray copies the cluster admin kubeconfig into the inventory artifacts directory.
export KUBECONFIG="$PWD/inventory/k8s-lab/artifacts/admin.conf"
kubectl get nodes -o wide

bash scripts/verify-cluster.sh
```

If Ansible privilege escalation requires an interactive password, use:

```bash
ASK_BECOME_PASS=1 bash scripts/deploy-cluster.sh
```

The fresh profile enables Cilium's main advanced capabilities: eBPF kube-proxy replacement, VXLAN, BPF masquerading, Hubble and metrics, host firewall capability, L7/DNS policy proxying, LoadBalancer IPAM, L2 announcements, BGP control-plane support, WireGuard encryption, bandwidth management and BBR. Gateway API is activated in a second Helm upgrade after the matching CRDs are installed.

Cilium VXLAN uses UDP/8472. WireGuard uses UDP/51871. The host bootstrap scopes firewall rules to the private libvirt bridge.

After Kubespray finishes the initial Cilium deployment, the script installs the Gateway API standard CRDs, upgrades the existing Cilium Helm release to enable `gatewayAPI.enabled`, waits for the Cilium agent/operator rollout, and applies the Cilium L2 announcement policy. Cilium BGP control-plane support is enabled; a separate FRR/BGP peer and advertisements must be configured before BGP sessions or route advertisement can become active. L2 announcements use `enp1s0` and the reserved LoadBalancer range on the libvirt network; they are not announcements on the physical LAN.

## Phase 6 — Initialize fresh storage and databases

Follow [Storage, databases, and application rebuild](docs/rebuild/storage-and-applications.md).

Initialize only the new blank worker `/dev/vdc` disks after verifying serials and empty signatures. Build the LINSTOR LVM thin pools, install Piraeus, then deploy Patroni and Redis Sentinel.

Do not reuse old LVM/DRBD metadata or old database contents. Verify LINSTOR pools, Patroni leader/replica readiness and replication before deploying WorkSync.

## Phase 7 — Deploy WorkSync

Use [Quick Start](QUICKSTART.md) once PostgreSQL and Redis are healthy. It handles application image publication, secrets supplied by the operator, database setup, migrations, Helm deployment and application verification.

## Acceptance checks

The rebuild is complete when:

- Omarchy boots through LUKS and root snapshots work.
- `/mnt/k8s-lab` is mounted from the dedicated Btrfs subvolume.
- `/mnt/k8s-lab/images` has the NOCOW attribute before QEMU disks are created.
- All three Ubuntu guests complete cloud-init and are reachable by Ansible.
- All three Kubernetes nodes become Ready.
- Only Cilium is installed as the CNI.
- Cilium agents and operator are healthy; Hubble Relay/UI and metrics are available.
- Cross-node Pod connectivity, ClusterIP, DNS and NetworkPolicy function.
- Gateway API CRDs are Established and a Gateway can obtain an address from the Cilium LoadBalancer pool.
- L2 announcements work on the libvirt guest network.
- WireGuard encryption and Bandwidth Manager are enabled and verified.
- BGP control-plane CRDs are present; BGP peering is verified after the FRR peer is configured.
- LINSTOR storage pools, PostgreSQL replication, Redis Sentinel and WorkSync are healthy.

The one-control-plane/two-worker lab runs on a single physical host. It is a learning environment, not physical high availability.
