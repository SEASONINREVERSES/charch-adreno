#!/data/data/com.termux/files/usr/bin/bash
# ARCHITECTURE CONTEXT: Unified all-in-one setup script combining 1.sh (base Arch ARM + selectable DE),
# 4_gpu.sh (KGSL Turnip Vulkan), 5_aur.sh (fakeroot-tcp + yay-bin + pamac-aur), and
# 7_flux_tools.sh (gpu-launch + chroot-app + optional section-aware KWin compositing toggle).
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
KGSL_DEV="${KGSL_DEV:-/dev/kgsl-3d0}"
MESA_REPO="${MESA_REPO:-lfdevs/mesa-for-android-container}"

NONINTERACTIVE="${CHARCH_NONINTERACTIVE:-0}"
DESKTOP_ENV="${DESKTOP_ENV:-plasma}"
DESKTOP_EXPLICIT=0
INSTALL_GPU="${INSTALL_GPU:-0}"
FORCE_GPU="${FORCE_GPU:-0}"
INSTALL_AUR="${INSTALL_AUR:-0}"
INSTALL_PAMAC="${INSTALL_PAMAC:-1}"
INSTALL_FLUX="${INSTALL_FLUX:-1}"
ENABLE_KWIN_FIX="${ENABLE_KWIN_FIX:-0}"

usage() {
    cat << 'EOF'
Usage: setup_all.sh [options]

Unified all-in-one setup combining scripts 1, 4, 5, and 7:
  - Always runs Stage 1 (Termux host prep + Arch ARM + chosen Desktop Environment)
  - Prompts up front for Desktop Environment and whether to install optional packages from:
      * Stage 4: KGSL Turnip Vulkan driver (vulkan-freedreno)
      * Stage 5: AUR toolchain (fakeroot-tcp, yay-bin, optional pamac-aur)
      * Stage 7: Flux wrappers (gpu-launch, chroot-app, optional kwinrc fix)

Supported Desktop Environments (--desktop):
  plasma   KDE Plasma 6 X11 (Full featured — default)
  xfce     XFCE 4           (Lite, fast, rock-solid Termux:X11 compatibility)
  mate     MATE             (Lite classic GTK desktop)
  lxqt     LXQt + Openbox   (Max compatibility, lightweight Qt)
  lxde     LXDE + Openbox   (Ultra-lite, max compatibility GTK)
  openbox  Openbox + tint2  (Minimal WM, lowest RAM footprint)

Options:
  --desktop NAME           Choose desktop (plasma|xfce|mate|lxqt|lxde|openbox)
  --size-gb N              Ext4 image size in GB (default: 16)
  --non-interactive        Skip prompts and use CLI flags / env defaults
  --with-gpu               Enable Stage 4 (KGSL Turnip Vulkan)
  --force-gpu              Bypass /dev/kgsl-3d0 device check for Stage 4
  --with-aur               Enable Stage 5 (fakeroot-tcp + yay-bin)
  --skip-pamac             Skip pamac-aur when Stage 5 is enabled
  --with-flux              Enable Stage 7 (gpu-launch + chroot-app)
  --no-flux                Disable Stage 7
  --kwin-no-compositing    Disable KWin OpenGL compositing in kwinrc (Stage 7, Plasma)
  -h, --help               Show this help message
EOF
}

validate_desktop() {
    case "$1" in
        plasma|xfce|mate|lxqt|lxde|openbox) return 0 ;;
        *)
            echo "[!] Invalid desktop environment: $1 (choose: plasma, xfce, mate, lxqt, lxde, openbox)" >&2
            exit 2
            ;;
    esac
}

while [ $# -gt 0 ]; do
    case "$1" in
        --desktop)
            [ $# -ge 2 ] || { echo "[!] --desktop requires a desktop name" >&2; exit 2; }
            DESKTOP_ENV="$2"
            DESKTOP_EXPLICIT=1
            shift 2
            ;;
        --size-gb)
            [ $# -ge 2 ] || { echo "[!] --size-gb requires an integer argument" >&2; exit 2; }
            IMAGE_SIZE_GB="$2"
            shift 2
            ;;
        --non-interactive)
            NONINTERACTIVE=1
            shift
            ;;
        --with-gpu)
            INSTALL_GPU=1
            shift
            ;;
        --force-gpu)
            FORCE_GPU=1
            shift
            ;;
        --with-aur)
            INSTALL_AUR=1
            shift
            ;;
        --skip-pamac)
            INSTALL_PAMAC=0
            shift
            ;;
        --with-flux)
            INSTALL_FLUX=1
            shift
            ;;
        --no-flux)
            INSTALL_FLUX=0
            ENABLE_KWIN_FIX=0
            shift
            ;;
        --kwin-no-compositing)
            INSTALL_FLUX=1
            ENABLE_KWIN_FIX=1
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

