# Persistent Storage with Piraeus, LINSTOR, and DRBD

This guide explains the persistent-storage layer used by the lab: the worker disks, LVM thin pools, Piraeus Operator, LINSTOR, the CSI driver, DRBD replication, and the Kubernetes workloads that consume the volumes.

It describes the repository configuration and the environment snapshot captured on **22 December 2026**. It is not a claim that every historical experiment is still installed, and it is not a production storage runbook.

## 1. Storage architecture at a glance

The active storage path is:

~~~text
Kubernetes workload
  │
  ├── PersistentVolumeClaim (PVC)
  │       └── StorageClass: linstor-replicated
  │               └── LINSTOR CSI provisioner
  │
  ▼
Piraeus Datastore
  ├── Piraeus Operator
  │     └── reconciles the LINSTOR cluster resources
  ├── LINSTOR Controller
  │     └── chooses placement and coordinates volume operations
  ├── LINSTOR Satellites
  │     └── manage storage on eligible worker nodes
  └── LINSTOR CSI Controller + CSI Node plugin
        └── create, attach, mount, and unmount Kubernetes volumes
  │
  ▼
DRBD replicated block device
  ├── Worker 01 local backing volume
  │     └── LVM thin LV
  │           └── linstor_vg / thinpool
  │                 └── /dev/vdc (20 GiB virtual disk)
  └── Worker 02 local backing volume
        └── LVM thin LV
              └── linstor_vg / thinpool
                    └── /dev/vdc (20 GiB virtual disk)
  │
  └── ext4 filesystem mounted inside the workload Pod
~~~

The important distinction is that LINSTOR manages the storage resources and placement, DRBD replicates the block-device data between nodes, and Kubernetes/CSI handles the request and mount lifecycle.

The two storage nodes are Kubernetes worker VMs. The control-plane VM is not selected as a storage node.

## 2. Piraeus and LINSTOR versions

The 22 December 2026 Helm snapshot recorded:

| Release | Namespace | Chart | Chart version | App version |
|---|---|---|---:|---:|
| piraeus-operator | piraeus-datastore | piraeus | 2.12.1 | v2.12.1 |
| linstor-cluster | piraeus-datastore | linstor-cluster | 1.3.2 | v2.10.0 |

The active Kubernetes StorageClass is <code>linstor-replicated</code>, using the provisioner <code>linstor.csi.linbit.com</code>.

These are captured versions, not a recommendation to install the same versions without checking the current compatibility matrix and release documentation.

## 3. Piraeus Datastore components

Piraeus Datastore packages the Kubernetes integration around LINSTOR. The responsibilities are split across several components.

### 3.1 Piraeus Operator

The Operator watches Piraeus custom resources and reconciles the requested storage-cluster configuration. It creates and maintains the LINSTOR-related Kubernetes resources, including the controller, satellites, and CSI components.

In this lab the Operator and cluster chart are installed in the <code>piraeus-datastore</code> namespace.

### 3.2 LINSTOR Controller

The LINSTOR Controller coordinates cluster-wide storage operations:

- Tracks LINSTOR nodes and storage pools.
- Chooses where resources should be placed.
- Creates and changes resource definitions.
- Coordinates the Satellites when a volume is provisioned, resized, or otherwise changed.
- Exposes the LINSTOR API used by the CSI driver and Operator.

The controller is the control plane for the LINSTOR storage system. It is not the data path for every read and write to a mounted volume.

### 3.3 LINSTOR Satellites

A Satellite runs on a storage node and performs the node-local work needed by LINSTOR. It registers the node, reports and manages its storage pools, and configures local volume resources.

The Satellites interact with the host kernel and storage stack. They are not ordinary unprivileged application containers: their job requires access to host storage and DRBD functionality.

In this lab, the storage-node label is used to limit which workers receive the LINSTOR storage configuration.

### 3.4 LINSTOR CSI Controller and CSI Node plugin

Kubernetes talks to the storage system through the Container Storage Interface (CSI).

