# Rebuild Version Matrix

Version decisions below are pinned deliberately. “Newest upstream release” and “version available in the chosen Kubespray release” are different questions.

## Pinned rebuild profile

| Component | Pin | Reason |
|---|---|---|
| Kubespray | `v2.32.0` | Latest tagged Kubespray release verified on 29 December 2026 |
| Ansible | Kubespray `requirements.txt` (Ansible 12.3.0; ansible-core 2.19.x) | The release requires `ansible-core >=2.19.0,<2.20.0` |
| Kubernetes | `1.36.4` | Highest Kubernetes version in the `kubelet_checksums` catalogue of Kubespray v2.32.0 |
| Cilium | `1.20.6` | Current Cilium 1.20 patch release; Cilium's compatibility page lists Kubernetes 1.36 as E2E tested |
| containerd | `2.3.8` | Retains the lab's already-used and checked-in archive checksum |
| OS guests | Ubuntu Server 24.04.5 LTS | Retains the known guest OS baseline |
| Host | Omarchy x86-64, stable channel | Immediate hypervisor/controller target; guest OS remains Ubuntu Server |
| Host update method | `omarchy update` | Use Omarchy's supported updater rather than direct `pacman -Syu` |
| Host Helm CLI | `4.3.0` (Arch `helm` package at 2026-12-29) | Current major version; the WorkSync CI chart validation also uses Helm 4 |

## Why Kubernetes 1.36.4 rather than 1.38.0 or 1.36.8?

As of 29 December 2026, Kubernetes 1.38.0 is the latest minor release and 1.36.8 is the latest patch in the 1.36 series. However:

- Kubespray v2.32.0 is still the latest tagged Kubespray release.
- Its `kubelet_checksums` only contains Kubernetes 1.36.4 and earlier in the 1.36 series.
- Kubespray's newer development branch includes newer Kubernetes versions, but it is not the selected tagged release.
- Cilium 1.20.6's compatibility documentation explicitly lists Kubernetes 1.33, 1.34, 1.35, and 1.36 as E2E-tested versions; it does not list 1.37 or 1.38.

For this rebuild, use the last version fully represented in the selected Kubespray release and listed by Cilium's tested compatibility matrix. Revisit Kubernetes 1.36.8 or 1.37.x only after choosing a Kubespray release/commit that includes and validates the corresponding binary checksums and after checking Cilium's compatibility matrix again.

## Cilium profile

The inventory enables:

- IPv4 only.
- VXLAN tunnel mode.
- Cluster-pool IPAM with `10.234.0.0/16`.
- `/24` per-node Pod CIDR allocations.
- Cilium kube-proxy replacement; kube-proxy is not installed.
- Hubble, Relay, and UI enabled through `cilium_enable_hubble`; the current Kubespray Cilium chart generates the Hubble/Relay TLS certificates.
- Hubble metrics disabled with an empty `cilium_hubble_metrics` list to reduce background overhead during performance tests.
- Metrics Server enabled for node/pod resource inspection and `kubectl top`.
- BGP, L2 announcements, and transparent DNS proxy disabled.
- NodeLocalDNS retained.

Cilium's Kubespray documentation notes that `kube_owner` must be `root` for the Cilium installation path. It also documents that transparent DNS proxy mode conflicts with NodeLocalDNS; the inventory therefore explicitly disables that mode while retaining NodeLocalDNS.

## Update procedure

When updating any of these pins:

1. Check the latest tagged Kubespray release and its `requirements.txt`.
2. Check its Kubernetes binary checksum catalogue for the intended `kube_version`.
3. Check Cilium's supported Kubernetes versions and the Cilium release notes.
4. Verify compatible containerd and etcd versions in the Kubespray release.
5. Update `inventory/k8s-lab/group_vars/k8s_cluster/versions.yml` and the relevant containerd file.
6. Update this matrix and the rebuild docs in the same change.
7. Run the infrastructure validation workflow before using the new pins.

Do not move to Kubernetes 1.38 merely because it is the newest upstream minor release. Kubespray and Cilium compatibility must be considered together.
