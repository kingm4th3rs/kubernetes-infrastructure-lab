# Storage, Databases, and Application Rebuild

The Kubernetes CNI and base cluster are only the foundation. Persistent storage and stateful services must be rebuilt or restored in a separate, deliberate phase.

## 1. Choose restore or fresh initialization

Before attaching worker data disks, decide whether the rebuild is:

- **A restore:** preserving LINSTOR/DRBD and database data from backups.
- **A clean lab:** discarding old persistent data and creating new storage pools, volumes, databases, and Redis state.

Do not mix the two procedures. A disk with old LVM, DRBD, or LINSTOR metadata must not be initialized as a fresh PV.

## 2. Storage

Use [Persistent storage with Piraeus, LINSTOR, and DRBD](../persistent-storage-piraeus-linstor-drbd.md) for the design and operational checks.

The new VM provisioner preserves the storage device order used by the existing Piraeus values: one blank 30 GiB unused `/dev/vdb` disk and one blank 20 GiB `/dev/vdc` LINSTOR candidate on each worker. The new `/dev/vdb` is intentionally blank; the historical `openebs-vg` signature is not recreated. The Piraeus values expect an LVM volume group named `linstor_vg` and thin pool `thinpool` on `/dev/vdc`. Verify serials and guest-visible layout before initializing any disk.

Before touching a worker data disk, inspect it:

```bash
lsblk -o NAME,SIZE,TYPE,FSTYPE,MOUNTPOINTS,SERIAL
sudo wipefs -n /dev/vdb
sudo wipefs -n /dev/vdc
sudo pvs
sudo vgs
sudo lvs
```

These are inspection commands only. For a restore, follow the storage recovery procedure and do not initialize the disk. For a genuinely fresh lab, initialize the verified new data disk only after confirming that it contains no required data and no existing LVM/DRBD metadata. The repository intentionally does not run `wipefs`, `pvcreate`, `vgcreate`, or `mkfs` automatically.

Before deploying Piraeus:

- Confirm the intended worker data disks are attached.
- Inspect them with `lsblk`, `blkid`, `pvs`, `vgs`, and `lvs`.
- Confirm whether old PV/VG metadata should be restored or removed.
- Verify the Piraeus/LINSTOR version and CRDs from the chart release before applying values.
- Check that the StorageClass uses the intended replica count and reclaim policy.

The historical design used a LINSTOR LVM-thin pool on each worker and a replicated StorageClass with placement count 2. Confirm current values before rebuilding rather than assuming a manifest alone proves the running topology.

## 3. PostgreSQL and Redis

Use [PostgreSQL HA with Patroni and Redis Sentinel](../database-ha-patroni-redis-sentinel.md).

Verify the following before deploying applications:

- Patroni leader and replica roles.
- PostgreSQL replication state and lag.
- Replication credentials and `pg_hba` rules.
- The `postgres-primary` Service and ready EndpointSlices.
- Redis Sentinel master discovery and replica state.
- Redis credentials match the application Secret values.
- PVCs are bound to the expected StorageClass.

A Running pod is not a health check for replication.

## 4. WorkSync

Once PostgreSQL and Redis are ready, follow the top-level [Quick Start](../../QUICKSTART.md). It builds and publishes the four application images, creates the application Secrets, creates the databases/roles, runs Django migrations, installs the Helm chart, and verifies the four workloads.

The GitHub Actions Kind workflow tests application deployment against disposable PostgreSQL. It does not test the full VM, Cilium, LINSTOR, Patroni, or Redis Sentinel rebuild.

## 5. Benchmarking

Do not compare new benchmark results directly with the historical campaigns without recording the new versions and host conditions. At minimum, record:

- Omarchy release and Linux kernel.
- VM CPU/memory/disk settings.
- Kubespray tag, Kubernetes, containerd, and Cilium versions.
- Cilium configuration and Hubble settings.
- PostgreSQL/Patroni and Redis chart/application versions.
- WorkSync image tags and cache settings.
- Node placement, background resource pressure, and test run IDs.

Keep new campaign CSV and reports separate from the historical Calico/Cilium benchmark report.
