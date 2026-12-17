#!/usr/bin/env bash
# Gate 2: Isolated Mock-PATH Behavioral & Regression Test Harness
set -euo pipefail

REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO_ROOT"

PASS=0
FAIL=0

pass() {
    echo "[PASS] $1"
    PASS=$((PASS + 1))
}

fail() {
    echo "[FAIL] $1" >&2
    FAIL=$((FAIL + 1))
}

TMP_WORK="$(mktemp -d)"
trap 'rm -rf "$TMP_WORK"' EXIT

MOCK_BIN="$TMP_WORK/mock_bin"
LOG_DIR="$TMP_WORK/logs"
FAKE_HOME="$TMP_WORK/home"
FAKE_PREFIX="$TMP_WORK/prefix"
FAKE_CHROOT_BASE="$TMP_WORK/mld-native"
export MOCK_BIN_DIR="$MOCK_BIN"
mkdir -p "$MOCK_BIN" "$LOG_DIR" "$FAKE_HOME" "$FAKE_PREFIX/tmp/.X11-unix" "$FAKE_CHROOT_BASE/arch-fs"

# Build reusable mock executables
cat << 'EOF' > "$MOCK_BIN/id"
#!/usr/bin/env bash
if [ "${MOCK_UID:-10234}" = "0" ] && [ "${1:-}" = "-u" ]; then
    echo 0
    exit 0
fi
if [ "${1:-}" = "-u" ]; then
    echo "${MOCK_UID:-10234}"
    exit 0
fi
if [ "${1:-}" = "-g" ]; then
    echo "${MOCK_GID:-10234}"
    exit 0
fi
exec /usr/bin/id "$@"
EOF

cat << 'EOF' > "$MOCK_BIN/sudo"
#!/usr/bin/env bash
echo "sudo $*" >> "${MOCK_LOG:?}"
# Strip leading `env -u LD_PRELOAD` and KEY=VAL assignments, then execute `bash -s` with mock PATH preserved
shift_args=()
while [ $# -gt 0 ]; do
    case "$1" in
        env) shift ;;
        -u) shift 2 ;;
        *=*)
            export "${1?}"
            shift
            ;;
        *)
            shift_args+=("$1")
            shift
            ;;
    esac
done
if [ "${MOCK_SUDO_EXEC:-0}" -eq 1 ]; then
    exec "${shift_args[@]}"
fi
cat >/dev/null || true
exit 0
EOF

cat << 'EOF' > "$MOCK_BIN/pulseaudio"
#!/usr/bin/env bash
echo "pulseaudio $*" >> "${MOCK_LOG:?}"
exit 0
EOF

cat << 'EOF' > "$MOCK_BIN/termux-x11"
#!/usr/bin/env bash
echo "termux-x11 $*" >> "${MOCK_LOG:?}"
if [ "${MOCK_CREATE_X0:-1}" -eq 1 ]; then
    mkdir -p "${X11_SOCKET_DIR:?}"
    touch "${X11_SOCKET_DIR}/X0"
fi
sleep 5
EOF

cat << 'EOF' > "$MOCK_BIN/pkill"
#!/usr/bin/env bash
echo "pkill $*" >> "${MOCK_LOG:?}"
exit 0
EOF

cat << 'EOF' > "$MOCK_BIN/mountpoint"
#!/usr/bin/env bash
echo "mountpoint $*" >> "${MOCK_LOG:?}"
if [ "${MOCK_MOUNTED:-0}" -eq 1 ]; then
    exit 0
fi
exit 1
EOF

cat << 'EOF' > "$MOCK_BIN/losetup"
#!/usr/bin/env bash
echo "losetup $*" >> "${MOCK_LOG:?}"
case "${1:-}" in
    -f)
        echo "/dev/block/loop7"
        exit 0
        ;;
    -j)
        if [ "${MOCK_TOYBOX_LOSETUP:-0}" -eq 1 ]; then
            echo "losetup: Unknown option 'j'" >&2
            exit 1
        fi
        echo "/dev/block/loop7: [0000]:1 (${2:-})"
        exit 0
        ;;
    -a)
        echo "/dev/block/loop7: [0000]:1 (${IMAGE_FILE:-/data/local/mld-native/arch-s23.img})"
        exit 0
        ;;
    -d)
        exit 0
        ;;
    *)
        exit 0
        ;;
