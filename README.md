# Kubernetes Infrastructure Lab

A hands-on Kubernetes infrastructure and application-performance lab built on local KVM/QEMU virtual machines. The project covers VM provisioning, Kubernetes with Kubespray, Calico-to-Cilium migration, eBPF networking, persistent storage, PostgreSQL and Redis high availability, observability, and application benchmarking.

This repository contains a dated record of the **previous live environment**, a new **Omarchy + Cilium-first rebuild profile**, and artifacts from earlier experiments. A manifest existing in Git does not prove that the corresponding component is currently installed.

> **State snapshot: 22 December 2026.** Runtime details below are based on cluster output captured on that date. Refresh the live cluster before treating a snapshot as an operational runbook.

## Start here

**Rebuilding the lab on Omarchy?** Start with the [Full Rebuild Guide](REBUILD.md). It covers the safe host migration, KVM/libvirt preparation, Ubuntu VM recreation, the pinned Kubespray/Cilium profile, and the separate restore-or-fresh-data decisions for LINSTOR, PostgreSQL, Redis, and WorkSync.

The target rebuild configuration is kept separately from the dated runtime evidence. See the [version matrix](docs/rebuild/version-matrix.md), [Omarchy host preparation](docs/rebuild/host-omarchy.md), and [VM/Kubespray guide](docs/rebuild/vms-and-kubespray.md).

New to the application? Begin with the [Quick Start](QUICKSTART.md). It walks through deploying the WorkSync application to an existing Kubernetes cluster, including image builds, required Secrets, PostgreSQL roles/databases, schema initialization, Helm installation, and verification.

The Quick Start is intentionally scoped to the application layer. It is **not** a clean-host, one-command rebuild of the entire infrastructure; review its fresh-cluster warnings before using the historical Kubespray or Patroni configuration.

The repository also runs a [disposable Kind deployment smoke test](.github/workflows/worksync-deployment-smoke.yml) that builds the application images, installs WorkSync against temporary PostgreSQL, applies both schemas, and checks API/frontend health. See the validation scope and exclusions in the Quick Start.


## What this project is about

The lab is designed as a practical learning environment. It explores how the infrastructure layers fit together rather than treating Kubernetes as a black box:

- Create and configure Ubuntu VMs on KVM/QEMU/libvirt.
- Historical build: the control-plane OS was installed manually, while both workers were provisioned from a common Ubuntu cloud image with cloud-init.
- New Omarchy rebuild: provision the control plane and both workers from one SHA-256-pinned Canonical Ubuntu Noble `20261215` cloud-image snapshot, using a separate cloud-init identity and seed for every VM.
- Install Kubernetes with Kubespray and Ansible.
- Historical networking campaign: install Calico, benchmark it, migrate to Cilium, and benchmark again. The new rebuild starts with Cilium directly.
- Explore Cilium VXLAN routing, eBPF service handling, kube-proxy replacement, Hubble, and network-flow troubleshooting.
- Provide persistent volumes using Piraeus Operator and LINSTOR.
- Run PostgreSQL with Patroni and Redis with Sentinel.
- Experiment with CloudNativePG, OpenEBS, and Redis Cluster, then remove unneeded components to keep resource consumption under control.
- Deploy equivalent employee-management backends implemented in Django and Go.
- Use k6 to compare application behaviour with different load profiles and cache settings.

## Recorded environment snapshot (22 December 2026)

| Layer | Current configuration |
|---|---|
| Hypervisor | KVM / QEMU / libvirt |
| VM network | libvirt NAT, 192.168.122.0/24 |
| Guest OS | Ubuntu Server 24.04.5 LTS |
| Kubernetes provisioning | Kubespray v2.32.0 / Ansible |
| Kubernetes | v1.36.4 |
| Container runtime | containerd 2.3.8 |
| Nodes | 1 control-plane + etcd, 2 workers |
| Active CNI | Cilium 1.20.2 |
| Cilium routing | VXLAN tunnel |
| Service CIDR | 10.233.0.0/18 |
| Current Cilium pod pool | 10.234.0.0/16, per-node /24 |
| Service datapath | Cilium kube-proxy replacement |
| Flow visibility | Hubble, Relay, and UI enabled |
| Resource metrics | Metrics Server |
| Persistent storage | Piraeus Operator + LINSTOR CSI |
| Active StorageClass | linstor-replicated |
| PostgreSQL | Patroni StatefulSet, two members |
| Redis | Redis replication with Sentinel |
| Application deployment | Helm |
| Load testing | k6 |

