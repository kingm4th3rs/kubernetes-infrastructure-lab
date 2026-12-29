# PostgreSQL High Availability with Patroni and Redis Sentinel

This guide explains the database and cache layer used by the WorkSync employee-management benchmark: PostgreSQL managed by Patroni and Redis managed by Sentinel.

It covers the Kubernetes resources, replication models, service discovery, persistent storage, application connections, operational checks, and known configuration gaps. Runtime details refer to the snapshot captured on **22 December 2026**. A committed manifest describes the repository state; it is not proof that the live cluster still matches every value.

## 1. Database and cache architecture

The application uses PostgreSQL as its persistent source of truth and Redis as an optional cache.

~~~text
WorkSync Django API                    WorkSync Go API
        │                                     │
        ├── PostgreSQL: employee_django       ├── PostgreSQL: employee_go
        │       │                             │       │
        └───────┴──────────────┬──────────────┴───────┘
                               │
                    postgres-primary Service
                               │
                               ▼
                    Patroni / PostgreSQL
                         2 members
                               │
                  PostgreSQL WAL replication

Both APIs ───────────── Redis Sentinel ────────────────┐
                               │                       │
                     discovers current primary        │
                               │                       │
                         Redis replicas ◄─────────────┘

Persistent volumes for PostgreSQL and Redis
                               │
                               ▼
                    linstor-replicated
                               │
                               ▼
                         LINSTOR / DRBD
                     two block-level copies
~~~

The database and cache have different responsibilities:

- **PostgreSQL** stores application records such as users, attendance entries, and leave requests.
- **Redis** is used for cache data when the application is configured with <code>CACHE_ENABLED=true</code>. The application can run with caching disabled.
- **Patroni** manages PostgreSQL cluster membership and leader election.
- **Redis Sentinel** monitors Redis, coordinates failover, and tells clients which Redis node is currently the primary.
- **LINSTOR/DRBD** replicates the underlying persistent block volumes. It does not replace PostgreSQL or Redis replication.

The two application backends use separate PostgreSQL databases and credentials. They share the Redis Sentinel service for the optional cache.

## 2. PostgreSQL with Patroni

### 2.1 What Patroni does

PostgreSQL supports primary/standby streaming replication. A primary writes changes to its Write-Ahead Log (WAL), and a standby receives and replays WAL records to keep a separate PostgreSQL data directory close to the primary.

Patroni is the high-availability manager around PostgreSQL. It monitors PostgreSQL instances, coordinates which member is the leader, manages replication state, and can promote a suitable standby when the primary is no longer available.

Patroni is not a proxy in front of PostgreSQL. In this lab, Kubernetes Services provide the stable addresses applications use, and Patroni updates the role information that those Services select.

### 2.2 Deployment topology

The committed manifest is <code>manifests/databases/patroni/statefulset.yaml</code>.

| Setting | Repository configuration |
|---|---|
| StatefulSet | <code>patroni</code> |
| Namespace | <code>databases</code> |
| Replicas | 2 |
| Patroni scope | <code>postgres-lab</code> |
| PostgreSQL port | 5432 |
| Patroni REST API port | 8008 |
| PostgreSQL image | <code>localhost/patroni:4.1.5-pg18.7</code> |
| PostgreSQL version in image build | 18.7 |
| Patroni version in image build | 4.1.5 |
| Data volume request | 5 GiB per member |
| StorageClass | <code>linstor-replicated</code> |
| Access mode | <code>ReadWriteOnce</code> |

The image is built from PostgreSQL 18.7 and installs Patroni 4.1.5 with the Kubernetes Python client. The Dockerfile is <code>images/patroni/Dockerfile</code>.

Each StatefulSet member gets its own PVC through <code>volumeClaimTemplates</code>. The two database members do not mount one shared PostgreSQL data directory. Each instance has its own independent PostgreSQL data directory and its own 5 GiB claim.

### 2.3 Pod placement

The StatefulSet includes two scheduling rules:

- <code>nodeSelector</code> requires <code>piraeus.io/storage-node=true</code>.
- Required Pod anti-affinity prevents the two Patroni Pods from being scheduled on the same Kubernetes node.

