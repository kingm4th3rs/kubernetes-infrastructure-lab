# Storage, Databases, and Application Rebuild

The Kubernetes CNI and base cluster are only the foundation. Persistent storage and stateful services must be rebuilt or restored in a separate, deliberate phase. These instructions distinguish a genuinely fresh lab from recovery of existing data.

## 1. Choose restore or fresh initialization

Before attaching worker data disks, decide whether the rebuild is:

- **A restore:** preserve LINSTOR/DRBD and database data from verified backups.
- **A clean lab:** discard old persistent data and create new storage pools, volumes, databases, and Redis state.

Do not mix the two procedures. A disk with old LVM, DRBD, or LINSTOR metadata must not be initialized as a fresh PV.

**Important limitation:** <code>scripts/rebuild/create-vms.sh</code> creates new, blank worker data disks. It does not attach or restore old LINSTOR images. The documented VM rebuild path is therefore the **fresh-lab path**. A restore requires an independently planned libvirt disk-attachment/recovery operation; do not run fresh-disk initialization commands on restored images.

## 2. Worker disks and LINSTOR backing pools

The new VM provisioner preserves the historical guest device order required by the repository's Piraeus values:

| Guest disk | Size | Rebuild purpose |
|---|---:|---|
| <code>/dev/vda</code> | 40 GiB | Ubuntu root disk |
| <code>/dev/vdb</code> | 30 GiB | Blank, intentionally unused disk (the old empty OpenEBS VG is not recreated) |
| <code>/dev/vdc</code> | 20 GiB | Blank LINSTOR candidate |

The Piraeus values expect an LVM volume group named <code>linstor_vg</code> and a thin pool named <code>thinpool</code> on each storage worker's <code>/dev/vdc</code>.

### 2.1 Verify the disks before doing anything destructive

Run these checks on both workers:

~~~bash
lsblk -o NAME,SIZE,TYPE,FSTYPE,MOUNTPOINTS,SERIAL,MODEL
sudo wipefs -n /dev/vdb
sudo wipefs -n /dev/vdc
sudo pvs
sudo vgs
sudo lvs -a -o +devices
sudo blkid
~~~

The VM disks are attached with serial identifiers containing <code>UNUSED-k8s-worker-01</code>, <code>LINSTOR-k8s-worker-01</code>, and corresponding Worker 02 names. Confirm the device/serial mapping in <code>lsblk</code>; never assume that a device name alone identifies the right disk.

If either disk shows a filesystem, partition table, PV, VG, DRBD metadata, or unexpected data, stop and inspect it. Do not use <code>wipefs -a</code>, <code>pvcreate -ff</code>, or a filesystem formatter to force it into the fresh path.

### 2.2 Fresh-lab-only: prepare LVM on /dev/vdc

Only follow this subsection when the rebuild is intentionally discarding old storage data and both <code>/dev/vdc</code> devices have been verified as the new blank 20 GiB disks.

On each worker, install LVM tools if they are not already present:

~~~bash
sudo apt-get update
sudo apt-get install -y lvm2
~~~

After verifying the serial and blank state one final time, run the following on each worker:

~~~bash
sudo pvcreate /dev/vdc
sudo vgcreate linstor_vg /dev/vdc
sudo lvcreate -l 80%FREE -T linstor_vg/thinpool
sudo pvs
sudo vgs
sudo lvs -a -o +devices
~~~

This creates an approximately 80%-of-VG thin pool and leaves some free VG space for metadata/administrative headroom. Do not run these commands on a restored disk or a disk containing an existing <code>linstor_vg</code>.

### 2.3 Label the storage workers

The committed Piraeus and Patroni manifests select nodes with the label <code>piraeus.io/storage-node=true</code>. Apply it only to the two intended workers:

~~~bash
kubectl label node k8s-worker-01 piraeus.io/storage-node=true --overwrite
kubectl label node k8s-worker-02 piraeus.io/storage-node=true --overwrite
kubectl get nodes -L piraeus.io/storage-node
~~~

Do not label the control-plane node as a storage worker.

### 2.4 Install the pinned Piraeus components

The recorded target is Piraeus Operator <code>2.12.1</code> and the LINSTOR Cluster chart <code>1.3.2</code>. The official Piraeus Helm guide uses OCI charts. First verify that the pinned chart versions are available:

~~~bash
helm show chart oci://ghcr.io/piraeusdatastore/piraeus-operator/piraeus --version 2.12.1
helm show chart oci://ghcr.io/piraeusdatastore/helm-charts/linstor-cluster --version 1.3.2
~~~

Then install the operator and cluster chart:

~~~bash
helm upgrade --install --create-namespace \
  --namespace piraeus-datastore \
  piraeus-operator \
  oci://ghcr.io/piraeusdatastore/piraeus-operator/piraeus \
  --version 2.12.1 \
  --set installCRDs=true \
  --wait --timeout 15m

