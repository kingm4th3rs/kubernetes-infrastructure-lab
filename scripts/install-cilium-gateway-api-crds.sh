#!/usr/bin/env bash
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
KUBECONFIG_FILE="$PROJECT_DIR/inventory/k8s-lab/artifacts/admin.conf"
export KUBECONFIG="${KUBECONFIG:-$KUBECONFIG_FILE}"
[[ -s "$KUBECONFIG" ]] || { echo "ERROR: kubeconfig not found: $KUBECONFIG" >&2; exit 1; }

GATEWAY_API_VERSION="${GATEWAY_API_VERSION:-v1.6.3}"
MANIFEST_URL="https://github.com/kubernetes-sigs/gateway-api/releases/download/$GATEWAY_API_VERSION/standard-install.yaml"

command -v kubectl >/dev/null 2>&1 || {
    echo "ERROR: kubectl is required." >&2
    exit 1
}
command -v curl >/dev/null 2>&1 || {
    echo "ERROR: curl is required." >&2
    exit 1
}

echo "========== VERIFY KUBERNETES API ACCESS =========="
kubectl cluster-info >/dev/null

tmp_manifest="$(mktemp)"
trap 'rm -f "$tmp_manifest"' EXIT

echo "========== DOWNLOAD GATEWAY API $GATEWAY_API_VERSION =========="
curl --fail --silent --show-error --location --retry 3 "$MANIFEST_URL" --output "$tmp_manifest"

echo
echo "========== APPLY STANDARD GATEWAY API CRDS =========="
kubectl apply -f "$tmp_manifest"

for crd in     gatewayclasses.gateway.networking.k8s.io     gateways.gateway.networking.k8s.io     httproutes.gateway.networking.k8s.io     referencegrants.gateway.networking.k8s.io; do
    kubectl wait --for=condition=Established --timeout=120s "crd/$crd"
done

echo
echo "PASS: Gateway API $GATEWAY_API_VERSION standard CRDs are established."