This makes both members run on separate storage workers, where LINSTOR can provide the volume resources.

The anti-affinity rule is required rather than preferred. If only one eligible storage worker is available, Kubernetes cannot schedule both members successfully. That separation is intentional, but it also means the two-Pod workload cannot be fully rescheduled onto a single surviving worker.

### 2.4 Patroni's Kubernetes Distributed Configuration Store

The Patroni configuration sets:

~~~yaml
kubernetes:
  namespace: databases
  labels:
    application: patroni
    cluster-name: postgres-lab
  scope_label: cluster-name
  role_label: role
  use_endpoints: true
~~~

With <code>use_endpoints: true</code>, Patroni stores its cluster configuration and leader information in Kubernetes Endpoints metadata. This allows Patroni to use the Kubernetes API as its distributed configuration store (DCS), rather than requiring a separate etcd deployment dedicated to Patroni.

This does **not** mean the Kubernetes cluster itself has no etcd. Kubernetes still uses etcd for its own control-plane state. The point is that Patroni does not need another standalone etcd cluster just to coordinate PostgreSQL members.

The Patroni ServiceAccount has a namespaced Role allowing it to read, create, patch, update, and watch relevant Endpoints and Pods, and create Services. The Role and binding are in <code>manifests/databases/patroni/rbac.yaml</code>.

An important dependency follows: Patroni's DCS operations rely on the Kubernetes API being available. This lab has one control-plane VM and one etcd member, so Patroni's Kubernetes DCS is not independent of the single control-plane failure domain.

### 2.5 PostgreSQL streaming replication

The checked-in Patroni configuration specifies:

| Parameter | Value | Purpose |
|---|---:|---|
| <code>wal_level</code> | <code>replica</code> | Generates WAL suitable for physical replication |
| <code>hot_standby</code> | <code>on</code> | Allows read-only queries on the standby |
| <code>max_wal_senders</code> | 10 | Upper bound for concurrent WAL sender processes |
| <code>max_replication_slots</code> | 10 | Supports replication slots |
| <code>wal_keep_size</code> | 128 MB | Retains a configured amount of recent WAL |
| <code>max_wal_size</code> | 512 MB | Configured WAL size target |
| <code>min_wal_size</code> | 80 MB | Configured minimum WAL size |
| <code>use_slots</code> | <code>true</code> | Enables Patroni-managed replication slots |

PostgreSQL streaming replication is asynchronous by default unless synchronous replication is explicitly configured. The checked-in Patroni DCS settings do not show synchronous mode being enabled. Treat this cluster as asynchronous unless the live effective configuration proves otherwise.

With asynchronous replication, a primary can acknowledge a commit before the standby has received and replayed its WAL. A sudden primary failure can therefore leave a small window of acknowledged transactions that have not reached the promotable standby. The actual risk depends on workload, replication lag, and failure timing.

### 2.6 Patroni failover settings

The repository configures:

~~~yaml
bootstrap:
  dcs:
    ttl: 30
    loop_wait: 10
    retry_timeout: 10
    maximum_lag_on_failover: 16777216
    postgresql:
      use_pg_rewind: false
      use_slots: true
~~~

| Setting | Meaning |
|---|---|
| <code>ttl: 30</code> | Leader-lock validity period in seconds |
| <code>loop_wait: 10</code> | Normal interval between HA loop iterations |
| <code>retry_timeout: 10</code> | Timeout used for DCS and PostgreSQL operations |
| <code>maximum_lag_on_failover: 16777216</code> | Candidate standby lag limit of 16 MiB |
| <code>use_pg_rewind: false</code> | Patroni is not configured to use pg_rewind to rejoin a former primary |

The 16 MiB lag threshold is a candidate-selection limit; it is not a promise of zero data loss. If a former primary diverges from the newly promoted primary, <code>use_pg_rewind: false</code> means automatic rewind is not enabled by this configuration. Reinitialization or another controlled recovery procedure may be required before that member can rejoin.

