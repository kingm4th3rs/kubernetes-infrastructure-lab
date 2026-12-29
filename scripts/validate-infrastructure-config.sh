#!/usr/bin/env bash
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
KUBESPRAY_DIR="${1:-${KUBESPRAY_DIR:-/mnt/k8s-lab/automation/kubespray}}"
KUBESPRAY_VENV="${2:-${KUBESPRAY_VENV:-/mnt/k8s-lab/automation/kubespray-venv}}"
INVENTORY="$PROJECT_DIR/inventory/k8s-lab/inventory.ini"
ANSIBLE_INVENTORY="$KUBESPRAY_VENV/bin/ansible-inventory"
ANSIBLE_PLAYBOOK="$KUBESPRAY_VENV/bin/ansible-playbook"
PYTHON="$KUBESPRAY_VENV/bin/python"

for executable in "$ANSIBLE_INVENTORY" "$ANSIBLE_PLAYBOOK" "$PYTHON"; do
    [[ -x "$executable" ]] || {
        echo "ERROR: Required executable is missing: $executable" >&2
        exit 1
    }
done

[[ -f "$INVENTORY" ]] || {
    echo "ERROR: Inventory not found: $INVENTORY" >&2
    exit 1
}

tmp_inventory="$(mktemp)"
trap 'rm -f "$tmp_inventory"' EXIT

cd "$KUBESPRAY_DIR"

echo "========== ANSIBLE INVENTORY SYNTAX =========="
"$ANSIBLE_INVENTORY" -i "$INVENTORY" --list > "$tmp_inventory"

echo
echo "========== REBUILD PROFILE ASSERTIONS =========="
"$PYTHON" - "$tmp_inventory" <<'PY'
import json
import sys

with open(sys.argv[1], encoding="utf-8") as stream:
    inventory = json.load(stream)

hostvars = inventory.get("_meta", {}).get("hostvars", {})
expected_hosts = {"k8s-cp-01", "k8s-worker-01", "k8s-worker-02"}

if set(hostvars) != expected_hosts:
    raise SystemExit(
        "Unexpected inventory hosts: "
        f"expected {sorted(expected_hosts)}, got {sorted(hostvars)}"
    )

expected = {
    "ansible_user": "ubuntu",
    "ansible_become": "true",
    "kube_owner": "root",
    "kube_network_plugin": "cilium",
    "kube_version": "1.36.4",
    "kube_service_addresses": "10.233.0.0/18",
    "kube_pods_subnet": "10.234.0.0/16",
    "kube_network_node_prefix": 24,
    "kube_proxy_mode": "iptables",
    "kube_proxy_remove": True,
    "container_manager": "containerd",
    "containerd_version": "2.3.8",
    "cilium_version": "1.20.6",
    "cilium_tunnel_mode": "vxlan",
    "cilium_ipam_mode": "cluster-pool",
    "cilium_pool_cidr": "10.234.0.0/16",
    "cilium_pool_mask_size": "24",
    "cilium_kube_proxy_replacement": True,
    "cilium_dns_proxy_enable_transparent_mode": False,
    "enable_nodelocaldns": True,
    "metrics_server_enabled": True,
    "cilium_enable_hubble": True,
    "cilium_hubble_install": True,
    "cilium_hubble_tls_generate": True,
    "cilium_enable_hubble_metrics": False,
}

for host, values in sorted(hostvars.items()):
    for key, expected_value in expected.items():
        actual_value = values.get(key)
        if actual_value != expected_value:
            raise SystemExit(
                f"{host}: {key} expected {expected_value!r}, "
                f"got {actual_value!r}"
            )
    print(f"PASS: {host} has the expected Cilium rebuild configuration")

print("PASS: all three inventory hosts match the pinned rebuild profile")
PY

echo
echo "========== CILIUM INVENTORY HYGIENE =========="
for file in \
    k8s-net-calico.yml \
    k8s-net-custom-cni.yml \
    k8s-net-flannel.yml \
    k8s-net-kube-ovn.yml \
    k8s-net-kube-router.yml \
    k8s-net-macvlan.yml; do
    if [[ -e "$PROJECT_DIR/inventory/k8s-lab/group_vars/k8s_cluster/$file" ]]; then
        echo "ERROR: alternative CNI file must not be loaded from active group_vars: $file" >&2
        exit 1
    fi
done
[[ -f "$PROJECT_DIR/inventory/k8s-lab/group_vars/k8s_cluster/k8s-net-cilium.yml" ]] || {
    echo "ERROR: active Cilium inventory file is missing." >&2
    exit 1
}
echo "PASS: only the Cilium-specific network profile is kept in the active inventory"

echo
echo "========== PATRONI CILIUM NETWORK RULES =========="
for file in \
    "$PROJECT_DIR/manifests/databases/patroni/config.yaml" \
    "$PROJECT_DIR/manifests/databases/patroni/configmap.yaml"; do
    grep -Fq '10.234.0.0/16' "$file" || {
        echo "ERROR: Cilium Pod CIDR rule missing from $file" >&2
        exit 1
    }
    grep -Fq 'host replication replicator 127.0.0.1/32 scram-sha-256' "$file" || {
        echo "ERROR: loopback replication rule missing from $file" >&2
        exit 1
    }
    if grep -Fq '10.233.64.0/18' "$file"; then
        echo "ERROR: historical Calico Pod CIDR remains in $file" >&2
        exit 1
    fi
done
echo "PASS: Patroni fresh-build pg_hba rules match Cilium and include loopback replication"

echo
echo "========== KUBESPRAY PLAYBOOK SYNTAX =========="
"$ANSIBLE_PLAYBOOK" -i "$INVENTORY" cluster.yml --syntax-check

echo
echo "PASS: inventory assertions and Kubespray syntax check completed"