The CSI controller handles volume lifecycle requests such as provisioning, deletion, and expansion. It translates Kubernetes storage objects—such as StorageClasses, PVCs, PVs, and snapshots—into LINSTOR operations.

The CSI Node plugin runs on the Kubernetes node where kubelet needs to mount or unmount a volume. It performs the node-side mount lifecycle so that the workload Pod can see the filesystem at its configured mount path.

The controller and node plugin have different jobs: one coordinates storage resources; the other performs node-local mount operations.

### 3.5 DRBD

DRBD is the block-level replication mechanism used by LINSTOR for replicated volumes. LINSTOR configures the DRBD resources; DRBD keeps the block-device copies on the selected nodes coordinated.

For a volume with a placement count of two, the intended result is two copies of that volume on two eligible storage nodes. It does not mean two additional replicas plus an original copy.

The repository does not pin a DRBD replication protocol, replication network interface, or protocol-specific tuning in the checked-in StorageClass. Do not infer those values from the placement count alone; inspect the live LINSTOR resource properties and DRBD state when those details matter.

## 4. Worker disk layout

The live snapshot captured on 22 December 2026 used three disks per worker: `/dev/vda` for Ubuntu, `/dev/vdb` for the residual OpenEBS LVM experiment, and `/dev/vdc` for LINSTOR. The new Omarchy rebuild creates fresh, blank worker data disks with the same device ordering: `/dev/vdb` is an unused 30 GiB disk and `/dev/vdc` is the 20 GiB LINSTOR candidate. The VM script does not copy old PV/DRBD metadata onto either disk.

For a genuinely fresh LINSTOR setup, initialize only the verified new `/dev/vdc` device on each storage worker. Do not run storage initialization commands on restored disks or before making an explicit fresh-data decision. The rebuild choice is documented in [Storage, databases, and application rebuild](rebuild/storage-and-applications.md).



Each worker VM has three virtual disks in the captured guest layout:

| Guest device | Virtual capacity | Role |
|---|---:|---|
| <code>/dev/vda</code> | 40 GiB | Ubuntu operating-system disk |
| <code>/dev/vdb</code> | 30 GiB | Former OpenEBS LVM experiment |
| <code>/dev/vdc</code> | 20 GiB | Active LINSTOR storage backing disk |

The 22 December 2026 guest inspection found the following LVM layout on both workers:

| Worker | Physical volume | Volume group | PV size | Free in VG |
|---|---|---|---:|---:|
| k8s-worker-01 | <code>/dev/vdc</code> | <code>linstor_vg</code> | 20 GiB | about 4 GiB |
| k8s-worker-02 | <code>/dev/vdc</code> | <code>linstor_vg</code> | 20 GiB | about 4 GiB |

The <code>/dev/vdc</code> device is used directly as an LVM physical volume; the captured layout did not show a partition table on it.

The <code>linstor_vg</code> volume group contains an LVM thin pool named <code>thinpool</code>. The thin-pool data logical volume was approximately **15.96 GiB** on each worker. The rest of the volume group—approximately 4 GiB—was free at the time of inspection.

### 4.1 What LVM thin provisioning means here

A normal, thick-provisioned logical volume reserves its requested capacity from the volume group when it is created. An LVM thin logical volume has a virtual capacity, but physical data blocks are allocated from the thin pool as data is written.

This allows the sum of thin logical-volume sizes to exceed the thin-pool data capacity. It is useful for a small lab, but it is not free capacity: the thin pool still has a finite amount of physical space.

The observed thin logical volumes on **each** worker were:

- Two 5 GiB volumes.
- Nine 2 GiB volumes.
- 28 GiB total virtual volume capacity per worker.

The 28 GiB figure is the sum of the logical volume sizes, not the amount of physical data stored in the thin pool. The pool's actual data and metadata utilization must be measured separately.

Keep an eye on both thin-pool data utilization and metadata utilization. A thin pool can run out of metadata or data blocks even while an individual thin LV still reports a large virtual free space.