These values are bootstrap DCS settings. Patroni persists cluster configuration in its DCS after initialization, so changing a YAML file later does not necessarily rewrite already stored dynamic configuration. Inspect the live Patroni configuration before assuming a checked-in edit has taken effect.

## 3. Patroni health and routing

### 3.1 Health endpoint

The StatefulSet defines a readiness probe against:

~~~text
http://<pod-ip>:8008/readiness
~~~

Patroni's readiness endpoint reports whether a node is suitable to receive traffic. A primary can be ready when PostgreSQL is running; a standby must be running and sufficiently caught up with the primary according to the configured lag policy.

The manifest defines a readiness probe but does not define a separate liveness or startup probe for the Patroni container.

A Kubernetes Pod being <code>Running</code> is not the same as the PostgreSQL member being ready. The readiness probe is important because it controls whether Kubernetes treats the Pod as ready for normal Service traffic.

### 3.2 Services

The committed service file is <code>manifests/databases/patroni/services.yaml</code>.

| Service | Type | Role |
|---|---|---|
| <code>patroni-headless</code> | Headless | StatefulSet member discovery; publishes not-ready addresses |
| <code>postgres-primary</code> | ClusterIP | Selects the current primary role |
| <code>postgres-replicas</code> | ClusterIP | Selects replica members |

The application backends connect to the primary Service on port 5432:

~~~text
postgres-primary.databases.svc.cluster.local:5432
~~~

This is preferable to hard-coding a Patroni Pod IP or the StatefulSet member name. After a role change, Patroni updates Kubernetes role information and the Service's selected endpoints can follow the new primary.

The <code>postgres-replicas</code> Service is available for read-only workloads, although the WorkSync application settings shown in the repository point both backends at the primary Service.

### 3.3 Current captured membership and readiness caveat

The 22 December 2026 snapshot reported:

| Member | Patroni role | Kubernetes node | Kubernetes readiness |
|---|---|---|---|
| <code>patroni-0</code> | Leader | <code>k8s-worker-02</code> | 1/1 |
| <code>patroni-1</code> | Replica | <code>k8s-worker-01</code> | 0/1 |

Patroni reported zero replication lag for the replica in that inspection, but the Pod was still not Ready. Earlier logs showed PostgreSQL rejecting a local replication connection from <code>127.0.0.1</code> for user <code>replicator</code> because there was no matching <code>pg_hba.conf</code> entry.

These are separate signals. A zero lag figure does not prove the readiness probe is healthy, and a Running container does not prove the standby is ready for use. Resolve the authentication/readiness issue and inspect the effective configuration before describing both members as fully healthy.

The benchmark placement plan had aimed to put the PostgreSQL primary on Worker 01 and the replica on Worker 02 for consistency with the Calico tests. The captured live state had the leader on Worker 02. Record actual placement and Patroni role at each benchmark run rather than assuming the intended layout remained in place.

## 4. Important PostgreSQL network configuration drift

The checked-in files <code>manifests/databases/patroni/config.yaml</code> and <code>configmap.yaml</code> include these host rules:

~~~yaml
pg_hba:
  - host all all 10.233.64.0/18 scram-sha-256
  - host replication replicator 10.233.64.0/18 scram-sha-256
~~~

<code>10.233.64.0/18</code> is the old Calico pod CIDR. The live cluster was migrated to Cilium and currently uses the pod pool <code>10.234.0.0/16</code>.

This is configuration drift. Do not assume these committed <code>pg_hba</code> entries correctly authorize connections from the current Pod network. Before rebuilding or changing the database, review the actual generated <code>pg_hba.conf</code>, update the allowed networks to the intended current pod ranges, and verify local replication authentication as well as application connections.

The earlier local replication failure from <code>127.0.0.1</code> is a separate rule-matching issue: adding the Cilium pod range alone does not automatically fix a loopback connection if a matching local/host rule is still missing.

Also note that <code>config.yaml</code> and the ConfigMap manifest <code>configmap.yaml</code> contain duplicated Patroni configuration. The StatefulSet mounts the ConfigMap, not the standalone YAML file. Keep both copies synchronized if both are retained as source files, or clearly designate which one is authoritative.

