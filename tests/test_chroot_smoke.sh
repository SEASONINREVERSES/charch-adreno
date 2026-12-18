#!/usr/bin/env bash
# Gate 3: Real Linux ext4 Loopback + Generated lib.sh udm_mount_all / udm_umount_all Smoke Test
# Runs full real-kernel verification on GitHub Actions ubuntu-latest; skips cleanly if loop devices are unavailable.
set -euo pipefail

REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO_ROOT"

echo "=== Gate 3: Real Linux ext4 Loopback & lib.sh Lifecycle Smoke Test ==="

if ! command -v losetup >/dev/null 2>&1 || ! command -v mke2fs >/dev/null 2>&1 || ! command -v e2fsck >/dev/null 2>&1; then
    echo "[SKIP] losetup, mke2fs, or e2fsck not installed; skipping Gate 3."
    exit 0
fi

if ! sudo -n losetup -f >/dev/null 2>&1; then
    echo "[SKIP] Passwordless sudo losetup not permitted in this container; skipping Gate 3 (runs on GitHub Actions)."
    exit 0
fi

TMP_BASE="$(mktemp -d /tmp/charch-smoke-XXXXXX)"
IMG="$TMP_BASE/arch-s23.img"
MNT="$TMP_BASE/arch-fs"
FAKE_PREFIX="$TMP_BASE/prefix"
LIB_FILE="$TMP_BASE/lib.sh"
mkdir -p "$MNT" "$FAKE_PREFIX/tmp/.X11-unix" "$FAKE_PREFIX/var"

# Extract generated lib.sh directly from udm.sh
python3 - << PYEOF
import pathlib, re
text = pathlib.Path("$REPO_ROOT/udm.sh").read_text(encoding="utf-8")
m = re.search(r"<<\s*'LIB_EOF'\n(.*?)\nLIB_EOF\n", text, re.S)
assert m, "LIB_EOF not found in udm.sh"
pathlib.Path("$LIB_FILE").write_text(m.group(1) + "\n", encoding="utf-8")
PYEOF

cleanup() {
    sudo -n bash -c "
        export UDM_BASE='$TMP_BASE' CHROOT_MNT='$MNT' IMAGE_FILE='$IMG' TERMUX_PREFIX='$FAKE_PREFIX'
        . '$LIB_FILE'
        udm_umount_all >/dev/null 2>&1 || true
    " || true
    rm -rf "$TMP_BASE"
}
trap cleanup EXIT

echo "[*] Creating 16M ext4 test image..."
truncate -s 16M "$IMG"
mke2fs -t ext4 -q -F "$IMG"

echo "[*] Running udm_mount_all() via generated lib.sh..."
sudo -n bash -c "
    set -euo pipefail
    export UDM_BASE='$TMP_BASE' CHROOT_MNT='$MNT' IMAGE_FILE='$IMG' TERMUX_PREFIX='$FAKE_PREFIX'
    . '$LIB_FILE'
    udm_mount_all
"

if ! mountpoint -q "$MNT"; then
    echo "[FAIL] $MNT not mounted after udm_mount_all!" >&2
    exit 1
else
    echo "[PASS] $MNT mounted cleanly via udm_mount_all (with e2fsck + manual losetup)"
fi

if sudo -n touch "$MNT/sys/.ro_probe" 2>/dev/null; then
    echo "[FAIL] $MNT/sys is unexpectedly writable!" >&2
    exit 1
else
    echo "[PASS] $MNT/sys is enforced read-only"
fi

echo "[*] Running udm_umount_all() via generated lib.sh..."
sudo -n bash -c "
    set -euo pipefail
    export UDM_BASE='$TMP_BASE' CHROOT_MNT='$MNT' IMAGE_FILE='$IMG' TERMUX_PREFIX='$FAKE_PREFIX'
    . '$LIB_FILE'
    udm_umount_all
"

if mountpoint -q "$MNT"; then
    echo "[FAIL] $MNT is still mounted after udm_umount_all!" >&2
    exit 1
else
    echo "[PASS] $MNT cleanly unmounted by udm_umount_all"
fi

LEFTOVER_LOOPS="$(sudo -n losetup -j "$IMG" 2>/dev/null || true)"
if [ -n "$LEFTOVER_LOOPS" ]; then
    echo "[FAIL] Loopback device still attached after udm_umount_all: $LEFTOVER_LOOPS" >&2
    exit 1
else
    echo "[PASS] Loopback device cleanly detached by udm_umount_all"
fi

echo "=== Gate 3 Summary: ALL CHECKS PASSED ==="
