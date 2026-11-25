#!/usr/bin/env bash
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
KUBESPRAY_DIR="${KUBESPRAY_DIR:-/mnt/k8s-lab/automation/kubespray}"
INVENTORY="$PROJECT_DIR/inventory/k8s-lab/inventory.ini"

if [[ ! -d "$KUBESPRAY_DIR" ]]; then
    echo "ERROR: Kubespray directory not found: $KUBESPRAY_DIR"
    echo "Set KUBESPRAY_DIR to your Kubespray installation."
    exit 1
fi

if [[ ! -f "$INVENTORY" ]]; then
    echo "ERROR: Inventory not found: $INVENTORY"
    exit 1
fi

cd "$KUBESPRAY_DIR"

ansible-playbook \
    -i "$INVENTORY" \
    -b -v \
    cluster.yml