validate_desktop "$DESKTOP_ENV"

case "$IMAGE_SIZE_GB" in
    ''|*[!0-9]*)
        echo "[!] Invalid IMAGE_SIZE_GB: $IMAGE_SIZE_GB" >&2
        exit 2
        ;;
esac

ask_yn() {
    local prompt="$1"
    local default_val="$2"
    local reply=""
    read -r -p "$prompt" reply || reply=""
    reply="${reply:-$default_val}"
    case "$reply" in
        [Yy]*) return 0 ;;
        *) return 1 ;;
    esac
}

if [ "$NONINTERACTIVE" -ne 1 ]; then
    echo ""
    echo "=== charch-adreno Unified Setup (Stages 1 + 4 + 5 + 7) ==="
    echo "Base Stage 1 (Termux prep + Arch Linux ARM + Desktop Environment) will run automatically."
    echo ""

    if [ "$DESKTOP_EXPLICIT" -ne 1 ]; then
        echo "Choose a Desktop Environment:"
        echo "  1) KDE Plasma 6 (Full featured — default)"
        echo "  2) XFCE 4       (Lite, fast, rock-solid Termux:X11 compatibility)"
        echo "  3) MATE         (Lite classic GTK desktop)"
        echo "  4) LXQt         (Max compatibility, lightweight Qt + Openbox)"
        echo "  5) LXDE         (Ultra-lite, max compatibility GTK + Openbox)"
        echo "  6) Openbox      (Minimal window manager + tint2, lowest RAM)"
        DE_CHOICE=""
        read -r -p "Select desktop [1-6, default 1]: " DE_CHOICE || DE_CHOICE=""
        case "${DE_CHOICE:-1}" in
            1|plasma|kde) DESKTOP_ENV="plasma" ;;
            2|xfce|xfce4) DESKTOP_ENV="xfce" ;;
            3|mate)       DESKTOP_ENV="mate" ;;
            4|lxqt)       DESKTOP_ENV="lxqt" ;;
            5|lxde)       DESKTOP_ENV="lxde" ;;
            6|openbox)    DESKTOP_ENV="openbox" ;;
            *)
                echo "[!] Invalid selection '$DE_CHOICE'; defaulting to plasma." >&2
                DESKTOP_ENV="plasma"
                ;;
        esac
        echo ""
    fi

    if ask_yn "Install Stage 4 — Adreno 740 KGSL Turnip Vulkan driver (vulkan-freedreno; verifies LLVM ABI)? [y/N]: " "N"; then
        INSTALL_GPU=1
    else
        INSTALL_GPU=0
    fi

    if ask_yn "Install Stage 5 — AUR toolchain (fakeroot-tcp with OpenWrt mirror patch + yay-bin)? [y/N]: " "N"; then
        INSTALL_AUR=1
        if ask_yn "   Also install pamac-aur GUI package manager via yay? [Y/n]: " "Y"; then
            INSTALL_PAMAC=1
        else
            INSTALL_PAMAC=0
        fi
    else
        INSTALL_AUR=0
        INSTALL_PAMAC=0
    fi

    if ask_yn "Install Stage 7 — Flux per-app wrappers (gpu-launch & chroot-app)? [Y/n]: " "Y"; then
        INSTALL_FLUX=1
        if [ "$DESKTOP_ENV" = "plasma" ]; then
            if ask_yn "   Also disable KWin OpenGL compositing in kwinrc (--kwin-no-compositing)? [y/N]: " "N"; then
                ENABLE_KWIN_FIX=1
            else
                ENABLE_KWIN_FIX=0
            fi
        else
            ENABLE_KWIN_FIX=0
        fi
    else
        INSTALL_FLUX=0
        ENABLE_KWIN_FIX=0
    fi
fi

if [ "$INSTALL_GPU" -eq 1 ] && [ "$FORCE_GPU" -ne 1 ] && [ ! -e "$KGSL_DEV" ]; then
    echo "[!] Adreno KGSL device not found at $KGSL_DEV. Pass --force-gpu to override." >&2
    exit 1
fi