esac
EOF

cat << 'EOF' > "$MOCK_BIN/mount"
#!/usr/bin/env bash
echo "mount $*" >> "${MOCK_LOG:?}"
exit 0
EOF

cat << 'EOF' > "$MOCK_BIN/umount"
#!/usr/bin/env bash
echo "umount $*" >> "${MOCK_LOG:?}"
exit 0
EOF

cat << 'ENVEOF' > "$MOCK_BIN/env"
#!/usr/bin/env bash
for arg in "$@"; do
    if [ "$arg" = "chroot" ]; then
        echo "env $*" >> "${MOCK_LOG:?}"
        while [ $# -gt 0 ] && [ "$1" != "chroot" ]; do shift; done
        shift
        exec "${MOCK_BIN_DIR:?}/chroot" "$@"
    fi
done
exec /usr/bin/env "$@"
ENVEOF

cat << 'EOF' > "$MOCK_BIN/chroot"
#!/usr/bin/env bash
echo "chroot $*" >> "${MOCK_LOG:?}"
cat >/dev/null || true
exit 0
EOF

cat << 'EOF' > "$MOCK_BIN/bsdtar"
#!/usr/bin/env bash
echo "bsdtar $*" >> "${MOCK_LOG:?}"
exit 0
EOF

cat << 'EOF' > "$MOCK_BIN/curl"
#!/usr/bin/env bash
echo "curl $*" >> "${MOCK_LOG:?}"
exit 0
EOF

chmod +x "$MOCK_BIN"/*

echo "=== Gate 2: Behavioral & Regression Tests ==="

# Test 1: Privilege Inversion root guard across all 8 scripts
for s in install.sh scripts/1.sh scripts/2_ignite.sh scripts/3_arch_root.sh scripts/4_gpu.sh scripts/5_aur.sh scripts/6_stop.sh scripts/7_flux_tools.sh scripts/setup_all.sh; do
    if PATH="$MOCK_BIN:$PATH" MOCK_UID=0 bash "$REPO_ROOT/$s" >/dev/null 2>&1; then
        fail "Root guard failed to abort for: $s"
    else
        pass "Root guard aborted cleanly when UID=0: $s"
    fi
done

# Test 2: --help returns 0 on all scripts; unknown flags return 2 on CLI-parsed scripts
for s in install.sh scripts/1.sh scripts/2_ignite.sh scripts/3_arch_root.sh scripts/4_gpu.sh scripts/5_aur.sh scripts/6_stop.sh scripts/7_flux_tools.sh scripts/setup_all.sh; do
    if PATH="$MOCK_BIN:$PATH" MOCK_UID=10234 bash "$REPO_ROOT/$s" --help >/dev/null 2>&1; then
        pass "--help exited 0: $s"
    else
        fail "--help failed on: $s"
    fi
done

for s in install.sh scripts/1.sh scripts/2_ignite.sh scripts/4_gpu.sh scripts/5_aur.sh scripts/7_flux_tools.sh scripts/setup_all.sh; do
    rc=0
    PATH="$MOCK_BIN:$PATH" MOCK_UID=10234 bash "$REPO_ROOT/$s" --bogus-flag >/dev/null 2>&1 || rc=$?
    if [ "$rc" -eq 2 ]; then
        pass "Unknown flag rejected with exit 2: $s"
    else
        fail "Unknown flag returned $rc (expected 2): $s"
    fi
done

# Test 3: install.sh pipefail regression test (failing 1.sh must NOT be masked by | tee)
INST_DIR="$TMP_WORK/inst_fail"
mkdir -p "$INST_DIR"
# First stage all scripts with all phases disabled
if PATH="$MOCK_BIN:$PATH" MOCK_UID=10234 HOME="$FAKE_HOME" \
    RUN_DEPLOY=N RUN_GPU=N RUN_AUR=N RUN_FLUX=N RUN_IGNITE=N \
    bash "$REPO_ROOT/install.sh" --non-interactive --install-dir "$INST_DIR" >/dev/null 2>&1; then
    pass "install.sh staged all 7 scripts into --install-dir"
else
    fail "install.sh staging failed"
fi

# Verify a failing stage breaks the pipeline via pipefail
FAKE_REPO="$TMP_WORK/fake_repo"
mkdir -p "$FAKE_REPO/scripts"
cp install.sh "$FAKE_REPO/"
cp scripts/*.sh "$FAKE_REPO/scripts/"
cat << 'EOF' > "$FAKE_REPO/scripts/1.sh"
#!/data/data/com.termux/files/usr/bin/bash
echo "simulated deploy failure"
exit 42
EOF
chmod +x "$FAKE_REPO/scripts/1.sh"

rc=0
PATH="$MOCK_BIN:$PATH" MOCK_UID=10234 HOME="$FAKE_HOME" \
    RUN_DEPLOY=Y RUN_GPU=N RUN_AUR=N RUN_FLUX=N RUN_IGNITE=N \
    bash "$FAKE_REPO/install.sh" --non-interactive --install-dir "$TMP_WORK/inst_pipefail" >/dev/null 2>&1 || rc=$?
if [ "$rc" -eq 42 ]; then
    pass "install.sh pipefail propagated exit 42 through | tee"
else
    fail "install.sh masked 1.sh exit code (got $rc, expected 42)"
fi

# Test 4: 2_ignite.sh aborts on X0 timeout and never invokes sudo
LOG_X0_FAIL="$LOG_DIR/x0_fail.log"
: > "$LOG_X0_FAIL"
rm -f "$FAKE_PREFIX/tmp/.X11-unix/X0"
rc=0
PATH="$MOCK_BIN:$PATH" MOCK_UID=10234 MOCK_LOG="$LOG_X0_FAIL" MOCK_CREATE_X0=0 \
    TERMUX_PREFIX="$FAKE_PREFIX" CHROOT_BASE="$FAKE_CHROOT_BASE" \
    X11_SOCKET_DIR="$FAKE_PREFIX/tmp/.X11-unix" X11_WAIT_SECONDS=1 \
    bash "$REPO_ROOT/scripts/2_ignite.sh" >/dev/null 2>&1 || rc=$?
if [ "$rc" -ne 0 ] && ! grep -q '^sudo ' "$LOG_X0_FAIL"; then
    pass "2_ignite.sh aborted on X0 socket timeout without invoking sudo"
else
    fail "2_ignite.sh failed X0 timeout guard (rc=$rc)"
fi

# Test 5: 2_ignite.sh happy path starts PulseAudio, Termux:X11, and mounts RO /proc & /sys
LOG_IGNITE="$LOG_DIR/ignite.log"
: > "$LOG_IGNITE"
touch "$FAKE_CHROOT_BASE/arch-s23.img"
rm -f "$FAKE_PREFIX/tmp/.X11-unix/X0"
if PATH="$MOCK_BIN:$PATH" MOCK_UID=10234 MOCK_LOG="$LOG_IGNITE" MOCK_CREATE_X0=1 MOCK_SUDO_EXEC=1 MOCK_MOUNTED=0 \
    TERMUX_PREFIX="$FAKE_PREFIX" CHROOT_BASE="$FAKE_CHROOT_BASE" \
    X11_SOCKET_DIR="$FAKE_PREFIX/tmp/.X11-unix" X11_WAIT_SECONDS=3 \
    bash "$REPO_ROOT/scripts/2_ignite.sh" >/dev/null 2>&1; then
    if grep -q '^pulseaudio --start' "$LOG_IGNITE" && \
       grep -q '^mount -o bind,ro /proc ' "$LOG_IGNITE" && \
       grep -q '^mount -o bind,ro /sys ' "$LOG_IGNITE" && \
       grep -q '^chroot ' "$LOG_IGNITE"; then
        pass "2_ignite.sh happy path verified (PulseAudio + X0 + RO /proc & /sys + chroot)"
    else
        fail "2_ignite.sh happy path missing expected mount/launch calls"
    fi
else
    fail "2_ignite.sh happy path exited non-zero"
fi

# Test 6: 3_arch_root.sh command handoff
LOG_ROOT="$LOG_DIR/root.log"
: > "$LOG_ROOT"
if PATH="$MOCK_BIN:$PATH" MOCK_UID=10234 MOCK_LOG="$LOG_ROOT" MOCK_SUDO_EXEC=1 MOCK_MOUNTED=0 \
    TERMUX_PREFIX="$FAKE_PREFIX" CHROOT_BASE="$FAKE_CHROOT_BASE" \
    bash "$REPO_ROOT/scripts/3_arch_root.sh" "echo hello-ring0" >/dev/null 2>&1; then
    if grep -q 'chroot .* /bin/bash -lc echo hello-ring0' "$LOG_ROOT"; then
        pass "3_arch_root.sh command handoff verified"
    else
        fail "3_arch_root.sh did not pass command string to chroot"
    fi
else
    fail "3_arch_root.sh exited non-zero"
fi

# Test 7: 4_gpu.sh KGSL device guard + --force handoff
rc=0
PATH="$MOCK_BIN:$PATH" MOCK_UID=10234 KGSL_DEV="$TMP_WORK/nonexistent-kgsl" \
    bash "$REPO_ROOT/scripts/4_gpu.sh" >/dev/null 2>&1 || rc=$?
if [ "$rc" -ne 0 ]; then
    pass "4_gpu.sh aborted cleanly when KGSL device is absent"
else
    fail "4_gpu.sh did not abort on missing KGSL device"
fi

STUB_DIR="$TMP_WORK/gpu_stub"
mkdir -p "$STUB_DIR"
cp scripts/4_gpu.sh scripts/5_aur.sh scripts/7_flux_tools.sh "$STUB_DIR/"
cat << 'EOF' > "$STUB_DIR/3_arch_root.sh"
#!/usr/bin/env bash
printf '%s\n' "$*" > "${STUB_CAPTURE:?}"
EOF
chmod +x "$STUB_DIR/3_arch_root.sh"

GPU_CAP="$LOG_DIR/gpu_cap.txt"
if PATH="$MOCK_BIN:$PATH" MOCK_UID=10234 STUB_CAPTURE="$GPU_CAP" \
    KGSL_DEV="$TMP_WORK/nonexistent-kgsl" \
    bash "$STUB_DIR/4_gpu.sh" --force >/dev/null 2>&1 && grep -q 'base64 -d' "$GPU_CAP"; then
    pass "4_gpu.sh --force dispatched base64 payload to 3_arch_root.sh"
else
    fail "4_gpu.sh --force handoff failed"
fi

# Test 8: 5_aur.sh OpenWrt mirror patch & trap cleanup present in decoded payload
AUR_CAP="$LOG_DIR/aur_cap.txt"
if PATH="$MOCK_BIN:$PATH" MOCK_UID=10234 STUB_CAPTURE="$AUR_CAP" \
    bash "$STUB_DIR/5_aur.sh" --skip-pamac >/dev/null 2>&1; then
    AUR_B64="$(sed -n "s/^echo '\([^']*\)'.*/\1/p" "$AUR_CAP")"
    AUR_DECODED="$(printf '%s' "$AUR_B64" | base64 -d)"
    if printf '%s' "$AUR_DECODED" | grep -q 'sources.openwrt.org' && \
       printf '%s' "$AUR_DECODED" | grep -q 'trap cleanup EXIT'; then
        pass "5_aur.sh decoded payload includes OpenWrt mirror patch and trap cleanup"
    else
        fail "5_aur.sh decoded payload missing OpenWrt patch or trap cleanup"
    fi
else
    fail "5_aur.sh handoff failed"
fi

# Test 9: 6_stop.sh reverse unmount order + Toybox losetup -j fallback to losetup -a
LOG_STOP="$LOG_DIR/stop.log"
: > "$LOG_STOP"
if PATH="$MOCK_BIN:$PATH" MOCK_UID=10234 MOCK_LOG="$LOG_STOP" MOCK_SUDO_EXEC=1 MOCK_MOUNTED=1 MOCK_TOYBOX_LOSETUP=1 \
    TERMUX_PREFIX="$FAKE_PREFIX" CHROOT_BASE="$FAKE_CHROOT_BASE" \
    bash "$REPO_ROOT/scripts/6_stop.sh" >/dev/null 2>&1; then
    if grep -q '^umount .*/tmp/.X11-unix' "$LOG_STOP" && \
       grep -q '^umount .*/proc' "$LOG_STOP" && \
       grep -q '^losetup -a' "$LOG_STOP" && \
       grep -q '^losetup -d /dev/block/loop7' "$LOG_STOP"; then
        pass "6_stop.sh reverse unmount and Toybox losetup -a fallback verified"
    else
        fail "6_stop.sh missing expected unmount or Toybox losetup detach calls"
    fi
else
    fail "6_stop.sh exited non-zero"
fi

# Test 10: 7_flux_tools.sh idempotent section-aware kwinrc + gpu-launch/chroot-app usage guards
FLUX_CAP="$LOG_DIR/flux_cap.txt"
if PATH="$MOCK_BIN:$PATH" MOCK_UID=10234 STUB_CAPTURE="$FLUX_CAP" \
    bash "$STUB_DIR/7_flux_tools.sh" --kwin-no-compositing >/dev/null 2>&1; then
    FLUX_B64="$(sed -n "s/^echo '\([^']*\)'.*/\1/p" "$FLUX_CAP")"
    SANDBOX_ROOT="$TMP_WORK/flux_sandbox"
    mkdir -p "$SANDBOX_ROOT/usr/local/bin" "$SANDBOX_ROOT/home/linuxuser/.config"
    cat << 'KWIN' > "$SANDBOX_ROOT/home/linuxuser/.config/kwinrc"
