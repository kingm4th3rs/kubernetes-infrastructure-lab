#!/usr/bin/env bash
set -euo pipefail

LAB_ROOT="${LAB_ROOT:-/mnt/k8s-lab}"
SUBVOLUME="@k8s-lab"

die() {
    printf 'ERROR: %s\n' "$*" >&2
    exit 1
}

[[ "$EUID" -eq 0 ]] || die "Run with sudo: sudo bash scripts/rebuild/prepare-btrfs-lab-storage.sh"
command -v btrfs >/dev/null 2>&1 || die "btrfs-progs is required. Install it with pacman first."
command -v findmnt >/dev/null 2>&1 || die "findmnt is required."
command -v chattr >/dev/null 2>&1 || die "chattr is required."
command -v lsattr >/dev/null 2>&1 || die "lsattr is required."

root_fstype="$(findmnt -nro FSTYPE /)"
[[ "$root_fstype" == "btrfs" ]] || die "Omarchy root must be Btrfs; detected '$root_fstype'. Do not create the lab subvolume on another filesystem."

root_source_raw="$(findmnt -nro SOURCE /)"
root_source="${root_source_raw%%\[*}"
[[ -b "$root_source" ]] || die "Could not resolve the Btrfs root block device from '$root_source_raw'."
root_uuid="$(blkid -s UUID -o value "$root_source")"
[[ -n "$root_uuid" ]] || die "Could not read the Btrfs filesystem UUID from $root_source."

echo "========== OMARCHY ROOT FILESYSTEM =========="
findmnt -T / -o SOURCE,TARGET,FSTYPE,FSROOT,OPTIONS
echo "Btrfs UUID: $root_uuid"

echo
echo "========== CREATE OR VERIFY THE LAB SUBVOLUME =========="
if mountpoint -q "$LAB_ROOT"; then
    lab_fstype="$(findmnt -nro FSTYPE --mountpoint "$LAB_ROOT")"
    lab_root="$(findmnt -nro FSROOT --mountpoint "$LAB_ROOT")"
    [[ "$lab_fstype" == "btrfs" ]] || die "$LAB_ROOT is already mounted but is not Btrfs."
    [[ "$lab_root" == *"$SUBVOLUME" ]] || die "$LAB_ROOT is mounted from '$lab_root', not the expected $SUBVOLUME subvolume."
else
    if [[ -d "$LAB_ROOT" ]] && find "$LAB_ROOT" -mindepth 1 -maxdepth 1 -print -quit | grep -q .; then
        die "$LAB_ROOT is not mounted and is not empty. Inspect it; refusing to hide or overwrite existing files."
    fi

    temp_top="$(mktemp -d /run/k8s-lab-btrfs-top.XXXXXX)"
    cleanup() {
        if mountpoint -q "$temp_top"; then
            umount "$temp_top"
        fi
        rmdir "$temp_top" 2>/dev/null || true
    }
    trap cleanup EXIT

    mount -o subvolid=5 "$root_source" "$temp_top"

    if btrfs subvolume show "$temp_top/$SUBVOLUME" >/dev/null 2>&1; then
        echo "Existing Btrfs subvolume found: $SUBVOLUME"
    elif [[ -e "$temp_top/$SUBVOLUME" ]]; then
        die "$temp_top/$SUBVOLUME exists but is not a Btrfs subvolume."
    else
        btrfs subvolume create "$temp_top/$SUBVOLUME"
    fi

    umount "$temp_top"
    rmdir "$temp_top"
    trap - EXIT

    install -d -m 0755 "$LAB_ROOT"

    if awk -v target="$LAB_ROOT" '$2 == target { found=1 } END { exit !found }' /etc/fstab; then
        fstab_line="$(awk -v target="$LAB_ROOT" '$2 == target { print; exit }' /etc/fstab)"
        grep -Fq "UUID=$root_uuid" <<<"$fstab_line" || die "An /etc/fstab entry for $LAB_ROOT already exists but uses a different UUID."
        grep -Fq "subvol=$SUBVOLUME" <<<"$fstab_line" || die "An /etc/fstab entry for $LAB_ROOT already exists but does not mount $SUBVOLUME."
    else
        printf 'UUID=%s %s btrfs noatime,compress=zstd:3,subvol=%s 0 0\n' "$root_uuid" "$LAB_ROOT" "$SUBVOLUME" >> /etc/fstab
    fi

    mount "$LAB_ROOT"
    lab_fstype="$(findmnt -nro FSTYPE --mountpoint "$LAB_ROOT")"
    lab_root="$(findmnt -nro FSROOT --mountpoint "$LAB_ROOT")"
    [[ "$lab_fstype" == "btrfs" && "$lab_root" == *"$SUBVOLUME" ]] || die "Mounted lab filesystem does not resolve to the expected Btrfs subvolume."
fi

echo
echo "========== SET LAB OWNERSHIP AND PREPARE STORAGE DIRECTORIES =========="
lab_user="${SUDO_USER:-root}"
lab_group="$(id -gn "$lab_user")"
install -d -m 0755 -o "$lab_user" -g "$lab_group" "$LAB_ROOT"
install -d -m 0755 -o "$lab_user" -g "$lab_group" \
    "$LAB_ROOT/images" "$LAB_ROOT/cloud-init" "$LAB_ROOT/automation" "$LAB_ROOT/backups"

image_attrs="$(lsattr -d "$LAB_ROOT/images" | awk '{print $1}')"
if [[ "$image_attrs" != *C* ]]; then
    if find "$LAB_ROOT/images" -mindepth 1 -maxdepth 1 -print -quit | grep -q .; then
        die "$LAB_ROOT/images is not empty and does not have NOCOW enabled. Do not change existing image attributes in place."
    fi
    chattr +C "$LAB_ROOT/images"
fi

image_attrs="$(lsattr -d "$LAB_ROOT/images" | awk '{print $1}')"
[[ "$image_attrs" == *C* ]] || die "NOCOW attribute was not set on $LAB_ROOT/images."

echo
echo "========== BTRFS LAB STORAGE RESULT =========="
findmnt --mountpoint "$LAB_ROOT" -o SOURCE,TARGET,FSTYPE,FSROOT,OPTIONS
lsattr -d "$LAB_ROOT/images"
echo
echo "PASS: $LAB_ROOT is the dedicated Btrfs subvolume '$SUBVOLUME'."
echo "PASS: $LAB_ROOT/images has NOCOW for newly-created QEMU disk images."
echo "Repository files and automation retain normal CoW and the subvolume's Zstandard compression."
echo "NOCOW files do not receive Btrfs data checksums or compression."
