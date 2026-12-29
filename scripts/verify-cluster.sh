#!/usr/bin/env bash
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
KUBECONFIG_FILE="$PROJECT_DIR/inventory/k8s-lab/artifacts/admin.conf"
export KUBECONFIG="${KUBECONFIG:-$KUBECONFIG_FILE}"
[[ -s "$KUBECONFIG" ]] || { echo "ERROR: kubeconfig not found: $KUBECONFIG" >&2; exit 1; }

echo "========== KUBERNETES NODES =========="
kubectl get nodes -o wide

echo
echo "========== API SERVER READINESS =========="
kubectl get --raw='/readyz?verbose'

echo
echo "========== SYSTEM PODS =========="
kubectl get pods -n kube-system -o wide

echo
echo "========== CILIUM DAEMONSET =========="
kubectl get daemonset cilium -n kube-system
kubectl get pods -n kube-system -l k8s-app=cilium -o wide

echo
echo "========== CILIUM OPERATOR =========="
kubectl get deployment cilium-operator -n kube-system

echo
echo "========== HUBBLE RELAY AND UI READINESS =========="
kubectl rollout status deployment/hubble-relay -n kube-system --timeout=180s
kubectl rollout status deployment/hubble-ui -n kube-system --timeout=180s

echo
echo "========== CROSS-NODE CILIUM CONNECTIVITY =========="
bash "$(dirname "${BASH_SOURCE[0]}")/test-cilium-connectivity.sh"

echo
echo "========== METRICS SERVER =========="
kubectl rollout status deployment/metrics-server -n kube-system --timeout=120s
kubectl top nodes

echo
echo "========== KUBE-PROXY ABSENCE =========="
if kubectl get daemonset kube-proxy -n kube-system >/dev/null 2>&1; then
    echo "ERROR: kube-proxy DaemonSet exists, but the rebuild profile uses Cilium kube-proxy replacement." >&2
    exit 1
else
    echo "PASS: kube-proxy DaemonSet is absent"
fi

echo
echo "========== HUBBLE =========="
kubectl get deployments,services -n kube-system | grep -E 'hubble|NAME' || true

echo
echo "========== STORAGE =========="
kubectl get storageclass
kubectl get pv

echo
echo "========== CLUSTER INFORMATION =========="
kubectl cluster-info

if command -v cilium >/dev/null 2>&1; then
    echo
    echo "========== CILIUM CLI STATUS =========="
    cilium status --wait
else
    echo
    echo "NOTICE: cilium CLI is not installed on this host; Kubernetes resource checks completed."
fi
