#!/usr/bin/env bash
set -euo pipefail

SSH_USER="${SSH_USER:-ubuntu}"
SSH_IDENTITY_FILE="${SSH_IDENTITY_FILE:-$HOME/.ssh/id_ed25519}"
MAX_ATTEMPTS="${MAX_ATTEMPTS:-180}"
SLEEP_SECONDS="${SLEEP_SECONDS:-5}"
IPS=(192.168.122.11 192.168.122.21 192.168.122.22)
NAMES=(k8s-cp-01 k8s-worker-01 k8s-worker-02)

die() {
    printf 'ERROR: %s\n' "$*" >&2
    exit 1
}

command -v ssh >/dev/null 2>&1 || die "ssh is required."
[[ -r "$SSH_IDENTITY_FILE" ]] || die "SSH private key not found: $SSH_IDENTITY_FILE"

ssh_opts=(
    -i "$SSH_IDENTITY_FILE"
    -o BatchMode=yes
    -o StrictHostKeyChecking=accept-new
    -o ConnectTimeout=5
    -o ServerAliveInterval=5
)

for i in "${!IPS[@]}"; do
    ip="${IPS[$i]}"
    name="${NAMES[$i]}"
    echo "========== WAIT FOR $name ($ip) SSH =========="

    ready=0
    for ((attempt=1; attempt<=MAX_ATTEMPTS; attempt++)); do
        if ssh "${ssh_opts[@]}" "$SSH_USER@$ip" true 2>/dev/null; then
            ready=1
            break
        fi
        sleep "$SLEEP_SECONDS"
    done

    [[ "$ready" -eq 1 ]] || die "$name did not become reachable over SSH after $((MAX_ATTEMPTS * SLEEP_SECONDS)) seconds."

    echo "========== CLOUD-INIT STATUS: $name =========="
    ssh "${ssh_opts[@]}" "$SSH_USER@$ip" 'sudo cloud-init status --wait --long'
done

echo
echo "PASS: cloud-init completed successfully on all three Ubuntu VMs."