### 4.2 The old OpenEBS volume group is not active storage

Each worker also has a separate 30 GiB physical volume at <code>/dev/vdb1</code>, assigned to <code>openebs-vg</code>.

The captured state showed:

- 30 GiB in each <code>openebs-vg</code>.
- Zero logical volumes in the group.
- All 30 GiB free.
- No active OpenEBS operator or StorageClass in the captured cluster.

This is leftover guest LVM configuration from the earlier OpenEBS LVM experiment. It is not part of the current LINSTOR pool, and it does not mean OpenEBS is still installed.

Do not repurpose or wipe this disk just because OpenEBS is no longer active. First confirm that no retained data, PV, or recovery requirement depends on it.

## 5. Selecting storage nodes

The workers are labelled for Piraeus storage:

~~~bash
kubectl get nodes -L piraeus.io/storage-node
~~~

The intended label value is:

~~~text
piraeus.io/storage-node=true
~~~

The checked-in <code>manifests/storage/linstor-cluster-values.yaml</code> applies this node selector in two places:

1. The <code>linstorCluster</code> configuration.
2. The <code>linstorSatelliteConfigurations</code> entry named <code>worker-storage</code>.

This means the Piraeus cluster and the storage-pool configuration are restricted to nodes with the storage label. The worker nodes are eligible; the control-plane node is excluded.

The same values file defines the pool:

~~~yaml
linstorSatelliteConfigurations:
  - name: worker-storage
    nodeSelector:
      piraeus.io/storage-node: "true"
    storagePools:
      - name: linstor-pool
        lvmThinPool:
          volumeGroup: linstor_vg
          thinPool: thinpool
~~~

The storage-pool name in this configuration is <code>linstor-pool</code>. The volume group and thin pool names must match the LVM objects present on the workers.

The file also customizes the DRBD module-loader init container and sets <code>LB_HOW=deps_only</code>. That is a deployment detail in the committed values; the complete effective runtime configuration should be checked from the installed Helm release before changing it.

## 6. How a PVC becomes a mounted, replicated volume

A workload does not create an LVM volume or a DRBD resource directly. It requests storage from Kubernetes and the Piraeus/LINSTOR stack handles the underlying operations.

The normal lifecycle is:

1. A StatefulSet or Pod template references a PVC.
2. The PVC names the <code>linstor-replicated</code> StorageClass and requests a size and access mode.
3. Because the StorageClass uses <code>WaitForFirstConsumer</code>, volume binding and provisioning are delayed until Kubernetes has a consuming Pod to schedule.
4. Kubernetes invokes the LINSTOR CSI provisioner.
5. The CSI controller asks LINSTOR to create a volume using the StorageClass parameters.
6. LINSTOR selects two eligible storage nodes and coordinates the local resources with their Satellites.
7. Each selected node gets a local LVM thin logical volume backed by <code>linstor_vg/thinpool</code>. DRBD provides the replicated block device across the selected nodes.
8. When the workload Pod is started, kubelet invokes the CSI Node plugin to prepare and mount the volume.
9. The ext4 filesystem is available to the container at its <code>volumeMounts.mountPath</code>.

At the application layer, the Pod sees a normal mounted filesystem. It does not need to know that its underlying block device is replicated across two workers.

## 7. The active StorageClass

The complete committed manifest is <code>manifests/storage/linstor-replicated-sc.yaml</code>.

~~~yaml
apiVersion: storage.k8s.io/v1
kind: StorageClass
metadata:
  name: linstor-replicated
provisioner: linstor.csi.linbit.com
reclaimPolicy: Retain
allowVolumeExpansion: true
volumeBindingMode: WaitForFirstConsumer
parameters:
  linstor.csi.linbit.com/storagePool: linstor-pool
  linstor.csi.linbit.com/placementCount: "2"
  csi.storage.k8s.io/fstype: ext4
~~~

