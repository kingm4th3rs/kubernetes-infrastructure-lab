# Lab Architecture

This guide explains the current lab from the virtualisation host down to the application data paths. It also documents the earlier Calico, OpenEBS, CloudNativePG, and Redis Cluster experiments without presenting them as active components.

> **State reference:** live cluster details were captured on 22 December 2026. Benchmark placement is documented separately from the latest live placement.

## 1. End-to-end view

~~~text
Ubuntu Linux host
└── KVM / QEMU / libvirt
    └── libvirt NAT: 192.168.122.0/24
        ├── k8s-cp-01       192.168.122.11
        │   ├── Kubernetes control plane
        │   └── etcd
        ├── k8s-worker-01  192.168.122.21
        │   ├── WorkSync Django API + frontend
        │   ├── WorkSync Go API + frontend
        │   ├── Patroni member
        │   ├── Redis Sentinel member
        │   └── LINSTOR satellite
        └── k8s-worker-02  192.168.122.22
            ├── Patroni member
            ├── Redis Sentinel member
            └── LINSTOR satellite

Kubernetes
├── Cilium CNI (VXLAN, eBPF service handling, kube-proxy replacement)
├── Hubble + Relay + UI
├── CoreDNS + NodeLocal DNS
├── Metrics Server
├── Piraeus Operator + LINSTOR CSI
├── PostgreSQL / Patroni
├── Redis / Sentinel
└── employee-benchmark
    ├── Django API + frontend (NodePort 30080)
    └── Go API + frontend (NodePort 30081)
~~~

The control-plane VM is also the single etcd member. This is a small learning cluster, not a production high-availability control plane.

## 2. Virtualisation and node provisioning

The three Kubernetes nodes are guest VMs managed by KVM/QEMU and libvirt. The libvirt NAT network is <code>192.168.122.0/24</code>, with the host-side bridge at <code>192.168.122.1</code>.

The provisioning procedure used one common Ubuntu base image but two creation approaches:

- The control-plane operating system was installed manually.
- Worker VMs were created using the common base image and cloud-init.

The IP plan reserves <code>192.168.122.11–20</code> for control-plane nodes and allocates worker addresses from <code>192.168.122.21</code> onward. Current addresses are .11, .21, and .22.

The VM creation history records the same initial virtual hardware allocation for all three nodes:

| VM | vCPU | RAM | Original system disk |
|---|---:|---:|---:|
| k8s-cp-01 | 2 | 4 GiB | 40 GiB |
| k8s-worker-01 | 2 | 4 GiB | 40 GiB |
| k8s-worker-02 | 2 | 4 GiB | 40 GiB |

A live libvirt inspection on 22 December 2026 confirmed 2 vCPUs and 4 GiB maximum memory per VM. Each VM was running; libvirt autostart was disabled for all three. Each worker has a 40 GiB OS disk plus two auxiliary virtual disks: 30 GiB <code>vdb</code> and 20 GiB <code>vdc</code>.

LVM inspection established that <code>/dev/vdc</code> belongs to <code>linstor_vg</code> on each worker. The group has a 15.96 GiB thin-pool data LV and approximately 4 GiB free. <code>/dev/vdb1</code> belongs to a separate <code>openebs-vg</code>, which has no logical volumes and all 30 GiB free. The latter is a retained empty LVM group from the previous OpenEBS experiment, not an active OpenEBS service. The control plane uses its own <code>ubuntu-vg</code> on <code>/dev/vda3</code> (36.95 GiB), with a 30.47 GiB <code>ubuntu-lv</code> and 6.47 GiB free.

The control-plane disk was created as a libvirt QCOW2 volume. Worker OS disks were QCOW2 overlays backed by one shared Ubuntu Noble cloud image. The default libvirt URI is `qemu:///session`, while these VMs are registered under `qemu:///system`. See [Virtualization and node bootstrap](virtualization-and-node-bootstrap.md) for the creation sequence and full guest storage layout.