### Kubernetes nodes

| Node | Role | IP address |
|---|---|---|
| k8s-cp-01 | Control plane and etcd | 192.168.122.11 |
| k8s-worker-01 | Worker | 192.168.122.21 |
| k8s-worker-02 | Worker | 192.168.122.22 |

This is a **single-control-plane** cluster. The control plane and etcd are on the same VM, so the cluster does not have control-plane or etcd high availability.

See [Lab environment](docs/environment.md) for software versions, platform releases, storage configuration, and live-state caveats. See [Before Kubernetes: host, VM, and node preparation](docs/pre-kubernetes-host-and-vm-preparation.md) for the complete chronological checklist up to the first Kubespray run. See [Virtualization and node bootstrap](docs/virtualization-and-node-bootstrap.md) for the detailed VM build and guest preparation record. See [Kubespray and Kubernetes deployment](docs/kubespray-and-kubernetes-deployment.md) for the Ansible inventory, bootstrap configuration, original Calico installation, and cluster transition history. See [Cilium, eBPF, VXLAN, and Hubble](docs/cilium-networking-and-hubble.md) for the current networking datapath, migration history, observability, and CNI benchmark context. See [Persistent storage with Piraeus, LINSTOR, and DRBD](docs/persistent-storage-piraeus-linstor-drbd.md) for the LVM-thin layout, replicated StorageClass, CSI provisioning path, DRBD, and storage operations. See [PostgreSQL HA with Patroni and Redis Sentinel](docs/database-ha-patroni-redis-sentinel.md) for database replication, leader election, service discovery, Redis failover, application connections, and operational checks. See [Experiment history](docs/experiments.md) for the CNPG, RustFS, OpenEBS, and Redis Cluster experiments that were later removed. See [Architecture](docs/architecture.md) for how the components connect. See [Operations, backup and recovery](docs/operations-and-recovery.md) for routine health checks, troubleshooting order, backup boundaries and recovery decision guidance. See [Documentation completeness and evidence register](docs/documentation-completeness.md) for verified facts, historical gaps and recovery tests that remain open.

## Infrastructure history

### VM provisioning

**Previous build (historical):** the control-plane OS was installed manually. The worker VMs were created from one common Ubuntu base image and initialized with cloud-init. This describes the earlier environment, not the new rebuild procedure.

**New Omarchy rebuild:** the control plane and both workers must all use the same SHA-256-pinned Canonical Ubuntu Noble `20261215` cloud-image snapshot. Each VM receives its own QCOW2 root overlay, unique cloud-init instance identity, hostname, and seed ISO. Cloud-init performs first-boot guest initialization for all three VMs; no guest OS is installed interactively from an Ubuntu Server installer ISO. The implementation is in [`scripts/rebuild/create-vms.sh`](scripts/rebuild/create-vms.sh), and the steps are described in [the rebuild guide](REBUILD.md).

The addressing convention reserves 192.168.122.11–20 for control-plane nodes and assigns worker nodes from 192.168.122.21 onward.

### Calico and Cilium

Calico was initially installed through Kubespray and used for the first application benchmark campaign. The cluster was later migrated to Cilium and a separate Cilium benchmark campaign was run.

The live cluster currently uses Cilium 1.20.2, VXLAN tunnel routing, cluster-pool IPAM, and kube-proxy replacement. Hubble and its Relay/UI components are enabled in the current environment. Hubble was temporarily disabled during benchmark runs to reduce observability overhead, then enabled again afterwards.

The previous installation began with Calico/IPVS and was later migrated to Cilium. That is migration history, not the new rebuild sequence. The new rebuild profile selects Cilium from the first Kubespray deployment. Omarchy is the immediate host target; use [REBUILD.md](REBUILD.md) for the operational sequence.

### Storage and data services

The active storage layer is Piraeus Operator and LINSTOR. The active StorageClass is <code>linstor-replicated</code>, which uses the LINSTOR CSI driver, replica placement count 2, ext4, <code>WaitForFirstConsumer</code>, volume expansion, and a <code>Retain</code> reclaim policy.

The active database/cache stack is Patroni PostgreSQL and Redis Sentinel. CloudNativePG, OpenEBS, and Redis Cluster were installed and tested as experiments, then removed from the active cluster to reduce background resource consumption. Some manifests and retained PVCs remain for reference.

## WorkSync employee-management benchmark