helm upgrade --install \
  --namespace piraeus-datastore \
  linstor-cluster \
  oci://ghcr.io/piraeusdatastore/helm-charts/linstor-cluster \
  --version 1.3.2 \
  --values manifests/storage/linstor-cluster-values.yaml \
  --wait --timeout 20m

kubectl apply -f manifests/storage/linstor-replicated-sc.yaml
~~~

The values file selects only nodes labeled <code>piraeus.io/storage-node=true</code> and declares the LVM thin pool <code>linstor_vg/thinpool</code>. Because this configuration does not declare a raw-device <code>source</code>, the VG and thin-pool LV must already exist on each selected worker before the chart can register the storage pool. The StorageClass uses placement count 2, <code>WaitForFirstConsumer</code>, ext4, and <code>Retain</code>.

Verify the operator, LINSTOR controller, satellites, and storage pools before creating stateful workloads:

~~~bash
kubectl get pods -n piraeus-datastore -o wide
kubectl get linstorcluster
kubectl -n piraeus-datastore exec deploy/linstor-controller -- linstor node list
kubectl -n piraeus-datastore exec deploy/linstor-controller -- linstor storage-pool list
kubectl get storageclass linstor-replicated
~~~

A Running satellite Pod is not sufficient proof that its storage pool is configured or Online.

