# Experiment History

This guide distinguishes technologies that were installed and tested from components that remain active in the current cluster. It is based on the uploaded host command history and checked-in manifests. A command showing that a resource was applied or queried is not automatically proof that a complete backup, failover, or production-grade test succeeded.

The aim of these experiments was to learn how alternative infrastructure components behave while keeping the final cluster light enough to run on the available host and three VMs.

## 1. Calico to Cilium

### Calico: original CNI

Calico was the original network plugin installed as part of the Kubespray bootstrap. The first employee-management application benchmark campaign used Calico. The historical Calico variables are preserved under `inventory/archive/network-plugins/`; the active Kubespray inventory now selects Cilium for fresh rebuilds. The old Calico pod CIDR and IPVS configuration remain experiment history only.

The Calico benchmark results remain archived under the employee-management benchmark project.

### Cilium: current CNI

The cluster was later migrated to Cilium. Cilium is now the active CNI and the live Helm release is version 1.20.2.

The captured active settings include VXLAN tunnel routing, cluster-pool IPAM using 10.234.0.0/16, per-node pod allocation of /24, and kube-proxy replacement. Hubble is enabled with Relay and UI.

The command history records a migration-preparation stage that backed up Kubernetes and Helm state and inspected the existing Calico IP pools and node CNI configuration before changing networking. The detailed networking design, observed live configuration, Hubble operation, and benchmark implications are documented in [Cilium, eBPF, VXLAN, and Hubble](cilium-networking-and-hubble.md). The exact intermediate commands and failed Helm values were not fully preserved, so the guide distinguishes the confirmed high-level sequence from unreconstructed implementation details.

### Hubble and benchmark runs

Hubble, Relay, UI, and metrics were enabled again through a Cilium Helm upgrade after the Cilium benchmark work. Hubble had been temporarily disabled during benchmark runs to reduce observability overhead, then enabled afterwards.

This matters when reading the historical k6 results: the benchmark methodology intentionally changed the observability state during the tests. The current state has Hubble enabled.

## 2. OpenEBS LVM LocalPV experiment

OpenEBS LVM was explored as an alternative to LINSTOR for persistent local volumes.

The history records this workflow:

1. Install the OpenEBS LVM Helm release in namespace `openebs`.
2. Create the `openebs-lvm` StorageClass.
3. Prepare a volume group named `openebs-vg` on a worker node.
4. Create a test PVC and mount it into a test pod.
5. Write a marker file to the mounted volume.
6. Delete the test pod, recreate it, and read the marker file again.

The history explicitly shows the marker file being read after the pod had been recreated. This demonstrates persistence across pod recreation; it does not test node loss or physical storage failure.

### Cleanup

OpenEBS was later removed to reduce resource consumption. The history records cleanup of the test workload and PVC/PV, removal of the test logical volume from `openebs-vg`, Helm uninstall, removal of the OpenEBS StorageClass and custom resources, and deletion of node labels used by OpenEBS.

The current cluster snapshot confirms that OpenEBS is not active and LINSTOR is the only StorageClass currently registered. A later guest-level LVM inspection clarifies the storage cleanup boundary: both workers still have a 30 GiB physical volume (<code>/dev/vdb1</code>) assigned to <code>openebs-vg</code>, but the group has zero logical volumes and all 30 GiB free. The OpenEBS Kubernetes components and test LV were removed, while the empty LVM volume group and PV signature were left behind. This is residual disk configuration, not an active provisioner.

The repository retains the OpenEBS values and test manifests for reference. They describe an alternative-storage experiment, not active prerequisites for the current cluster. Do not delete or repurpose the residual PV/VG without first confirming that the retained storage is no longer needed.

## 3. CloudNativePG and RustFS backup-storage experiment

CloudNativePG was installed as a separate PostgreSQL operator experiment.

### Operator and database cluster

The command history shows CloudNativePG 1.30.2 installed from its release manifest. The operator Deployment was waited on until Available, and its PostgreSQL CRDs were checked.

A PostgreSQL Cluster resource was then created with these key settings:

| Setting | Experiment value |
|---|---|
| Cluster name | `postgresql` |
| Namespace | `postgresql` |
| Instances | 1 |
| PostgreSQL image | `ghcr.io/cloudnative-pg/postgresql:18.7-system-trixie` |
| Initial database | `app` |
| Initial owner | `app` |
| StorageClass | `linstor-replicated` |
| Storage request | 5 GiB |
| Resource requests | 250m CPU, 512Mi memory |
| Resource limits | 500m CPU, 1Gi memory |

This was a single-instance CNPG Cluster, not a three-instance HA deployment.

### Barman Cloud plugin

The Barman Cloud plugin chart was installed in namespace `cnpg-system`, with resource requests and limits reduced to suit the small lab. The ObjectStore CRD was checked after installation.

### RustFS as an S3-compatible target

RustFS was deployed separately in namespace `backup-storage` using one Deployment replica and a 5 GiB `linstor-replicated` PVC. The service exposed the S3 API on port 9000 and the console on port 9001. The deployment used a ClusterIP Service and health checks against `/health`.

The history shows test clients used the in-cluster RustFS endpoint to create a bucket named `cnpg-backups` and query the bucket list. The CNPG Barman ObjectStore manifest used the same S3 endpoint, with gzip compression configured for WAL and data.