The application lives in <code>projects/employee-management-benchmark</code>. It uses one shared React/TypeScript frontend source, deployed through backend-specific Nginx proxy configurations, with two interchangeable API implementations. See the [WorkSync project README](projects/employee-management-benchmark/README.md) for the feature set, backend logic, Django/Go API parity, and frontend architecture. See the [WorkSync deployment and benchmarking guide](docs/work-sync-application-and-benchmarking.md) for the Helm request paths, k6 methodology, and benchmark limitations. The application implements employee attendance and leave management using two backends:

- Django REST Framework / Python.
- Go / Gin / GORM.

The same browser workflows are used against either API. Kubernetes deploys two frontend entry points with distinct Nginx proxy configurations (Django NodePort 30080 and Go NodePort 30081); the source and page components remain shared.

The application includes employee and administrator roles, clock-in/clock-out, attendance history, leave requests, and administrative dashboards/review workflows.

The benchmark runner uses k6 to execute smoke, baseline, load, stress, spike, soak, breakpoint, availability, and controlled downtime/recovery scenarios. The matched [Calico/Cilium comparison report](projects/employee-management-benchmark/benchmarks/reports/cni-comparison-report.md) and [CSV data](projects/employee-management-benchmark/benchmarks/reports/cni-comparison-results.csv) preserve the per-run statuses and comparability caveats. It supports cache-enabled and cache-disabled modes using Redis Sentinel. When the target is <code>both</code>, Django and Go are tested sequentially, not simultaneously.

Start with the [WorkSync project README](projects/employee-management-benchmark/README.md).

## Repository map

| Path | Purpose |
|---|---|
| <code>REBUILD.md</code> | Omarchy host, KVM/libvirt, Ubuntu VM, Cilium-first Kubernetes, storage, database, and app rebuild sequence |
| <code>docs/rebuild/</code> | Omarchy host preparation, version matrix, VM/Kubespray, storage, and application rebuild guides |
| <code>QUICKSTART.md</code> | Start-to-finish WorkSync application deployment on an existing Kubernetes platform |
| <code>docs/environment.md</code> | VM provisioning, network plan, versions, current components, and caveats |
| <code>docs/pre-kubernetes-host-and-vm-preparation.md</code> | Chronological host, VM, cloud-init, Ubuntu, Ansible, and pre-Kubespray checklist |
| <code>docs/virtualization-and-node-bootstrap.md</code> | Detailed KVM/libvirt VM creation, cloud-init, and Ubuntu node preparation |
| <code>docs/kubespray-and-kubernetes-deployment.md</code> | Ansible inventory, Kubespray configuration, Kubernetes bootstrap, and CNI transition |
| <code>docs/cilium-networking-and-hubble.md</code> | Cilium, eBPF, VXLAN, kube-proxy replacement, Hubble, and network benchmarking |
| <code>docs/persistent-storage-piraeus-linstor-drbd.md</code> | Piraeus, LINSTOR, CSI, DRBD replication, LVM thin pools, and persistent workloads |
| <code>docs/database-ha-patroni-redis-sentinel.md</code> | PostgreSQL HA with Patroni, Redis Sentinel, application connections, and database operations |
| <code>docs/work-sync-application-and-benchmarking.md</code> | Shared frontend, Django/Go API parity, Helm deployment, k6 benchmarking, and fairness caveats |
| <code>projects/employee-management-benchmark/benchmarks/reports/cni-comparison-report.md</code> | Matched Calico/Cilium results, failures, throughput/latency metrics, and comparability limits |
| <code>projects/employee-management-benchmark/benchmarks/generate_cni_comparison_report.py</code> | Regenerate the CNI comparison from archived raw k6 results |
| <code>docs/architecture.md</code> | End-to-end infrastructure and application architecture |
| <code>docs/operations-and-recovery.md</code> | Routine operations, troubleshooting, backup inventory, recovery boundaries and untested recovery scenarios |
| <code>docs/documentation-completeness.md</code> | Documentation coverage, evidence labels, historical gaps and recovery test register |
| <code>inventory/k8s-lab/</code> | Kubespray Ansible inventory and group variables |
| <code>scripts/rebuild/backup-before-omarchy.sh</code> | Require stopped VMs, copy the lab filesystem to a separate physical disk, and verify contents/backing chains |
| <code>scripts/rebuild/prepare-omarchy-host.sh</code> | Omarchy KVM/libvirt/UFW, kubectl, Helm, Podman, and rsync host preparation with filesystem and pool safety checks |
| <code>scripts/rebuild/create-vms.sh</code> | Create three Ubuntu cloud-init VMs from the SHA-256-pinned cloud image; create blank worker data disks |
| <code>scripts/rebuild/prepare-kubespray-controller.sh</code> | Set up pinned Kubespray, Python 3.12, and hash-locked dependencies |
| <code>scripts/rebuild/wait-for-cloud-init.sh</code> | Wait for SSH and cloud-init completion on all three Ubuntu guests |
| <code>scripts/test-cilium-connectivity.sh</code> | Verify cross-node Pod-IP traffic and Cilium Service/DNS connectivity |
| <code>scripts/validate-infrastructure-config.sh</code> | Validate Kubespray inventory values and playbook syntax |
| <code>scripts/deploy-cluster.sh</code> | Version-pinned Kubespray Cilium-first cluster deployment helper |
| <code>scripts/verify-cluster.sh</code> | Cluster verification helper |
| <code>manifests/storage/</code> | LINSTOR and previous OpenEBS storage configurations |
| <code>manifests/databases/</code> | Patroni, CNPG, Redis Sentinel, and Redis Cluster manifests/values |
| <code>manifests/operators/</code> | Operator installation manifests, including the former CNPG experiment |
| <code>projects/employee-management-benchmark/README.md</code> | WorkSync features, shared frontend, backend logic, API parity, and benchmark usage |
| <code>projects/employee-management-benchmark/</code> | Application source, Helm deployment, and benchmark suite |

