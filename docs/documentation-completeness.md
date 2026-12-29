# Documentation Completeness and Evidence Register

**Review date:** 22 December 2026  
**Repository commit reviewed:** \`96ea1eb\`

This register is the final checklist for the lab documentation. It distinguishes a topic having a written explanation from a procedure having been executed, verified, and tested for recovery.

## 1. Evidence labels

Use these labels when extending the repository:

| Label | Meaning |
|---|---|
| **Verified snapshot** | Supported by captured command output, checked-in configuration, or retained artifacts at the stated date |
| **Documented history** | The sequence or outcome is supported by retained command history or project records |
| **Configuration only** | The repository describes an intended/configured state, but runtime success is not established by that file alone |
| **Recommended, not tested** | A safe future procedure is described, but this lab has not completed it |
| **Unknown / not preserved** | The necessary historical command, output, decision, or evidence is unavailable |
| **Not applicable / intentionally omitted** | The detail is excluded for security or is not part of this lab |

A document existing is not proof that a feature is currently deployed, healthy, backed up, or failure-tested. Always read its state date and evidence label.

## 2. Coverage of the lab

| Area | Main reference | Coverage | Remaining qualification |
|---|---|---|---|
| Host hardware and Linux virtualization | \`docs/environment.md\`, \`docs/virtualization-and-node-bootstrap.md\` | Documented | Exact original interactive choices and every typed host command were not preserved |
| VM disk and network layout | \`docs/virtualization-and-node-bootstrap.md\` | Verified snapshot + documented history | Current disk-source paths must be rechecked; a path under \`backups\` is not proof of immutability |
| Pre-Kubernetes preparation | \`docs/pre-kubernetes-host-and-vm-preparation.md\` | Documented history + verified prerequisites | Exact original \`virt-install\` command and persistent swap-disable method unknown |
| Kubespray installation | \`docs/kubespray-and-kubernetes-deployment.md\` | Documented history + verified version snapshot | Initial failure logs and exact manual fixes not preserved |
| Current Kubernetes operations | \`docs/operations-and-recovery.md\` and component guides | Inspection procedures documented | Not a full, rehearsed disaster-recovery procedure |
| Calico initial deployment | \`docs/kubespray-and-kubernetes-deployment.md\` | Documented history | Some original installation detail is not retained |
| Cilium datapath and Hubble | \`docs/cilium-networking-and-hubble.md\` | Verified snapshot + operational diagnostics | Exact failed Helm values and all intermediate migration commands unknown |
| Cilium migration | \`docs/cilium-networking-and-hubble.md\` | Documented high-level history | Do not treat the narrative as a reusable multi-CNI migration recipe |
| Piraeus/LINSTOR/DRBD | \`docs/persistent-storage-piraeus-linstor-drbd.md\` | Configuration + verified snapshot + diagnostics | No completed worker-loss recovery test is recorded |
| PostgreSQL/Patroni | \`docs/database-ha-patroni-redis-sentinel.md\` | Configuration + captured membership/health observations | No verified independent backup/restore or completed failover/rejoin test is recorded |
| Redis Sentinel | \`docs/database-ha-patroni-redis-sentinel.md\` | Configuration + captured runtime observations | Effective release topology needs live verification; controlled failover not documented as tested |
| Removed infrastructure experiments | \`docs/experiments.md\` | Documented history | Some experiments contain troubleshooting iterations and should not be described as successful HA/restore tests |
| WorkSync implementation | \`projects/employee-management-benchmark/README.md\` | Source and API behavior documented | Image build arguments are not fully automated/recorded for all prebuilt tags |
| WorkSync deployment | \`docs/work-sync-application-and-benchmarking.md\` | Helm configuration and operational checks documented | One replica per workload; local image availability and runtime state must be checked |
| k6 methodology and result archives | WorkSync guide and benchmark reports | Artifacts and analysis documented | Separate campaigns, differing revisions and read-heavy workload limit causal interpretation |
| Backup/recovery | \`docs/operations-and-recovery.md\` | Inventory, boundaries and proposed recovery workflow documented | End-to-end restores and recovery times remain unverified |

## 3. Important known gaps

### 3.1 Historical reconstruction gaps

These details are not available as reliable verbatim records:

- Every interactive Ubuntu Server installer choice.
- The exact original \`virt-install\` command used for each VM.
- The exact persistent swap-disable procedure from the original node setup.
- The exact first Kubespray task failures and all manual corrections.
- Whether \`SystemdCgroup = true\` was manually edited after Kubespray installed containerd; its later value was verified.
- The failed first Cilium Helm values, exact command flags, intermediate resource state and full cleanup command transcript.
- Exact build arguments used for every prebuilt WorkSync frontend image.

Do not fill these gaps with guessed commands. New rebuilds should record the actual commands and sanitized outputs as they happen.

### 3.2 Current-state and configuration-drift gaps

The following require a fresh live inspection before a rebuild or major change:

- The previous runtime snapshot (22 December 2026) used Cilium 1.20.2 after an in-place migration from Calico. The rebuild branch now has a separate fresh-cluster Cilium 1.20.6 / Kubernetes 1.36.4 profile; it has not yet been deployed to replacement VMs.
- Effective Cilium Helm values must be checked against the intended configuration before upgrades.
- Effective Piraeus and LINSTOR Helm values/custom resources are not all represented by the checked-in values file.
- Patroni's captured replica readiness and authentication issue must be rechecked.
- Patroni's PostgreSQL access rules include the historical Calico Pod CIDR; validate the generated/live configuration for the Cilium pod network.
- Redis Sentinel's checked-in replica settings and captured runtime topology need reconciliation.
- WorkSync image tags use locally loaded images with \`IfNotPresent\`; ensure all target nodes have the same intended image bytes.
- VM source images currently reported beneath a snapshot-named directory must be inspected to determine whether they are live attached disks or separate recovery copies.

### 3.3 Recovery gaps

The repository does **not** currently establish:

- A scheduled, independently stored etcd snapshot plus a successful restore test.
- A consistent, off-host cold VM backup plus a successful isolated restore.
- A tested logical or physical PostgreSQL backup/restore process for both application databases.
- A tested secure backup/recovery process for Kubernetes Secrets and other credentials.
- A completed LINSTOR/DRBD worker-loss recovery exercise.
- A measured Patroni failover and former-primary rejoin test.
- A measured Redis Sentinel failover and application reconnection test.
- A full platform + storage + database + application disaster-recovery rehearsal.
- Measured recovery time objective or recovery point objective values.

The existence of VM images, Kubernetes exports, PVC replicas, DRBD resources, PostgreSQL standbys, Redis AOF, or retained PVs does not close these gaps.

## 4. Recovery test register

Keep this table current. Add the date, Git commit, software versions, exact sanitized procedure, outcome, and links to evidence after each test.

| Test | Current status | Evidence needed to close |
|---|---|---|
| Cold VM backup | Recommended, not tested in this register | Guest shutdown proof, disk/backing-chain inventory, hashes, independent destination |
| Isolated VM restore | Not verified | Boot restored copies without replacing originals; verify networking and node identity safely |
| etcd snapshot and restore | Not verified | Snapshot metadata, restore transcript, API readiness and node/workload reconciliation |
| PostgreSQL backup/restore | Not verified | Separate backups for both WorkSync DBs, restore into isolated target, row-count/application checks |
| Kubernetes Secret recovery | Not verified | Secure backup procedure and successful recovery without exposing values in Git/logs |
| LINSTOR/DRBD worker loss | Not verified | Node/resource state before and after, surviving replica health, PVC mount and application checks |
| Patroni failover/rejoin | Not verified | Leader transition, replication lag, write/read verification, former-primary rejoin evidence |
| Redis Sentinel failover | Not verified | Sentinel election, primary/replica roles, synchronization and client reconnection |
| Full service recovery | Not verified | Recovered infrastructure and data, end-to-end WorkSync checks, elapsed time and data-loss notes |

A test is not complete merely because a command returned exit code zero. Record whether the application data and expected service behavior were actually recovered.

## 5. Rules for keeping this repository trustworthy

1. Date all live-state snapshots.
2. Separate the **checked-in configuration** from the **effective live configuration**.
3. Preserve failed and cancelled benchmark attempts; do not report only the successful runs.
4. Label status inferred from metrics when a run status file is missing.
5. Do not claim HA or recovery success without a recorded failure/recovery test.
6. Do not put kubeconfig files, private keys, populated Secret YAML, database dumps, backup archives or credentials in Git.
7. Store secrets and recovery material outside the public repository, with access control and a separate recovery plan.
8. Record the actual command and result for future infrastructure changes rather than reconstructing it later from memory.
9. Keep historical Calico configuration isolated from the Cilium-first rebuild profile, and label each as historical or desired state.
10. Update the README state date and this register whenever the live cluster changes materially.

## 6. Documentation index

- [Project overview](../README.md)
- [Lab environment](environment.md)
- [Architecture](architecture.md)
- [Virtualization and node bootstrap](virtualization-and-node-bootstrap.md)
- [Before Kubernetes: host, VM and node preparation](pre-kubernetes-host-and-vm-preparation.md)
- [Kubespray and Kubernetes deployment](kubespray-and-kubernetes-deployment.md)
- [Cilium, eBPF, VXLAN and Hubble](cilium-networking-and-hubble.md)
- [Persistent storage with Piraeus, LINSTOR and DRBD](persistent-storage-piraeus-linstor-drbd.md)
- [PostgreSQL HA with Patroni and Redis Sentinel](database-ha-patroni-redis-sentinel.md)
- [Experiment history](experiments.md)
- [WorkSync deployment and benchmarking](work-sync-application-and-benchmarking.md)
- [Operations, backup and recovery runbook](operations-and-recovery.md)
