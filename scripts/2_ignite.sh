#!/data/data/com.termux/files/usr/bin/bash
# ARCHITECTURE CONTEXT: Master ignition switch for Arch ARM + selectable X11 Desktop on S23 Ultra
# Enforces Privilege Inversion, RO /proc & /sys, X0 socket polling, and Turnip+Zink -> llvmpipe fallback.
set -euo pipefail

if [ "$(id -u)" -eq 0 ]; then
    echo -e "\e[1;41m[!] Run as normal Termux user, not tsu.\e[0m" >&2
    exit 1
fi

TERMUX_PREFIX="${TERMUX_PREFIX:-/data/data/com.termux/files/usr}"
CHROOT_BASE="${CHROOT_BASE:-/data/local/mld-native}"
CHROOT_MNT="${CHROOT_MNT:-$CHROOT_BASE/arch-fs}"
IMAGE_FILE="${IMAGE_FILE:-$CHROOT_BASE/arch-s23.img}"
ARCH_USER="${ARCH_USER:-linuxuser}"
X11_DISPLAY="${X11_DISPLAY:-:0}"
X11_SOCKET_DIR="${X11_SOCKET_DIR:-$TERMUX_PREFIX/tmp/.X11-unix}"
X11_WAIT_SECONDS="${X11_WAIT_SECONDS:-15}"
FORCE_SOFTWARE="${FORCE_SOFTWARE:-0}"
DESKTOP_OVERRIDE="${DESKTOP_OVERRIDE:-}"

usage() {
    cat << 'EOF'
Usage: 2_ignite.sh [--desktop NAME] [--software] [--help]

Starts unprivileged PulseAudio TCP + Termux:X11, mounts the persistent Arch
chroot with RO /proc & /sys, probes Turnip+Zink (falling back to llvmpipe),
and launches the configured desktop from /etc/charch-desktop (default: plasma).

Supported --desktop overrides:
  plasma | xfce | mate | lxqt | lxde | openbox
EOF
}

while [ $# -gt 0 ]; do
    case "$1" in
        --desktop)
            [ $# -ge 2 ] || { echo "[!] --desktop requires a desktop name" >&2; exit 2; }
            DESKTOP_OVERRIDE="$2"
            shift 2
            ;;
        --software)
            FORCE_SOFTWARE=1
            shift
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            echo "[!] Unknown option: $1" >&2
            usage >&2
            exit 2
            ;;
    esac
done

if [ -n "$DESKTOP_OVERRIDE" ]; then
    case "$DESKTOP_OVERRIDE" in
        plasma|xfce|mate|lxqt|lxde|openbox) ;;
        *)
            echo "[!] Invalid --desktop value: $DESKTOP_OVERRIDE (choose: plasma, xfce, mate, lxqt, lxde, openbox)" >&2
            exit 2
            ;;
    esac
fi

for dep in sudo pulseaudio termux-x11; do
    if ! command -v "$dep" >/dev/null 2>&1; then
        echo "[!] Missing required host tool: $dep" >&2
        exit 1
    fi
done

echo "[*] Cleaning stale host X11/PulseAudio processes..."
pkill -9 -x termux-x11 2>/dev/null || true
pkill -9 -x pulseaudio 2>/dev/null || true
rm -f "$TERMUX_PREFIX/tmp/.X0-lock" "$X11_SOCKET_DIR/X0" 2>/dev/null || true
mkdir -p "$X11_SOCKET_DIR"

echo "[*] Starting unprivileged PulseAudio TCP (127.0.0.1)..."
pulseaudio --start --load="module-native-protocol-tcp auth-ip-acl=127.0.0.1 auth-anonymous=1" --exit-idle-time=-1

echo "[*] Starting unprivileged Termux:X11 on $X11_DISPLAY..."
termux-x11 "$X11_DISPLAY" -ac >/dev/null 2>&1 &
X11_PID=$!

echo "[*] Waiting for X0 socket at $X11_SOCKET_DIR/X0 (timeout ${X11_WAIT_SECONDS}s)..."
WAITED=0
while [ ! -S "$X11_SOCKET_DIR/X0" ] && [ ! -e "$X11_SOCKET_DIR/X0" ]; do
    if ! kill -0 "$X11_PID" 2>/dev/null; then
        echo "[!] termux-x11 exited prematurely before creating X0 socket." >&2
        exit 1
    fi
    if [ "$WAITED" -ge "$X11_WAIT_SECONDS" ]; then
        echo "[!] Timed out waiting for X0 socket at $X11_SOCKET_DIR/X0. Aborting ignition." >&2
        kill "$X11_PID" 2>/dev/null || true
        exit 1
    fi
    sleep 1
    WAITED=$((WAITED + 1))
done
echo "[+] X0 socket ready."

echo "[*] Mounting chroot (RO /proc & /sys) and launching desktop session..."
sudo env -u LD_PRELOAD \
    TERMUX_PREFIX="$TERMUX_PREFIX" \
    CHROOT_MNT="$CHROOT_MNT" \
    IMAGE_FILE="$IMAGE_FILE" \
    X11_SOCKET_DIR="$X11_SOCKET_DIR" \
    X11_DISPLAY="$X11_DISPLAY" \
    ARCH_USER="$ARCH_USER" \
    FORCE_SOFTWARE="$FORCE_SOFTWARE" \
    DESKTOP_OVERRIDE="$DESKTOP_OVERRIDE" \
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