## 5. Application database layout

The two backends use separate PostgreSQL databases and roles:

| Backend | Database | Application role | Kubernetes credentials Secret |
|---|---|---|---|
| Django | <code>employee_django</code> | <code>employee_django</code> | <code>employee-django-credentials</code> |
| Go | <code>employee_go</code> | <code>employee_go</code> | <code>employee-go-credentials</code> |

The Helm values for the WorkSync application pass the same stable database host to both APIs:

~~~text
DB_HOST=postgres-primary.databases.svc.cluster.local
DB_PORT=5432
~~~

Django uses its database name, role, and password from its Secret. Go uses the corresponding Go database name and role, with its password supplied from its Secret.

The applications do not connect directly to LINSTOR or to the PostgreSQL PVC. Their request path is:

~~~text
WorkSync API Pod
   │
   ▼
postgres-primary Service :5432
   │
   ▼
Current Patroni leader
   │
   ▼
PostgreSQL database
   │
   ▼
Patroni member PVC
   │
   ▼
linstor-replicated / LINSTOR / DRBD
~~~

Application clients should not connect to the Patroni REST API port 8008; that port is used for Patroni management and health endpoints.

## 6. Redis replication with Sentinel

### 6.1 Redis Sentinel's role

Redis Sentinel provides monitoring and automatic failover for a Redis primary with replicas. It is not Redis Cluster and does not divide the key space into hash slots.

Sentinel processes monitor Redis nodes, exchange failure observations, coordinate failover, promote a suitable replica when authorized, and provide a discovery endpoint to clients. Applications ask Sentinel for the current primary instead of assuming that a fixed Redis Pod remains the writer.

The active deployment uses the Bitnami Redis Helm chart with replication architecture and Sentinel enabled. The captured Helm snapshot recorded chart version 28.3.17 and application version 8.10.3.

### 6.2 Repository configuration

The committed values are in <code>manifests/databases/redis-sentinel/values.yaml</code>.

| Setting | Value |
|---|---|
| Architecture | <code>replication</code> |
| Sentinel | Enabled |
| Configured master count | 1 |
| Replica count parameter | 3 |
| Sentinel master-set name | <code>mymaster</code> |
| Sentinel quorum | 2 |
| Redis authentication | Existing Kubernetes Secret |
| Password-file support | Enabled |
| AOF | Enabled |
| RDB snapshots | Disabled |
| Maximum Redis memory | 128 MB |
| Eviction policy | <code>allkeys-lru</code> |
| Persistent data claim size | 2 GiB |
| StorageClass | <code>linstor-replicated</code> |
| PVC access mode | <code>ReadWriteOnce</code> |

The Redis data configuration uses:

~~~text
appendonly yes
save ""
maxmemory 128mb
maxmemory-policy allkeys-lru
~~~

AOF (Append Only File) persistence records write operations for Redis recovery. The <code>save ""</code> line disables RDB snapshotting. The memory limit and LRU eviction policy reinforce that this Redis instance is being used as a bounded cache; cache keys can be evicted under memory pressure.

Redis is not the authoritative store for WorkSync attendance, leave, or user records. PostgreSQL remains the persistent source of truth.

### 6.3 Sentinel quorum and failover authorization

The repository sets <code>sentinel.quorum: 2</code>. Quorum is the number of Sentinel processes that must agree that the primary is objectively down before the failure is declared.

That is not the only vote involved in failover. A Sentinel that detects the failure still needs authorization from a majority of the Sentinel processes to lead the failover. This prevents a minority network partition from independently promoting a competing primary.

The number of Sentinel processes and the quorum must be considered together. Do not infer the effective majority from the number of Redis containers alone: inspect the actual Sentinel processes and rendered chart manifests in the installed release.

Sentinel failover does not guarantee that every write acknowledged by the old primary has already reached the replica being promoted. Redis replication is generally asynchronous, so a failover can lose some recent writes if the selected replica was behind.

### 6.4 How WorkSync connects to Redis

Both backend workloads receive the following Redis connection settings from the Employee Management Helm values:

~~~text
REDIS_SENTINEL_ADDRS=redis-ha.databases.svc.cluster.local:26379
REDIS_MASTER_NAME=mymaster
CACHE_ENABLED=true
~~~

The Redis password is injected from the existing Kubernetes Secret; no password value belongs in Git.

The Django settings configure a Sentinel-aware Redis cache client. The configured logical master name is <code>mymaster</code>. In cache-enabled mode, the app uses Sentinel to discover the primary for writes. In cache-disabled mode, Django configures a dummy cache backend.

The Go Deployment receives the same Sentinel address, master-set name, cache toggle, and password through environment variables. The application source and deployment values should be reviewed together when changing cache configuration.

### 6.5 The Redis chart values and captured runtime need reconciliation

The committed values specify <code>master.count: 1</code> and <code>replica.replicaCount: 3</code>. The chart documentation describes <code>replica.replicaCount</code> as the number of Redis replica Pods.

However, the 22 December 2026 cluster snapshot recorded three Redis Pods as Running and Ready. Those two records should not be silently treated as the same topology. The live release may have been installed with different values, or the repository values may have changed after installation.

Before scaling or upgrading Redis, compare:

- The checked-in <code>values.yaml</code>.
- <code>helm get values</code> for the installed release.
- The rendered Helm manifest.
- The live StatefulSets and Pods.
- The actual Sentinel process count and master/replica roles.

This is particularly important because the Sentinel quorum and majority requirement depend on the number of Sentinel processes that are actually participating.

### 6.6 Redis Service

The application values identify the Sentinel endpoint as:

~~~text
redis-ha.databases.svc.cluster.local:26379
~~~

Port 26379 is used for Sentinel discovery. Redis data connections use the address of the current primary that Sentinel returns. The <code>redis-ha</code> Service is internal to the Kubernetes cluster; the app does not need a hard-coded Redis Pod IP.

## 7. Redis Cluster was a different experiment

The repository retains <code>manifests/databases/redis-cluster/values.yaml</code> from the earlier Redis Cluster experiment.

Redis Cluster and Redis Sentinel solve different problems:

| Redis Sentinel | Redis Cluster |
|---|---|
| Keeps one primary with replicas | Partitions the key space across multiple primary nodes |
| Provides primary monitoring and failover | Provides sharding and per-shard replication |
| Clients discover the active primary through Sentinel | Clients must understand Cluster redirects and slot ownership |
| Used by the active WorkSync cache | Historical six-node lab experiment |

The Redis Cluster release was removed. Its values configured six nodes, one replica per primary, and 2 GiB LINSTOR-backed PVCs. The latest captured cluster still showed six Bound PVCs named for the former Redis Cluster StatefulSet because the chart PVC retention policy and LINSTOR reclaim policy preserve claims/data for manual handling.

Do not confuse those retained claims with the active Redis Sentinel deployment.

## 8. LINSTOR and database-level replication are separate layers

Each Patroni member and Redis data Pod has its own PVC backed by <code>linstor-replicated</code>. The LINSTOR StorageClass uses placement count two, so each PVC is copied at the block layer across eligible storage workers.

This is separate from each database's own replication protocol.

| Layer | PostgreSQL | Redis |
|---|---|---|
| Application/data replication | PostgreSQL WAL streaming between primary and standby | Redis primary-to-replica replication |
| Cluster management | Patroni leader election and PostgreSQL health management | Sentinel monitoring, voting, and promotion |
| Block storage replication | LINSTOR/DRBD copies each member's PVC | LINSTOR/DRBD copies each data Pod's PVC |
| Application endpoint | <code>postgres-primary</code> Service | Sentinel discovery at <code>redis-ha:26379</code> |

The extra block-level copy helps maintain storage availability, but it does not coordinate database leadership. A healthy DRBD resource does not prove a PostgreSQL standby is synchronized or that Redis Sentinel has a valid primary. Conversely, database replication does not replace monitoring of the LINSTOR resources and thin-pool capacity.

Both worker VMs also share the same physical KVM host. Replicating between them does not protect against loss of the physical host.

