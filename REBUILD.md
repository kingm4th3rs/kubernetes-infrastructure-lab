# Full Lab Rebuild

This guide is the entry point for rebuilding the homelab on a freshly installed **Ryoku / Arch Linux host**. It separates the host OS from the Kubernetes guest OS: the host runs KVM/libvirt, while the Kubernetes nodes remain Ubuntu Server guests.

> **Destructive-operation warning:** installing Ryoku to an entire physical disk erases every partition on that disk, including the historical `/mnt/k8s-lab` ext4 partition. Back up the repository, VM disks, cloud-init files, and database/storage data to a separate physical device before changing partitions. Do not select whole-disk installation until the backup has been verified.

> **Scope:** host preparation and Ubuntu VM creation are scripted and statically validated in CI. Kubernetes is deployed through the pinned Kubespray wrapper. Stateful data restoration and fresh LINSTOR/Patroni/Redis initialization remain separate, explicitly reviewed operations; a successful Kubernetes deployment does not prove that persistent data or application services have been restored.

## Rebuild target

| Layer | Target |
|---|---|
| Host OS | Ryoku Linux, Arch edition |
| Hypervisor | KVM / QEMU |
| VM manager | libvirt, system connection |
| Host storage | dedicated filesystem mounted at `/mnt/k8s-lab` |
| Guest OS | Ubuntu Server 24.04.5 LTS |
| Kubernetes topology | 1 control-plane + etcd, 2 workers |
| Kubespray | `v2.32.0` |
| Kubernetes | `1.36.4` |
| Container runtime | containerd `2.3.8` |
| CNI | Cilium `1.20.6` |
| Cilium routing | VXLAN |
| Cilium IPAM | cluster-pool, `10.234.0.0/16`, `/24` per node |
| Service datapath | Cilium kube-proxy replacement |
| Observability | Hubble, Relay, UI, and Metrics Server; Hubble metrics off by default |
| Storage | Piraeus Operator / LINSTOR / DRBD |
| PostgreSQL and cache | Patroni PostgreSQL / Redis Sentinel |
| Application | WorkSync Helm chart |

The version constraints are explained in [the rebuild version matrix](docs/rebuild/version-matrix.md).

## Phase 0 — Protect and verify the existing lab

Before installing Ryoku:

1. Push all intended Git changes to GitHub.
2. Copy `/mnt/k8s-lab` to an external disk or another independent storage target.
3. Include the VM images, all backing images, cloud-init files, libvirt XML/network definitions, Kubespray inventory and virtual environment lock information.
4. Preserve the LINSTOR/DRBD worker disks and the PostgreSQL/Redis backup material separately from the VM operating-system disks.
5. Verify that the external copy is readable and that the backup includes every QCOW2 backing file required by the overlays.

The current inventory snapshot recorded `/mnt/k8s-lab` on `/dev/nvme0n1p5`, formatted as ext4. Treat that as historical information, not a substitute for checking the live partition table immediately before installation.

## Phase 1 — Install Ryoku without losing the lab data

Read [Ryoku host preparation](docs/rebuild/host-ryoku.md) first.

Install the Arch edition of Ryoku, preserving or restoring the dedicated lab filesystem. Do not format the partition that contains `/mnt/k8s-lab`. After first boot, mount it by UUID and verify:

```bash
findmnt /mnt/k8s-lab
df -hT /mnt/k8s-lab
ls -la /mnt/k8s-lab
```

Only proceed when the expected repository, backup, image, and automation directories are present.

## Phase 2 — Prepare KVM and libvirt on Ryoku

Run the host preparation script after the lab filesystem is mounted:

```bash
cd /mnt/k8s-lab/kubernetes-infrastructure-lab
bash scripts/rebuild/prepare-ryoku-host.sh
```

The script prepares the host only. It does not create virtual machines; that is a separate operation in Phase 3.

The script installs the Arch virtualization packages, enables modular libvirt sockets, checks the default NAT network, and creates or verifies the `k8s-lab` directory pool. It does not create or delete VM disks.

