# Full Lab Rebuild

This is the operational entry point for migrating the physical host from Ubuntu to **Omarchy** and rebuilding the Kubernetes lab. Omarchy is the hypervisor/controller host; all Kubernetes guests remain Ubuntu Server VMs.

> **Destructive-operation warning:** Omarchy's full-disk install erases the selected drive. The historical lab data lived on a separate ext4 partition on the same physical NVMe device. Use the installer only after a verified external backup, and do not select the lab partition for formatting. The free-space option only installs into unallocated space; it does not preserve a partition you explicitly select for formatting.

> **Current scope:** host preparation, cloud-init VM creation, Kubespray controller setup, Cilium-first deployment, and post-deployment connectivity verification are scripted. Storage initialization/restore and database restoration still require deliberate operator steps. A successful Kubernetes deployment is not proof that LINSTOR, Patroni, Redis, or WorkSync data has been restored.

## Target rebuild profile

| Layer | Target |
|---|---|
| Host OS | Omarchy x86-64, stable channel |
| Hypervisor | KVM / QEMU |
| VM manager | libvirt system connection (`qemu:///system`) |
| Host storage | existing dedicated filesystem mounted at `/mnt/k8s-lab` |
| Guest OS | Ubuntu Server 24.04 Noble cloud image (digest locked in repo) |
| Guest provisioning | cloud-init for all three VMs; one seed ISO per VM |
| Kubernetes topology | 1 control-plane + etcd, 2 workers |
| Kubespray | `v2.32.0` |
| Kubernetes | `1.36.4` |
| Container runtime | containerd `2.3.8` |
| CNI | Cilium `1.20.6` |
| Cilium routing | VXLAN |
| Cilium IPAM | cluster-pool, `10.234.0.0/16`, `/24` per node |
| Service datapath | Cilium kube-proxy replacement; kube-proxy removed |
| Observability | Hubble, Relay, UI, and Metrics Server; Hubble metrics off by default |
| Storage | Piraeus Operator / LINSTOR / DRBD |
| PostgreSQL and cache | Patroni PostgreSQL / Redis Sentinel |
| Application | WorkSync Helm chart |

The compatibility decisions and source references are in [the rebuild version matrix](docs/rebuild/version-matrix.md).

## Phase 0 — Back up and verify before changing the host

Before installing Omarchy:

1. Push the intended repository changes to GitHub and ensure the rebuild branch is available.
2. Record the current disk and partition layout. Historical notes mention `/dev/nvme0n1p5`, but never assume that device name is still correct.
3. Copy the entire `/mnt/k8s-lab` filesystem to an external disk or another independent storage target.
4. Include all QCOW2 VM disks and their backing images, cloud-init user-data/meta-data/seed ISOs, libvirt domain XML, network/pool XML, Kubespray checkout, virtual environment/dependency lock, inventory, and scripts.
5. Preserve LINSTOR/DRBD worker disks and PostgreSQL/Redis backup material separately from the VM operating-system disks.
6. Verify the external copy is readable and that every QCOW2 backing-chain file is present.

Stop new application writes, then shut down Worker 01, Worker 02, and the control-plane VM cleanly. Run the repository backup gate from the current Ubuntu host:

```bash
BACKUP_ROOT="/media/$USER/EXTERNAL_BACKUP" \
  bash /mnt/k8s-lab/kubernetes-infrastructure-lab/scripts/rebuild/backup-before-omarchy.sh
```

Replace the example with the external drive's actual mounted path. The script refuses running VMs and backup partitions on the same physical device, copies the whole lab filesystem and libvirt definitions, and verifies file contents. Do not start the installer unless it reports PASS and the backup is independently readable.

Use the preflight commands in [Omarchy host preparation](docs/rebuild/host-omarchy.md). Do not start the installer until the backup has been checked.

## Phase 1 — Install Omarchy and restore the lab filesystem

Read [Omarchy Host Preparation](docs/rebuild/host-omarchy.md) first.

