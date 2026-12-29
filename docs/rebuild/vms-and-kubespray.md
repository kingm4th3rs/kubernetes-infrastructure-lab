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

For the new rebuild, **all three nodes must boot from the same SHA-256-pinned Ubuntu Noble cloud image, including the control plane**. Do not use an Ubuntu Server installer ISO or install the control-plane OS interactively. The image contains the base Ubuntu operating system; cloud-init is the first-boot provisioning mechanism that applies each VM's hostname, unique instance identity, SSH access, account, packages, and guest-agent setup. This is a deliberate improvement over the historical build, where the control-plane OS was installed manually and only the workers used cloud-init.

Use a unique cloud-init instance ID and hostname for each VM. Create one seed ISO per VM. Inject the user's public SSH key; never store a private key or plaintext password in the repository.

The cloud-init user should be `ubuntu`, matching `inventory/k8s-lab/inventory.ini`. Give that user the required sudo/become access. If passwordless sudo is not used, deploy with `ASK_BECOME_PASS=1`.

The image is pinned to Canonical's dated Noble daily snapshot `20261215`, not the moving `current` alias. The checked-in lock file `scripts/rebuild/ubuntu-cloud-image.lock` records the immutable image URL, SHA-256, and observed build hint. The expected image digest is `8b30889c4dd7210ebb9a875fb57ea0a678064afcbeea2c73fc921352dacf8757`. The VM script also verifies the checksum published beside that dated image before creating overlays.

Keep the VM operating-system disks separate from worker data disks. The data disks used for LINSTOR must be deliberately initialized or restored; do not treat an old LINSTOR/DRBD disk as a blank volume.

### Prepare a host SSH key after installing Omarchy

The previous Ubuntu host's home directory is not included in the lab-filesystem backup. Create a new key pair on Omarchy (or securely restore your previous private key from a protected backup). Do not place the private key in the repository or on an unencrypted shared backup disk.

```bash
install -d -m 0700 "$HOME/.ssh"
ssh-keygen -t ed25519 -a 100 \
  -f "$HOME/.ssh/id_ed25519" \
  -C "k8s-lab-omarchy"

eval "$(ssh-agent -s)"
ssh-add "$HOME/.ssh/id_ed25519"

chmod 0600 "$HOME/.ssh/id_ed25519"
chmod 0644 "$HOME/.ssh/id_ed25519.pub"
ssh-keygen -lf "$HOME/.ssh/id_ed25519.pub"
```

Use a passphrase and keep the key loaded in the SSH agent when running the VM wait script and Ansible. The cloud-init VM bootstrap copies only the public key into the three guests.

### Create the new VMs

After the host preparation script has configured the `k8s-lab` libvirt pool and the default NAT network is active, create the fresh guests from the repository:

```bash
cd /mnt/k8s-lab/kubernetes-infrastructure-lab

# The default is ~/.ssh/id_ed25519.pub; set this if your public key is elsewhere.
SSH_PUBLIC_KEY_FILE="$HOME/.ssh/id_ed25519.pub" \
  bash scripts/rebuild/create-vms.sh
```

The script:

- Downloads the Canonical Noble `20261215` cloud image only when the pinned base image is not already present. It verifies the download against both Canonical's published `SHA256SUMS` and the checked-in digest in `scripts/rebuild/ubuntu-cloud-image.lock`; a changed upstream image causes a safe failure until the lock is deliberately updated.
- Saves the image checksum and source URL beside the base image.
- Creates three independent 40 GiB QCOW2 root overlays backed by the shared base image.
- Generates unique cloud-init metadata and seed ISOs for the `ubuntu` account.
- Adds DHCP reservations for the three known node IPs and fixed MAC addresses.
- Attaches a blank 30 GiB unused disk as `/dev/vdb` and a blank 20 GiB LINSTOR candidate as `/dev/vdc` to each worker, preserving the device order required by the committed Piraeus values.
- Creates UEFI guests with 2 vCPU and 4 GiB RAM, then enables VM autostart.

It refuses to overwrite existing VM domains or destination disks. If it stops part-way through, inspect the created files and libvirt domains before rerunning; it does not automatically delete partial state.

The cloud-init configuration disables password SSH and installs the public key you selected. It grants the lab's `ubuntu` account passwordless sudo for Ansible automation. Treat these guests as a private lab network and do not expose SSH to untrusted networks.

The worker `/dev/vdb` disks are blank, unused 30 GiB devices; `/dev/vdc` is the blank 20 GiB LINSTOR candidate. The VM script does not run `wipefs`, `pvcreate`, `vgcreate`, or `mkfs`. Only initialize `/dev/vdc` during the fresh-storage path after verifying the device serial and deciding that no prior storage needs restoration.

## 3. Prepare the Kubespray control environment on Omarchy

Run the repository helper:

```bash
cd /mnt/k8s-lab/kubernetes-infrastructure-lab
bash scripts/rebuild/prepare-kubespray-controller.sh
```

The helper checks out the exact `v2.32.0` tag, provisions Python 3.12 with `uv`, creates the dedicated virtual environment, generates a hash-checked dependency lock on first run, and synchronizes the environment from that lock on later runs.

Verify the controller binaries:

```bash
/mnt/k8s-lab/automation/kubespray-venv/bin/ansible --version
/mnt/k8s-lab/automation/kubespray-venv/bin/ansible-playbook --version
sha256sum /mnt/k8s-lab/automation/kubespray-requirements-v2.32.0.lock
```

Do not install Kubespray's Ansible requirements into Omarchy's system Python. Back up the lock file with the Kubespray checkout and inventory.

## 4. Prepare and test SSH

Before running Kubespray, confirm that all guest hostnames resolve to the intended libvirt IPs and that SSH public-key authentication works.

```bash
ssh ubuntu@192.168.122.11
ssh ubuntu@192.168.122.21
ssh ubuntu@192.168.122.22
```

Before testing Ansible, verify that cloud-init completed successfully on every guest:

```bash
bash scripts/rebuild/wait-for-cloud-init.sh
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
