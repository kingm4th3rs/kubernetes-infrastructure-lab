# Lab Environment

## Infrastructure

- Virtualization: KVM / libvirt
- Operating System: Ubuntu Server 24.04.5 LTS
- Network: Libvirt NAT
- Network CIDR: 192.168.122.0/24

## Cluster Topology

| Node | Role | IP Address |
|---|---|---|
| k8s-cp-01 | Control Plane / etcd | 192.168.122.11 |
| k8s-worker-01 | Worker | 192.168.122.21 |
| k8s-worker-02 | Worker | 192.168.122.22 |

## Software Versions

- Kubernetes: v1.36.4
- Kubespray: v2.32.0
- Container Runtime: containerd 2.3.5

## Cluster Configuration

- CNI: Calico (VXLAN)
- Service CIDR: 10.233.0.0/18
- Pod CIDR: 10.233.64.0/18
- kube-proxy: IPVS
- NodeLocal DNS: Enabled
- Deployment method: Kubespray / Ansible

