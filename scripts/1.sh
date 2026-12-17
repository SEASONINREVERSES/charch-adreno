#!/data/data/com.termux/files/usr/bin/bash
# ARCHITECTURE CONTEXT: Combined Termux host prep + Arch Linux ARM deploy + KDE Plasma 6 X11 bootstrap
# Target: Samsung Galaxy S23 Ultra (Snapdragon 8 Gen 2, Adreno 740, KernelSU, Enforcing SELinux)
set -euo pipefail

if [ "$(id -u)" -eq 0 ]; then
    echo -e "\e[1;41m[!] Run as normal Termux user, not tsu.\e[0m" >&2
    exit 1
fi

TERMUX_PREFIX="${TERMUX_PREFIX:-/data/data/com.termux/files/usr}"
CHROOT_BASE="${CHROOT_BASE:-/data/local/mld-native}"
CHROOT_MNT="${CHROOT_MNT:-$CHROOT_BASE/arch-fs}"
IMAGE_FILE="${IMAGE_FILE:-$CHROOT_BASE/arch-s23.img}"
IMAGE_SIZE_GB="${IMAGE_SIZE_GB:-16}"
ARCH_USER="${ARCH_USER:-linuxuser}"
ARCH_TARBALL_URL="${ARCH_TARBALL_URL:-http://os.archlinuxarm.org/os/ArchLinuxARM-aarch64-latest.tar.gz}"
TARBALL_PATH="${TARBALL_PATH:-$HOME/ArchLinuxARM-aarch64-latest.tar.gz}"
SKIP_TERMUX_PKG="${SKIP_TERMUX_PKG:-0}"

usage() {
    cat << 'EOF'
Usage: 1.sh [--size-gb N] [--help]

Deploys the persistent Arch Linux ARM + KDE Plasma 6 chroot image at
/data/local/mld-native/arch-s23.img (override with CHROOT_BASE).
EOF
}

while [ $# -gt 0 ]; do
    case "$1" in
        --size-gb)
            [ $# -ge 2 ] || { echo "[!] --size-gb requires an integer argument" >&2; exit 2; }
            IMAGE_SIZE_GB="$2"
            shift 2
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

case "$IMAGE_SIZE_GB" in
    ''|*[!0-9]*)
        echo "[!] Invalid IMAGE_SIZE_GB: $IMAGE_SIZE_GB" >&2
        exit 2
        ;;
esac

if [ "$SKIP_TERMUX_PKG" -ne 1 ] && command -v pkg >/dev/null 2>&1; then
    echo "[*] Updating Termux host packages and installing required dependencies..."
    pkg update -y
    pkg install -y x11-repo root-repo
    if ! command -v sudo >/dev/null 2>&1 && ! dpkg -s sudo >/dev/null 2>&1 && ! dpkg -s tsu >/dev/null 2>&1; then
        pkg install -y tsu
    fi
    pkg install -y pulseaudio termux-x11-nightly libarchive curl wget e2fsprogs util-linux coreutils
fi

for dep in sudo curl bsdtar; do
    if ! command -v "$dep" >/dev/null 2>&1; then
        echo "[!] Missing required host tool: $dep" >&2
        exit 1
    fi
done

TERMUX_GID="$(id -g)"
TERMUX_SELINUX_CTX=""
if command -v ls >/dev/null 2>&1; then
    TERMUX_SELINUX_CTX="$(ls -Zd "$HOME" 2>/dev/null | awk '{print $1}' || true)"
fi

if [ ! -f "$TARBALL_PATH" ]; then
    echo "[*] Downloading Arch Linux ARM rootfs tarball..."
    curl -fL --retry 3 --retry-delay 2 -o "$TARBALL_PATH" "$ARCH_TARBALL_URL"
fi

echo "[*] Preparing persistent image ($IMAGE_FILE, ${IMAGE_SIZE_GB}G) and extracting rootfs..."
sudo env -u LD_PRELOAD \
    TERMUX_PREFIX="$TERMUX_PREFIX" \
    CHROOT_BASE="$CHROOT_BASE" \
    CHROOT_MNT="$CHROOT_MNT" \
    IMAGE_FILE="$IMAGE_FILE" \
    IMAGE_SIZE_GB="$IMAGE_SIZE_GB" \
    TARBALL_PATH="$TARBALL_PATH" \
    TERMUX_SELINUX_CTX="$TERMUX_SELINUX_CTX" \
    ARCH_USER="$ARCH_USER" \
    TERMUX_GID="$TERMUX_GID" \
    bash -s << 'ROOT_EOF'
set -euo pipefail
export PATH="${TERMUX_PREFIX}/bin:${PATH:-}:/system/bin:/system/xbin:/usr/sbin:/sbin:/usr/bin:/bin"

mkdir -p "$CHROOT_BASE" "$CHROOT_MNT"

if [ ! -f "$IMAGE_FILE" ]; then
    echo "[*] Allocating ${IMAGE_SIZE_GB}G ext4 image at $IMAGE_FILE..."
    truncate -s "${IMAGE_SIZE_GB}G" "$IMAGE_FILE"
    mke2fs -t ext4 -F "$IMAGE_FILE"
fi

if [ -n "$TERMUX_SELINUX_CTX" ] && command -v chcon >/dev/null 2>&1; then
    chcon "$TERMUX_SELINUX_CTX" "$IMAGE_FILE" 2>/dev/null || true
fi