Use the official Omarchy x86-64 ISO. The installer always encrypts the selected installation using LUKS. Full-disk install erases the selected disk; the free-space installation option needs enough unallocated space. Review the live partition list carefully and preserve the existing `/mnt/k8s-lab` partition. If the installer does not show sufficient unallocated space, cancel instead of guessing: after the verified backup, either plan an offline shrink of only the old Ubuntu system partition or choose full-disk installation and restore `/mnt/k8s-lab` from the external backup. Save the LUKS passphrase securely.

After installation, mount the lab filesystem by its verified UUID at `/mnt/k8s-lab` and confirm:

```bash
findmnt /mnt/k8s-lab
df -hT /mnt/k8s-lab
ls -la /mnt/k8s-lab
test -d /mnt/k8s-lab/kubernetes-infrastructure-lab
test -d /mnt/k8s-lab/backups
```

Do not rely on the old device name or create a replacement empty directory if the filesystem is not mounted.

## Phase 2 — Prepare Omarchy for KVM/libvirt

Update Omarchy using its supported workflow:

```bash
omarchy update
```

Then prepare the host:

```bash
cd /mnt/k8s-lab/kubernetes-infrastructure-lab
bash scripts/rebuild/prepare-omarchy-host.sh
```

The script installs the Arch virtualization packages, enables modular libvirt sockets, verifies KVM, checks the default NAT network, adds narrow UFW rules for guest DHCP/DNS/forwarding when UFW is active, and creates or verifies the `k8s-lab` directory pool. It does not partition, format, create, delete, or modify VM disks.

Log out and back in after it adds your account to the `libvirt` and `kvm` groups. Because Omarchy encrypts its host installation, unlock the host before expecting libvirt and its autostart VMs to become available.

## Phase 3 — Prepare the pinned Kubespray controller

Run the repository helper:

```bash
cd /mnt/k8s-lab/kubernetes-infrastructure-lab
bash scripts/rebuild/prepare-kubespray-controller.sh
```

It checks out Kubespray `v2.32.0`, installs Python 3.12 with `uv`, and creates a dedicated virtual environment. On first run it resolves the Kubespray dependencies into a hash-checked lock file under `/mnt/k8s-lab/automation`; later runs synchronize the environment from that lock. Back up the lock with the automation directory.

Do not install Kubespray Ansible dependencies into Omarchy's system Python.

## Phase 4 — Create all Ubuntu VMs with cloud-init

Follow [VM and Kubespray preparation](docs/rebuild/vms-and-kubespray.md).

| VM | Role | Address | vCPU | RAM |
|---|---|---:|---:|---:|
| `k8s-cp-01` | Control plane + etcd | `192.168.122.11` | 2 | 4 GiB |
| `k8s-worker-01` | Worker | `192.168.122.21` | 2 | 4 GiB |
| `k8s-worker-02` | Worker | `192.168.122.22` | 2 | 4 GiB |

The new build uses the same SHA-256-pinned Canonical Noble `20261215` cloud-image snapshot for every VM. Each VM receives an independent QCOW2 root overlay, hostname, cloud-init instance ID, and seed ISO. The control plane is no longer installed interactively: all three guest OS instances are bootstrapped by cloud-init.

Create the VMs:

```bash
cd /mnt/k8s-lab/kubernetes-infrastructure-lab
SSH_PUBLIC_KEY_FILE="$HOME/.ssh/id_ed25519.pub" bash scripts/rebuild/create-vms.sh
```

Wait until cloud-init completes on all nodes:

```bash
bash scripts/rebuild/wait-for-cloud-init.sh
```

Then validate Ansible reachability:

```bash
source /mnt/k8s-lab/automation/kubespray-venv/bin/activate
ansible -i inventory/k8s-lab/inventory.ini all -m ping
```

The VM script refuses existing VM domains or destination files. If it fails part-way through, inspect the resulting files and libvirt state before taking any manual recovery action; do not blindly rerun it.

