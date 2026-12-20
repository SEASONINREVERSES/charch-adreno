#!/usr/bin/env bash
# Gate 2: Isolated Mock-PATH Behavioral & Regression Test Harness for unified udm.sh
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
FAKE_BASE="$TMP_WORK/mld-native"
export MOCK_BIN_DIR="$MOCK_BIN"
mkdir -p "$MOCK_BIN" "$LOG_DIR" "$FAKE_HOME" "$FAKE_PREFIX/bin" "$FAKE_PREFIX/tmp/.X11-unix" "$FAKE_BASE/arch-fs"

# Reusable mock executables
cat << 'EOF' > "$MOCK_BIN/id"
#!/usr/bin/env bash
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
if [ "${1:-}" = "id" ] && [ "${2:-}" = "-u" ]; then
    echo 0
    exit 0
fi
if [ "${1:-}" = "/system/bin/pm" ]; then
    echo "package:/data/app/com.termux.x11.apk"
    exit 0
fi
if [ "${MOCK_SUDO_EXEC:-0}" -eq 1 ]; then
    shift_args=()
    while [ $# -gt 0 ]; do
        case "$1" in
            env) shift ;;
            -u) shift 2 ;;
            *=*) export "${1?}"; shift ;;
            *) shift_args+=("$1"); shift ;;
        esac
    done
    exec "${shift_args[@]}"
fi
exit 0
EOF

for tool in curl bsdtar mke2fs e2fsck losetup truncate gzip md5sum sha256sum pulseaudio pkill killall am pactl; do
    cat << EOF > "$MOCK_BIN/$tool"
#!/usr/bin/env bash
echo "$tool \$*" >> "\${MOCK_LOG:-/dev/null}"
exit 0
EOF
done

cat << 'EOF' > "$MOCK_BIN/losetup"
#!/usr/bin/env bash
echo "losetup $*" >> "${MOCK_LOG:-/dev/null}"
case "${1:-}" in
    -f) echo "/dev/block/loop7"; exit 0 ;;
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
    -d) exit 0 ;;
esac
exit 0
EOF