if ! mountpoint -q "$CHROOT_MNT"; then
    LOOP_DEV="$(losetup -f)"
    losetup "$LOOP_DEV" "$IMAGE_FILE"
    mount -t ext4 "$LOOP_DEV" "$CHROOT_MNT"
fi

if [ ! -x "$CHROOT_MNT/bin/bash" ]; then
    echo "[*] Extracting Arch Linux ARM rootfs (Android-safe bsdtar flags)..."
    bsdtar --no-xattrs --no-acls --no-fflags -xpf "$TARBALL_PATH" -C "$CHROOT_MNT" 2>/dev/null || true
fi

if [ ! -x "$CHROOT_MNT/bin/bash" ]; then
    echo "[!] Extraction verification failed: $CHROOT_MNT/bin/bash is missing." >&2
    exit 1
fi

mkdir -p "$CHROOT_MNT/proc" "$CHROOT_MNT/sys" "$CHROOT_MNT/dev" "$CHROOT_MNT/tmp" "$CHROOT_MNT/etc"

mountpoint -q "$CHROOT_MNT/proc" || mount -o bind,ro /proc "$CHROOT_MNT/proc"
mountpoint -q "$CHROOT_MNT/sys"  || mount -o bind,ro /sys "$CHROOT_MNT/sys"
mountpoint -q "$CHROOT_MNT/dev"  || mount -o bind /dev "$CHROOT_MNT/dev"

mkdir -p "$CHROOT_MNT/dev/pts" "$CHROOT_MNT/dev/shm"
chmod 1777 "$CHROOT_MNT/dev/shm"
mountpoint -q "$CHROOT_MNT/dev/pts" || mount -t devpts devpts "$CHROOT_MNT/dev/pts"
mountpoint -q "$CHROOT_MNT/dev/shm" || mount -t tmpfs -o rw,nosuid,nodev,size=1G tmpfs "$CHROOT_MNT/dev/shm"

rm -f "$CHROOT_MNT/etc/resolv.conf"
printf 'nameserver 1.1.1.1\nnameserver 8.8.8.8\n' > "$CHROOT_MNT/etc/resolv.conf"

if [ -f "$CHROOT_MNT/etc/pacman.conf" ]; then
    sed -i 's/^DownloadUser/#DownloadUser/' "$CHROOT_MNT/etc/pacman.conf"
    if ! grep -q '^DisableSandbox' "$CHROOT_MNT/etc/pacman.conf"; then
        sed -i '/^\[options\]/a DisableSandbox' "$CHROOT_MNT/etc/pacman.conf"
    fi
    if ! grep -q '^IgnorePkg.*linux-aarch64' "$CHROOT_MNT/etc/pacman.conf"; then
        sed -i '/^\[options\]/a IgnorePkg = linux-aarch64 linux-firmware mkinitcpio' "$CHROOT_MNT/etc/pacman.conf"
    fi
fi

echo "[*] Bootstrapping Arch Linux ARM keyring, Android GIDs, user ($ARCH_USER), and KDE Plasma 6 X11..."
env -i \
    HOME=/root \
    TERM="${TERM:-xterm-256color}" \
    PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin \
    ARCH_USER="$ARCH_USER" \
    TERMUX_GID="$TERMUX_GID" \
    chroot "$CHROOT_MNT" /bin/bash -s << 'CHROOT_EOF'
set -euo pipefail

groupadd -g 3003 -o aid_inet 2>/dev/null || true
groupadd -g 3004 -o aid_net_raw 2>/dev/null || true
groupadd -g 9997 -o aid_everybody 2>/dev/null || true
groupadd -g 1003 -o aid_graphics 2>/dev/null || true
if [ -n "${TERMUX_GID:-}" ]; then
    groupadd -g "$TERMUX_GID" -o termuxgroup 2>/dev/null || true
fi

usermod -aG aid_inet,aid_net_raw,aid_everybody,aid_graphics root 2>/dev/null || true
if [ -n "${TERMUX_GID:-}" ]; then
    usermod -aG termuxgroup root 2>/dev/null || true
fi

pacman-key --init
pacman-key --populate archlinuxarm
pacman -Syu --noconfirm --needed \
    base-devel sudo git curl wget vim dbus \
    xorg-server xorg-xinit xorg-xrandr mesa mesa-utils vulkan-tools \
    plasma-desktop plasma-x11-session konsole dolphin kscreen \
    pipewire-pulse pulseaudio-alsa ttf-dejavu noto-fonts

if ! id "$ARCH_USER" >/dev/null 2>&1; then
    useradd -m -s /bin/bash "$ARCH_USER"
fi

usermod -aG wheel,aid_inet,aid_net_raw,aid_everybody,aid_graphics "$ARCH_USER" 2>/dev/null || true
if [ -n "${TERMUX_GID:-}" ]; then
    usermod -aG termuxgroup "$ARCH_USER" 2>/dev/null || true
fi

echo "$ARCH_USER ALL=(ALL:ALL) NOPASSWD: ALL" > "/etc/sudoers.d/90-$ARCH_USER"
chmod 0440 "/etc/sudoers.d/90-$ARCH_USER"

mkdir -p /run/dbus
dbus-uuidgen --ensure=/etc/machine-id
CHROOT_EOF
ROOT_EOF

echo -e "\e[1;32m[+] Arch Linux ARM + KDE Plasma 6 deployment complete at $IMAGE_FILE.\e[0m"
