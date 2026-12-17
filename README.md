# charch-adreno

Bare-metal Arch Linux ARM + KDE Plasma 6 chroot stack for Samsung Galaxy S23 Ultra (Snapdragon 8 Gen 2, Adreno 740, KernelSU, Enforcing SELinux).

## Architecture
* **Persistent Image:** `/data/local/mld-native/arch-s23.img` (survives Termux reinstalls; relabeled via `chcon` to match Termux `app_data_file` SELinux context).
* **Display & Audio:** Unprivileged Termux:X11 + PulseAudio TCP (`127.0.0.1`) via Privilege Inversion.
* **GPU Acceleration:** Adreno 740 Turnip (`vulkan-freedreno` KGSL) + Zink (`MESA_VK_WSI_DEBUG=sw`) paired with repo Mesa (LLVM 23), with automatic `llvmpipe` fallback when `glxinfo -B` fails.
* **Admin Vector:** Dual-Terminal root handoff (`3_arch_root.sh`) to bypass Samsung DEFEX `setuid` SIGKILLs.
* **KernelSU & RKP Safety:** Read-only `/proc` and `/sys` bind mounts, zero `scaling_governor` writes, manual Toybox-safe `losetup` loop attachment, and `LD_PRELOAD` isolation on every `sudo`/`chroot` boundary.

## Quick Start
Run the unified all-in-one setup script (`scripts/setup_all.sh`) as a normal Termux user (not `tsu`) to deploy Stage 1 (Arch ARM + KDE Plasma 6) and interactively choose whether to install the optional packages from Stage 4 (KGSL Turnip), Stage 5 (AUR: `fakeroot-tcp`, `yay-bin`, `pamac-aur`), and Stage 7 (`gpu-launch`, `chroot-app`, optional KWin compositing fix) in a single chroot session:
```bash
git clone https://github.com/SEASONINREVERSES/charch-adreno.git
cd charch-adreno
./scripts/setup_all.sh
```
Or run `./install.sh` to stage all individual scripts into `$HOME` and run them modularly.

## Supported Desktop Environments (`scripts/setup_all.sh` & `scripts/2_ignite.sh`)
`scripts/setup_all.sh` lets you choose a desktop environment interactively (or via `--desktop <name>`), saves the selection to `/etc/charch-desktop`, and `scripts/2_ignite.sh` automatically launches it:
* **`plasma`** (KDE Plasma 6 X11) — Full-featured default (`startplasma-x11`).
* **`xfce`** (XFCE 4) — Lite, fast, rock-solid Termux:X11 compatibility (`startxfce4`).
* **`mate`** (MATE) — Lite classic GTK desktop (`mate-session`).
* **`lxqt`** (LXQt + Openbox) — Max compatibility, lightweight Qt desktop (`startlxqt`).
* **`lxde`** (LXDE + Openbox) — Ultra-lite, max compatibility GTK desktop (`startlxde`).
* **`openbox`** (Openbox + `tint2`) — Minimal window manager with lowest RAM footprint (`openbox-session`).

## Scripts (Baseline)
1. `scripts/1.sh` — Combined Termux host prep + Arch ARM deploy + KDE Plasma 6 X11 bootstrap (run as normal Termux user).
2. `scripts/2_ignite.sh` — Master ignition switch with X0 socket polling and Turnip+Zink -> `llvmpipe` probe (run as normal Termux user).
3. `scripts/3_arch_root.sh` — Direct Ring-0 root shell and command handoff into chroot (run as normal Termux user in a second tab).
4. `scripts/4_gpu.sh` — KGSL Turnip installer from `lfdevs/mesa-for-android-container` with `/dev/kgsl-3d0` guard and LLVM `ldd` ABI check.
5. `scripts/5_aur.sh` — `fakeroot-tcp` (OpenWrt mirror patched) + `yay-bin` + `pamac-aur` bootstrap with `trap`-guaranteed `makepkg` restoration.

## Operational Add-ons (FluxLinux-Inspired)
6. `scripts/6_stop.sh` — Clean teardown: stops host X11/PulseAudio, kills only chroot-scoped processes via `/proc/*/root`, unmounts chroot in reverse order, and detaches loop devices (Toybox-safe `losetup` fallback) to reclaim RAM.
7. `scripts/7_flux_tools.sh` — Installs `/usr/local/bin/gpu-launch` (per-app Turnip+Zink launcher) and `/usr/local/bin/chroot-app` (`--no-sandbox` wrapper for Chromium/VS Code). Pass `--kwin-no-compositing` to idempotently set `Enabled=false` strictly inside `[Compositing]` in `kwinrc`.

## Automated CI Testing (GitHub Actions)
Every commit push and pull request runs `.github/workflows/ci.yml` on `ubuntu-latest` across three verification gates:
1. **Gate 1 (`tests/test_static.sh`):** Executable bits, LF endings, Termux shebangs, `bash -n` on all scripts and extracted embedded heredocs, `shellcheck -x -S warning`, README sync, and S23 Ultra architectural invariant checks.
2. **Gate 2 (`tests/test_behavioral.sh`):** Isolated mock-`PATH` behavioral & regression harness verifying root guards, CLI option handling, `install.sh` `pipefail` propagation, `2_ignite.sh` X0 timeout abort, `6_stop.sh` reverse unmount + Toybox `losetup` fallback, and `7_flux_tools.sh` section-aware idempotent `kwinrc` updates.
3. **Gate 3 (`tests/test_chroot_smoke.sh`):** Live Linux ext4 loopback creation, manual `losetup`, read-only `/proc` & `/sys` bind mount enforcement, and `6_stop.sh` teardown verification.
