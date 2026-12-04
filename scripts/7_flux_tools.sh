#!/data/data/com.termux/files/usr/bin/bash
# ARCHITECTURE CONTEXT: Installs per-app gpu-launch wrapper, chroot --no-sandbox helper, and optional KWin compositing toggle.
set -e

if [ "$(id -u)" -eq 0 ]; then
    echo -e "\e[1;41m[!] Run as normal Termux user, not tsu.\e[0m"
    exit 1
fi

[ -x "$HOME/3_arch_root.sh" ] || { echo "[!] 3_arch_root.sh not found in $HOME"; exit 1; }

ENABLE_KWIN_FIX=0
[ "$1" = "--kwin-no-compositing" ] && ENABLE_KWIN_FIX=1

PAYLOAD=$(cat << 'INNER'
set -e

cat << 'GPULAUNCH' > /usr/local/bin/gpu-launch
#!/bin/bash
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
exec "$@" --no-sandbox --disable-dev-shm-usage
NOSANDBOX
chmod +x /usr/local/bin/chroot-app

if [ "${ENABLE_KWIN_FIX:-0}" -eq 1 ]; then
    su - linuxuser -c '
        mkdir -p ~/.config
        if [ -f ~/.config/kwinrc ]; then
            sed -i "/^Enabled=/d" ~/.config/kwinrc
        fi
        printf "\n[Compositing]\nEnabled=false\n" >> ~/.config/kwinrc
    '
    echo "[+] Disabled KWin OpenGL compositing in /home/linuxuser/.config/kwinrc"
fi

echo "[+] Installed /usr/local/bin/gpu-launch and /usr/local/bin/chroot-app"
INNER
)

B64=$(printf '%s' "$PAYLOAD" | base64 -w0)
"$HOME/3_arch_root.sh" "echo $B64 | base64 -d | ENABLE_KWIN_FIX=$ENABLE_KWIN_FIX bash"