| Setting | Configured value | Meaning |
|---|---|---|
| Provisioner | <code>linstor.csi.linbit.com</code> | LINSTOR CSI handles provisioning |
| Storage pool | <code>linstor-pool</code> | Uses the pool defined by the Satellite configuration |
| Placement count | <code>2</code> | Requests two storage copies on eligible nodes |
| Filesystem | <code>ext4</code> | Format the block volume with ext4 |
| Reclaim policy | <code>Retain</code> | Keep the PV/backing storage for manual review after a claim is released |
| Volume binding | <code>WaitForFirstConsumer</code> | Defer binding/provisioning until a Pod consumes the claim |
| Expansion | enabled | Permit PVC capacity expansion through the supported CSI path |

### 7.1 Why placement count is two

There are two eligible storage workers and the StorageClass asks for two placements. This fits the lab's two-worker design: a volume is intended to have a copy on each worker.

This is a two-copy design, not three-way replication. It has no third storage node to preserve another copy if one copy is unavailable or damaged.

The placement count describes LINSTOR resource placement. It does not establish that a failover test has been completed, that every DRBD resource is currently fully synchronized, or that the two VMs are independent physical failure domains.

### 7.2 Why WaitForFirstConsumer is useful

With immediate binding, a volume may be created before Kubernetes knows which node will run the workload. Delayed binding lets the scheduler consider the consuming Pod when deciding where it can run.

This is especially useful when storage is restricted to selected nodes or when the volume system has topology constraints. It does not remove the need to check LINSTOR placement and the Pod's scheduling constraints.

### 7.3 ReadWriteOnce is declared by the claims

The StorageClass does not set an access mode. The consuming PVCs request <code>ReadWriteOnce</code>.

<code>ReadWriteOnce</code> is a node-level access mode: a volume can be mounted read/write from one node at a time. It does not necessarily mean that only one Pod on that node can use the volume. It is also not equivalent to a shared multi-node filesystem such as a general-purpose RWX NFS share.

## 8. How the applications use LINSTOR

For the database-level behavior above the PVC layer—including Patroni, PostgreSQL WAL replication, Redis Sentinel, and application service discovery—see [PostgreSQL HA with Patroni and Redis Sentinel](database-ha-patroni-redis-sentinel.md).

The active applications use separate persistent claims.

### 8.1 PostgreSQL with Patroni

The Patroni StatefulSet is defined in <code>manifests/databases/patroni/statefulset.yaml</code>.

The relevant settings are:

- Two StatefulSet replicas.
- One PVC per Patroni member, created through <code>volumeClaimTemplates</code>.
- 5 GiB requested by each claim.
- <code>storageClassName: linstor-replicated</code>.
- <code>ReadWriteOnce</code> access mode.
- Required Pod anti-affinity to spread the Patroni members across different Kubernetes nodes.
- A node selector requiring <code>piraeus.io/storage-node=true</code>.

Each Patroni member therefore has its own persistent data volume. LINSTOR/DRBD replicates each member's volume across the storage nodes. Patroni and PostgreSQL separately manage database membership, leadership, and PostgreSQL streaming replication.

These are two distinct layers:

- **LINSTOR/DRBD:** block-level replication of each PVC.
- **PostgreSQL/Patroni:** database-level replication and leader management between PostgreSQL instances.

A healthy DRBD resource does not, by itself, prove that PostgreSQL replication or Patroni readiness is healthy. Likewise, Patroni replication does not replace the need to monitor the persistent storage.

### 8.2 Redis Sentinel

The active Redis configuration is in <code>manifests/databases/redis-sentinel/values.yaml</code>.

The committed values configure:

- Redis replication architecture.
- Sentinel enabled.
- Sentinel master set named <code>mymaster</code>.
- Sentinel quorum of 2.
- AOF enabled and RDB snapshots disabled.
- A maximum Redis memory limit of 128 MB with <code>allkeys-lru</code> eviction.
- Persistent data claims using <code>linstor-replicated</code>.
- 2 GiB requested per Redis data claim.

The 22 December cluster snapshot recorded three Redis Sentinel PVCs of 2 GiB each.