## 3. Kubernetes provisioning and node roles

Kubespray and Ansible are used to prepare the Ubuntu nodes and install Kubernetes. The detailed bootstrap process, inventory explanation, version selection, original Calico deployment, and later CNI transition are documented in [Kubespray and Kubernetes deployment](kubespray-and-kubernetes-deployment.md). The inventory defines:

- <code>k8s-cp-01</code> as the control-plane node and etcd member.
- <code>k8s-worker-01</code> and <code>k8s-worker-02</code> as worker nodes.
- The Ansible SSH user as <code>ubuntu</code>, with privilege escalation enabled.

The captured software versions are Kubernetes v1.36.4 and containerd 2.3.8.

The repository now provides a Cilium-first inventory for fresh rebuilds, with kube-proxy replacement enabled. Historical Calico/Kube-OVN/Flannel/Kube-Router variables are archived outside the active Ansible `group_vars` tree so they cannot be loaded into the Cilium profile accidentally.

## 4. Networking: Calico first, Cilium now

### 4.1 Original Calico setup

Calico was the original CNI, installed through Kubespray. The bootstrap inventory records:

- Pod CIDR: <code>10.233.64.0/18</code>.
- Service CIDR: <code>10.233.0.0/18</code>.
- Node pod allocation prefix: <code>/24</code>.
- kube-proxy mode: IPVS.

The first series of application benchmarks was executed with Calico. Those results are retained in the project benchmark archive.

### 4.2 Migration to Cilium

The cluster was later migrated to Cilium. The currently deployed Cilium version is 1.20.2 and its captured values configure. The detailed explanation of eBPF, VXLAN, cluster-pool IPAM, kube-proxy replacement, Hubble, and the migration sequence is in [Cilium, eBPF, VXLAN, and Hubble](cilium-networking-and-hubble.md).

- Routing mode: tunnel.
- Tunnel protocol: VXLAN.
- IPAM: cluster-pool.
- Pod pool: <code>10.234.0.0/16</code>.
- Per-node allocation: <code>/24</code>.
- kube-proxy replacement: enabled.

The live pod IPs are in the 10.234.x.x range, consistent with the Cilium pool. This is different from the old Calico pod CIDR still visible in some checked-in files.

With kube-proxy replacement enabled, Cilium's eBPF datapath implements Kubernetes Service forwarding. Do not assume the old inventory value <code>kube_proxy_mode: ipvs</code> describes the active service datapath.

### 4.3 Hubble and traffic visibility

Hubble observes network flows from Cilium. Hubble Relay aggregates/serves flow data and Hubble UI provides a graphical view for inspecting communication.

In this lab, Hubble is useful for investigating questions such as:

- Which pod initiated a connection?
- Which destination pod or service received it?
- Was a flow forwarded or dropped?
- Does a failed application request correspond to a network-level failure?

Hubble, Relay, and UI were running in the latest snapshot. Hubble was temporarily disabled during benchmark runs to reduce the overhead of observing and processing flows, then re-enabled afterwards. This procedure belongs in the benchmark methodology because observability settings can affect the system being measured.

## 5. Persistent storage: Piraeus and LINSTOR

For the detailed explanation of the storage components, DRBD and LVM-thin layers, PVC lifecycle, capacity accounting, and inspection commands, see [Persistent storage with Piraeus, LINSTOR, and DRBD](persistent-storage-piraeus-linstor-drbd.md).

Piraeus Operator manages LINSTOR resources in Kubernetes. LINSTOR CSI dynamically provisions persistent volumes. The cluster's storage pool is backed by LVM thin provisioning and the configured nodes are selected with the label:

~~~text
piraeus.io/storage-node=true
~~~

The checked-in storage values define:

~~~text
Volume group: linstor_vg
Thin pool:    thinpool
LINSTOR pool: linstor-pool
~~~

The active StorageClass is <code>linstor-replicated</code>:

| Setting | Value |
|---|---|
| CSI provisioner | linstor.csi.linbit.com |
| Storage pool | linstor-pool |
| Placement count | 2 |
| Filesystem | ext4 |
| Reclaim policy | Retain |
| Binding mode | WaitForFirstConsumer |
| Expansion | Enabled |

A simplified volume path is:

~~~text
Workload Pod
    │
    ▼
PersistentVolumeClaim
    │ storageClassName = linstor-replicated
    ▼
Kubernetes PV / LINSTOR CSI
    │
    ▼
LINSTOR Controller
    │
    ├── Satellite on worker 01
    └── Satellite on worker 02
          │
          ▼
       DRBD replication
          │
          ▼
       LVM thin pool
~~~

The LINSTOR placement count controls the number of storage replicas. It is separate from the number of PostgreSQL or Redis application processes. Storage replication protects the block volume; database replication protects and coordinates database state at the database layer.

At the guest level, each worker's 20 GiB <code>/dev/vdc</code> is the sole PV in <code>linstor_vg</code>. It backs the 15.96 GiB <code>thinpool</code> data LV and replicated DRBD logical volumes. Each worker also has a separate 30 GiB <code>/dev/vdb1</code> PV in <code>openebs-vg</code>. That VG has zero logical volumes and all 30 GiB free: it is a residual LVM configuration from the removed OpenEBS experiment, not an active OpenEBS installation. The LINSTOR thin pool contains two 5 GiB and nine 2 GiB thin-provisioned volumes per worker, matching the captured 11-claim inventory.

OpenEBS LVM was previously installed and tested as an alternative local-storage solution. The history records a PVC test in which a marker file was read after deleting and recreating the consuming pod. The OpenEBS software, test logical volume, PV/PVC, StorageClass, custom resources, and node labels were cleaned up to reduce cluster resource consumption. The 30 GiB <code>openebs-vg</code> on each worker nevertheless remains as an empty LVM group, with no logical volumes and all space free. The live cluster has no active OpenEBS StorageClass or pods. See [Experiment history](experiments.md).

Because the LINSTOR StorageClass uses a <code>Retain</code> reclaim policy, removed workloads can leave PVs and backing data behind. The six old Redis Cluster PVCs in the captured output illustrate this behaviour.

## 6. PostgreSQL HA: Patroni

For the full explanation of Patroni's Kubernetes DCS, PostgreSQL streaming replication, role-based Services, Redis Sentinel quorum, and application connection settings, see [PostgreSQL HA with Patroni and Redis Sentinel](database-ha-patroni-redis-sentinel.md).

The current PostgreSQL deployment is a two-member Patroni StatefulSet in namespace <code>databases</code>. Each member uses its own 5 GiB LINSTOR PVC. Required pod anti-affinity is configured to spread the two members across separate nodes.

Patroni uses the Kubernetes API (endpoints) as its distributed configuration store. It monitors PostgreSQL, coordinates leader election, manages streaming replication configuration, exposes health endpoints, and can promote a replica when failover conditions are satisfied.

The checked-in configuration includes:

- DCS TTL: 30 seconds.
- Loop wait: 10 seconds.
- Retry timeout: 10 seconds.
- Maximum failover lag: 16 MiB.
- WAL level: replica.
- Hot standby enabled.
- SCRAM-SHA-256 host authentication.
- PostgreSQL data directory under <code>/var/lib/postgresql/18/docker</code>.

The services provide stable member discovery and role-based routing: a headless service for the StatefulSet, plus services selecting the primary and replica roles.

### 6.1 Benchmark placement is not the same as current placement

For the Calico-vs-Cilium application benchmark, you deliberately arranged the PostgreSQL primary on Worker 01 to reproduce the intended Calico workload placement. The replica was intended to be on Worker 02. The application pods were kept on Worker 01, and Redis members were distributed across the workers.

However, the latest live Patroni membership and pod labels show a different current arrangement:

| Member | Patroni role | Node | Pod IP | Ready |
|---|---|---|---|---|
| patroni-0 | Leader | Worker 02 | 10.234.0.156 | 1/1 |
| patroni-1 | Replica | Worker 01 | 10.234.2.218 | 0/1 |

The <code>postgres-primary</code> Service currently selects <code>patroni-0</code> on Worker 02. This is a live-state observation and must not overwrite the historical benchmark design in the documentation.

For a fair rerun, record both pod placement and Patroni role at the time the tests start. A StatefulSet ordinal is not a permanent database role: <code>patroni-0</code> is currently the leader because of Patroni's role labels, not simply because its ordinal is zero.

### 6.2 Readiness is a separate signal

The latest <code>patronictl</code> result reported the replica as running with zero reported lag, but Kubernetes showed it as <code>0/1 Ready</code>. Earlier logs included a local replication connection rejected from <code>127.0.0.1</code> because no matching <code>pg_hba.conf</code> entry existed for role <code>replicator</code>.

The current evidence therefore supports these separate statements:

1. Patroni identifies <code>patroni-0</code> as leader and <code>patroni-1</code> as replica.
2. Patroni reported zero replication lag in the captured membership output.
3. Kubernetes readiness for the replica was failing.
4. A prior log excerpt recorded a local replication-authentication error.

Do not infer from the zero lag alone that the readiness failure is resolved. Check the active generated PostgreSQL configuration, Patroni readiness endpoint, PostgreSQL logs, and current replication state.

The checked-in Patroni configuration also contains an IP range from the former Calico pod network. Review it against the current Cilium pod range when changing or rebuilding the cluster.

CloudNativePG was an earlier PostgreSQL operator experiment. The history records a single-instance Cluster, a Barman Cloud plugin installation, and a RustFS-backed ObjectStore configuration. The PostgreSQL Cluster, ObjectStore, plugin, operator, and supporting namespace were later removed. The repository retains its configuration manifests as historical material. The command history does not establish a completed CNPG backup-and-restore test. See [Experiment history](experiments.md).

## 7. Redis HA: Sentinel active, Cluster historical

The active Redis release is <code>redis-ha</code>, deployed by Helm in namespace <code>databases</code>. It uses Redis replication with Sentinel enabled. The latest pod output showed three Redis pods with both containers ready.

The checked-in values configure:

- One master and three replicas in chart values.
- Sentinel master set: <code>mymaster</code>.
- Sentinel quorum: 2.
- Authentication through an existing Kubernetes Secret.
- AOF persistence enabled.
- RDB snapshot saving disabled.
- Maximum memory: 128 MB.
- Eviction policy: <code>allkeys-lru</code>.
- LINSTOR-backed 2 GiB PVCs.

Sentinel monitors the Redis deployment and provides master discovery and failover coordination. Applications should discover the current master through Sentinel rather than depend on a fixed pod IP.

The employee application's Django and Go APIs are configured to use the Sentinel service when caching is enabled. The benchmark runner toggles cache settings and waits for the API Deployment rollout before starting the next test.

Redis Cluster was installed as a six-node experiment, configured for one replica per primary, with six 2 GiB LINSTOR-backed PVCs. The command history records cluster-state inspection, cross-node key access, pod deletion/recreation, failover attempts, and network-policy troubleshooting. The release was later uninstalled. It is no longer running in the latest cluster snapshot, but six 2 GiB PVCs with Redis Cluster StatefulSet naming remain Bound because PVC retention was enabled. Redis Cluster and Redis Sentinel are different Redis deployment architectures and are documented as separate experiments, not as two active cache layers. See [Experiment history](experiments.md).

## 8. WorkSync application request paths

The WorkSync application runs in namespace <code>employee-benchmark</code>. It has one shared React/TypeScript frontend source and two backend implementations. The chart deploys one frontend build/entry point and one API per backend; the two frontend Deployments use different Nginx ConfigMaps to proxy to the matching API. They are not two separately maintained frontend applications.

