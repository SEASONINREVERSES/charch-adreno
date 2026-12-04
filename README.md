# charch-adreno

Bare-metal Arch Linux ARM + KDE Plasma 6 chroot stack for Samsung Galaxy S23 Ultra (Snapdragon 8 Gen 2, Adreno 740, KernelSU, Enforcing SELinux).

## Architecture
* **Persistent Image:** `/data/local/mld-native/arch-s23.img` (survives Termux reinstalls; relabeled via `chcon` to match Termux `app_data_file` SELinux context).
* **Display & Audio:** Unprivileged Termux:X11 + PulseAudio TCP (`127.0.0.1`) via Privilege Inversion.
* **GPU Acceleration:** Adreno 740 Turnip (`vulkan-freedreno` KGSL) + Zink (`MESA_VK_WSI_DEBUG=sw`) paired with repo Mesa (LLVM 23).
* **Admin Vector:** Dual-Terminal root handoff (`3_arch_root.sh`) to bypass Samsung DEFEX `setuid` SIGKILLs.

## Scripts (Baseline)
1. `scripts/1.sh` — Combined Termux host prep + Arch ARM deploy + KDE Plasma bootstrap (run as normal Termux user).
2. `scripts/2_ignite.sh` — Master ignition switch (run as normal Termux user).
3. `scripts/3_arch_root.sh` — Direct Ring-0 root shell into chroot (run as normal Termux user in a second tab).
4. `scripts/4_gpu.sh` — KGSL Turnip installer from `lfdevs/mesa-for-android-container`.
5. `scripts/5_aur.sh` — `fakeroot-tcp` + `yay-bin` + `pamac-aur` bootstrap.

## Operational Add-ons (FluxLinux-Inspired)
6. `scripts/6_stop.sh` — Clean teardown: kills Plasma 6/D-Bus/X11/PulseAudio, unmounts chroot, and detaches loop devices to reclaim RAM.
7. `scripts/7_flux_tools.sh` — Installs `/usr/local/bin/gpu-launch` (per-app Turnip+Zink launcher) and `/usr/local/bin/chroot-app` (`--no-sandbox` wrapper for Chromium/VS Code). Pass `--kwin-no-compositing` to write `Enabled=false` to `kwinrc`.