## 9. Operational inspection

The following commands are read-only and are intended to establish the current state before maintenance.

### 9.1 Kubernetes workload and Service state

~~~bash
# Patroni Pods, StatefulSet and Services
kubectl get pods -n databases -o wide
kubectl get statefulset -n databases
kubectl get svc -n databases
kubectl get endpointslices -n databases

# Patroni and Redis PVCs
kubectl get pvc -n databases -o wide
kubectl get pv -o wide

# WorkSync API configuration references (Secret values are not printed)
kubectl get deployments -n employee-benchmark
kubectl describe deployment employee-django-api -n employee-benchmark
kubectl describe deployment employee-go-api -n employee-benchmark
~~~

### 9.2 Patroni membership

~~~bash
kubectl exec -n databases patroni-0 -- patronictl -c /etc/patroni/patroni.yaml list
kubectl exec -n databases patroni-1 -- patronictl -c /etc/patroni/patroni.yaml list
~~~

Use the Patroni REST API for individual member health:

~~~bash
kubectl exec -n databases patroni-0 -- curl -sS http://127.0.0.1:8008/health
kubectl exec -n databases patroni-0 -- curl -sS -i http://127.0.0.1:8008/readiness
kubectl exec -n databases patroni-1 -- curl -sS -i http://127.0.0.1:8008/readiness
~~~

The exact HTTP response is useful: readiness should be checked on both members rather than assuming the leader's health proves the replica is ready.

### 9.3 PostgreSQL replication status

Connect to PostgreSQL using an approved administrative credential source; do not place passwords directly in a shell command or commit them to Git.

On the primary, inspect connected standbys:

~~~sql
SELECT
    application_name,
    client_addr,
    state,
    sync_state,
    write_lag,
    flush_lag,
    replay_lag
FROM pg_stat_replication;
~~~

On a standby, inspect WAL receiver status:

~~~sql
SELECT
    status,
    receive_start_lsn,
    written_lsn,
    flushed_lsn,
    latest_end_lsn,
    latest_end_time
FROM pg_stat_wal_receiver;
~~~

The primary and standby views answer different questions. A query on the primary shows connected replication senders; a query on the standby shows its receiver and WAL progress.

### 9.4 Redis Sentinel state

Inspect the Redis Pods and their container readiness:

~~~bash
kubectl get pods -n databases -o wide
kubectl get statefulsets -n databases
kubectl get svc -n databases
~~~

Use the Redis CLI from an approved Redis container and authenticate using the Secret-backed password without displaying or copying it into shell history.

Sentinel commands useful for read-only inspection include:

~~~text
SENTINEL masters
SENTINEL master mymaster
SENTINEL replicas mymaster
SENTINEL sentinels mymaster
SENTINEL get-master-addr-by-name mymaster
~~~

On the Redis data node that Sentinel reports as the primary, <code>INFO replication</code> and <code>ROLE</code> can help verify the Redis role and connected replicas.

A successful TCP connection to port 26379 only proves that a Sentinel endpoint answered. It does not, by itself, prove that a healthy Redis primary exists or that every replica is current.

### 9.5 Check the effective Helm configuration

The checked-in values file is not necessarily identical to the values used by the active Helm release. Inspect the installed release before changing it:

~~~bash
helm list -n databases
helm get values -n databases redis-ha
helm get values -n databases redis-ha --all
helm get manifest -n databases redis-ha
~~~

For Patroni, inspect the actual ConfigMap, StatefulSet, and DCS state:

~~~bash
kubectl get configmap patroni-config -n databases -o yaml
kubectl get statefulset patroni -n databases -o yaml
kubectl get endpoints patroni-headless -n databases -o yaml
kubectl get endpoints postgres-primary -n databases -o yaml
kubectl get endpoints postgres-replicas -n databases -o yaml
~~~

Review output before sharing it. Redact any credentials, tokens, or other sensitive values.

## 10. Known caveats and recovery boundaries