[Plugins]
Enabled=true
blurEnabled=true

[Compositing]
OpenGLIsUnsafe=false
Enabled=true
KWIN

    # Execute decoded payload rewritten to sandbox paths (replacing su - with direct HOME execution)
    FLUX_SCRIPT="$SANDBOX_ROOT/run_flux.sh"
    printf '%s' "$FLUX_B64" | base64 -d | sed \
        -e "s|/usr/local/bin|$SANDBOX_ROOT/usr/local/bin|g" \
        -e "s|su - \"\$ARCH_USER\" -c '|HOME=\"$SANDBOX_ROOT/home/linuxuser\" bash -c '|g" \
        > "$FLUX_SCRIPT"

    ENABLE_KWIN_FIX=1 ARCH_USER=linuxuser bash "$FLUX_SCRIPT" >/dev/null
    # Run a second time to verify idempotency
    ENABLE_KWIN_FIX=1 ARCH_USER=linuxuser bash "$FLUX_SCRIPT" >/dev/null

    KWIN_OUT="$SANDBOX_ROOT/home/linuxuser/.config/kwinrc"
    PLUGINS_ENABLED="$(awk '/^\[Plugins\]/{p=1;next} /^\[/{p=0} p && /^Enabled=true$/{c++} END{print c+0}' "$KWIN_OUT")"
    COMP_HEADERS="$(grep -c '^\[Compositing\]$' "$KWIN_OUT" || true)"
    COMP_DISABLED="$(awk '/^\[Compositing\]/{p=1;next} /^\[/{p=0} p && /^Enabled=false$/{c++} END{print c+0}' "$KWIN_OUT")"
    COMP_OPENGL="$(awk '/^\[Compositing\]/{p=1;next} /^\[/{p=0} p && /^OpenGLIsUnsafe=false$/{c++} END{print c+0}' "$KWIN_OUT")"

    if [ "$PLUGINS_ENABLED" -eq 1 ] && [ "$COMP_HEADERS" -eq 1 ] && [ "$COMP_DISABLED" -eq 1 ] && [ "$COMP_OPENGL" -eq 1 ]; then
        pass "7_flux_tools.sh kwinrc update is section-aware and idempotent across re-runs"
    else
        fail "7_flux_tools.sh kwinrc check failed (plugins=$PLUGINS_ENABLED headers=$COMP_HEADERS disabled=$COMP_DISABLED opengl=$COMP_OPENGL)"
    fi

    # Wrapper usage guards and behavior
    rc_gpu=0; "$SANDBOX_ROOT/usr/local/bin/gpu-launch" >/dev/null 2>&1 || rc_gpu=$?
    rc_app=0; "$SANDBOX_ROOT/usr/local/bin/chroot-app" >/dev/null 2>&1 || rc_app=$?
    GPU_ENV="$("$SANDBOX_ROOT/usr/local/bin/gpu-launch" env)"
    APP_OUT="$("$SANDBOX_ROOT/usr/local/bin/chroot-app" echo test-bin)"

    if [ "$rc_gpu" -eq 2 ] && [ "$rc_app" -eq 2 ] && \
       printf '%s' "$GPU_ENV" | grep -q '^GALLIUM_DRIVER=zink$' && \
       printf '%s' "$GPU_ENV" | grep -q '^MESA_VK_WSI_DEBUG=sw$' && \
       [ "$APP_OUT" = "test-bin --no-sandbox --disable-dev-shm-usage" ]; then
        pass "7_flux_tools.sh gpu-launch and chroot-app wrappers verified"
    else
        fail "7_flux_tools.sh wrapper behavior check failed"
    fi
