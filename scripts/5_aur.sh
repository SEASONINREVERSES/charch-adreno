#!/data/data/com.termux/files/usr/bin/bash
# ARCHITECTURE CONTEXT: AUR toolchain bootstrap (fakeroot-tcp with OpenWrt mirror patch, yay-bin, pamac-aur)
# Executes inside chroot via 3_arch_root.sh base64 handoff with guaranteed trap-based makepkg restoration.
set -euo pipefail

if [ "$(id -u)" -eq 0 ]; then
    echo -e "\e[1;41m[!] Run as normal Termux user, not tsu.\e[0m" >&2
    exit 1
fi

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
ARCH_USER="${ARCH_USER:-linuxuser}"
SKIP_PAMAC="${SKIP_PAMAC:-0}"

usage() {
    cat << 'EOF'
Usage: 5_aur.sh [--skip-pamac] [--help]

Bootstraps fakeroot-tcp (OpenWrt mirror patched), yay-bin, and optionally
pamac-aur inside the Arch Linux ARM chroot via 3_arch_root.sh.
EOF
}

while [ $# -gt 0 ]; do
    case "$1" in
        --skip-pamac)
            SKIP_PAMAC=1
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

if ! command -v base64 >/dev/null 2>&1; then
    echo "[!] Missing required host tool: base64" >&2
    exit 1
fi

ROOT_HELPER=""
if [ -x "$SCRIPT_DIR/3_arch_root.sh" ]; then
    ROOT_HELPER="$SCRIPT_DIR/3_arch_root.sh"
elif [ -x "$HOME/3_arch_root.sh" ]; then
    ROOT_HELPER="$HOME/3_arch_root.sh"
else
    echo "[!] 3_arch_root.sh not found in $SCRIPT_DIR or $HOME" >&2
    exit 1
fi

WAKE_LOCKED=0
release_wakelock() {
    if [ "$WAKE_LOCKED" -eq 1 ] && command -v termux-wake-unlock >/dev/null 2>&1; then
        termux-wake-unlock 2>/dev/null || true
    fi
}
trap release_wakelock EXIT

if command -v termux-wake-lock >/dev/null 2>&1; then
    termux-wake-lock 2>/dev/null || true
    WAKE_LOCKED=1
fi

PAYLOAD="$(cat << 'INNER'
set -euo pipefail

ARCH_USER="${ARCH_USER:-linuxuser}"
SKIP_PAMAC="${SKIP_PAMAC:-0}"
BUILD_ROOT="/tmp/charch-aur-build"
MAKEPKG_PATCHED=0
FAKEROOT_SHIM_CREATED=0

cleanup() {
    if [ "$FAKEROOT_SHIM_CREATED" -eq 1 ] && [ -f /usr/local/bin/fakeroot ]; then
        rm -f /usr/local/bin/fakeroot
    fi
    if [ "$MAKEPKG_PATCHED" -eq 1 ]; then
        echo "[*] Restoring clean /usr/bin/makepkg via pacman..."
        pacman -S --noconfirm pacman >/dev/null 2>&1 || true
    fi
    rm -rf "$BUILD_ROOT"
}
trap cleanup EXIT

pacman -S --noconfirm --needed base-devel git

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

if [ "$SKIP_PAMAC" -ne 1 ]; then
    echo "[*] Installing pamac-aur via yay..."
    su - "$ARCH_USER" -c "yay -S --noconfirm --needed pamac-aur"
fi

echo "[+] AUR toolchain bootstrap complete."
INNER
)"

B64="$(printf '%s' "$PAYLOAD" | base64 -w0)"
bash "$ROOT_HELPER" "echo '$B64' | base64 -d | ARCH_USER='$ARCH_USER' SKIP_PAMAC='$SKIP_PAMAC' bash"