1. **One Kubernetes control plane.** Patroni uses Kubernetes Endpoints for its DCS. The lab has a single control-plane node and etcd member, so control-plane/API unavailability also affects Patroni coordination.
2. **Two PostgreSQL members.** This is a useful learning topology, but it does not provide the same failure tolerance as a larger PostgreSQL cluster with independent failure domains.
3. **Asynchronous replication by default.** The checked-in configuration does not explicitly enable synchronous replication. Recent acknowledged transactions may not have reached the standby before a primary failure.
4. **No automatic pg_rewind in this config.** <code>use_pg_rewind</code> is false. A former primary may need reinitialization before it can rejoin.
5. **Replica readiness issue was observed.** The 22 December snapshot showed a Patroni replica at 0/1 Ready and previous local replication authentication errors.
6. **Verify generated `pg_hba.conf`.** The fresh-build manifests now use the Cilium Pod CIDR and explicit loopback replication authorization, but inspect the generated file and test replica authentication after initialization.
7. **Redis chart/runtime mismatch.** The checked-in replica count parameter and the captured count of Redis Pods do not line up without further inspection of the live Helm release.
8. **Sentinel quorum does not equal majority.** Quorum detects the failure condition; a majority of Sentinel processes must also authorize failover.
9. **Redis cache is not the source of truth.** Eviction, cache loss, or Redis failover must not be treated as loss of authoritative WorkSync database records.
10. **Replication is not backup.** LINSTOR/DRBD, PostgreSQL streaming replication, and Redis replication can all reproduce accidental or malicious writes. Keep independent backups and test restores.

The available repository evidence establishes the configuration and service paths. It does not establish a completed, repeatable test proving PostgreSQL leader failover, Redis Sentinel failover, and full application recovery under a controlled node-loss scenario. Do not label these systems fully failure-tested until that evidence exists.

## 11. Repository files

| Path | Purpose |
|---|---|
| <code>images/patroni/Dockerfile</code> | Custom PostgreSQL 18.7 + Patroni 4.1.5 image build |
| <code>manifests/databases/patroni/statefulset.yaml</code> | Two-member Patroni StatefulSet and volume claim template |
| <code>manifests/databases/patroni/config.yaml</code> | Standalone Patroni YAML configuration |
| <code>manifests/databases/patroni/configmap.yaml</code> | Patroni configuration mounted by the StatefulSet |
| <code>manifests/databases/patroni/services.yaml</code> | Headless, primary, and replica Services |
| <code>manifests/databases/patroni/rbac.yaml</code> | Patroni ServiceAccount, Role, and RoleBinding |
| <code>manifests/databases/redis-sentinel/values.yaml</code> | Active Redis Sentinel Helm values |
| <code>manifests/databases/redis-cluster/values.yaml</code> | Historical Redis Cluster Helm values |
| <code>projects/employee-management-benchmark/deployment/helm/employee-management/values.yaml</code> | App database and Redis connection settings |

The storage architecture, LVM thin provisioning, CSI lifecycle, and DRBD behavior are covered in [Persistent storage with Piraeus, LINSTOR, and DRBD](persistent-storage-piraeus-linstor-drbd.md). The broader removed-component chronology is in [Experiment history](experiments.md).

## 12. Further reading

- [Patroni: Using Patroni with Kubernetes](https://patroni.github.io/REL_4_1/kubernetes.html) — Kubernetes Endpoints/ConfigMaps as a DCS.
- [Patroni REST API](https://patroni.github.io/REL_4_1/rest_api.html) — health, liveness, and readiness endpoints.
- [Patroni YAML configuration](https://patroni.github.io/REL_4_1/yaml_configuration.html) — Kubernetes and PostgreSQL settings.
- [PostgreSQL streaming replication](https://www.postgresql.org/docs/18/warm-standby.html) — primary/standby WAL streaming concepts.
- [Redis Sentinel documentation](https://redis.io/docs/latest/operate/oss_and_stack/management/sentinel/) — monitoring, quorum, failover authorization, and client discovery.
- [Bitnami Redis chart documentation](https://artifacthub.io/packages/helm/bitnami/redis/28.3.17) — replication and Sentinel chart behavior.
