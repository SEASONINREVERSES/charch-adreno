#!/data/data/com.termux/files/usr/bin/bash
# ARCHITECTURE CONTEXT: Dual-Terminal Ring-0 root shell & command handoff into Arch chroot
# Bypasses Samsung DEFEX setuid SIGKILLs by entering chroot directly from Termux host sudo.
set -euo pipefail

if [ "$(id -u)" -eq 0 ]; then
    echo -e "\e[1;41m[!] Run as normal Termux user, not tsu.\e[0m" >&2
    exit 1
fi

TERMUX_PREFIX="${TERMUX_PREFIX:-/data/data/com.termux/files/usr}"
CHROOT_BASE="${CHROOT_BASE:-/data/local/mld-native}"
CHROOT_MNT="${CHROOT_MNT:-$CHROOT_BASE/arch-fs}"
IMAGE_FILE="${IMAGE_FILE:-$CHROOT_BASE/arch-s23.img}"

if [ "${1:-}" = "-h" ] || [ "${1:-}" = "--help" ]; then
    cat << 'EOF'
Usage: 3_arch_root.sh [command ...]

Opens a Ring-0 root shell inside the persistent Arch Linux ARM chroot, or
executes the given command string via /bin/bash -lc inside the chroot.
Automatically mounts the image and RO /proc & /sys if not already mounted.
EOF
    exit 0
fi

if ! command -v sudo >/dev/null 2>&1; then
    echo "[!] Missing required host tool: sudo" >&2
    exit 1
fi

CMD_STR=""
if [ $# -gt 0 ]; then
    CMD_STR="$*"
fi

sudo env -u LD_PRELOAD \
    TERMUX_PREFIX="$TERMUX_PREFIX" \
    CHROOT_MNT="$CHROOT_MNT" \
    IMAGE_FILE="$IMAGE_FILE" \
    CMD_STR="$CMD_STR" \
    bash -s << 'ROOT_EOF'
set -euo pipefail
export PATH="${TERMUX_PREFIX}/bin:${PATH:-}:/system/bin:/system/xbin:/usr/sbin:/sbin:/usr/bin:/bin"

if [ ! -f "$IMAGE_FILE" ]; then
    echo "[!] Chroot image not found: $IMAGE_FILE" >&2
    exit 1
fi

mkdir -p "$CHROOT_MNT"
if ! mountpoint -q "$CHROOT_MNT"; then
    LOOP_DEV="$(losetup -f)"
    losetup "$LOOP_DEV" "$IMAGE_FILE"
    mount -t ext4 "$LOOP_DEV" "$CHROOT_MNT"
fi

mkdir -p "$CHROOT_MNT/proc" "$CHROOT_MNT/sys" "$CHROOT_MNT/dev"
mountpoint -q "$CHROOT_MNT/proc" || mount -o bind,ro /proc "$CHROOT_MNT/proc"
mountpoint -q "$CHROOT_MNT/sys"  || mount -o bind,ro /sys "$CHROOT_MNT/sys"
mountpoint -q "$CHROOT_MNT/dev"  || mount -o bind /dev "$CHROOT_MNT/dev"

mkdir -p "$CHROOT_MNT/dev/pts" "$CHROOT_MNT/dev/shm"
chmod 1777 "$CHROOT_MNT/dev/shm"
mountpoint -q "$CHROOT_MNT/dev/pts" || mount -t devpts devpts "$CHROOT_MNT/dev/pts"
mountpoint -q "$CHROOT_MNT/dev/shm" || mount -t tmpfs -o rw,nosuid,nodev,size=1G tmpfs "$CHROOT_MNT/dev/shm"

if [ -n "$CMD_STR" ]; then
    exec env -i \
        HOME=/root \
        TERM="${TERM:-xterm-256color}" \
        PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin \
        chroot "$CHROOT_MNT" /bin/bash -lc "$CMD_STR"
else
    exec env -i \
        HOME=/root \
        TERM="${TERM:-xterm-256color}" \
        PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin \
        chroot "$CHROOT_MNT" /bin/bash -l
fi
ROOT_EOF