else
    fail "7_flux_tools.sh handoff failed"
fi

# Test 11: scripts/setup_all.sh (unified 1 + 4 + 5 + 7 + desktop picker) & 2_ignite.sh --desktop
rc=0
PATH="$MOCK_BIN:$PATH" MOCK_UID=10234 bash "$REPO_ROOT/scripts/setup_all.sh" --desktop invalid-de >/dev/null 2>&1 || rc=$?
if [ "$rc" -eq 2 ]; then
    pass "setup_all.sh rejected invalid --desktop with exit 2"
else
    fail "setup_all.sh did not reject invalid --desktop (rc=$rc)"
fi

rc=0
PATH="$MOCK_BIN:$PATH" MOCK_UID=10234 bash "$REPO_ROOT/scripts/2_ignite.sh" --desktop invalid-de >/dev/null 2>&1 || rc=$?
if [ "$rc" -eq 2 ]; then
    pass "2_ignite.sh rejected invalid --desktop with exit 2"
else
    fail "2_ignite.sh did not reject invalid --desktop (rc=$rc)"
fi

rc=0
PATH="$MOCK_BIN:$PATH" MOCK_UID=10234 KGSL_DEV="$TMP_WORK/nonexistent-kgsl" \
    bash "$REPO_ROOT/scripts/setup_all.sh" --non-interactive --with-gpu >/dev/null 2>&1 || rc=$?