Here too, replication has separate layers:

- **LINSTOR/DRBD:** copies the backing block volume to the other storage node.
- **Redis replication/Sentinel:** replicates Redis data and manages the Redis primary/replica roles.

DRBD is not a Redis-aware replication protocol. It does not elect a Redis master or interpret Redis commands.

### 8.3 Historical Redis Cluster claims

The repository also retains <code>manifests/databases/redis-cluster/values.yaml</code> from the earlier Redis Cluster experiment.

That configuration used six Redis nodes, one replica per primary, 2 GiB LINSTOR-backed PVCs, and a StatefulSet PVC retention policy that retained claims when scaled or deleted.

The Redis Cluster workload was removed, but the 22 December snapshot still showed six Bound PVCs with Redis Cluster naming. Those are retained claims from the old experiment, not evidence that Redis Cluster is running.

Two different retention settings matter:

1. The Redis Cluster StatefulSet PVC retention policy prevented the StatefulSet lifecycle from automatically deleting the claims.
2. The LINSTOR StorageClass reclaim policy is <code>Retain</code>, so deleting a claim does not automatically authorize destruction of its backing PV and LINSTOR data.

Always inspect the PVC, PV, and LINSTOR resource before cleaning up old claims.

## 9. Capacity and thin-pool accounting

The observed storage layout is a useful example of the difference between requested capacity, replicated capacity, and physical data usage.

The 22 December 2026 inspection recorded the following per worker:

| Item | Approximate size |
|---|---:|
| Virtual disk <code>/dev/vdc</code> | 20 GiB |
| LVM VG <code>linstor_vg</code> | 20 GiB |
| Thin-pool data LV <code>thinpool</code> | 15.96 GiB |
| Free space in the VG outside the thin pool | 4 GiB |
| Thin LV virtual capacities | 28 GiB |

The 28 GiB sum represents the virtual sizes of the 11 PVC-backed thin volumes on each worker. It is possible for this sum to exceed the thin-pool's data capacity because the LVs are thin-provisioned.

It is not safe to conclude from those numbers that 28 GiB of data is physically stored, nor that the system can safely write 28 GiB of new data. Check the thin-pool's current data and metadata percentages.

Useful worker-side commands:

~~~bash
# Run inside each storage worker.
sudo pvs
sudo vgs
sudo lvs -a -o lv_name,vg_name,lv_size,segtype,data_percent,metadata_percent,devices
~~~

The exact field availability depends on the LVM version and LV type. If a field is not applicable to an LV, LVM may display it as blank.

Capacity planning must account for both copies of each replicated PVC. A single PVC request of 5 GiB does not consume only 5 GiB across the whole storage system when the placement count is two: it has a backing copy on each selected storage node, plus DRBD metadata and thin-pool overhead.

## 10. Replication is not a backup

This distinction is essential.

DRBD keeps multiple block-level copies synchronized. That helps maintain access to a volume when a storage node fails, provided the remaining copy is healthy and the storage and workload failover process can proceed.

Replication does not protect against every kind of data loss:

- An accidental file deletion is also a filesystem write and can be replicated.
- Application bugs and logical database corruption can be replicated.
- Ransomware or malicious writes can be replicated.
- A failure of the shared physical KVM host can affect both worker VMs.
- A two-copy design does not provide a third copy if one copy is already unavailable.

A backup is a separately retained recovery point. Snapshots can also be useful, but their consistency and retention need to be designed and tested. This guide does not claim that a backup-and-restore workflow for the active Patroni and Redis volumes has been verified.

## 11. Failure domains and current limitations

The storage layer improves resilience inside the Kubernetes cluster, but the lab still has important limits:

1. **One physical virtualization host.** Both worker VMs run on the same KVM host. A host failure can remove both storage nodes at once.
2. **Only two storage workers.** Placement count two uses the two eligible workers; there is no third copy.
3. **Shared host resource constraints.** Both VMs ultimately depend on the same host CPU, memory, storage subsystem, and power.
4. **Storage and application health are different.** DRBD synchronization, filesystem mounts, PostgreSQL readiness, Patroni leadership, and Redis Sentinel state must all be checked separately.
5. **A retained PV is not a backup.** <code>Retain</code> reduces accidental automatic deletion, but it does not make the data immutable or off-host.
6. **Failover is not assumed to have been tested.** The repository evidence establishes the configuration and workload topology; it does not provide a completed, repeatable worker-loss recovery report for the active storage stack.

The lab is a learning environment for replicated persistent volumes, not a production-grade storage failure domain.

## 12. Storage inspection and troubleshooting

The following commands are intended for inspection. They do not delete or modify storage.

### 12.1 Kubernetes view

~~~bash
# Storage classes and default class
kubectl get storageclass
kubectl get storageclass linstor-replicated -o yaml

# Claims and volumes
kubectl get pvc -A -o wide
kubectl get pv -o wide

# Workloads using persistent storage
kubectl get pods -n databases -o wide
kubectl get statefulsets -n databases

# Storage node eligibility
kubectl get nodes -L piraeus.io/storage-node

# Piraeus resources and component Pods
kubectl get linstorcluster
kubectl get linstorsatellite
kubectl get pods -n piraeus-datastore -o wide
~~~

The Piraeus custom-resource API names can be confirmed from the installed CRDs if a cluster uses a different release or API version:

~~~bash
kubectl get crd | grep -i linstor
~~~

### 12.2 PVC events

When a claim remains Pending, inspect the claim and its events first:

~~~bash
kubectl describe pvc -n databases <claim-name>
kubectl get events -n databases --sort-by=.lastTimestamp
~~~

Common areas to check are:

- The StorageClass exists and its provisioner is registered.
- The requested storage pool exists on the eligible Satellites.
- The storage-node label is present on enough Ready nodes.
- LINSTOR can place the requested number of copies.
- The consumer Pod can be scheduled onto a node compatible with the storage setup.
- There is enough thin-pool data and metadata capacity.

### 12.3 LINSTOR view

First locate the controller Pod or Deployment in the Piraeus namespace:

~~~bash
kubectl get pods -n piraeus-datastore -o wide
kubectl get deployments -n piraeus-datastore
~~~

In the standard Piraeus deployment, the LINSTOR client can be run from the controller Pod. The deployment name may differ if the release naming has been customized:

~~~bash
kubectl exec -n piraeus-datastore deploy/linstor-controller -- linstor node list
kubectl exec -n piraeus-datastore deploy/linstor-controller -- linstor storage-pool list
kubectl exec -n piraeus-datastore deploy/linstor-controller -- linstor resource list
~~~

These commands help answer different questions:

- <code>node list</code>: are the LINSTOR nodes connected?
- <code>storage-pool list</code>: are the expected pools present and usable?
- <code>resource list</code>: where are the volume resources placed, and what state does LINSTOR report?

If the client is not available in the controller container in a particular release, use the supported <code>kubectl-linstor</code> client or the LINSTOR client container documented for that release.

### 12.4 DRBD view

For a deeper inspection, identify the Satellite Pod on the worker and query the DRBD state from its environment:

~~~bash
kubectl get pods -n piraeus-datastore -o wide
kubectl exec -n piraeus-datastore <satellite-pod> -- drbdadm status
~~~

Check whether the expected peers are connected and whether the local and peer disk states are healthy/up to date. Use the current DRBD/LINSTOR documentation for interpreting transitional states before taking action.

Do not run destructive DRBD commands or manually detach a resource as a troubleshooting shortcut. First identify the resource, its peer state, the active workload node, and the recovery procedure for the installed Piraeus version.

### 12.5 Guest-side physical and LVM view

Run these commands inside both workers to compare the actual backing devices and thin pools:

~~~bash
lsblk -o NAME,SIZE,TYPE,FSTYPE,MOUNTPOINTS
sudo pvs
sudo vgs
sudo lvs -a -o lv_name,vg_name,lv_size,segtype,data_percent,metadata_percent,devices
~~~

