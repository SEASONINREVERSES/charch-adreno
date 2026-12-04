#!/data/data/com.termux/files/usr/bin/bash
# ARCHITECTURE CONTEXT: Clean teardown for KDE Plasma 6 + KernelSU chroot to reclaim RAM.

if [ "$(id -u)" -eq 0 ]; then
    echo -e "\e[1;41m[!] Run as normal Termux user, not tsu.\e[0m"
    exit 1
fi

CHROOT_BASE="/data/local/mld-native"
CHROOT_MNT="$CHROOT_BASE/arch-fs"
IMAGE_FILE="$CHROOT_BASE/arch-s23.img"

echo "[*] Stopping host X11 and PulseAudio daemons..."
killall -9 termux-x11 Xwayland pulseaudio 2>/dev/null || true
rm -f /data/data/com.termux/files/usr/tmp/.X*-lock 2>/dev/null || true
rm -rf /data/data/com.termux/files/usr/tmp/.X11-unix/* 2>/dev/null || true

echo "[*] Stopping guest Plasma 6 and D-Bus processes..."
sudo env -u LD_PRELOAD bash -s << 'ROOT'
export PATH=/data/data/com.termux/files/usr/bin:/system/bin:/system/xbin:$PATH
CHROOT_MNT="/data/local/mld-native/arch-fs"
IMAGE_FILE="/data/local/mld-native/arch-s23.img"

if mountpoint -q "$CHROOT_MNT"; then
    for proc in plasmashell kded6 ksmserver plasma_session openbox kwin_x11 dbus-daemon; do
        pkill -9 -f "$proc" 2>/dev/null || true
    done
    sleep 1

    for m in tmp/.X11-unix dev/shm dev/pts dev sys proc; do
        mountpoint -q "$CHROOT_MNT/$m" && umount -l "$CHROOT_MNT/$m" 2>/dev/null || true
    done

    umount "$CHROOT_MNT" 2>/dev/null || umount -l "$CHROOT_MNT" 2>/dev/null || true
fi

for L in $(losetup -j "$IMAGE_FILE" | cut -d: -f1); do
    losetup -d "$L" 2>/dev/null || true
done
ROOT

echo -e "\e[1;32m[+] CHROOT STOPPED AND UNMOUNTED. RAM RECLAIMED.\e[0m"
