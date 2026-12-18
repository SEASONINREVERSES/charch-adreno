# charch-adreno

Unified single-file installer (`udm.sh`) that builds a bare-metal **Arch Linux ARM chroot desktop** on a rooted Android phone using **Termux + KernelSU**, with a **Termux:X11** display, PulseAudio sound, **Adreno 740 Turnip/Zink** GPU acceleration (with automatic `llvmpipe` fallback), optional AUR bootstrap, and Flux per-app wrappers.

> Consolidated canonical repository merging `charch-adreno` and `UDM-CHR` into one maintained codebase with automated 3-gate GitHub Actions CI.

Written for a Samsung Galaxy S23 Ultra (Snapdragon 8 Gen 2, Adreno 740, KernelSU, Enforcing SELinux). Other Adreno devices may work but are untested.

## Features
* **Single-file installer (`udm.sh`):** Carries the complete setup; generates `udm-start` (with `--stop`) and `udm-root` launchers in `$PREFIX/bin` at install time.
* **Resumable stages:** Marker files (`.udm-extracted`, `.udm-base-done`, `.udm-aur-done`, `.udm-gpu-done`) prevent re-running completed stages.
* **7 Desktop choices:** `plasma`, `xfce` (default), `mate`, `lxqt`, `lxde`, `enlightenment`, `openbox`.
* **Hardened storage & mounts:** 16 GB sparse ext4 image at `/data/local/mld-native/arch-s23.img`, `chcon` SELinux relabeling, `e2fsck -p` before every mount, manual Toybox-safe `losetup`, private `/dev` propagation, read-only `/sys`, and zero `scaling_governor` writes.
* **GPU & Flux wrappers:** SHA-256 verified KGSL Turnip packages from `lfdevs/mesa-for-android-container` with automatic `IgnorePkg` pinning, LLVM `ldd` checks, `/usr/local/bin/gpu-launch`, `/usr/local/bin/chroot-app`, and optional idempotent KWin compositing toggle (`--kwin-no-compositing`).
* **AUR bootstrap:** Optional 2-stage `/opt/fakeroot-tcp` cleanbuild + `yay-bin` (with source `yay` fallback) + `pamac-aur`.
* **Secure password handling:** Random or `UDM_PASS`-supplied password written to `0600` `~/.udm/linuxuser.pass` and removed from chroot via `trap` after `chpasswd`.

## Requirements
* Android phone with root via KernelSU (Termux granted superuser).
* Termux and the Termux:X11 Android app.
* About 18 GB free on `/data`.

## Quick Start
Run as the normal Termux user (never as root/`tsu`):
```bash
git clone https://github.com/SEASONINREVERSES/charch-adreno.git
cd charch-adreno
chmod +x udm.sh
./udm.sh
```

Non-interactive / flag examples:
```bash
./udm.sh --de xfce --gpu --no-aur --flux --non-interactive
./udm.sh --de lxqt --no-gpu --no-aur --non-interactive
./udm.sh --de plasma --gpu --kwin-no-compositing --non-interactive
```

| Flag | Meaning |
| :--- | :--- |
| `--de NAME` | `plasma`, `xfce`, `mate`, `lxqt`, `lxde`, `enlightenment`, `openbox` |
| `--gpu` / `--no-gpu` | Enable or skip the Turnip KGSL Vulkan stage |
| `--aur` / `--no-aur` | Enable or skip `fakeroot-tcp` / `yay` / `pamac-aur` |
| `--flux` / `--no-flux` | Enable or skip `/usr/local/bin/gpu-launch` and `chroot-app` |
| `--kwin-no-compositing` | Disable KWin OpenGL compositing in `kwinrc` (Plasma) |
| `--non-interactive` | Skip interactive prompts and use flags/defaults |

Environment overrides: `UDM_PASS` (initial password, no colons or newlines), `UDM_SKIP_MD5=1`, `TURNIP_URL` (custom Turnip archive).

## Usage

| Command | Purpose |
| :--- | :--- |
| `udm-start` | Disarm Phantom Process Killer, start PulseAudio + Termux:X11, mount chroot, launch desktop |
| `udm-start --stop` | Stop X11/PulseAudio, terminate chroot-scoped processes, unmount, detach loop devices |
| `udm-root` | Ring-0 root shell inside chroot (or one-shot: `udm-root "pacman -Syu"`) |
| `gpu-launch <cmd>` | Run an individual app inside the chroot with Turnip + Zink environment |
| `chroot-app <cmd>` | Run Chromium/Electron/VS Code with `--no-sandbox --disable-dev-shm-usage` |

See [`docs/TROUBLESHOOTING.md`](docs/TROUBLESHOOTING.md) for common upstream quirks and recovery steps.

## Automated CI Testing (GitHub Actions)
Every commit push and pull request runs `.github/workflows/ci.yml` on `ubuntu-latest` across three gates:
1. **Gate 1 (`tests/test_static.sh`):** Executable bits, LF endings, shebangs, `bash -n` on `udm.sh` and all extracted embedded heredocs (`LIB_EOF`, `START_EOF`, `ROOTSH_EOF`, `BASE_EOF`, `SESS_EOF`, `GPULAUNCH`, `NOSANDBOX`, `AUR_EOF`), `shellcheck -x -S warning`, and S23 Ultra invariants (zero `scaling_governor`, zero `mount -o loop`, zero `tsu`+`sudo` conflict, `LD_PRELOAD` isolation, RO `/sys` fallback).
2. **Gate 2 (`tests/test_behavioral.sh`):** Isolated mock-`PATH` harness verifying UID=0 root guard, `--help`, invalid flags/DEs, interactive prompt routing, `write_lib`/`write_launchers` generation and syntax check, `udm-start --stop` teardown & Toybox `losetup -a` fallback, and `stage_flux()` idempotent section-aware `kwinrc` + wrapper usage guards.
3. **Gate 3 (`tests/test_chroot_smoke.sh`):** Live Linux ext4 loopback image creation, `udm_mount_all()` (`e2fsck`, manual `losetup`, private `/dev`, RO `/sys`), and `udm_umount_all()` teardown verification via the generated `lib.sh`.

## License
MIT. See [`LICENSE`](LICENSE).
