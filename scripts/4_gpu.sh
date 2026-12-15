#!/data/data/com.termux/files/usr/bin/bash
# ARCHITECTURE CONTEXT: Installs Adreno 740 KGSL Turnip (vulkan-freedreno) from lfdevs/mesa-for-android-container
# Includes /dev/kgsl-3d0 hardware guard and LLVM ABI ldd verification.
set -euo pipefail

if [ "$(id -u)" -eq 0 ]; then
    echo -e "\e[1;41m[!] Run as normal Termux user, not tsu.\e[0m" >&2
    exit 1
fi

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
KGSL_DEV="${KGSL_DEV:-/dev/kgsl-3d0}"
FORCE_GPU="${FORCE_GPU:-0}"
MESA_REPO="${MESA_REPO:-lfdevs/mesa-for-android-container}"

usage() {
    cat << 'EOF'
Usage: 4_gpu.sh [--force] [--help]

Installs the latest KGSL Turnip (vulkan-freedreno) package from
lfdevs/mesa-for-android-container into the chroot and checks LLVM ABI
compatibility via ldd.
EOF
}

while [ $# -gt 0 ]; do
    case "$1" in
        --force)
            FORCE_GPU=1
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

if [ "$FORCE_GPU" -ne 1 ] && [ ! -e "$KGSL_DEV" ]; then
    echo "[!] Adreno KGSL device not found at $KGSL_DEV. Pass --force to override." >&2
    exit 1
fi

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

PAYLOAD="$(cat << 'INNER'
set -euo pipefail

MESA_REPO="${MESA_REPO:-lfdevs/mesa-for-android-container}"
WORKDIR="/tmp/charch-turnip"
rm -rf "$WORKDIR"
mkdir -p "$WORKDIR"
cd "$WORKDIR"

echo "[*] Querying latest release from $MESA_REPO..."
RELEASE_JSON="$(curl -fsSL "https://api.github.com/repos/${MESA_REPO}/releases/latest")"
PKG_URL="$(printf '%s' "$RELEASE_JSON" | grep -oE 'https://[^"]+vulkan-freedreno[^"]+\.pkg\.tar\.(zst|xz|gz)' | head -n1 || true)"

if [ -z "$PKG_URL" ]; then
    echo "[!] Could not locate a vulkan-freedreno package URL in latest $MESA_REPO release." >&2
    exit 1
fi

PKG_FILE="$WORKDIR/$(basename "$PKG_URL")"
echo "[*] Downloading $PKG_URL..."
curl -fL --retry 3 --retry-delay 2 -o "$PKG_FILE" "$PKG_URL"

echo "[*] Installing Turnip KGSL package via pacman..."
pacman -U --noconfirm "$PKG_FILE"

ICD_LIB="/usr/lib/libvulkan_freedreno.so"
if [ -f "$ICD_LIB" ] && command -v ldd >/dev/null 2>&1; then
    MISSING_LIBS="$(ldd "$ICD_LIB" | grep 'not found' || true)"
    if [ -n "$MISSING_LIBS" ]; then
        echo "[!] LLVM/library ABI mismatch detected for $ICD_LIB:" >&2
        echo "$MISSING_LIBS" >&2
        echo "[!] Check installed llvm-libs version vs Turnip build before enabling Zink." >&2
        exit 1
    fi
fi

rm -rf "$WORKDIR"
echo "[+] KGSL Turnip (vulkan-freedreno) installed and ABI-verified."
INNER
)"

B64="$(printf '%s' "$PAYLOAD" | base64 -w0)"
bash "$ROOT_HELPER" "echo '$B64' | base64 -d | MESA_REPO='$MESA_REPO' bash"