Log out and back in after it adds the account to the `libvirt` and `kvm` groups.

## Phase 3 — Recreate the Ubuntu virtual machines

Follow [VM and Kubespray preparation](docs/rebuild/vms-and-kubespray.md).

The intended addresses remain:

| VM | Role | Address | vCPU | RAM |
|---|---|---:|---:|---:|
| `k8s-cp-01` | Control plane + etcd | `192.168.122.11` | 2 | 4 GiB |
| `k8s-worker-01` | Worker | `192.168.122.21` | 2 | 4 GiB |
| `k8s-worker-02` | Worker | `192.168.122.22` | 2 | 4 GiB |

For the new rebuild, use a common Ubuntu Noble cloud image and distinct cloud-init identities for all three VMs. The earlier manually installed control-plane VM and cloud-init workers are historical provisioning details; using one image and cloud-init for all nodes makes the new run repeatable.

Do not reuse an old worker disk containing LINSTOR/DRBD metadata as an empty disk. Decide whether to restore the existing storage data or initialize a genuinely fresh storage pool.

## Phase 4 — Deploy Kubernetes with Cilium from the first install

The checked-in inventory is the source of truth for the new Kubernetes profile:

- `kube_network_plugin: cilium`
- Cilium VXLAN tunnel mode
- Cilium cluster-pool IPAM
- Pod pool `10.234.0.0/16`, per-node prefix `/24`
- Cilium kube-proxy replacement
- kube-proxy not deployed
- NodeLocalDNS retained, with Cilium transparent DNS proxy disabled
- Hubble, Relay, and UI enabled through the current Kubespray Hubble settings
- Cilium Hubble metrics disabled with an empty `cilium_hubble_metrics` list to reduce benchmark noise

This is a **fresh Cilium installation**. Do not install Calico and then repeat the old in-place Calico-to-Cilium migration. The Calico files and documentation remain for experiment history only.

Validate the inventory and the Kubespray playbook before deployment:

```bash
bash scripts/validate-infrastructure-config.sh \
  /mnt/k8s-lab/automation/kubespray \
  /mnt/k8s-lab/automation/kubespray-venv

bash scripts/deploy-cluster.sh
bash scripts/verify-cluster.sh
```

The deployment wrapper refuses to run with an untagged or different Kubespray checkout. If the Ubuntu guest user needs a sudo password, run:

```bash
ASK_BECOME_PASS=1 bash scripts/deploy-cluster.sh
```

## Phase 5 — Restore or initialize storage and databases

Follow the existing [persistent storage guide](docs/persistent-storage-piraeus-linstor-drbd.md), then the [Patroni and Redis Sentinel guide](docs/database-ha-patroni-redis-sentinel.md).

This phase requires an explicit choice:

- **Restore:** restore the required LINSTOR controller metadata, DRBD resources, PostgreSQL state, and Redis configuration from verified backups. Avoid creating new PVs over disks containing existing DRBD metadata.
- **Fresh lab:** initialize the data disks and database services from scratch. Only do this after deciding that old data can be discarded.

A Running Patroni Pod or Redis Pod is not sufficient proof of database replication or service readiness. Verify leader/replica state, replication, Sentinel discovery, PVC/PV bindings, and application-level connectivity.

## Phase 6 — Deploy WorkSync and run the benchmark

Use the application [Quick Start](QUICKSTART.md) after PostgreSQL and Redis are ready. The app smoke workflow in GitHub Actions tests the application deployment against disposable PostgreSQL; it does not test LINSTOR, Patroni, Redis Sentinel, Cilium on the host, or the physical VM environment.

Run the benchmark only after checking the cluster's resource pressure, node placement, cache configuration, Cilium health, and database replication. Store the new benchmark results separately from the historical Calico/Cilium campaign.

## Historical records

The original Ubuntu-host preparation, VM provisioning, Calico installation, and subsequent Cilium migration are retained in the existing documentation as a record of what was done previously. They are not the new rebuild instructions. Start with the documents under `docs/rebuild/` for a clean rebuild.