echo ""
echo "[*] Selected Unified Setup Plan:"
echo "    - Stage 1 (Base Arch ARM + Desktop):          YES (desktop: $DESKTOP_ENV, ${IMAGE_SIZE_GB}G at $IMAGE_FILE)"
echo "    - Stage 4 (KGSL Turnip Vulkan driver):        $([ "$INSTALL_GPU" -eq 1 ] && echo "YES" || echo "NO")"
echo "    - Stage 5 (AUR: fakeroot-tcp + yay-bin):      $([ "$INSTALL_AUR" -eq 1 ] && echo "YES (pamac-aur: $([ "$INSTALL_PAMAC" -eq 1 ] && echo "YES" || echo "NO"))" || echo "NO")"
echo "    - Stage 7 (Flux gpu-launch + chroot-app):     $([ "$INSTALL_FLUX" -eq 1 ] && echo "YES (kwin-no-compositing: $([ "$ENABLE_KWIN_FIX" -eq 1 ] && echo "YES" || echo "NO"))" || echo "NO")"
echo ""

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

WAKE_LOCKED=0
release_wakelock() {
    if [ "$WAKE_LOCKED" -eq 1 ] && command -v termux-wake-unlock >/dev/null 2>&1; then
        termux-wake-unlock 2>/dev/null || true
    fi
}
trap release_wakelock EXIT

if [ "$INSTALL_AUR" -eq 1 ] && command -v termux-wake-lock >/dev/null 2>&1; then
    termux-wake-lock 2>/dev/null || true
    WAKE_LOCKED=1
fi

TERMUX_GID="$(id -g)"
TERMUX_SELINUX_CTX=""
if command -v ls >/dev/null 2>&1; then
    TERMUX_SELINUX_CTX="$(ls -Zd "$HOME" 2>/dev/null | awk '{print $1}' || true)"
fi

if [ ! -f "$TARBALL_PATH" ]; then
    echo "[*] Downloading Arch Linux ARM rootfs tarball..."
    curl -fL --retry 3 --retry-delay 2 -o "$TARBALL_PATH" "$ARCH_TARBALL_URL"
fi

echo "[*] Preparing persistent image ($IMAGE_FILE, ${IMAGE_SIZE_GB}G) and executing unified setup..."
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
    MESA_REPO="$MESA_REPO" \
    DESKTOP_ENV="$DESKTOP_ENV" \
    INSTALL_GPU="$INSTALL_GPU" \
    INSTALL_AUR="$INSTALL_AUR" \
    INSTALL_PAMAC="$INSTALL_PAMAC" \
    INSTALL_FLUX="$INSTALL_FLUX" \
    ENABLE_KWIN_FIX="$ENABLE_KWIN_FIX" \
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

env -i \
    HOME=/root \
    TERM="${TERM:-xterm-256color}" \
    PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin \
    ARCH_USER="$ARCH_USER" \
    TERMUX_GID="$TERMUX_GID" \
    MESA_REPO="$MESA_REPO" \
    DESKTOP_ENV="$DESKTOP_ENV" \
    INSTALL_GPU="$INSTALL_GPU" \
    INSTALL_AUR="$INSTALL_AUR" \
    INSTALL_PAMAC="$INSTALL_PAMAC" \
    INSTALL_FLUX="$INSTALL_FLUX" \
    ENABLE_KWIN_FIX="$ENABLE_KWIN_FIX" \
    chroot "$CHROOT_MNT" /bin/bash -s << 'CHROOT_EOF'
set -euo pipefail

# --- Stage 1: Base Arch Linux ARM + Android GIDs + Chosen Desktop Environment ---
echo "[*] Stage 1: Configuring Android GIDs, keyring, user ($ARCH_USER), and desktop ($DESKTOP_ENV)..."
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

case "${DESKTOP_ENV:-plasma}" in
    plasma)
        DE_PKGS=(plasma-desktop plasma-x11-session konsole dolphin kscreen)
        DESKTOP_CMD="startplasma-x11"
        ;;
    xfce)
        DE_PKGS=(xfce4 xfce4-goodies)
        DESKTOP_CMD="startxfce4"
        ;;
    mate)
        DE_PKGS=(mate mate-extra)
        DESKTOP_CMD="mate-session"
        ;;
    lxqt)
        DE_PKGS=(lxqt openbox breeze-icons xdg-utils)
        DESKTOP_CMD="startlxqt"
        ;;
    lxde)
        DE_PKGS=(lxde-common openbox pcmanfm lxpanel lxsession lxterminal lxappearance-gtk3)
        DESKTOP_CMD="startlxde"
        ;;
    openbox)
        DE_PKGS=(openbox obconf tint2 xterm pcmanfm)
        DESKTOP_CMD="openbox-session"
        ;;
    *)
        echo "[!] Unsupported DESKTOP_ENV: ${DESKTOP_ENV:-}" >&2
        exit 2
        ;;
