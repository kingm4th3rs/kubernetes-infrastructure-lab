# Archived Kubespray network-plugin variables

These files are preserved as historical/reference material and are intentionally
outside `inventory/k8s-lab/group_vars/`.

Ansible automatically loads YAML files from an inventory's `group_vars`
directories. Keeping alternative CNI variable files in the active inventory
directory can load unrelated settings into the Cilium rebuild profile, even
when the Kubernetes network plugin is set to Cilium.

The active rebuild profile is:

- `inventory/k8s-lab/group_vars/k8s_cluster/k8s-cluster.yml`
- `inventory/k8s-lab/group_vars/k8s_cluster/k8s-net-cilium.yml`
- `inventory/k8s-lab/group_vars/k8s_cluster/versions.yml`

Historical Calico, custom CNI, Flannel, Kube-OVN, Kube-Router, and Macvlan
examples are stored here for reference only. Do not copy them into the active
`group_vars/k8s_cluster/` directory for the fresh Cilium deployment.