A healthy-looking Kubernetes PVC does not guarantee that the thin pool has unlimited headroom. Check the guest-side LVM state as part of storage capacity monitoring.

## 13. Repository files

| Path | Purpose |
|---|---|
| <code>manifests/storage/linstor-cluster-values.yaml</code> | LINSTOR cluster node selection, Satellite configuration, and LVM-thin pool definition |
| <code>manifests/storage/linstor-replicated-sc.yaml</code> | Active replicated StorageClass |
| <code>manifests/storage/linstor-test.yaml</code> | Test namespace, PVC, and BusyBox consumer Pod |
| <code>manifests/storage/openebs-lvm-sc.yaml</code> | Historical OpenEBS LocalPV StorageClass |
| <code>manifests/storage/openebs-lvm-test.yaml</code> | Historical OpenEBS test workload |
| <code>manifests/databases/patroni/statefulset.yaml</code> | Patroni StatefulSet and 5 GiB volume claim template |
| <code>manifests/databases/redis-sentinel/values.yaml</code> | Active Redis Sentinel persistence settings |
| <code>manifests/databases/redis-cluster/values.yaml</code> | Historical Redis Cluster persistence and PVC-retention settings |

The repository contains important configuration fragments, but it does not contain a full export of every effective Helm value and live custom resource for the installed Piraeus releases. In particular, the cluster values file is not a substitute for the complete release values and manifests.

Before rebuilding the cluster, capture and review the live release configuration:

~~~bash
helm list -n piraeus-datastore
helm get values -n piraeus-datastore piraeus-operator
helm get values -n piraeus-datastore linstor-cluster
helm get manifest -n piraeus-datastore linstor-cluster
kubectl get linstorcluster -o yaml
kubectl get linstorsatelliteconfiguration -o yaml
kubectl get storageclass linstor-replicated -o yaml
~~~

Review these outputs for environment-specific paths, node selectors, kernel/DRBD module requirements, and any secrets before saving or sharing them. Do not commit populated Secret objects or credentials.

## 14. Historical storage experiments

### OpenEBS LVM

OpenEBS LVM was installed and used for a LocalPV persistence experiment. It was later removed to reduce cluster resource consumption. The active OpenEBS components and StorageClass are absent from the captured cluster, but the empty <code>openebs-vg</code> remains on both workers.

### CloudNativePG and RustFS

CloudNativePG was installed as a separate PostgreSQL operator experiment. RustFS was deployed as an S3-compatible target with a 5 GiB LINSTOR-backed volume. The service and bucket were exercised, but the available evidence does not establish a successful end-to-end backup and restore. The workloads were later removed and their retained LINSTOR resources were cleaned up.

### Redis Cluster

Redis Cluster was a separate six-node experiment using LINSTOR-backed 2 GiB claims. The workload was removed, but six PVCs remained Bound in the latest snapshot because of the retained-claim configuration. Redis Sentinel is the active cache deployment.

For the full chronology and evidence caveats, see [Experiment History](experiments.md).

## 15. Further reading

- [Piraeus Datastore components](https://piraeus.io/docs/stable/explanation/components/) — Operator, Controller, Satellites, CSI, and related components.
- [Piraeus LinstorSatelliteConfiguration reference](https://piraeus.io/docs/v2/reference/linstorsatelliteconfiguration/) — node selectors and storage-pool configuration, including LVM thin pools.
- [Piraeus replicated-volumes tutorial](https://piraeus.io/docs/v2.9.1/tutorial/replicated-volumes/) — how a StorageClass placement count creates replicated volumes.
- [Piraeus troubleshooting guide](https://piraeus.io/docs/stable/how-to/troubleshooting/) — diagnosing operator, Satellite, provisioning, and mount problems.
- [LINBIT LINSTOR User Guide](https://linbit.com/drbd-user-guide/linstor-guide-1_0-en/) — LINSTOR concepts and supported storage providers.