mkdir -p "$CHROOT_MNT/proc" "$CHROOT_MNT/sys" "$CHROOT_MNT/dev" "$CHROOT_MNT/tmp/.X11-unix"

mountpoint -q "$CHROOT_MNT/proc" || mount -o bind,ro /proc "$CHROOT_MNT/proc"
mountpoint -q "$CHROOT_MNT/sys"  || mount -o bind,ro /sys "$CHROOT_MNT/sys"
mountpoint -q "$CHROOT_MNT/dev"  || mount -o bind /dev "$CHROOT_MNT/dev"

mkdir -p "$CHROOT_MNT/dev/pts" "$CHROOT_MNT/dev/shm"
chmod 1777 "$CHROOT_MNT/dev/shm"
mountpoint -q "$CHROOT_MNT/dev/pts" || mount -t devpts devpts "$CHROOT_MNT/dev/pts"
mountpoint -q "$CHROOT_MNT/dev/shm" || mount -t tmpfs -o rw,nosuid,nodev,size=1G tmpfs "$CHROOT_MNT/dev/shm"
mountpoint -q "$CHROOT_MNT/tmp/.X11-unix" || mount -o bind "$X11_SOCKET_DIR" "$CHROOT_MNT/tmp/.X11-unix"

env -i \
    HOME=/root \
    TERM="${TERM:-xterm-256color}" \
    PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin \
    DISPLAY="$X11_DISPLAY" \
    PULSE_SERVER=tcp:127.0.0.1:4713 \
    ARCH_USER="$ARCH_USER" \
    FORCE_SOFTWARE="$FORCE_SOFTWARE" \
    DESKTOP_OVERRIDE="$DESKTOP_OVERRIDE" \
    chroot "$CHROOT_MNT" /bin/bash -s << 'CHROOT_EOF'
set -euo pipefail

mkdir -p /run/dbus
if [ ! -S /run/dbus/system_bus_socket ]; then
    rm -f /run/dbus/pid
    dbus-daemon --system --fork 2>/dev/null || true
fi

DESKTOP_ENV="plasma"
DESKTOP_CMD="startplasma-x11"
if [ -f /etc/charch-desktop ]; then
    # shellcheck disable=SC1091
    . /etc/charch-desktop
fi

if [ -n "${DESKTOP_OVERRIDE:-}" ]; then
    DESKTOP_ENV="$DESKTOP_OVERRIDE"
    case "$DESKTOP_ENV" in
        plasma)  DESKTOP_CMD="startplasma-x11" ;;
        xfce)    DESKTOP_CMD="startxfce4" ;;
        mate)    DESKTOP_CMD="mate-session" ;;
        lxqt)    DESKTOP_CMD="startlxqt" ;;
        lxde)    DESKTOP_CMD="startlxde" ;;
        openbox) DESKTOP_CMD="openbox-session" ;;
    esac
fi

echo "[*] Launching desktop environment: $DESKTOP_ENV ($DESKTOP_CMD)"

su - "$ARCH_USER" -c '
set -euo pipefail
export DISPLAY="'"$DISPLAY"'"
export PULSE_SERVER=tcp:127.0.0.1:4713
export XDG_RUNTIME_DIR="/tmp/runtime-$(id -u)"
mkdir -p "$XDG_RUNTIME_DIR"
chmod 700 "$XDG_RUNTIME_DIR"

USE_ZINK=0
if [ "'"$FORCE_SOFTWARE"'" -ne 1 ] && [ -r /dev/kgsl-3d0 ] && ls /usr/share/vulkan/icd.d/freedreno_icd*.json >/dev/null 2>&1; then
    export MESA_LOADER_DRIVER_OVERRIDE=zink
    export GALLIUM_DRIVER=zink
    export TU_DEBUG=noconform
    export ZINK_DESCRIPTORS=lazy
    export MESA_GL_VERSION_OVERRIDE=4.6
    export MESA_VK_WSI_DEBUG=sw
    export __GLX_VENDOR_LIBRARY_NAME=mesa
    if command -v glxinfo >/dev/null 2>&1 && glxinfo -B >/tmp/glx.log 2>&1 && grep -qi "zink" /tmp/glx.log; then
        USE_ZINK=1
    fi
fi

if [ "$USE_ZINK" -eq 1 ]; then
    echo "[+] GPU probe passed: Adreno 740 Turnip + Zink active."
else
    echo "[*] GPU probe skipped or failed; falling back to llvmpipe software rendering."
    unset MESA_LOADER_DRIVER_OVERRIDE TU_DEBUG ZINK_DESCRIPTORS MESA_GL_VERSION_OVERRIDE MESA_VK_WSI_DEBUG __GLX_VENDOR_LIBRARY_NAME
    export GALLIUM_DRIVER=llvmpipe
    export LIBGL_ALWAYS_SOFTWARE=1
    export QT_QUICK_BACKEND=software
fi

exec dbus-launch --exit-with-session "'"$DESKTOP_CMD"'"
'
CHROOT_EOF
ROOT_EOF
