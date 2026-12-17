#!/data/data/com.termux/files/usr/bin/bash
# ARCHITECTURE CONTEXT: Interactive master orchestrator (v8.6) for charch-adreno.
# Stages scripts/*.sh into $INSTALL_DIR ($HOME by default) and runs selected phases with pipefail.
set -euo pipefail

if [ "$(id -u)" -eq 0 ]; then
    echo -e "\e[1;41m[!] Run as normal Termux user, not tsu.\e[0m" >&2
    exit 1
fi

REPO_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
SCRIPTS_SRC="$REPO_DIR/scripts"
INSTALL_DIR="${INSTALL_DIR:-$HOME}"
NONINTERACTIVE="${CHARCH_NONINTERACTIVE:-0}"

RUN_DEPLOY="${RUN_DEPLOY:-Y}"
RUN_GPU="${RUN_GPU:-N}"
RUN_AUR="${RUN_AUR:-N}"
RUN_FLUX="${RUN_FLUX:-Y}"
RUN_KWIN_FIX="${RUN_KWIN_FIX:-N}"
RUN_IGNITE="${RUN_IGNITE:-N}"

usage() {
    cat << 'EOF'
Usage: install.sh [--non-interactive] [--install-dir DIR] [--help]

Stages charch-adreno scripts into $HOME (or --install-dir) and runs selected
setup stages. In --non-interactive mode, stage toggles are controlled via
RUN_DEPLOY, RUN_GPU, RUN_AUR, RUN_FLUX, RUN_KWIN_FIX, and RUN_IGNITE (Y/N).
EOF
}

while [ $# -gt 0 ]; do
    case "$1" in
        --non-interactive)
            NONINTERACTIVE=1
            shift
            ;;
        --install-dir)
            [ $# -ge 2 ] || { echo "[!] --install-dir requires a path argument" >&2; exit 2; }
            INSTALL_DIR="$2"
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

REQUIRED_SCRIPTS=(
    "1.sh"
    "2_ignite.sh"
    "3_arch_root.sh"
    "4_gpu.sh"
    "5_aur.sh"
    "6_stop.sh"
    "7_flux_tools.sh"
    "setup_all.sh"
)

for s in "${REQUIRED_SCRIPTS[@]}"; do
    if [ ! -f "$SCRIPTS_SRC/$s" ]; then
        echo "[!] Missing required script in repo: $SCRIPTS_SRC/$s" >&2
        exit 1
    fi
done

mkdir -p "$INSTALL_DIR"
echo "[*] Staging charch-adreno scripts into $INSTALL_DIR..."
for s in "${REQUIRED_SCRIPTS[@]}"; do
    src_real="$(cd -- "$SCRIPTS_SRC" && pwd)/$s"
    dst_real="$(cd -- "$INSTALL_DIR" && pwd)/$s"
    if [ "$src_real" != "$dst_real" ]; then
        cp -f "$SCRIPTS_SRC/$s" "$INSTALL_DIR/$s"
    fi
    chmod +x "$INSTALL_DIR/$s"
done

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

is_yes() {
    case "$1" in
        [Yy]*|1|true|TRUE) return 0 ;;
        *) return 1 ;;
    esac
}

if [ "$NONINTERACTIVE" -ne 1 ]; then
    echo ""
    echo "=== charch-adreno Interactive Installer ==="
    if ask_yn "1. Run full Arch ARM + KDE Plasma 6 deploy (1.sh)? [Y/n]: " "Y"; then RUN_DEPLOY="Y"; else RUN_DEPLOY="N"; fi
    if ask_yn "2. Install KGSL Turnip Vulkan driver (4_gpu.sh — verify LLVM ABI)? [y/N]: " "N"; then RUN_GPU="Y"; else RUN_GPU="N"; fi
    if ask_yn "3. Bootstrap AUR toolchain: fakeroot-tcp, yay-bin, pamac-aur (5_aur.sh)? [y/N]: " "N"; then RUN_AUR="Y"; else RUN_AUR="N"; fi
    if ask_yn "4. Install Flux per-app wrappers: gpu-launch & chroot-app (7_flux_tools.sh)? [Y/n]: " "Y"; then
        RUN_FLUX="Y"
        if ask_yn "   Also disable KWin OpenGL compositing in kwinrc (--kwin-no-compositing)? [y/N]: " "N"; then RUN_KWIN_FIX="Y"; else RUN_KWIN_FIX="N"; fi
    else
        RUN_FLUX="N"
        RUN_KWIN_FIX="N"
    fi
    if ask_yn "5. Launch KDE Plasma 6 now (2_ignite.sh)? [y/N]: " "N"; then RUN_IGNITE="Y"; else RUN_IGNITE="N"; fi
fi

if is_yes "$RUN_DEPLOY"; then
    echo "[*] Running 1.sh (logging to $INSTALL_DIR/deploy.log)..."
    bash "$INSTALL_DIR/1.sh" 2>&1 | tee "$INSTALL_DIR/deploy.log"
fi

if is_yes "$RUN_GPU"; then
    echo "[*] Running 4_gpu.sh (logging to $INSTALL_DIR/gpu.log)..."
    bash "$INSTALL_DIR/4_gpu.sh" 2>&1 | tee "$INSTALL_DIR/gpu.log"
fi

if is_yes "$RUN_AUR"; then
    echo "[*] Running 5_aur.sh (logging to $INSTALL_DIR/aur.log)..."
    bash "$INSTALL_DIR/5_aur.sh" 2>&1 | tee "$INSTALL_DIR/aur.log"
fi

if is_yes "$RUN_FLUX"; then
    KWIN_ARGS=()
    if is_yes "$RUN_KWIN_FIX"; then
        KWIN_ARGS+=(--kwin-no-compositing)
    fi
    echo "[*] Running 7_flux_tools.sh..."
    bash "$INSTALL_DIR/7_flux_tools.sh" "${KWIN_ARGS[@]}"
fi

if is_yes "$RUN_IGNITE"; then
    echo "[*] Launching 2_ignite.sh..."
    bash "$INSTALL_DIR/2_ignite.sh"
fi

echo -e "\e[1;32m[+] charch-adreno installation sequence complete.\e[0m"
