# Changelog

## v2.0.0 - 2026-12-17
- Consolidated `SEASONINREVERSES/UDM-CHR` and `SEASONINREVERSES/charch-adreno` into a single canonical repository (`charch-adreno`) with `udm.sh` as the sole installer.
- Retained all UDM-CHR v1.0.0 reliability features: resumable stage markers, `e2fsck`-gated mounts, private `/dev` mount propagation, apex-domain Arch Linux ARM tarball download with MD5 verification, tolerant `apt_refresh` retries, HTTP chroot mirrorlist rewrite, SHA-256 verified Turnip release downloads with automatic `IgnorePkg` pinning, 2-stage `/opt/fakeroot-tcp` AUR bootstrap, and generated `udm-start` / `udm-root` launchers.
- Merged `charch-adreno` features into `udm.sh`:
  - Added `lxde` desktop option (7 desktops total: `plasma`, `xfce`, `mate`, `lxqt`, `lxde`, `enlightenment`, `openbox`).
  - Added up-front interactive prompts for optional GPU (Turnip), AUR, Flux wrappers, and Plasma KWin compositing toggle (plus `--gpu`/`--no-gpu`, `--aur`/`--no-aur`, `--flux`/`--no-flux`, `--kwin-no-compositing`, `--non-interactive`).
  - Added `stage_flux()` installing `/usr/local/bin/gpu-launch`, `/usr/local/bin/chroot-app` (with usage guards), and idempotent section-aware `awk` `kwinrc` updates.
  - Added Termux `tsu`/`sudo` conflict guard (`command -v sudo || dpkg -s sudo || dpkg -s tsu`) and Toybox-safe `losetup -a` fallback.
  - Enforced read-only `/sys` bind fallback (`mount -o bind,ro /sys`).
- Upgraded the 3-gate GitHub Actions CI suite (`tests/test_static.sh`, `tests/test_behavioral.sh`, `tests/test_chroot_smoke.sh`) to test `udm.sh` and its generated `lib.sh`, `udm-start`, and `udm-root` launchers on every commit.

## v1.0.0 - 2026-12-05 (UDM-CHR)
- Initial public release of the single-file installer.
- Resumable stages, `e2fsck`-gated mounts, private mount propagation.
- Apex-domain download for Arch Linux ARM (TLS SAN workaround) with MD5 verification.
- Tolerant apt index refresh for flaky third-party Termux repos.
- Turnip/Zink GPU stage with SHA-256 check and `llvmpipe` fallback; optional AUR bootstrap.
- Generated launchers: `udm-start`, `udm-root`.