For the full API compatibility details, backend business logic, and k6 methodology, see [WorkSync deployment and benchmarking](work-sync-application-and-benchmarking.md) and the [WorkSync project README](../projects/employee-management-benchmark/README.md).

### 8.1 Django request path

~~~text
Browser
  │
  ▼
Worker NodePort :30080
  │
  ▼
Django frontend (nginx + React assets)
  │ /api/ reverse proxy
  ▼
employee-django-api Service :8000
  │
  ├── postgres-primary Service :5432
  │       └── employee_django database
  │
  └── redis-ha Sentinel Service (if cache enabled)
~~~

### 8.2 Go request path

~~~text
Browser
  │
  ▼
Worker NodePort :30081
  │
  ▼
Go frontend (nginx + React assets)
  │ /api/ reverse proxy
  ▼
employee-go-api Service :8080
  │
  ├── postgres-primary Service :5432
  │       └── employee_go database
  │
  └── redis-ha Sentinel Service (if cache enabled)
~~~

The frontend source is shared, but the two frontend deployments have different nginx upstream configurations so that each proxies to its matching backend. The backends use separate PostgreSQL databases and credentials.

## 9. Benchmark topology and fairness

The benchmark project aims to compare backend behaviour and CNI impact without changing unrelated infrastructure placement unnecessarily.

The test script supports Django, Go, or both. When both are selected, the backends run sequentially. Before each backend's tests, the runner sets the cache mode and waits for the Deployment rollout. Cache-enabled runs verify that at least two Redis HA pods are ready.

The script records, per run:

- UTC timestamp.
- CNI label and backend name.
- Cache mode.
- Test profile, virtual users, and duration.
- Git commit and Helm release revision.
- Application API pod node.
- Pod inventory and k6 output.

The benchmark suite includes smoke, baseline, 20-user and 50-user load, stress, spike, soak, breakpoint, availability, and downtime/recovery scenarios.

The frontend NodePorts are:

- Django frontend: <code>http://192.168.122.21:30080</code>
- Go frontend: <code>http://192.168.122.21:30081</code>

For the downtime/recovery scenario, k6 monitors the frontend health URL while the selected API Deployment is restarted after explicit approval. The script separately measures how long the API Deployment takes to become Available again. Frontend probe success and API rollout availability are different measurements.

The historical benchmark design deliberately placed application pods on Worker 01 and aimed to keep PostgreSQL primary on Worker 01, with its replica on Worker 02. The latest live state may differ, so inspect pod placement and Patroni roles before every run.

## 10. Resource-conscious component selection

The lab host and VMs have finite resources. The project deliberately avoids keeping every previously tested operator and data service active at the same time.

Current priorities are Cilium, LINSTOR, Patroni, Redis Sentinel, WorkSync, Hubble, and Metrics Server. CloudNativePG, OpenEBS, and Redis Cluster were removed after their experiments. Their manifests or retained PVCs may still be present.

This is not merely cleanup: it reduces background controller and pod activity, makes resource usage easier to understand, and helps keep the benchmark environment more controlled.

## 11. Architecture inspection commands

~~~bash
# Nodes and current pod placement
kubectl get nodes -o wide
kubectl get pods -A -o wide

# Services and EndpointSlices
kubectl get svc -A
kubectl get endpointslices -A

# Cilium and Hubble
cilium status -n kube-system
kubectl get pods -n kube-system | grep -E 'cilium|hubble'

# Storage
kubectl get storageclass
kubectl get pvc -A
kubectl get pv

# Patroni and Redis
kubectl get pods -n databases -o wide
kubectl get statefulsets -n databases
kubectl exec -n databases patroni-0 -- patronictl -c /etc/patroni/patroni.yaml list

# WorkSync
kubectl get deployments,services -n employee-benchmark -o wide
~~~
