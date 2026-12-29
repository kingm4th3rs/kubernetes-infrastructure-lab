# Operations, Backup, and Recovery Runbook

This runbook consolidates routine inspection and safe first-response procedures for the Kubernetes infrastructure lab. It is written for the environment snapshot captured on **22 December 2026** and the repository state at commit \`96ea1eb\`. It is not a production disaster-recovery plan and does not claim that untested recovery procedures are proven.

Read the component guides linked below before changing that component. Start with read-only inspection, establish which configuration is actually live, and preserve evidence before attempting repair.

## 1. Current environment and important limits

The lab consists of:

- One Ubuntu host running KVM/QEMU/libvirt.
- Three Ubuntu Server 24.04.5 VMs: one control-plane/etcd node and two workers.
- Kubernetes v1.36.4, installed with Kubespray v2.32.0.
- containerd 2.3.8.
- Cilium 1.20.2, VXLAN, cluster-pool IPAM and kube-proxy replacement.
- Piraeus Operator/LINSTOR/DRBD with the \`linstor-replicated\` StorageClass.
- PostgreSQL 18.7 managed by Patroni, two members.
- Redis replication with Sentinel.
- WorkSync Django and Go APIs, one shared frontend source, deployed using Helm.
- k6 benchmark runs and archived Calico/Cilium result sets.

The following are architectural limitations, not temporary warnings:

1. Kubernetes has one control-plane node and one etcd member. There is no API-server or etcd quorum redundancy.
2. LINSTOR uses placement count two across two storage workers. It is replication, not an independent backup.
3. Patroni has two PostgreSQL members. The checked-in configuration does not explicitly enable synchronous replication and sets \`use_pg_rewind: false\`.
4. The active application chart defines one replica for each API and frontend Deployment.
5. Redis is a cache layer. PostgreSQL remains the authoritative application data store.
6. The documented live-state snapshot is dated. Verify the cluster before using any observed status as current.

## 2. Before operating the lab

### 2.1 Confirm the repository and context

Run from the host:

~~~bash
cd /mnt/k8s-lab/kubernetes-infrastructure-lab

git status --short --branch
git log -1 --oneline

kubectl config current-context
kubectl cluster-info
kubectl get nodes -o wide
~~~

Do not apply manifests or run Kubespray merely because the current context exists. Confirm that it points to this lab and that the target nodes are the intended VMs.

### 2.2 Confirm the correct libvirt connection

The lab VMs are registered under \`qemu:///system\`, not the host's default \`qemu:///session\` connection.

~~~bash
virsh uri
virsh -c qemu:///system list --all

for vm in k8s-cp-01 k8s-worker-01 k8s-worker-02; do
  echo "========== $vm =========="
  virsh -c qemu:///system domstate "$vm"
  virsh -c qemu:///system dominfo "$vm"
  virsh -c qemu:///system domblklist "$vm" --details
done
~~~

The 22 December 2026 inspection showed the VM disk sources attached from the directory named \`/mnt/k8s-lab/backups/snapshots/post-containerd-2.3.8-linstor-drbd/\`. A path beneath a directory named \`backups\` is not proof that the image is an immutable backup. Treat the currently attached source as a live disk until you establish otherwise. Never overwrite, move, or restore over an attached disk as an exploratory step.

### 2.3 Capture a baseline before a change

~~~bash
mkdir -p /mnt/k8s-lab/diagnostics

date -u
kubectl get nodes -o wide
kubectl get pods -A -o wide
kubectl get deployments,statefulsets,daemonsets -A
kubectl get services,endpointslices -A
helm list -A
~~~

Store diagnostic output outside the Git repository unless it has been reviewed for sensitive data. Do not capture populated Secrets, kubeconfig contents, private keys, database dumps, or application credentials into a public commit.

## 3. Routine health checks

Use these checks to establish which layer is unhealthy before restarting anything.

### 3.1 Host and virtual machines

~~~bash
df -h /mnt/k8s-lab
free -h
uptime

virsh -c qemu:///system list --all
virsh -c qemu:///system net-list --all
virsh -c qemu:///system pool-list --all
~~~

For a VM that is unexpectedly stopped, inspect its state and recent host/libvirt logs before starting or restoring it. Do not start a second VM from a copied disk while the original is still running.

### 3.2 Kubernetes and node services

~~~bash
kubectl get nodes -o wide
kubectl get pods -A -o wide
kubectl get events -A --sort-by=.lastTimestamp

# Run on the affected Ubuntu node over SSH:
sudo systemctl status containerd kubelet --no-pager
sudo journalctl -u containerd -u kubelet -n 100 --no-pager
df -h
free -h
swapon --show
~~~

A \`Ready\` node does not prove that storage, networking, or every application is healthy. Inspect the relevant subsystem separately.

### 3.3 Cilium and Hubble

~~~bash
cilium status -n kube-system
kubectl get pods -n kube-system -o wide | grep -E 'cilium|hubble'
kubectl get daemonsets -n kube-system
~~~

For a suspected connectivity problem, check Kubernetes objects before datapath details:

~~~bash
kubectl get pods -A -o wide
kubectl get services -A
kubectl get endpointslices -A
kubectl get networkpolicies -A
~~~

Then inspect the relevant Cilium agent and, when enabled, Hubble flow verdicts. A forwarded flow does not prove that the receiving application or its database operation succeeded.

Do not delete CNI files, eBPF maps, or Cilium resources as a first troubleshooting action. The live cluster uses Cilium; the checked-in Kubespray bootstrap inventory still records Calico/IPVS and must not be replayed unchanged against this cluster.

### 3.4 Storage and LINSTOR

~~~bash
kubectl get storageclass
kubectl get pvc -A -o wide
kubectl get pv -o wide
kubectl get pods -n piraeus-datastore -o wide
kubectl get nodes -L piraeus.io/storage-node
kubectl get linstorcluster
kubectl get linstorsatellite
~~~

On both worker VMs:

~~~bash
lsblk -o NAME,SIZE,TYPE,FSTYPE,MOUNTPOINTS
sudo pvs
sudo vgs
sudo lvs -a -o lv_name,vg_name,lv_size,segtype,data_percent,metadata_percent,devices
~~~

Check both thin-pool data and metadata utilization. Thin-provisioned logical volume capacity can exceed physical pool capacity; do not use aggregate virtual LV sizes as a measure of free physical space.

For a Pending claim, describe the PVC and inspect recent events before changing placement or storage definitions:

~~~bash
kubectl describe pvc -n databases <claim-name>
kubectl get events -n databases --sort-by=.lastTimestamp
~~~

Use the storage guide's LINSTOR/DRBD checks for deeper diagnosis. Do not manually detach DRBD resources, delete LVs, remove PV signatures, or delete PVCs as a generic repair step.

### 3.5 Patroni and PostgreSQL

~~~bash
kubectl get pods -n databases -o wide
kubectl get statefulset patroni -n databases
kubectl get services,endpointslices -n databases
kubectl get pvc -n databases -o wide
kubectl get configmap patroni-config -n databases
~~~

Check Patroni membership and PostgreSQL replication using the read-only procedures in [PostgreSQL HA with Patroni and Redis Sentinel](database-ha-patroni-redis-sentinel.md). The Patroni REST API and PostgreSQL SQL views answer different questions; a running Pod or open TCP port is not proof that a replica is current.

The 22 December snapshot recorded a Patroni replica readiness problem and replication authentication errors. Recheck live readiness and replication state rather than assuming that the two-member topology is currently healthy.

Do not delete a Patroni PVC, scale the StatefulSet to zero, or manually promote a member as an initial diagnostic action. First establish the current leader, the last known good WAL position, the state of both LINSTOR copies, and whether a recent independent database backup exists.

### 3.6 Redis Sentinel

~~~bash
kubectl get pods -n databases -o wide
kubectl get statefulsets,services -n databases
kubectl get pvc -n databases -o wide
helm list -n databases
helm get values -n databases redis-ha
~~~

Use Sentinel read-only commands from an approved Redis container to inspect \`mymaster\`, its replicas, other Sentinels, and the currently discovered primary. A responding Sentinel endpoint alone does not prove a healthy writable Redis primary or synchronized replicas.

Do not force a Sentinel failover just because a client request failed. Determine whether the failure is in DNS, Sentinel discovery, Redis primary availability, authentication, or the application cache client.

### 3.7 WorkSync application

~~~bash
kubectl get deployments,pods,services -n employee-benchmark -o wide
kubectl get endpointslices -n employee-benchmark
kubectl rollout status deployment/employee-django-api -n employee-benchmark
kubectl rollout status deployment/employee-go-api -n employee-benchmark
~~~

The frontend NodePorts recorded by the application configuration are 30080 (Django) and 30081 (Go). The benchmark runner currently targets worker 01 at \`192.168.122.21\`.

~~~bash
curl --fail --show-error http://192.168.122.21:30080/health
curl --fail --show-error http://192.168.122.21:30081/health
~~~

These are frontend Nginx health endpoints. They do not prove that the API, PostgreSQL, or Redis is healthy. Use application API health checks and the related Service endpoints to isolate the next layer.

## 4. Safe troubleshooting sequence

Use this order and preserve the outputs that explain the failure:

1. **Identify scope:** one Pod, one node, one Service, one namespace, or the whole cluster?
2. **Check recent changes:** Git commit, Helm history, rollout history, node restart, and recent Kubernetes events.
3. **Check node and Pod state:** readiness, restarts, scheduling, probes, resource pressure and logs.
4. **Check Services:** selectors, EndpointSlices, target ports and DNS.
5. **Check network:** Cilium status, policy verdicts, routes, and Hubble flows where enabled.
6. **Check storage:** PVC events, LINSTOR resource placement, DRBD peer state, and thin-pool headroom.
7. **Check application dependencies:** Patroni leader/replica status, PostgreSQL connectivity, Redis Sentinel primary and application configuration.
8. **Change one thing at a time:** record the command, time, expected result and observed result.
9. **Verify recovery:** check readiness, real application requests, database replication and relevant storage state.
10. **Update the repository:** capture a sanitized operational note after the cause and remedy are understood.

Do not respond to an application error by restarting Cilium, Patroni, Redis, or a node without evidence tying the fault to that component.

## 5. Backup inventory and what it protects

The host contains dated recovery material under \`/mnt/k8s-lab/backups\`. The documented stages include:

| Location / stage | What is recorded | Important limitation |
|---|---|---|
| \`snapshots/pre-kubespray\` | VM/domain recovery point before the initial Kubernetes bootstrap | No snapshot restore was performed during the initial successful Kubespray installation |
| \`snapshots/post-containerd-2.3.8-linstor-drbd\` | VM disk/domain state after containerd and LINSTOR/DRBD preparation | The 22 December libvirt inspection showed disk sources from this path attached to running VMs; do not assume they are immutable backups |
| \`snapshots/post-calico-setup-metrics-server-tls\` | Later VM and domain recovery material | Verify exact capture scope and consistency before treating it as a restore point |
| \`snapshots/pre-cilium-migration-20261217\` | VM disk and libvirt domain XML before Cilium migration | Snapshot restores have not been established as a tested end-to-end cluster recovery |
| \`cilium-migration-backup\` | Exported Kubernetes resources, storage inventory, Helm information and supporting migration material | Exports do not include a complete copy of persistent application data; some files contain sensitive data |

The original backup files are intentionally not reproduced in Git. Keep credential-bearing and data-bearing backup artifacts private and access-controlled.

### 5.1 Backup layers are not interchangeable

| Layer | Available evidence | What it does not prove |
|---|---|---|
| VM disks and libvirt XML | Dated VM recovery material exists | That every image is cold-consistent, immutable, off-host, or restore-tested |
| Kubernetes resource exports | Migration exports exist | That etcd can be restored or all cluster state is captured |
| etcd snapshot | No verified current snapshot schedule or restore test is documented here | Kubernetes control-plane recovery |
| LINSTOR/DRBD | Two replicated storage copies | Protection from accidental deletion, corruption, ransomware, or loss of both workers |
| Patroni streaming replica | Second PostgreSQL member is configured | Independent point-in-time backup or zero data loss |
| PostgreSQL logical/physical backup | No verified current backup schedule and restore test are recorded in this repository | Recoverability of the Django and Go databases |
| Redis AOF / replicas | Persistence and replication are configured in chart values | Independent backup of cache state; Redis is not authoritative application storage |
| Git repository | Application source, manifests, Helm chart and documentation | Populated Kubernetes Secrets, kubeconfig, private image layers, database contents or external VM files |
| Kubernetes Secrets | Names/references appear in manifests | Recoverable credential values; the values are deliberately excluded from Git |

**Current backup gap:** this repository does not establish a tested, independent backup-and-restore process for the Patroni databases, etcd, Kubernetes secrets, or the complete LINSTOR-backed data set. Treat these as open recovery requirements, not as completed protection.

### 5.2 Host-level backup hygiene

Before creating or rotating a VM backup:

1. Identify the actual attached disk sources with \`virsh -c qemu:///system domblklist DOMAIN --details\`.
2. Inspect each QCOW2 backing chain with \`qemu-img info --backing-chain IMAGE_PATH\`.
3. Decide whether the capture will be a cold copy or use a separately tested, supported live-snapshot method.
4. For a cold copy, shut down the guest cleanly and verify its state is \`shut off\` before copying its disk chain. Do not copy an actively written QCOW2 image as though it were a consistent cold backup.
5. Preserve the domain XML and the required backing files, or create a validated standalone image using the appropriate QEMU tooling.
6. Record capture time, source paths, image/backing-chain details, hashes, and the software state.
7. Copy an independent backup to storage outside the host. The same-host \`/mnt/k8s-lab/backups\` path does not protect against host or filesystem loss.
8. Test restoration using separate destination paths and isolated VM names before replacing any original VM.

This is a recommended procedure, not a claim that the lab has completed and timed a full cold-backup/restore rehearsal. Do not run a restore over the current VM disk sources.

## 6. Recovery decision guide

### 6.1 A single worker VM is unavailable

1. Confirm the VM state with libvirt and inspect host storage capacity and logs.
2. If the VM is running, inspect SSH, containerd, kubelet and Kubernetes node conditions before considering a reboot.
3. Check whether LINSTOR has healthy resources on the surviving node and whether the affected PVCs are accessible.
4. Check Patroni membership and leader state before assuming PostgreSQL has failed over.
5. Check whether the workloads can be scheduled. Patroni uses required Pod anti-affinity across hostnames, so both members cannot simply be placed on one remaining eligible storage worker.
6. Do not create a new VM from a stale disk copy and attach it to the same storage identity without a specific recovery plan.

The current evidence does not provide a validated worker-loss recovery transcript. A worker-loss exercise must be performed separately and documented with the actual LINSTOR, DRBD, Patroni, Redis and workload results.

### 6.2 The control-plane VM or etcd is unavailable

This is a critical failure domain because the lab has one API server/control plane and one etcd member. Worker VMs may remain powered on, but the cluster cannot be treated as independently recoverable from the workers alone.

1. Preserve the current VM disks and domain metadata. Do not overwrite them with a dated image.
2. Identify the latest independently verified etcd snapshot, if one exists. This repository currently does not document a tested etcd snapshot restore.
3. Identify the VM recovery point and check whether its Kubernetes state, CNI state and storage-controller state are compatible with the current worker disks.
4. Restore only into an isolated copy first.
5. Do not run the checked-in Kubespray inventory unchanged: it still selects Calico/IPVS, while the current live cluster is Cilium with kube-proxy replacement.
6. Reconcile Kubernetes, Cilium, Piraeus/LINSTOR and Patroni state before reconnecting applications.

A full control-plane/etcd recovery procedure remains unvalidated. Do not improvise an etcd restore or rebuild over the existing disks.

### 6.3 PostgreSQL primary or replica is unhealthy

1. Inspect both Patroni Pods, Pod readiness, Services and EndpointSlices.
2. Establish which member Patroni currently identifies as leader and whether the replica is receiving/replaying WAL.
3. Inspect PostgreSQL logs and authentication errors.
4. Check LINSTOR and DRBD state for each PostgreSQL PVC before restarting or replacing a member.
5. Preserve both PVCs and logs until the data state has been understood.
6. If reinitialization is required, use the documented Patroni procedure for the installed version and confirmed leader/WAL state. The checked-in config has \`use_pg_rewind: false\`; do not assume a former primary can automatically rejoin.

The documented two-member configuration is asynchronous unless the effective runtime configuration proves otherwise. A failover can therefore lose transactions that had not reached the surviving member. Use a tested independent database backup for recovery from data loss, not the replica alone.

### 6.4 LINSTOR volume is degraded or unavailable

1. Inspect the affected PVC/PV, CSI events, Piraeus resources, LINSTOR node/storage-pool/resource state and DRBD peer state.
2. Inspect both worker thin pools, including data and metadata use.
3. Determine which replica has the newest valid data with the installed LINSTOR/DRBD release's supported diagnostics.
4. Keep the workload stopped if starting it could cause competing writes or worsen split-brain/data consistency.
5. Follow the recovery procedure for the exact resource state and installed Piraeus/DRBD versions.

Do not delete a PVC, PV, LV, DRBD resource or LVM volume group to make a Pending claim disappear. The \`Retain\` reclaim policy is not a backup mechanism.

### 6.5 Redis or Sentinel is unavailable

1. Check Pod readiness, logs, Services, DNS and EndpointSlices.
2. Query Sentinel for \`mymaster\`, replicas, Sentinels and the current primary.
3. Confirm application credentials and connection configuration without printing Secret values.
4. Remember that a cache miss or cache flush may increase PostgreSQL load, but it should not require restoring authoritative WorkSync records from Redis.
5. Do not force a Sentinel failover without understanding the number of reachable Sentinels, quorum, majority authorization and replica synchronization state.

### 6.6 WorkSync API or frontend is unhealthy

1. Check the affected Deployment, Pod, events, probes and container logs.
2. Check the frontend ConfigMap and Service EndpointSlices.
3. Check API-to-PostgreSQL and API-to-Redis connectivity independently.
4. Compare the running image, Helm revision and environment variable names with the known-good release.
5. Prefer a reviewed Helm rollback to an ad-hoc live edit, but inspect the history and target revision first:

~~~bash
helm history employee-management -n employee-benchmark
helm get values employee-management -n employee-benchmark
helm get manifest employee-management -n employee-benchmark
~~~

A rollback changes the cluster. Do not run \`helm rollback\` until the target revision, image availability, Secret dependencies, PVC state and intended configuration have been reviewed. A Helm rollback does not roll back database contents.

## 7. Changes, upgrades and rollback discipline

Before changing a component:

- Confirm the Git branch, working tree and intended commit.
- Capture node, Pod, event, Helm and storage state.
- Read the component's dedicated guide and the installed release's effective Helm values.
- Verify that the intended image/chart version is available to the cluster.
- Confirm that current backups cover the data affected by the change; do not equate replicated PVCs with backups.
- Check configuration drift between repository files and live values.
- Apply one subsystem change at a time.
- Verify rollout, endpoints, application health, storage and replication before continuing.
- Record the exact change and outcome in Git.

Specific warnings for this lab:

- **Kubespray:** the rebuild branch contains a Cilium-first profile for a fresh cluster. It is not an in-place upgrade plan for the previous live cluster. Preserve the old state and use a separate restore/migration plan before running it.
- **Cilium:** inspect effective Helm values and Cilium status before upgrades. The CNI migration's exact intermediate Helm values and cleanup commands were not fully preserved.
- **LINSTOR:** verify the installed Piraeus releases, Satellite configuration, pools, DRBD states, and thin-pool capacity before storage changes.
- **Patroni:** verify leader, replica lag, PVC health, DCS/API availability and effective configuration before changing StatefulSet or membership.
- **Redis:** inspect live Helm values because the checked-in chart values and captured runtime replica topology previously required reconciliation.
- **WorkSync:** the chart uses \`IfNotPresent\` and locally loaded image tags. Verify that every target node has the intended image before rolling out a tag reused with different bytes.
- **Benchmarks:** the runner changes \`CACHE_ENABLED\` on the API Deployments. Its downtime mode restarts an API Deployment after an explicit confirmation; do not treat it as read-only. Review \`benchmark.sh\` before execution.

## 8. Links to component procedures

- [Lab environment](environment.md) — versions, topology, current-state capture commands and caveats.
- [Architecture](architecture.md) — component topology and traffic/data paths.
- [Before Kubernetes: host, VM and node preparation](pre-kubernetes-host-and-vm-preparation.md) — pre-install workflow.
- [Kubespray and Kubernetes deployment](kubespray-and-kubernetes-deployment.md) — first cluster installation, inventory and post-install checks.
- [Cilium, eBPF, VXLAN and Hubble](cilium-networking-and-hubble.md) — CNI diagnostics and migration warnings.
- [Persistent storage with Piraeus, LINSTOR and DRBD](persistent-storage-piraeus-linstor-drbd.md) — PVC, LINSTOR, DRBD and thin-pool inspection.
- [PostgreSQL HA with Patroni and Redis Sentinel](database-ha-patroni-redis-sentinel.md) — leader, replication and Sentinel inspection.
- [WorkSync deployment and benchmarking](work-sync-application-and-benchmarking.md) — app health, Helm and k6 procedure.
- [Experiment history](experiments.md) — removed components and evidence boundaries.

## 9. Recovery tests still required

Do not mark the lab's recovery capability complete until these have been performed and recorded:

- Cold backup and isolated restore of all VM disk chains and libvirt definitions.
- etcd snapshot creation and isolated control-plane restore.
- Independent PostgreSQL backup and restore of both \`employee_django\` and \`employee_go\`.
- Verification that Kubernetes Secret values and required credentials can be recovered securely.
- Worker-loss exercise with LINSTOR/DRBD state, Patroni behavior and application impact recorded.
- Patroni controlled failover, replica rejoin and recovery behavior.
- Redis Sentinel controlled failover with master/replica synchronization and application cache reconnection.
- Full application recovery from a restored platform and database backup.
- Recovery time and data-loss observations for each exercise.

Until those exercises exist, describe recovery as **documented in part, not fully tested**.
