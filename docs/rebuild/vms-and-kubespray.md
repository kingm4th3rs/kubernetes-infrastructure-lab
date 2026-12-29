# Virtual Machines and Kubespray

## 1. Target topology

The new rebuild preserves the three-node resource profile and address plan:

| VM | Kubernetes role | Address | vCPU | RAM | OS disk |
|---|---|---:|---:|---:|---:|
| `k8s-cp-01` | Control plane + etcd | `192.168.122.11` | 2 | 4 GiB | 40 GiB |
| `k8s-worker-01` | Worker | `192.168.122.21` | 2 | 4 GiB | 40 GiB |
| `k8s-worker-02` | Worker | `192.168.122.22` | 2 | 4 GiB | 40 GiB |

This remains a single-control-plane cluster. It is not highly available.

The libvirt network must be `192.168.122.0/24` with gateway `192.168.122.1`. Keep the inventory addresses consistent with the DHCP reservations. Use unique MAC addresses and DHCP host entries for each VM.

## 2. Guest OS provisioning approach

For the new rebuild, **all three nodes must boot from the same verified Ubuntu Noble cloud image, including the control plane**. Do not use an Ubuntu Server installer ISO or install the control-plane OS interactively. The image contains the base Ubuntu operating system; cloud-init is the first-boot provisioning mechanism that applies each VM's hostname, unique instance identity, SSH access, account, packages, and guest-agent setup. This is a deliberate improvement over the historical build, where the control-plane OS was installed manually and only the workers used cloud-init.

Use a unique cloud-init instance ID and hostname for each VM. Create one seed ISO per VM. Inject the user's public SSH key; never store a private key or plaintext password in the repository.

The cloud-init user should be `ubuntu`, matching `inventory/k8s-lab/inventory.ini`. Give that user the required sudo/become access. If passwordless sudo is not used, deploy with `ASK_BECOME_PASS=1`.

The base image and its checksum should be fetched from Canonical's official Ubuntu cloud-images location. Verify the downloaded image against the published checksum file before creating overlays.

Keep the VM operating-system disks separate from worker data disks. The data disks used for LINSTOR must be deliberately initialized or restored; do not treat an old LINSTOR/DRBD disk as a blank volume.

### Create the new VMs

After the host preparation script has configured the `k8s-lab` libvirt pool and the default NAT network is active, create the fresh guests from the repository:

```bash
cd /mnt/k8s-lab/kubernetes-infrastructure-lab

# The default is ~/.ssh/id_ed25519.pub; set this if your public key is elsewhere.
SSH_PUBLIC_KEY_FILE="$HOME/.ssh/id_ed25519.pub" \
  bash scripts/rebuild/create-vms.sh
```

The script:

- Downloads the current Ubuntu Noble cloud image and verifies it against Canonical's published `SHA256SUMS`.
- Saves the image checksum and source URL beside the base image.
- Creates three independent 40 GiB QCOW2 root overlays backed by the shared base image.
- Generates unique cloud-init metadata and seed ISOs for the `ubuntu` account.
- Adds DHCP reservations for the three known node IPs and fixed MAC addresses.
- Attaches one blank 20 GiB data disk to each worker as `/dev/vdb`.
- Creates UEFI guests with 2 vCPU and 4 GiB RAM, then enables VM autostart.

It refuses to overwrite existing VM domains or destination disks. If it stops part-way through, inspect the created files and libvirt domains before rerunning; it does not automatically delete partial state.

The cloud-init configuration disables password SSH and installs the public key you selected. It grants the lab's `ubuntu` account passwordless sudo for Ansible automation. Treat these guests as a private lab network and do not expose SSH to untrusted networks.

The worker `/dev/vdb` disks are blank and unformatted. The VM script does not run `wipefs`, `pvcreate`, `vgcreate`, or `mkfs`. Initialise those devices only in the storage phase after confirming that they are the new disks and deciding whether to restore or discard previous data.

## 3. Kubespray control environment on Arch

Kubespray v2.32.0 requires Ansible 12 / ansible-core 2.19.x. Create a dedicated environment with Python 3.12 using `uv`:

