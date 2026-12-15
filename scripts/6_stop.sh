#!/data/data/com.termux/files/usr/bin/bash
# ARCHITECTURE CONTEXT: Clean teardown for KDE Plasma 6 + KernelSU chroot to reclaim RAM.
# Uses chroot-scoped /proc/*/root process termination and Toybox-safe loopback detachment.
set -euo pipefail

if [ "$(id -u)" -eq 0 ]; then
    echo -e "\e[1;41m[!] Run as normal Termux user, not tsu.\e[0m" >&2
    exit 1
fi

if [ "${1:-}" = "-h" ] || [ "${1:-}" = "--help" ]; then
    cat << 'EOF'
Usage: 6_stop.sh [--help]

Stops host Termux:X11 and PulseAudio daemons, terminates only processes whose
root is inside the Arch chroot, unmounts chroot filesystems in reverse order,
and detaches loopback devices for arch-s23.img.
EOF
    exit 0
fi

if ! command -v sudo >/dev/null 2>&1; then
    echo "[!] Missing required host tool: sudo" >&2
    exit 1
fi

TERMUX_PREFIX="${TERMUX_PREFIX:-/data/data/com.termux/files/usr}"
CHROOT_BASE="${CHROOT_BASE:-/data/local/mld-native}"
CHROOT_MNT="${CHROOT_MNT:-$CHROOT_BASE/arch-fs}"
IMAGE_FILE="${IMAGE_FILE:-$CHROOT_BASE/arch-s23.img}"

echo "[*] Stopping host X11 and PulseAudio daemons..."
if command -v pkill >/dev/null 2>&1; then
    for daemon in termux-x11 Xwayland pulseaudio; do
        pkill -9 -x "$daemon" 2>/dev/null || true
    done
elif command -v killall >/dev/null 2>&1; then
    killall -9 termux-x11 Xwayland pulseaudio 2>/dev/null || true
fi

rm -f "$TERMUX_PREFIX"/tmp/.X*-lock 2>/dev/null || true
if [ -d "$TERMUX_PREFIX/tmp/.X11-unix" ]; then
    rm -rf "${TERMUX_PREFIX:?}/tmp/.X11-unix/"* 2>/dev/null || true
fi

echo "[*] Stopping chroot-scoped guest processes and unmounting..."
sudo env -u LD_PRELOAD \
    TERMUX_PREFIX="$TERMUX_PREFIX" \
    CHROOT_MNT="$CHROOT_MNT" \
    IMAGE_FILE="$IMAGE_FILE" \
    bash -s << 'ROOT_EOF'
set -euo pipefail
export PATH="${TERMUX_PREFIX}/bin:${PATH:-}:/system/bin:/system/xbin:/usr/sbin:/sbin:/usr/bin:/bin"

if mountpoint -q "$CHROOT_MNT"; then
    CHROOT_REAL="$(readlink -f "$CHROOT_MNT" 2>/dev/null || printf '%s' "$CHROOT_MNT")"

    for pid_dir in /proc/[0-9]*; do
        [ -d "$pid_dir" ] || continue
        pid="${pid_dir#/proc/}"
        proc_root="$(readlink -f "$pid_dir/root" 2>/dev/null || true)"
        if [ -n "$proc_root" ] && [ "$proc_root" = "$CHROOT_REAL" ]; then
            kill -TERM "$pid" 2>/dev/null || true
        fi
    done
    sleep 1

    for pid_dir in /proc/[0-9]*; do
        [ -d "$pid_dir" ] || continue
        pid="${pid_dir#/proc/}"
        proc_root="$(readlink -f "$pid_dir/root" 2>/dev/null || true)"
        if [ -n "$proc_root" ] && [ "$proc_root" = "$CHROOT_REAL" ]; then
            kill -KILL "$pid" 2>/dev/null || true
        fi
    done

    for m in tmp/.X11-unix dev/shm dev/pts dev sys proc; do
        if mountpoint -q "$CHROOT_MNT/$m"; then
            umount "$CHROOT_MNT/$m" 2>/dev/null || umount -l "$CHROOT_MNT/$m" 2>/dev/null || true
        fi
    done

    umount "$CHROOT_MNT" 2>/dev/null || umount -l "$CHROOT_MNT" 2>/dev/null || true
fi

LOOP_LIST=""
if LOOP_LIST="$(losetup -j "$IMAGE_FILE" 2>/dev/null | cut -d: -f1)" && [ -n "$LOOP_LIST" ]; then
    :
else
    IMAGE_BASE="$(basename "$IMAGE_FILE")"
    LOOP_LIST="$(losetup -a 2>/dev/null | awk -v img="$IMAGE_FILE" -v base="$IMAGE_BASE" 'index($0, img) || index($0, base) { sub(/:$/, "", $1); print $1 }' || true)"
fi

for L in $LOOP_LIST; do
    losetup -d "$L" 2>/dev/null || true
done
ROOT_EOF

echo -e "\e[1;32m[+] CHROOT STOPPED AND UNMOUNTED. RAM RECLAIMED.\e[0m"