The workers get two blank data disks to preserve the expected Linux device ordering: an unused 30 GiB `/dev/vdb` and a 20 GiB `/dev/vdc` reserved as the LINSTOR candidate. Neither is partitioned, wiped, or initialized by the script.

## Phase 5 — Deploy a fresh Kubernetes cluster with Cilium

The active inventory is the source of truth for the new cluster:

- `kube_network_plugin: cilium`
- Cilium VXLAN tunnel mode and cluster-pool IPAM
- Pod pool `10.234.0.0/16`, with `/24` per node
- Cilium kube-proxy replacement; kube-proxy is not deployed
- NodeLocalDNS enabled; Cilium transparent DNS proxy disabled
- Hubble, Relay, and UI enabled through current Kubespray values
- Hubble metrics disabled by default to reduce benchmark overhead
- `kube_owner: root` for Kubespray's Cilium unprivileged-agent requirement; Ansible still logs in as `ubuntu`

Validate and deploy:

```bash
cd /mnt/k8s-lab/kubernetes-infrastructure-lab
bash scripts/validate-infrastructure-config.sh \
  /mnt/k8s-lab/automation/kubespray \
  /mnt/k8s-lab/automation/kubespray-venv

bash scripts/deploy-cluster.sh
bash scripts/verify-cluster.sh
```

If Ansible privilege escalation requires an interactive password, use:

```bash
ASK_BECOME_PASS=1 bash scripts/deploy-cluster.sh
```

The deployment is a fresh Cilium-first installation. Do not install Calico and repeat the previous in-place Calico-to-Cilium migration.

The verification script includes a cross-node Cilium test: it places the test server and client on different workers and checks direct Pod-IP traffic, ClusterIP, and DNS. This matters because healthy Cilium agent Pods alone do not prove that cross-node VXLAN traffic works.

## Phase 6 — Initialize or restore persistent storage

Read [Storage, databases, and application rebuild](docs/rebuild/storage-and-applications.md) and the [LINSTOR storage guide](docs/persistent-storage-piraeus-linstor-drbd.md).

The newly created worker disks are blank. Decide whether to initialize a fresh lab or manually restore from a verified backup:

- **Fresh lab:** initialize only the new `/dev/vdc` devices after verifying the serials and blank signatures. Create the `linstor_vg/thinpool` layout required by the committed Piraeus values. Keep `/dev/vdb` unused unless a future storage decision requires it.
- **Restore:** the VM provisioner does not automatically restore old LVM/DRBD disks or LINSTOR controller metadata. Restore only from verified images and follow the storage/DRBD recovery plan; never run `pvcreate`, `vgcreate`, `wipefs`, or `mkfs` on disks containing old metadata.

The prior Patroni state had a replica authentication/readiness issue. After any fresh database initialization, verify leader/replica state and local replication authentication before deploying WorkSync.

## Phase 7 — Deploy WorkSync and run benchmarks

Use the application [Quick Start](QUICKSTART.md) only after PostgreSQL and Redis are ready. It handles application image build/publish, secrets supplied by the operator, database setup, migrations, Helm install, and application verification.

The GitHub Actions Kind smoke test uses disposable PostgreSQL. It does not validate Omarchy, physical KVM/libvirt, the three VMs, Cilium VXLAN, LINSTOR/DRBD, Patroni, or Redis Sentinel on the rebuilt host.

Record the Omarchy version and kernel, VM hardware, Kubespray/Kubernetes/containerd/Cilium versions, storage and database releases, node placement, and benchmark conditions. Keep new results separate from the historical Calico/Cilium campaign.

## Historical records

The original Ubuntu host setup, manually installed control-plane OS, cloud-init worker creation, initial Calico deployment, and later Cilium migration remain documented as historical evidence. The new rebuild uses Omarchy on the host, cloud-init for all Ubuntu guests, and Cilium from the first Kubespray deployment.