if [ "$rc" -ne 0 ]; then
    pass "setup_all.sh aborted cleanly when --with-gpu is set without KGSL device"
else
    fail "setup_all.sh did not abort on missing KGSL device"
fi

# Interactive prompt test 1: Desktop=1 (plasma), GPU=y, AUR=y, pamac=n, Flux=y, KWin=y
LOG_SETUP_ALL="$LOG_DIR/setup_all.log"
: > "$LOG_SETUP_ALL"
FAKE_TARBALL="$TMP_WORK/ArchLinuxARM-aarch64-latest.tar.gz"
touch "$FAKE_TARBALL" "$FAKE_CHROOT_BASE/arch-s23.img"
mkdir -p "$FAKE_CHROOT_BASE/arch-fs/bin" "$FAKE_CHROOT_BASE/arch-fs/etc"
cat << 'EOF' > "$FAKE_CHROOT_BASE/arch-fs/bin/bash"
#!/usr/bin/env bash
exit 0
EOF
chmod +x "$FAKE_CHROOT_BASE/arch-fs/bin/bash"

SETUP_OUT="$(printf '1\ny\ny\nn\ny\ny\n' | \
    PATH="$MOCK_BIN:$PATH" MOCK_UID=10234 MOCK_LOG="$LOG_SETUP_ALL" MOCK_SUDO_EXEC=1 MOCK_MOUNTED=0 \
    TERMUX_PREFIX="$FAKE_PREFIX" CHROOT_BASE="$FAKE_CHROOT_BASE" \
    TARBALL_PATH="$FAKE_TARBALL" SKIP_TERMUX_PKG=1 KGSL_DEV="$TMP_WORK/nonexistent-kgsl" \
    bash "$REPO_ROOT/scripts/setup_all.sh" --force-gpu 2>&1)"

