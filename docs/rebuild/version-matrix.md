# Rebuild Version Matrix

Version decisions are pinned deliberately. The goal is a reproducible Omarchy + Btrfs + Cilium lab, not chasing the newest release independently at every layer.

## Pinned rebuild profile

| Component | Pin | Reason |
|---|---|---|
| Host | Omarchy x86-64, stable channel | Desktop/hypervisor host |
| Host filesystem | LUKS + Btrfs | Omarchy-supported encrypted install and system snapshots |
| Lab storage | Btrfs `@k8s-lab` subvolume | Separates lab data from root snapshots |
| VM image storage | Btrfs NOCOW directory | QEMU disk images are frequently modified; NOCOW mitigates CoW overhead |
| Guest OS | Ubuntu Server 24.04 Noble | Known guest baseline; same cloud image for all three nodes |
| Kubespray | `v2.32.0` | Selected pinned release |
| Ansible | Kubespray `requirements.txt` | Isolated Python 3.12 virtual environment |
| Kubernetes | `1.36.4` | Highest version in the selected Kubespray release checksum catalogue |
| Cilium | `1.20.6` | Compatible with Kubernetes 1.36; includes the selected advanced features |
| containerd | `2.3.8` | Existing checked-in archive checksum and runtime pin |
| Gateway API | `v1.6.3` standard channel | Version supported by the Cilium 1.20.6 compatibility documentation |
| Hypervisor | KVM/QEMU + libvirt | Native Linux virtualization |
| CNI | Cilium only | No Calico or alternative CNI is installed in the active inventory |

## Btrfs layout

- Omarchy owns the encrypted Btrfs root and its own system snapshot workflow.
- A separate top-level subvolume named `@k8s-lab` is mounted at `/mnt/k8s-lab`.
- The lab subvolume uses `noatime,compress=zstd:3`.
- Repository files, manifests and automation use normal CoW, checksums and compression.
- `/mnt/k8s-lab/images` receives the NOCOW attribute while empty; newly created QEMU images inherit it.
- NOCOW VM images do not receive Btrfs data checksums or compression. NOCOW is deliberately limited to the VM image directory.

QEMU documents the NOCOW option for new/empty image files on Btrfs. Do not try to change CoW mode on populated VM images in place.

## Cilium feature profile

The active Kubespray inventory enables:

- IPv4-only Cilium cluster-pool IPAM: `10.234.0.0/16`, `/24` per node.
- VXLAN overlay on UDP/8472.
- eBPF kube-proxy replacement and BPF masquerading.
- NodeLocalDNS with Cilium transparent DNS interception disabled.
- Hubble, Relay, UI, agent/operator Prometheus metrics, and Hubble metrics for DNS, drops, TCP, flow, flows-to-world, port distribution, ICMP and HTTP v2.
- L7 policy proxy. Gateway API is enabled in a second Helm upgrade after the matching Gateway API v1.6.3 standard CRDs are installed.
- Cilium LoadBalancer IPAM using `192.168.122.240–249`.
- L2 announcements on guest interface `enp1s0`.
- BGP control-plane support. BGP peers and advertisements require a separately configured router (for example FRR) and are not active merely because the controller is enabled.
- WireGuard transparent encryption, including node-to-node traffic, on UDP/51871.
- Bandwidth Manager and BBR.
- Host firewall capability.
- Egress Gateway capability.

Cilium options are enabled through Kubespray v2.32.0 variables and Cilium 1.20.6 Helm chart values. The first Cilium installation leaves Gateway API disabled; after Kubernetes is available, the deployment script installs the matching Gateway API v1.6.3 standard CRDs and then upgrades the existing Cilium Helm release with `gatewayAPI.enabled=true`. A Cilium L2 Announcement Policy is applied after the corresponding Cilium CRD becomes available.

### Network prerequisites

- Libvirt's NAT network uses `192.168.122.1/24` and DHCP range `.100–.199`.
- The fixed Kubernetes VM addresses remain `.11`, `.21`, and `.22`.
- The LoadBalancer pool `.240–.249` is outside the DHCP range.
- Cilium VXLAN requires UDP/8472 between nodes.
- WireGuard requires UDP/51871 between nodes.
- Cilium health checks use TCP/4240; ICMP health checks are optional.
- L2 announcements are visible on the libvirt guest LAN, not automatically on the physical LAN.
- BGP requires a reachable peer/router and explicit Cilium peer/advertisement resources.
- Gateway API's default LoadBalancer Service requires the Cilium LB IPAM and L2 announcement path configured in this lab.

## Compatibility update procedure

Before changing versions:

1. Check the latest tagged Kubespray release and its `requirements.txt`.
2. Check its Kubernetes binary checksum catalogue.
3. Check Cilium's Kubernetes compatibility matrix and release notes.
4. Check containerd, etcd and Gateway API compatibility.
5. Update the pins, scripts, validation assertions and this matrix in the same change.
6. Run the infrastructure validation and deployment-smoke workflows.

Do not bump Kubernetes or Cilium independently without checking the compatibility matrix. Revisit the Kubernetes patch pin after selecting a Kubespray release that contains the intended checksum.
