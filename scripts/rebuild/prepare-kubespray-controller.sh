#!/usr/bin/env bash
set -euo pipefail

LAB_ROOT="${LAB_ROOT:-/mnt/k8s-lab}"
AUTOMATION_DIR="$LAB_ROOT/automation"
KUBESPRAY_VERSION="v2.32.0"
KUBESPRAY_DIR="${KUBESPRAY_DIR:-$AUTOMATION_DIR/kubespray}"
KUBESPRAY_VENV="${KUBESPRAY_VENV:-$AUTOMATION_DIR/kubespray-venv}"
LOCK_FILE="$AUTOMATION_DIR/kubespray-requirements-$KUBESPRAY_VERSION.lock"

die() {
    printf 'ERROR: %s\n' "$*" >&2
    exit 1
}

[[ "$EUID" -ne 0 ]] || die "Run as your normal desktop user, not root."
mountpoint -q "$LAB_ROOT" || die "$LAB_ROOT is not a mounted filesystem."
command -v git >/dev/null 2>&1 || die "git is required. Run the Omarchy host preparation first."
command -v uv >/dev/null 2>&1 || die "uv is required. Run the Omarchy host preparation first."

mkdir -p "$AUTOMATION_DIR"

echo "========== PINNED KUBESPRAY CHECKOUT =========="
if [[ -d "$KUBESPRAY_DIR/.git" ]]; then
    actual_version="$(git -C "$KUBESPRAY_DIR" describe --tags --exact-match HEAD 2>/dev/null || true)"
    [[ "$actual_version" == "$KUBESPRAY_VERSION" ]] || die "Existing checkout is not exactly $KUBESPRAY_VERSION: ${actual_version:-untagged or modified}. Inspect it manually; this script will not replace it."
    [[ -z "$(git -C "$KUBESPRAY_DIR" status --porcelain)" ]] || die "Existing Kubespray checkout has local modifications. Commit or back up and inspect them before continuing."
else
    [[ ! -e "$KUBESPRAY_DIR" ]] || die "Kubespray destination exists but is not a Git checkout: $KUBESPRAY_DIR"
    git clone --depth 1 --branch "$KUBESPRAY_VERSION" \
        https://github.com/kubernetes-sigs/kubespray.git "$KUBESPRAY_DIR"
fi

echo
echo "========== PYTHON 3.12 ENVIRONMENT =========="
uv python install 3.12
if [[ -x "$KUBESPRAY_VENV/bin/python" ]]; then
    "$KUBESPRAY_VENV/bin/python" --version | grep -Eq '^Python 3[.]12[.]' || die "Existing environment is not Python 3.12: $KUBESPRAY_VENV. Inspect it; this script will not delete it."
else
    [[ ! -e "$KUBESPRAY_VENV" ]] || die "Venv destination exists but is not a usable environment: $KUBESPRAY_VENV"
    uv venv --python 3.12 "$KUBESPRAY_VENV"
fi

echo
echo "========== RESOLVE AND PRESERVE KUBESPRAY DEPENDENCY LOCK =========="
if [[ ! -f "$LOCK_FILE" ]]; then
    uv pip compile --python-version 3.12 --generate-hashes \
        --output-file "$LOCK_FILE" "$KUBESPRAY_DIR/requirements.txt"
    chmod 0644 "$LOCK_FILE"
else
    echo "Using existing lock file: $LOCK_FILE"
fi

uv pip sync --python "$KUBESPRAY_VENV/bin/python" "$LOCK_FILE"

echo
echo "========== VERIFY CONTROLLER ENVIRONMENT =========="
git -C "$KUBESPRAY_DIR" describe --tags --exact-match HEAD
"$KUBESPRAY_VENV/bin/ansible" --version
"$KUBESPRAY_VENV/bin/ansible-playbook" --version
sha256sum "$LOCK_FILE"
echo
echo "PASS: Kubespray $KUBESPRAY_VERSION and its resolved Python dependencies are ready."
echo "Back up $LOCK_FILE with the lab automation directory to preserve this exact dependency resolution."
