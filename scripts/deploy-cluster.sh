#!/usr/bin/env bash
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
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
    echo "Create the venv and install the requirements.txt from Kubespray $KUBESPRAY_VERSION." >&2
    exit 1
}

[[ -f "$INVENTORY" ]] || {
    echo "ERROR: Inventory not found: $INVENTORY" >&2
    exit 1
}

actual_version="$(git -C "$KUBESPRAY_DIR" describe --tags --exact-match HEAD 2>/dev/null || true)"
if [[ "$actual_version" != "$KUBESPRAY_VERSION" ]]; then
    echo "ERROR: Expected Kubespray $KUBESPRAY_VERSION, found '${actual_version:-an untagged or modified checkout}'." >&2
    echo "Use the version pinned by docs/rebuild/version-matrix.md." >&2
    exit 1
fi

echo "Kubespray: $actual_version"
echo "Inventory: $INVENTORY"
echo "Ansible:   $ANSIBLE_PLAYBOOK"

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