esac

pacman-key --init
pacman-key --populate archlinuxarm
pacman -Syu --noconfirm --needed \
    base-devel sudo git curl wget vim dbus \
    xorg-server xorg-xinit xorg-xrandr mesa mesa-utils vulkan-tools \
    pipewire-pulse pulseaudio-alsa ttf-dejavu noto-fonts \
    "${DE_PKGS[@]}"

printf 'DESKTOP_ENV=%s\nDESKTOP_CMD=%s\n' "$DESKTOP_ENV" "$DESKTOP_CMD" > /etc/charch-desktop
chmod 0644 /etc/charch-desktop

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
echo "[+] Stage 1 complete ($DESKTOP_ENV -> $DESKTOP_CMD)."

# --- Stage 4 (Optional): KGSL Turnip Vulkan Driver ---
if [ "${INSTALL_GPU:-0}" -eq 1 ]; then
    echo "[*] Stage 4: Installing KGSL Turnip (vulkan-freedreno) from $MESA_REPO..."
    GPU_WORKDIR="/tmp/charch-turnip"
    rm -rf "$GPU_WORKDIR"
    mkdir -p "$GPU_WORKDIR"
    cd "$GPU_WORKDIR"

    RELEASE_JSON="$(curl -fsSL "https://api.github.com/repos/${MESA_REPO}/releases/latest")"
    PKG_URL="$(printf '%s' "$RELEASE_JSON" | grep -oE 'https://[^"]+vulkan-freedreno[^"]+\.pkg\.tar\.(zst|xz|gz)' | head -n1 || true)"

    if [ -z "$PKG_URL" ]; then
        echo "[!] Could not locate a vulkan-freedreno package URL in latest $MESA_REPO release." >&2
        exit 1
    fi

    PKG_FILE="$GPU_WORKDIR/$(basename "$PKG_URL")"
    curl -fL --retry 3 --retry-delay 2 -o "$PKG_FILE" "$PKG_URL"
    pacman -U --noconfirm "$PKG_FILE"

    ICD_LIB="/usr/lib/libvulkan_freedreno.so"
    if [ -f "$ICD_LIB" ] && command -v ldd >/dev/null 2>&1; then
        MISSING_LIBS="$(ldd "$ICD_LIB" | grep 'not found' || true)"
        if [ -n "$MISSING_LIBS" ]; then
            echo "[!] LLVM/library ABI mismatch detected for $ICD_LIB:" >&2
            echo "$MISSING_LIBS" >&2
            exit 1
        fi
    fi

    rm -rf "$GPU_WORKDIR"
    echo "[+] Stage 4 complete: KGSL Turnip installed and ABI-verified."
fi

# --- Stage 5 (Optional): AUR Toolchain (fakeroot-tcp + yay-bin + optional pamac-aur) ---
if [ "${INSTALL_AUR:-0}" -eq 1 ]; then
    echo "[*] Stage 5: Bootstrapping AUR toolchain..."
    BUILD_ROOT="/tmp/charch-aur-build"
    MAKEPKG_PATCHED=0
    FAKEROOT_SHIM_CREATED=0

    cleanup_aur() {
        if [ "$FAKEROOT_SHIM_CREATED" -eq 1 ] && [ -f /usr/local/bin/fakeroot ]; then
            rm -f /usr/local/bin/fakeroot
        fi
        if [ "$MAKEPKG_PATCHED" -eq 1 ]; then
            echo "[*] Restoring clean /usr/bin/makepkg via pacman..."
            pacman -S --noconfirm pacman >/dev/null 2>&1 || true
        fi
        rm -rf "$BUILD_ROOT"
    }
    trap cleanup_aur EXIT

    mkdir -p "$BUILD_ROOT"
    chown -R "$ARCH_USER:$ARCH_USER" "$BUILD_ROOT"

    if ! command -v fakeroot >/dev/null 2>&1 || ! fakeroot --version 2>/dev/null | grep -qi tcp; then
        echo "[*] Building fakeroot-tcp with OpenWrt mirror patch..."
        cat << 'SHIM' > /usr/local/bin/fakeroot
#!/bin/bash
exec "$@"
SHIM
        chmod +x /usr/local/bin/fakeroot
        FAKEROOT_SHIM_CREATED=1

        if grep -q 'EUID == 0' /usr/bin/makepkg 2>/dev/null; then
            sed -i 's/EUID == 0/EUID == 999999/' /usr/bin/makepkg
            MAKEPKG_PATCHED=1
        fi

        cd "$BUILD_ROOT"
        rm -rf fakeroot-tcp
        git clone https://aur.archlinux.org/fakeroot-tcp.git
        cd fakeroot-tcp
        sed -i 's|https\?://ftp\.debian\.org/debian/pool/main/f/fakeroot|https://sources.openwrt.org|g; s|https\?://deb\.debian\.org/debian/pool/main/f/fakeroot|https://sources.openwrt.org|g' PKGBUILD
        makepkg -si --noconfirm --skippgpcheck

        rm -f /usr/local/bin/fakeroot
        FAKEROOT_SHIM_CREATED=0
        if [ "$MAKEPKG_PATCHED" -eq 1 ]; then
            pacman -S --noconfirm pacman
            MAKEPKG_PATCHED=0
        fi
    fi

    if ! command -v yay >/dev/null 2>&1; then
        echo "[*] Building yay-bin as $ARCH_USER..."
        su - "$ARCH_USER" -c "
            set -euo pipefail
            mkdir -p '$BUILD_ROOT'
            cd '$BUILD_ROOT'
            rm -rf yay-bin
            git clone https://aur.archlinux.org/yay-bin.git
            cd yay-bin
            makepkg -si --noconfirm
        "
    fi

    if [ "${INSTALL_PAMAC:-1}" -eq 1 ]; then
        echo "[*] Installing pamac-aur via yay..."
        su - "$ARCH_USER" -c "yay -S --noconfirm --needed pamac-aur"
    fi

    cleanup_aur
    trap - EXIT
    echo "[+] Stage 5 complete: AUR toolchain installed."
fi

# --- Stage 7 (Optional): Flux Per-App Wrappers & Section-Aware kwinrc Toggle ---
if [ "${INSTALL_FLUX:-1}" -eq 1 ]; then
    echo "[*] Stage 7: Installing /usr/local/bin/gpu-launch and /usr/local/bin/chroot-app..."
    cat << 'GPULAUNCH' > /usr/local/bin/gpu-launch
#!/bin/bash
if [ $# -eq 0 ]; then
    echo "Usage: gpu-launch <command> [args...]" >&2
    exit 2
fi
export MESA_LOADER_DRIVER_OVERRIDE=zink
export GALLIUM_DRIVER=zink
export TU_DEBUG=noconform
export ZINK_DESCRIPTORS=lazy
export MESA_VK_WSI_DEBUG=sw
export MESA_GL_VERSION_OVERRIDE=4.6
export __GLX_VENDOR_LIBRARY_NAME=mesa
exec "$@"
GPULAUNCH
    chmod +x /usr/local/bin/gpu-launch

    cat << 'NOSANDBOX' > /usr/local/bin/chroot-app
#!/bin/bash
if [ $# -eq 0 ]; then
    echo "Usage: chroot-app <command> [args...]" >&2
    exit 2
fi
exec "$@" --no-sandbox --disable-dev-shm-usage
NOSANDBOX
    chmod +x /usr/local/bin/chroot-app

    if [ "${ENABLE_KWIN_FIX:-0}" -eq 1 ]; then
        su - "$ARCH_USER" -c '
            set -euo pipefail
            mkdir -p ~/.config
            KWINRC="$HOME/.config/kwinrc"
            touch "$KWINRC"
            TMP_RC="$(mktemp)"
            awk "
                BEGIN { in_comp = 0; found_comp = 0; wrote_enabled = 0 }
                /^\[Compositing\]$/ {
                    in_comp = 1
                    found_comp = 1
                    print
                    next
                }
                /^\[.*\]$/ {
                    if (in_comp && !wrote_enabled) {
                        print \"Enabled=false\"
                        wrote_enabled = 1
                    }
                    in_comp = 0
                    print
                    next
                }
                in_comp && /^Enabled=/ {
                    if (!wrote_enabled) {
                        print \"Enabled=false\"
                        wrote_enabled = 1
                    }
                    next
                }
                { print }
                END {
                    if (in_comp && !wrote_enabled) {
                        print \"Enabled=false\"
                    } else if (!found_comp) {
                        if (NR > 0) print \"\"
                        print \"[Compositing]\"
                        print \"Enabled=false\"
                    }
                }
            " "$KWINRC" > "$TMP_RC"
            mv "$TMP_RC" "$KWINRC"
        '
        echo "[+] Disabled KWin OpenGL compositing in /home/$ARCH_USER/.config/kwinrc"
    fi
    echo "[+] Stage 7 complete: Flux wrappers installed."
fi
CHROOT_EOF
ROOT_EOF

echo -e "\e[1;32m[+] Unified charch-adreno setup ($DESKTOP_ENV) complete at $IMAGE_FILE.\e[0m"