Official deployment reference: [Piraeus Datastore Helm installation](https://piraeus.io/docs/v2.10.7/how-to/helm/). The actual chart versions used by this lab are pinned above; review release compatibility before changing them.

## 3. PostgreSQL with Patroni

The Patroni StatefulSet uses the custom image <code>localhost/patroni:4.1.5-pg18.7</code> with <code>imagePullPolicy: Never</code>. Build it and import it into containerd on both workers before applying the StatefulSet.

### 3.1 Build and distribute the Patroni image

Install or use an OCI image builder on the Omarchy host. Use the Podman package installed by the Omarchy host bootstrap:

~~~bash
cd /mnt/k8s-lab/kubernetes-infrastructure-lab

sudo podman build \
  --tag localhost/patroni:4.1.5-pg18.7 \
  --file images/patroni/Dockerfile \
  .

sudo podman save --format docker-archive localhost/patroni:4.1.5-pg18.7 | \
  ssh ubuntu@192.168.122.21 'sudo ctr -n k8s.io images import -'

sudo podman save --format docker-archive localhost/patroni:4.1.5-pg18.7 | \
  ssh ubuntu@192.168.122.22 'sudo ctr -n k8s.io images import -'

ssh ubuntu@192.168.122.21 'sudo ctr -n k8s.io images list | grep -F localhost/patroni'
ssh ubuntu@192.168.122.22 'sudo ctr -n k8s.io images list | grep -F localhost/patroni'
~~~

The StatefulSet schedules Patroni Pods only on the two labeled storage workers and requires Pod anti-affinity, so the image must be present on both.

### 3.2 Create credentials outside Git

Create namespace <code>databases</code> and the Secret expected by the Patroni StatefulSet. Generate strong, separate passwords. Do not put credentials into repository files or a shell command literal.

~~~bash
kubectl create namespace databases --dry-run=client -o yaml | kubectl apply -f -

umask 077
secret_file="$(mktemp)"
trap 'rm -f "$secret_file"' EXIT

read -rsp "Patroni superuser password: " PATRONI_SUPERUSER_PASSWORD
printf '\n'
read -rsp "Patroni replication password: " PATRONI_REPLICATION_PASSWORD
printf '\n'

test -n "$PATRONI_SUPERUSER_PASSWORD"
test -n "$PATRONI_REPLICATION_PASSWORD"

printf 'PATRONI_SUPERUSER_PASSWORD=%s\n' "$PATRONI_SUPERUSER_PASSWORD" > "$secret_file"
printf 'PATRONI_REPLICATION_PASSWORD=%s\n' "$PATRONI_REPLICATION_PASSWORD" >> "$secret_file"

kubectl create secret generic patroni-credentials \
  --namespace databases \
  --from-env-file="$secret_file" \
  --dry-run=client -o yaml | kubectl apply -f -

unset PATRONI_SUPERUSER_PASSWORD PATRONI_REPLICATION_PASSWORD
rm -f "$secret_file"
trap - EXIT
~~~

### 3.3 Deploy Patroni

Apply the Kubernetes resources individually; <code>config.yaml</code> is a standalone Patroni configuration file, not a Kubernetes manifest:

~~~bash
kubectl apply -f manifests/databases/patroni/configmap.yaml
kubectl apply -f manifests/databases/patroni/rbac.yaml
kubectl apply -f manifests/databases/patroni/services.yaml
kubectl apply -f manifests/databases/patroni/statefulset.yaml

kubectl rollout status statefulset/patroni -n databases --timeout=20m
kubectl get pods -n databases -l application=patroni -o wide
kubectl get pvc -n databases
kubectl get endpointslices -n databases
~~~

The StatefulSet requires two separate storage workers. If only one eligible storage worker is available, the anti-affinity rule intentionally prevents both members from running on it.

For a fresh Patroni bootstrap, inspect the generated <code>pg_hba.conf</code> inside both members and verify local replication authentication. The checked-in ConfigMap includes the Cilium Pod CIDR and a loopback replication rule, but Patroni's <code>bootstrap.pg_hba</code> settings do not automatically rewrite the configuration of a previously initialized PostgreSQL data directory.

Verify Patroni membership and actual readiness:

~~~bash
kubectl exec -n databases patroni-0 -- patronictl -c /etc/patroni/patroni.yaml list

# Patroni's readinessProbe calls /readiness. This uses Python's standard library,
# which is present in the custom Patroni image; it does not assume curl is installed.
kubectl exec -n databases patroni-0 -- /opt/patroni/bin/python -c 'import urllib.request; print(urllib.request.urlopen("http://127.0.0.1:8008/readiness").status)'
kubectl exec -n databases patroni-1 -- /opt/patroni/bin/python -c 'import urllib.request; print(urllib.request.urlopen("http://127.0.0.1:8008/readiness").status)'
kubectl get pods -n databases -l application=patroni -o wide
kubectl get svc postgres-primary postgres-replicas -n databases
~~~

Do not proceed to WorkSync until a leader is ready, the replica is ready, replication is connected, and the primary Service has a ready endpoint.

## 4. Redis Sentinel

The Redis chart values expect an existing Secret named <code>redis-credentials</code>. That Secret must contain both keys used by the chart and WorkSync: <code>redis-password</code> and <code>REDIS_PASSWORD</code>.

Create the Secret without putting the password into Git or a command literal:

~~~bash
umask 077
secret_file="$(mktemp)"
trap 'rm -f "$secret_file"' EXIT

read -rsp "Redis password: " REDIS_PASSWORD
printf '\n'
test -n "$REDIS_PASSWORD"

printf 'redis-password=%s\n' "$REDIS_PASSWORD" > "$secret_file"
printf 'REDIS_PASSWORD=%s\n' "$REDIS_PASSWORD" >> "$secret_file"

kubectl create secret generic redis-credentials \
  --namespace databases \
  --from-env-file="$secret_file" \
  --dry-run=client -o yaml | kubectl apply -f -

unset REDIS_PASSWORD
rm -f "$secret_file"
trap - EXIT
~~~

Deploy the pinned Bitnami Redis chart using the repository's values:

~~~bash
helm upgrade --install redis-ha oci://registry-1.docker.io/bitnamicharts/redis \
  --version 28.3.17 \
  --namespace databases \
  --values manifests/databases/redis-sentinel/values.yaml \
  --wait --timeout 20m

kubectl get pods -n databases -o wide
kubectl get svc redis-ha -n databases
kubectl get pvc -n databases
~~~

The values configure Redis replication with Sentinel, three replicas, persistent 2 GiB claims, and the <code>linstor-replicated</code> StorageClass. The deployment requires enough free CPU and memory on the two workers; the lab is deliberately resource-constrained.

Verify Sentinel discovery and Redis replication using an authenticated Redis client. A successful connection to port 26379 alone does not prove that a primary exists or that replicas are synchronized.

Chart reference: [Bitnami Redis 28.3.17](https://artifacthub.io/packages/helm/bitnami/redis?modal=template). Bitnami distributes its charts as OCI packages; the command above uses the public Bitnami Docker Hub OCI registry.

## 5. WorkSync

Once PostgreSQL and Redis are ready, follow the top-level [Quick Start](../../QUICKSTART.md). It builds and publishes the four application images, creates the WorkSync Secrets, creates databases and application roles, runs Django migrations, installs the Helm chart, and verifies the four workloads.

The Quick Start is an application deployment guide, not a LINSTOR or database recovery tool. It does not restore previous PostgreSQL or Redis data.

## 6. Benchmarking

Do not compare new benchmark results directly with the historical campaigns without recording the new versions and host conditions. At minimum, record:

- Omarchy release and Linux kernel.
- VM CPU/memory/disk settings.
- Kubespray tag, Kubernetes, containerd, and Cilium versions.
- Cilium configuration and Hubble settings.
- Piraeus Operator and LINSTOR chart versions.
- PostgreSQL/Patroni and Redis chart/application versions.
- WorkSync image tags and cache settings.
- Node placement, background resource pressure, and test run IDs.

Keep new campaign CSV and reports separate from the historical Calico/Cilium benchmark report.