Important distinction: the history proves that the RustFS service and bucket were exercised and that a CNPG ObjectStore resource was applied. It does **not** establish that a CNPG backup completed or that a restore from the ObjectStore succeeded. Do not describe this as a verified backup-and-restore test.

### Cleanup

The experiment was removed to reduce background workload:

- The ObjectStore resource was deleted.
- The Barman Cloud plugin Helm release was uninstalled.
- The CNPG operator manifest was deleted.
- The CNPG Cluster was deleted.
- The RustFS namespace was deleted.
- Retained LINSTOR PVs and their resource definitions for the experiment were explicitly cleaned up.
- The PostgreSQL namespace and the now-unused Barman ObjectStore CRD were removed.

The latest cluster snapshot shows no CNPG CRDs or operator pods and no RustFS workload. The manifests remain in the repository as records of the experiment.

## 4. Redis Cluster experiment

Redis Cluster was installed using the Bitnami Redis Cluster Helm chart 13.0.4. The final recorded configuration used the legacy Redis Cluster image repository and tag `8.2.1-debian-12-r0`.

The experiment was configured with:

| Setting | Value |
|---|---|
| Redis nodes | 6 |
| Replicas per primary | 1 |
| Service | ClusterIP |
| Persistent storage | Enabled |
| StorageClass | `linstor-replicated` |
| PVC size | 2 GiB per pod |
| PVC retention | Retain when scaled or deleted |
| Placement | Soft anti-affinity plus topology spread constraint |

The command history records inspection of Redis Cluster state and node membership, cross-node key access, controlled pod deletion/recreation, and manual failover attempts. It also records troubleshooting of pod distribution and network policy rules for Redis client and cluster-bus ports.

This was a substantial experiment in Redis Cluster partitioning and replica-promotion behaviour, but the history includes troubleshooting iterations. It should not be described as a fully successful resilience test without a final result artifact showing the intended failover outcome.

### Why its PVCs still appear

The Helm values enabled PVC retention when the StatefulSet was scaled or deleted. The Helm release was later uninstalled, but the latest cluster snapshot still shows six Bound PVCs named for `redis-cluster`.

Removing the application release does not automatically delete retained claims or their backing storage. The active cache is Redis Sentinel, not Redis Cluster.

## 5. Redis Sentinel selected for the active application stack

The current database/cache architecture, application endpoints, and failover behavior are documented in [PostgreSQL HA with Patroni and Redis Sentinel](database-ha-patroni-redis-sentinel.md).

The active LINSTOR-backed PVC configuration and storage-replication architecture are explained in [Persistent storage with Piraeus, LINSTOR, and DRBD](persistent-storage-piraeus-linstor-drbd.md).

After the Redis Cluster experiment, Redis Sentinel was chosen for the employee-management application's cache layer.

The active Helm release uses Redis replication with Sentinel enabled. Its values configure a Sentinel master set named `mymaster`, quorum 2, AOF persistence, and LINSTOR-backed 2 GiB storage for each Redis data pod.

The employee application uses Sentinel-based master discovery. Cache-enabled and cache-disabled modes are part of the Django-versus-Go benchmark design.

## 6. Metrics Server lifecycle

The command history shows Metrics Server was installed and removed during the earlier operator cleanup phase. It was later installed again using Helm chart 3.14.0. An image-pull problem with the original image reference led to the EKS Distro image being configured:

~~~text
public.ecr.aws/eks-distro/kubernetes-sigs/metrics-server:v0.7.2-eks-1-30-26
~~~

The 22 December 2026 live snapshot showed the Metrics Server pod Running and the `v1beta1.metrics.k8s.io` APIService Available. Therefore:

- Metrics Server was not available during the historical Calico benchmark report, so that report does not include CPU/memory comparisons.
- Metrics Server is active in the latest captured cluster state and can provide current `kubectl top` readings.

## 7. Current versus historical components

| Component | Status in the latest captured cluster |
|---|---|
| Calico | Historical; replaced by Cilium |
| Cilium | Active |
| Hubble / Relay / UI | Active |
| Piraeus Operator / LINSTOR | Active |
| OpenEBS LVM | Removed after persistence experiment |
| CloudNativePG | Removed after single-instance operator experiment |
| Barman Cloud plugin | Removed |
| RustFS | Removed after S3 endpoint/ObjectStore experiment |
| Redis Cluster | Removed; six retained PVCs remain |
| Redis Sentinel | Active |
| Patroni PostgreSQL | Active |
| Metrics Server | Active |

## 8. Using command history as evidence

The uploaded host history is useful evidence of how the environment evolved, but it is not itself a clean deployment runbook. It contains repeated commands, failed experiments, temporary overrides, troubleshooting snippets, and sensitive operations.

For future documentation:

- Prefer committed manifests and Helm values for the final intended configuration of an experiment.
- Use terminal history to explain why a component was installed, what was tested, what failed, and how it was removed.
- Distinguish an installation command from a verification result.
- Do not infer a successful backup, restore, failover, or data-recovery test unless a result is present.
- Never publish credentials, private keys, access tokens, kubeconfigs, or populated security objects from a shell history.