## Quick inspection

The following commands are read-only:

~~~bash
# Cluster version and nodes
kubectl version
kubectl get nodes -o wide

# Installed Helm releases and running pods
helm list -A
kubectl get pods -A -o wide

# Storage classes and claims
kubectl get storageclass
kubectl get pvc -A

# Node and pod resource metrics (requires Metrics Server)
kubectl top nodes
kubectl top pods -A

# Cilium and Hubble
cilium status -n kube-system
kubectl get pods -n kube-system | grep -E 'cilium|hubble'
~~~

## Current-state caveats

- The 22 December runtime snapshot used Cilium 1.20.2. The new rebuild profile separately pins Cilium 1.20.6 with Kubernetes 1.36.4; it is intended for a fresh cluster, not as an in-place upgrade of the historical runtime.
- CloudNativePG and OpenEBS were previously installed/tested, but are absent from the captured live cluster.
- Redis Cluster was previously installed/tested, but is not running now. Six PVCs with Redis Cluster naming remain Bound because the LINSTOR StorageClass uses a Retain policy.
- The latest Patroni snapshot showed patroni-0 as Leader on Worker 02 and patroni-1 as Replica on Worker 01. patroni-1 was Running but not Ready (0/1). Patroni reported zero replication lag, while earlier logs showed a local replication-authentication error. These are separate signals and require further diagnosis.
- The benchmark placement design aimed to put the PostgreSQL primary on Worker 01 to match the Calico test placement. That is not the role placement in the latest captured snapshot; the current leader is on Worker 02.
- The uploaded command history records the initial VM definitions as 2 vCPUs, 4 GiB RAM, and a 40 GiB virtual disk per VM. The default libvirt URI is `qemu:///session`, but the lab VMs are registered under `qemu:///system`; use the latter to inspect them.

## Security automation

See [SECURITY.md](SECURITY.md) for the private vulnerability reporting policy.

The repository includes automated checks for common supply-chain and source-code risks:

- **Secret scanning:** `.github/workflows/secret-scanning.yml` scans all reachable Git history on pushes, pull requests, manual runs, and a weekly schedule. The Gitleaks release archive is checksum-verified before execution.
- **Static analysis:** `.github/workflows/codeql.yml` runs CodeQL against Go, Python, and JavaScript/TypeScript.
- **Dependency updates:** `.github/dependabot.yml` checks GitHub Actions, npm, Go modules, and the project Dockerfiles weekly.
- **Local-file protection:** `.gitignore` excludes local environment files, credentials, database dumps, VM images, Python caches, and build output while retaining example environment templates.

These checks do not replace credential rotation after a confirmed leak, Kubernetes access controls, or GitHub branch protection.

## Reproducibility and safety

This is a homelab and learning project, not a production-ready reference architecture. It has one control-plane node, local virtualized storage, and lab-specific IP addresses. Review manifests, resource requests/limits, secrets, reclaim policies, topology constraints, and network allow-lists before applying them elsewhere.

Do not commit passwords, private keys, kubeconfig files, access tokens, or populated Secret manifests. Keep real credentials outside Git and supply them to the cluster through an appropriate secret-management workflow.

## License

No license is currently declared in this repository. Until a license is added, reuse and redistribution are subject to the default copyright rules.