```bash
sudo pacman -S --needed uv git

mkdir -p /mnt/k8s-lab/automation
git clone --branch v2.32.0 --depth 1 \
  https://github.com/kubernetes-sigs/kubespray.git \
  /mnt/k8s-lab/automation/kubespray

uv python install 3.12
uv venv --python 3.12 \
  /mnt/k8s-lab/automation/kubespray-venv

uv pip install \
  --python /mnt/k8s-lab/automation/kubespray-venv/bin/python \
  -r /mnt/k8s-lab/automation/kubespray/requirements.txt

/mnt/k8s-lab/automation/kubespray-venv/bin/ansible --version
/mnt/k8s-lab/automation/kubespray-venv/bin/ansible-playbook --version
```

Do not use a globally installed Ansible package from the Arch host. The Kubespray release's requirements are the source of truth for the controller dependencies.

## 4. Prepare and test SSH

Before running Kubespray, confirm that all guest hostnames resolve to the intended libvirt IPs and that SSH public-key authentication works.

```bash
ssh ubuntu@192.168.122.11
ssh ubuntu@192.168.122.21
ssh ubuntu@192.168.122.22
```

Before testing Ansible, verify that cloud-init completed successfully on every guest:

```bash
for ip in 192.168.122.11 192.168.122.21 192.168.122.22; do
  echo "========== $ip cloud-init =========="
  ssh ubuntu@"$ip" 'cloud-init status --wait --long'
done
```

Then test the inventory:

```bash
source /mnt/k8s-lab/automation/kubespray-venv/bin/activate

ansible -i /mnt/k8s-lab/kubernetes-infrastructure-lab/inventory/k8s-lab/inventory.ini \
  all -m ping
```

Fix SSH, cloud-init, hostname, network, or sudo issues before deployment. Do not work around a failed ping by changing the inventory to an address that has not been verified.

## 5. Validate and deploy

From the repository root:

```bash
bash scripts/validate-infrastructure-config.sh \
  /mnt/k8s-lab/automation/kubespray \
  /mnt/k8s-lab/automation/kubespray-venv

bash scripts/deploy-cluster.sh
```

The validation script checks the pinned versions, expected hosts, Cilium configuration, kube-proxy replacement, pool CIDRs, DNS settings, and Kubespray playbook syntax. The deployment script refuses to run unless the Kubespray checkout is exactly tagged `v2.32.0`.

## 6. Fresh Cilium installation

The rebuild installs Cilium as the CNI from the first cluster deployment. Do not run the old Calico installation or attempt the previous multi-CNI migration sequence.

Expected networking values:

| Setting | Value |
|---|---|
| VM subnet | `192.168.122.0/24` |
| Kubernetes Service CIDR | `10.233.0.0/18` |
| Cilium Pod pool | `10.234.0.0/16` |
| Per-node Pod CIDR | `/24` |
| Cilium IPAM | `cluster-pool` |
| Tunnel | `VXLAN` |
| kube-proxy | Not deployed |
| Service implementation | Cilium eBPF kube-proxy replacement |
| NodeLocalDNS | Enabled |
| Hubble | Enabled; Relay and UI installed |
| Hubble metrics | Disabled by default |

Kubespray configures the controller manager not to allocate node Pod CIDRs when Cilium cluster-pool IPAM is selected. Do not re-enable controller-manager CIDR allocation as a separate override.

## 7. Post-deployment checks

```bash
bash scripts/verify-cluster.sh

kubectl get nodes -o wide
kubectl get pods -n kube-system -o wide
kubectl get daemonset cilium -n kube-system
kubectl get pods -n kube-system -l k8s-app=cilium -o wide
kubectl get ciliumendpoints -A
kubectl get storageclass
```

Install the Cilium CLI on the host if you want the full `cilium status --wait` health check. The verification script runs it automatically when available.

The verification script also runs [`test-cilium-connectivity.sh`](../../scripts/test-cilium-connectivity.sh). It places an Nginx server on Worker 01 and a BusyBox client on Worker 02, then tests both direct Pod-IP traffic (VXLAN cross-node path) and the ClusterIP/DNS path. It creates a temporary namespace and removes it on exit. This check is important: healthy Cilium agents alone do not prove that cross-node Pod traffic works.
