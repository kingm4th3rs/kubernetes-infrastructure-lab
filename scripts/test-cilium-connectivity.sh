#!/usr/bin/env bash
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
KUBECONFIG_FILE="$PROJECT_DIR/inventory/k8s-lab/artifacts/admin.conf"
export KUBECONFIG="${KUBECONFIG:-$KUBECONFIG_FILE}"
[[ -s "$KUBECONFIG" ]] || { echo "ERROR: kubeconfig not found: $KUBECONFIG" >&2; exit 1; }

SERVER_NODE="${SERVER_NODE:-k8s-worker-01}"
CLIENT_NODE="${CLIENT_NODE:-k8s-worker-02}"
NAMESPACE="${NAMESPACE:-cilium-connectivity-smoke}"
SERVER_IMAGE="${SERVER_IMAGE:-nginx:1.27-alpine}"
CLIENT_IMAGE="${CLIENT_IMAGE:-busybox:1.36.1}"
created_namespace=0

die() {
    echo "ERROR: $*" >&2
    exit 1
}

cleanup() {
    if [[ "$created_namespace" == "1" ]]; then
        kubectl delete namespace "$NAMESPACE" --wait=false >/dev/null 2>&1 || true
    fi
}
trap cleanup EXIT

command -v kubectl >/dev/null 2>&1 || die "kubectl is required."
[[ "$SERVER_NODE" != "$CLIENT_NODE" ]] || die "SERVER_NODE and CLIENT_NODE must be different nodes."

kubectl get node "$SERVER_NODE" >/dev/null || die "Server node not found: $SERVER_NODE"
kubectl get node "$CLIENT_NODE" >/dev/null || die "Client node not found: $CLIENT_NODE"

if kubectl get namespace "$NAMESPACE" >/dev/null 2>&1; then
    die "Namespace $NAMESPACE already exists. Refusing to delete or reuse it."
fi

echo "========== CREATE TEMPORARY CROSS-NODE TEST NAMESPACE =========="
kubectl create namespace "$NAMESPACE" >/dev/null
created_namespace=1

echo
echo "========== START NGINX ON $SERVER_NODE =========="
kubectl run nginx-server \
    --namespace "$NAMESPACE" \
    --image "$SERVER_IMAGE" \
    --restart Never \
    --port 80 \
    --labels app=nginx-server \
    --overrides="{\"apiVersion\":\"v1\",\"spec\":{\"nodeName\":\"$SERVER_NODE\"}}"

echo
echo "========== START BUSYBOX CLIENT ON $CLIENT_NODE =========="
kubectl run busybox-client \
    --namespace "$NAMESPACE" \
    --image "$CLIENT_IMAGE" \
    --restart Never \
    --labels app=busybox-client \
    --overrides="{\"apiVersion\":\"v1\",\"spec\":{\"nodeName\":\"$CLIENT_NODE\"}}" \
    --command -- sleep 3600

echo
echo "========== WAIT FOR BOTH TEST PODS =========="
kubectl wait --for=condition=Ready pod/nginx-server --namespace "$NAMESPACE" --timeout=180s
kubectl wait --for=condition=Ready pod/busybox-client --namespace "$NAMESPACE" --timeout=180s
kubectl get pods --namespace "$NAMESPACE" -o wide

SERVER_IP="$(kubectl get pod nginx-server --namespace "$NAMESPACE" -o jsonpath='{.status.podIP}')"
[[ -n "$SERVER_IP" ]] || die "The Nginx server Pod has no Pod IP."

echo
echo "========== TEST CROSS-NODE POD-IP TRAFFIC =========="
kubectl exec --namespace "$NAMESPACE" busybox-client -- wget -q -T 10 -O /dev/null "http://$SERVER_IP/"
echo "PASS: $CLIENT_NODE reached the Nginx Pod IP $SERVER_IP on $SERVER_NODE."

echo
echo "========== TEST KUBERNETES SERVICE DATAPATH AND DNS =========="
kubectl expose pod nginx-server \
    --namespace "$NAMESPACE" \
    --name cilium-server \
    --port 80 \
    --target-port 80 >/dev/null

kubectl exec --namespace "$NAMESPACE" busybox-client -- wget -q -T 10 -O /dev/null "http://cilium-server.$NAMESPACE.svc.cluster.local/"
echo "PASS: $CLIENT_NODE reached the Nginx Service through cluster DNS and the Cilium Service datapath."

echo
echo "PASS: cross-node Cilium Pod-IP and Service connectivity tests succeeded."
echo "The temporary namespace will be removed automatically."
