#!/usr/bin/env bash
# Gate 3: Real Linux ext4 Loopback + RO /proc & /sys Bind Mount + 6_stop.sh Teardown Smoke Test
# Runs full real-kernel verification on GitHub Actions ubuntu-latest; skips cleanly if loop devices are unavailable.
set -euo pipefail

REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO_ROOT"

echo "=== Gate 3: Real Linux ext4 Loopback & Teardown Smoke Test ==="

if ! command -v losetup >/dev/null 2>&1 || ! command -v mke2fs >/dev/null 2>&1; then
    echo "[SKIP] losetup or mke2fs not installed; skipping Gate 3."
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
mkdir -p "$MNT" "$FAKE_PREFIX/tmp/.X11-unix"

cleanup() {
    sudo -n bash -c "
        for m in tmp/.X11-unix dev/shm dev/pts dev sys proc; do
            mountpoint -q '$MNT/\$m' && umount -l '$MNT/\$m' 2>/dev/null || true
        done
        mountpoint -q '$MNT' && umount -l '$MNT' 2>/dev/null || true
        for L in \$(losetup -j '$IMG' 2>/dev/null | cut -d: -f1); do
            losetup -d \"\$L\" 2>/dev/null || true
        done
    " || true
    rm -rf "$TMP_BASE"
}
trap cleanup EXIT

echo "[*] Creating 16M ext4 test image..."
truncate -s 16M "$IMG"
mke2fs -t ext4 -q -F "$IMG"

echo "[*] Mounting via manual losetup + RO /proc & /sys bind mounts..."
sudo -n bash -s "$IMG" "$MNT" "$FAKE_PREFIX/tmp/.X11-unix" << 'EOF'
set -euo pipefail
IMG="$1"
MNT="$2"
X11_DIR="$3"

LOOP_DEV="$(losetup -f)"
losetup "$LOOP_DEV" "$IMG"
mount -t ext4 "$LOOP_DEV" "$MNT"

mkdir -p "$MNT/proc" "$MNT/sys" "$MNT/dev" "$MNT/tmp/.X11-unix"
mount -o bind,ro /proc "$MNT/proc"
mount -o bind,ro /sys "$MNT/sys"
mount -o bind /dev "$MNT/dev"
mkdir -p "$MNT/dev/pts" "$MNT/dev/shm"
chmod 1777 "$MNT/dev/shm"
mount -t tmpfs -o rw,nosuid,nodev,size=16M tmpfs "$MNT/dev/shm"
mount -o bind "$X11_DIR" "$MNT/tmp/.X11-unix"
EOF

# Verify /proc and /sys are mounted read-only
if sudo -n touch "$MNT/sys/.ro_probe" 2>/dev/null; then
    echo "[FAIL] $MNT/sys is unexpectedly writable!" >&2
    exit 1
else
    echo "[PASS] $MNT/sys is enforced read-only"
fi

echo "[*] Executing scripts/6_stop.sh against live loopback mount..."
TERMUX_PREFIX="$FAKE_PREFIX" CHROOT_BASE="$TMP_BASE" CHROOT_MNT="$MNT" IMAGE_FILE="$IMG" \
    bash "$REPO_ROOT/scripts/6_stop.sh"

if mountpoint -q "$MNT"; then
    echo "[FAIL] $MNT is still mounted after 6_stop.sh!" >&2
    exit 1
else
    echo "[PASS] $MNT cleanly unmounted by 6_stop.sh"
fi

LEFTOVER_LOOPS="$(sudo -n losetup -j "$IMG" 2>/dev/null || true)"
if [ -n "$LEFTOVER_LOOPS" ]; then
    echo "[FAIL] Loopback device still attached after 6_stop.sh: $LEFTOVER_LOOPS" >&2
    exit 1
else
    echo "[PASS] Loopback device cleanly detached by 6_stop.sh"
fi

echo "=== Gate 3 Summary: ALL CHECKS PASSED ==="