if printf '%s' "$SETUP_OUT" | grep -q 'desktop: plasma' && \
   printf '%s' "$SETUP_OUT" | grep -q 'Stage 4 (KGSL Turnip Vulkan driver):.*YES' && \
   printf '%s' "$SETUP_OUT" | grep -q 'Stage 5 (AUR: fakeroot-tcp + yay-bin):.*YES (pamac-aur: NO)' && \
   printf '%s' "$SETUP_OUT" | grep -q 'Stage 7 (Flux gpu-launch + chroot-app):.*YES (kwin-no-compositing: YES)' && \
   grep -q '^mount -o bind,ro /proc ' "$LOG_SETUP_ALL" && \
   grep -q '^mount -o bind,ro /sys ' "$LOG_SETUP_ALL" && \
   grep -q 'DESKTOP_ENV=plasma INSTALL_GPU=1 INSTALL_AUR=1 INSTALL_PAMAC=0 INSTALL_FLUX=1 ENABLE_KWIN_FIX=1 chroot ' "$LOG_SETUP_ALL"; then
    pass "setup_all.sh interactive prompts (Plasma, GPU=Y, AUR=Y/no-pamac, Flux=Y/KWin=Y) verified"
else
    fail "setup_all.sh interactive prompt flow check failed"
fi

