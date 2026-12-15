#!/data/data/com.termux/files/usr/bin/bash
# ARCHITECTURE CONTEXT: Installs per-app gpu-launch wrapper, chroot --no-sandbox helper,
# and optional idempotent, section-aware KWin compositing toggle.
set -euo pipefail

if [ "$(id -u)" -eq 0 ]; then
    echo -e "\e[1;41m[!] Run as normal Termux user, not tsu.\e[0m" >&2
    exit 1
fi

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
ARCH_USER="${ARCH_USER:-linuxuser}"
ENABLE_KWIN_FIX=0

usage() {
    cat << 'EOF'
Usage: 7_flux_tools.sh [--kwin-no-compositing] [--help]

Installs /usr/local/bin/gpu-launch and /usr/local/bin/chroot-app inside the
Arch chroot. Pass --kwin-no-compositing to set Enabled=false strictly within
the [Compositing] section of kwinrc.
EOF
}

while [ $# -gt 0 ]; do
    case "$1" in
        --kwin-no-compositing)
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

ARCH_USER="${ARCH_USER:-linuxuser}"
ENABLE_KWIN_FIX="${ENABLE_KWIN_FIX:-0}"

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

if [ "$ENABLE_KWIN_FIX" -eq 1 ]; then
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

echo "[+] Installed /usr/local/bin/gpu-launch and /usr/local/bin/chroot-app"
INNER
)"

B64="$(printf '%s' "$PAYLOAD" | base64 -w0)"
bash "$ROOT_HELPER" "echo '$B64' | base64 -d | ARCH_USER='$ARCH_USER' ENABLE_KWIN_FIX='$ENABLE_KWIN_FIX' bash"
