#!/usr/bin/env bash
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
KUBECONFIG_FILE="$PROJECT_DIR/inventory/k8s-lab/artifacts/admin.conf"
export KUBECONFIG="${KUBECONFIG:-$KUBECONFIG_FILE}"
KUBESPRAY_VERSION="v2.32.0"
KUBESPRAY_DIR="${KUBESPRAY_DIR:-/mnt/k8s-lab/automation/kubespray}"
KUBESPRAY_VENV="${KUBESPRAY_VENV:-/mnt/k8s-lab/automation/kubespray-venv}"
INVENTORY="$PROJECT_DIR/inventory/k8s-lab/inventory.ini"
ANSIBLE_PLAYBOOK="$KUBESPRAY_VENV/bin/ansible-playbook"
VALIDATOR="$PROJECT_DIR/scripts/validate-infrastructure-config.sh"

echo "========== PREFLIGHT =========="
[[ -d "$KUBESPRAY_DIR/.git" ]] || {
    echo "ERROR: Kubespray checkout not found: $KUBESPRAY_DIR" >&2
    exit 1
}
[[ -x "$ANSIBLE_PLAYBOOK" ]] || {
    echo "ERROR: ansible-playbook not found in the pinned virtual environment: $ANSIBLE_PLAYBOOK" >&2
    exit 1
}
[[ -f "$INVENTORY" ]] || {
    echo "ERROR: Inventory not found: $INVENTORY" >&2
    exit 1
}

actual_version="$(git -C "$KUBESPRAY_DIR" describe --tags --exact-match HEAD 2>/dev/null || true)"
if [[ "$actual_version" != "$KUBESPRAY_VERSION" ]]; then
    echo "ERROR: Expected Kubespray $KUBESPRAY_VERSION, found '${actual_version:-an untagged or modified checkout}'." >&2
    exit 1
fi

echo "Kubespray: $actual_version"
echo "Inventory: $INVENTORY"

echo
echo "========== INVENTORY AND PLAYBOOK VALIDATION =========="
"$VALIDATOR" "$KUBESPRAY_DIR" "$KUBESPRAY_VENV"

echo
echo "========== KUBESPRAY CLUSTER DEPLOYMENT =========="
cd "$KUBESPRAY_DIR"
ansible_args=(-i "$INVENTORY" --become --verbose)
if [[ "${ASK_BECOME_PASS:-0}" == "1" ]]; then
    ansible_args+=(--ask-become-pass)
fi
"$ANSIBLE_PLAYBOOK" "${ansible_args[@]}" cluster.yml

[[ -s "$KUBECONFIG" ]] || {
    echo "ERROR: Kubespray did not create the host kubeconfig at $KUBECONFIG." >&2
    exit 1
}
kubectl get nodes -o wide

echo
echo "========== INSTALL GATEWAY API CRDS =========="
"$PROJECT_DIR/scripts/install-cilium-gateway-api-crds.sh"

echo
echo "========== ENABLE CILIUM GATEWAY API AFTER CRDS =========="
helm upgrade cilium oci://quay.io/cilium/charts/cilium \
    --version 1.20.6 \
    --namespace kube-system \
    --reuse-values \
    --set gatewayAPI.enabled=true \
    --wait --timeout 10m
kubectl rollout status daemonset/cilium -n kube-system --timeout=10m
kubectl rollout status deployment/cilium-operator -n kube-system --timeout=10m

echo
echo "========== APPLY CILIUM L2 ANNOUNCEMENT POLICY =========="
kubectl wait --for=condition=Established --timeout=120s crd/ciliuml2announcementpolicies.cilium.io
kubectl apply -f "$PROJECT_DIR/manifests/network/cilium-l2-announcement-policy.yaml"

echo
echo "PASS: Kubernetes, Cilium, Gateway API CRDs and the lab L2 announcement policy are deployed."