# Interactive prompt test 2: Desktop=4 (lxqt max-compat), GPU=n, AUR=n, Flux=y (no KWin prompt for non-plasma)
LOG_SETUP_LXQT="$LOG_DIR/setup_all_lxqt.log"
: > "$LOG_SETUP_LXQT"
SETUP_LXQT_OUT="$(printf '4\nn\nn\ny\n' | \
    PATH="$MOCK_BIN:$PATH" MOCK_UID=10234 MOCK_LOG="$LOG_SETUP_LXQT" MOCK_SUDO_EXEC=1 MOCK_MOUNTED=0 \
    TERMUX_PREFIX="$FAKE_PREFIX" CHROOT_BASE="$FAKE_CHROOT_BASE" \
    TARBALL_PATH="$FAKE_TARBALL" SKIP_TERMUX_PKG=1 \
    bash "$REPO_ROOT/scripts/setup_all.sh" 2>&1)"

if printf '%s' "$SETUP_LXQT_OUT" | grep -q 'desktop: lxqt' && \
   printf '%s' "$SETUP_LXQT_OUT" | grep -q 'Stage 7 (Flux gpu-launch + chroot-app):.*YES (kwin-no-compositing: NO)' && \
   grep -q 'DESKTOP_ENV=lxqt INSTALL_GPU=0 INSTALL_AUR=0 INSTALL_PAMAC=0 INSTALL_FLUX=1 ENABLE_KWIN_FIX=0 chroot ' "$LOG_SETUP_LXQT"; then
    pass "setup_all.sh interactive LXQt selection verified (skips KWin prompt cleanly)"
else
    fail "setup_all.sh interactive LXQt selection check failed"
fi

# Test 2_ignite.sh --desktop xfce override propagation
LOG_IGNITE_XFCE="$LOG_DIR/ignite_xfce.log"
: > "$LOG_IGNITE_XFCE"
rm -f "$FAKE_PREFIX/tmp/.X11-unix/X0"
if PATH="$MOCK_BIN:$PATH" MOCK_UID=10234 MOCK_LOG="$LOG_IGNITE_XFCE" MOCK_CREATE_X0=1 MOCK_SUDO_EXEC=1 MOCK_MOUNTED=0 \
    TERMUX_PREFIX="$FAKE_PREFIX" CHROOT_BASE="$FAKE_CHROOT_BASE" \
    X11_SOCKET_DIR="$FAKE_PREFIX/tmp/.X11-unix" X11_WAIT_SECONDS=3 \
    bash "$REPO_ROOT/scripts/2_ignite.sh" --desktop xfce >/dev/null 2>&1 && \
   grep -q 'DESKTOP_OVERRIDE=xfce chroot ' "$LOG_IGNITE_XFCE"; then
    pass "2_ignite.sh --desktop xfce override propagated to chroot"
else
    fail "2_ignite.sh --desktop xfce override check failed"
fi

echo "=== Gate 2 Summary: PASS=$PASS FAIL=$FAIL ==="
[ "$FAIL" -eq 0 ]