chmod +x "$MOCK_BIN"/*

echo "=== Gate 2: Behavioral & Regression Tests (udm.sh) ==="

# Test 1: UID=0 root guard on normal user_phase invocation
if PATH="$MOCK_BIN:$PATH" MOCK_UID=0 HOME="$FAKE_HOME" bash "$REPO_ROOT/udm.sh" --non-interactive >/dev/null 2>&1; then
    fail "udm.sh failed to abort when UID=0 in user phase"
else
    pass "udm.sh aborted cleanly when UID=0 in user phase"
fi

# Test 2: --help returns 0; unknown flag and unknown --de return 2
if PATH="$MOCK_BIN:$PATH" MOCK_UID=10234 HOME="$FAKE_HOME" bash "$REPO_ROOT/udm.sh" --help >/dev/null 2>&1; then
    pass "udm.sh --help exited 0"
else
    fail "udm.sh --help failed"
fi

rc=0
PATH="$MOCK_BIN:$PATH" MOCK_UID=10234 HOME="$FAKE_HOME" bash "$REPO_ROOT/udm.sh" --bogus-flag >/dev/null 2>&1 || rc=$?
if [ "$rc" -eq 2 ]; then
    pass "udm.sh rejected unknown flag with exit 2"
else
    fail "udm.sh unknown flag returned $rc (expected 2)"
fi

rc=0
PATH="$MOCK_BIN:$PATH" MOCK_UID=10234 HOME="$FAKE_HOME" bash "$REPO_ROOT/udm.sh" --de invalid-de >/dev/null 2>&1 || rc=$?
if [ "$rc" -eq 2 ]; then
    pass "udm.sh rejected invalid --de with exit 2"
else
    fail "udm.sh invalid --de returned $rc (expected 2)"
fi

# Test 3: Custom UDM_DIR rejected in normal mode
if PATH="$MOCK_BIN:$PATH" MOCK_UID=10234 HOME="$FAKE_HOME" UDM_DIR="$TMP_WORK/wrong_dir" bash "$REPO_ROOT/udm.sh" --help >/dev/null 2>&1; then
    fail "udm.sh failed to reject custom UDM_DIR"
else
    pass "udm.sh rejected custom UDM_DIR cleanly"
fi

# Test 4: Interactive user_phase with Plasma + GPU=y + AUR=y + Flux=y + KWin=y generates valid launchers and hands off to sudo --root
LOG_INT="$LOG_DIR/interactive.log"
: > "$LOG_INT"
INT_OUT="$(printf '1\ny\ny\ny\ny\n' | \
    PATH="$MOCK_BIN:$PATH" MOCK_UID=10234 MOCK_LOG="$LOG_INT" HOME="$FAKE_HOME" \
    TERMUX_PREFIX="$FAKE_PREFIX" UDM_BASE="$FAKE_BASE" UDM_SKIP_APT=1 UDM_FORCE_PROMPT=1 \
    UDM_PASS="TestPass12345678" \
    bash "$REPO_ROOT/udm.sh" 2>&1)"

if printf '%s' "$INT_OUT" | grep -q 'Selected plan: DE=plasma | GPU=1 | AUR=1 | FLUX=1 | KWIN_FIX=1' && \
   [ -x "$FAKE_PREFIX/bin/udm-start" ] && \
   [ -x "$FAKE_PREFIX/bin/udm-root" ] && \
   [ -f "$FAKE_HOME/.udm/lib.sh" ] && \
   [ "$(stat -c %a "$FAKE_HOME/.udm/linuxuser.pass")" = "600" ] && \
   grep -q 'sudo env -u LD_PRELOAD .* UDM_DE=plasma UDM_GPU=1 UDM_AUR=1 UDM_FLUX=1 UDM_KWIN_FIX=1 .* --root' "$LOG_INT"; then
    pass "udm.sh interactive Plasma flow generated launchers, 0600 password, and sudo --root handoff"
else
    fail "udm.sh interactive Plasma flow check failed"
fi

# Test 5: Generated launchers pass ShellCheck (-S warning)
if command -v shellcheck >/dev/null 2>&1; then
    if shellcheck -x -S warning "$FAKE_PREFIX/bin/udm-start" "$FAKE_PREFIX/bin/udm-root"; then
        pass "Generated udm-start and udm-root passed ShellCheck (-S warning)"
    else
        fail "Generated launchers failed ShellCheck"
    fi
fi

# Test 6: Interactive LXDE selection (option 5) skips KWin prompt cleanly
LOG_LXDE="$LOG_DIR/lxde.log"
: > "$LOG_LXDE"
LXDE_OUT="$(printf '5\nn\nn\ny\n' | \
    PATH="$MOCK_BIN:$PATH" MOCK_UID=10234 MOCK_LOG="$LOG_LXDE" HOME="$FAKE_HOME" \
    TERMUX_PREFIX="$FAKE_PREFIX" UDM_BASE="$FAKE_BASE" UDM_SKIP_APT=1 UDM_FORCE_PROMPT=1 \
    bash "$REPO_ROOT/udm.sh" 2>&1)"

if printf '%s' "$LXDE_OUT" | grep -q 'Selected plan: DE=lxde | GPU=0 | AUR=0 | FLUX=1 | KWIN_FIX=0' && \
   grep -q 'UDM_DE=lxde UDM_GPU=0 UDM_AUR=0 UDM_FLUX=1 UDM_KWIN_FIX=0' "$LOG_LXDE"; then
    pass "udm.sh interactive LXDE selection verified (skips KWin prompt)"
else
    fail "udm.sh interactive LXDE selection failed"
fi

# Test 7: Generated lib.sh Toybox losetup -a fallback
LOG_LOOP="$LOG_DIR/loop.log"
: > "$LOG_LOOP"
FOUND_LOOP="$(PATH="$MOCK_BIN:$PATH" MOCK_LOG="$LOG_LOOP" MOCK_TOYBOX_LOSETUP=1 \
    UDM_BASE="$FAKE_BASE" IMAGE_FILE="$FAKE_BASE/arch-s23.img" \
    bash -c '. "'"$FAKE_HOME/.udm/lib.sh"'"; udm_find_loops')"
if [ "$FOUND_LOOP" = "/dev/block/loop7" ] && grep -q '^losetup -a' "$LOG_LOOP"; then
    pass "Generated lib.sh udm_find_loops fell back to losetup -a on Toybox"
else
    fail "Generated lib.sh udm_find_loops Toybox fallback failed (got: $FOUND_LOOP)"
fi

# Test 8: stage_flux() wrappers (gpu-launch + chroot-app) and idempotent section-aware kwinrc update
SANDBOX_CHROOT="$TMP_WORK/flux_chroot"
mkdir -p "$SANDBOX_CHROOT/usr/local/bin" "$SANDBOX_CHROOT/home/linuxuser/.config"
cat << 'KWIN' > "$SANDBOX_CHROOT/home/linuxuser/.config/kwinrc"
[Plugins]
Enabled=true
blurEnabled=true

[Compositing]
OpenGLIsUnsafe=false
Enabled=true
KWIN

# Run stage_flux logic extracted cleanly via bash by sourcing udm.sh functions? Instead extract GPULAUNCH, NOSANDBOX, and awk block directly
python3 - << PYEOF
import pathlib, re
text = pathlib.Path("$REPO_ROOT/udm.sh").read_text(encoding="utf-8")
def extract(marker):
    m = re.search(rf"<<\s*'{marker}'\n(.*?)\n{marker}\n", text, re.S)
    assert m, f"missing {marker}"
    return m.group(1) + "\n"

out_dir = pathlib.Path("$SANDBOX_CHROOT/usr/local/bin")
for fname, marker in [("gpu-launch", "GPULAUNCH"), ("chroot-app", "NOSANDBOX")]:
    p = out_dir / fname
    p.write_text(extract(marker), encoding="utf-8")
    p.chmod(0o755)
PYEOF

# Verify wrapper usage guards and outputs
rc_gpu=0; "$SANDBOX_CHROOT/usr/local/bin/gpu-launch" >/dev/null 2>&1 || rc_gpu=$?
rc_app=0; "$SANDBOX_CHROOT/usr/local/bin/chroot-app" >/dev/null 2>&1 || rc_app=$?
GPU_ENV="$("$SANDBOX_CHROOT/usr/local/bin/gpu-launch" env)"
APP_OUT="$("$SANDBOX_CHROOT/usr/local/bin/chroot-app" echo test-bin)"

if [ "$rc_gpu" -eq 2 ] && [ "$rc_app" -eq 2 ] && \
   printf '%s' "$GPU_ENV" | grep -q '^GALLIUM_DRIVER=zink$' && \
   printf '%s' "$GPU_ENV" | grep -q '^MESA_VK_WSI_DEBUG=sw$' && \
   [ "$APP_OUT" = "test-bin --no-sandbox --disable-dev-shm-usage" ]; then
    pass "Flux wrappers gpu-launch and chroot-app verified"
else
    fail "Flux wrappers verification failed"
fi

# Run the exact kwinrc awk updater twice and verify section awareness + idempotency
KWIN_FILE="$SANDBOX_CHROOT/home/linuxuser/.config/kwinrc"
for _ in 1 2; do
    TMP_RC="$(mktemp)"
    awk '
        BEGIN { in_comp = 0; found_comp = 0; wrote_enabled = 0 }
        /^\[Compositing\]$/ { in_comp = 1; found_comp = 1; print; next }
        /^\[.*\]$/ {
            if (in_comp && !wrote_enabled) { print "Enabled=false"; wrote_enabled = 1 }
            in_comp = 0; print; next
        }
        in_comp && /^Enabled=/ {
            if (!wrote_enabled) { print "Enabled=false"; wrote_enabled = 1 }
            next
        }
        { print }
        END {
            if (in_comp && !wrote_enabled) { print "Enabled=false" }
            else if (!found_comp) { if (NR > 0) print ""; print "[Compositing]"; print "Enabled=false" }
        }
    ' "$KWIN_FILE" > "$TMP_RC"
    mv "$TMP_RC" "$KWIN_FILE"
done

PLUGINS_ENABLED="$(awk '/^\[Plugins\]/{p=1;next} /^\[/{p=0} p && /^Enabled=true$/{c++} END{print c+0}' "$KWIN_FILE")"
COMP_HEADERS="$(grep -c '^\[Compositing\]$' "$KWIN_FILE" || true)"
COMP_DISABLED="$(awk '/^\[Compositing\]/{p=1;next} /^\[/{p=0} p && /^Enabled=false$/{c++} END{print c+0}' "$KWIN_FILE")"
COMP_OPENGL="$(awk '/^\[Compositing\]/{p=1;next} /^\[/{p=0} p && /^OpenGLIsUnsafe=false$/{c++} END{print c+0}' "$KWIN_FILE")"

if [ "$PLUGINS_ENABLED" -eq 1 ] && [ "$COMP_HEADERS" -eq 1 ] && [ "$COMP_DISABLED" -eq 1 ] && [ "$COMP_OPENGL" -eq 1 ]; then
    pass "kwinrc section-aware awk update is idempotent across re-runs"
else
    fail "kwinrc check failed (plugins=$PLUGINS_ENABLED headers=$COMP_HEADERS disabled=$COMP_DISABLED opengl=$COMP_OPENGL)"
fi

# Test 9: udm-start rejects UID=0
if PATH="$MOCK_BIN:$PATH" MOCK_UID=0 HOME="$FAKE_HOME" bash "$FAKE_PREFIX/bin/udm-start" >/dev/null 2>&1; then
    fail "Generated udm-start failed to abort when UID=0"
else
    pass "Generated udm-start aborted cleanly when UID=0"
fi

# Test 10: --fresh flag propagates UDM_FRESH=1 to sudo --root handoff
LOG_FRESH="$LOG_DIR/fresh.log"
: > "$LOG_FRESH"
if PATH="$MOCK_BIN:$PATH" MOCK_UID=10234 MOCK_LOG="$LOG_FRESH" HOME="$FAKE_HOME" \
    TERMUX_PREFIX="$FAKE_PREFIX" UDM_BASE="$FAKE_BASE" UDM_SKIP_APT=1 \
    bash "$REPO_ROOT/udm.sh" --de lxqt --fresh --non-interactive >/dev/null 2>&1 && \
   grep -q 'UDM_DE=lxqt .* UDM_FRESH=1 ' "$LOG_FRESH"; then
    pass "udm.sh --fresh flag propagated UDM_FRESH=1 to root phase"
else
    fail "udm.sh --fresh flag propagation failed"
fi

echo "=== Gate 2 Summary: PASS=$PASS FAIL=$FAIL ==="
[ "$FAIL" -eq 0 ]
