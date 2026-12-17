#!/usr/bin/env bash
# Gate 1: Static Analysis, Syntax, Embedded Heredoc Validation & Architectural Invariants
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

TARGET_SCRIPTS=(
    "install.sh"
    "scripts/1.sh"
    "scripts/2_ignite.sh"
    "scripts/3_arch_root.sh"
    "scripts/4_gpu.sh"
    "scripts/5_aur.sh"
    "scripts/6_stop.sh"
    "scripts/7_flux_tools.sh"
    "scripts/setup_all.sh"
)

TEST_SCRIPTS=(
    "tests/test_static.sh"
    "tests/test_behavioral.sh"
    "tests/test_chroot_smoke.sh"
)

echo "=== Gate 1: Static Analysis & Architectural Invariant Audit ==="

# 1. Presence, executable bits, LF line endings, Termux shebang, bash -n
for f in "${TARGET_SCRIPTS[@]}"; do
    if [ ! -f "$f" ]; then
        fail "Missing required script: $f"
        continue
    fi
    if [ ! -x "$f" ]; then
        fail "Script is not executable (+x): $f"
    else
        pass "Executable bit set: $f"
    fi
    if grep -q $'\r' "$f"; then
        fail "CRLF line endings detected in: $f"
    else
        pass "LF line endings clean: $f"
    fi
    first_line="$(head -n1 "$f")"
    if [ "$first_line" != "#!/data/data/com.termux/files/usr/bin/bash" ]; then
        fail "Unexpected shebang in $f: $first_line"
    else
        pass "Termux bash shebang verified: $f"
    fi
    if bash -n "$f"; then
        pass "bash -n syntax valid: $f"
    else
        fail "bash -n syntax error in: $f"
    fi
done

for f in "${TEST_SCRIPTS[@]}"; do
    if bash -n "$f"; then
        pass "bash -n syntax valid: $f"
    else
        fail "bash -n syntax error in: $f"
    fi
done

# 2. Extract and syntax-check embedded heredoc payloads (ROOT_EOF, CHROOT_EOF, INNER, GPULAUNCH, NOSANDBOX)
echo "--- Checking embedded heredoc shell payloads ---"
if python3 - << 'PYEOF'
import pathlib, re, subprocess, sys, tempfile

files = [
    "scripts/1.sh",
    "scripts/2_ignite.sh",
    "scripts/3_arch_root.sh",
    "scripts/4_gpu.sh",
    "scripts/5_aur.sh",
    "scripts/6_stop.sh",
    "scripts/7_flux_tools.sh",
    "scripts/setup_all.sh",
]
markers = {"ROOT_EOF", "CHROOT_EOF", "INNER", "GPULAUNCH", "NOSANDBOX"}
checked = 0
errors = 0

for path_str in files:
    lines = pathlib.Path(path_str).read_text(encoding="utf-8").splitlines()
    i = 0
    while i < len(lines):
        m = re.search(r"<<\s*['\"]?([A-Z0-9_]+)['\"]?", lines[i])
        if m and m.group(1) in markers:
            marker = m.group(1)
            start = i + 1
            end = start
            while end < len(lines) and lines[end].strip() != marker:
                end += 1
            if end >= len(lines):
                print(f"Unterminated heredoc {marker} in {path_str}", file=sys.stderr)
                errors += 1
                break
            body = "\n".join(lines[start:end]) + "\n"
            with tempfile.NamedTemporaryFile("w", suffix=".sh", delete=False) as tf:
                tf.write(body)
                tmp_name = tf.name
            res = subprocess.run(["bash", "-n", tmp_name], capture_output=True, text=True)
            pathlib.Path(tmp_name).unlink(missing_ok=True)
            checked += 1
            if res.returncode != 0:
                print(f"Heredoc {marker} in {path_str} failed bash -n:\n{res.stderr}", file=sys.stderr)
                errors += 1
            else:
                print(f"[PASS] Embedded heredoc {marker} in {path_str} passed bash -n")
        i += 1

if checked == 0 or errors > 0:
    sys.exit(1)
print(f"Verified {checked} embedded heredoc payloads.")
PYEOF
then
    pass "All embedded heredoc payloads passed bash -n"
else
    fail "One or more embedded heredoc payloads failed bash -n"
fi

# 3. ShellCheck
if command -v shellcheck >/dev/null 2>&1; then
    if shellcheck -x -S warning "${TARGET_SCRIPTS[@]}" "${TEST_SCRIPTS[@]}"; then
        pass "ShellCheck (-S warning) clean across all scripts and tests"
    else
        fail "ShellCheck reported warnings or errors"
    fi
else
    fail "shellcheck is not installed"
fi

# 4. README.md script sync check
for s in scripts/1.sh scripts/2_ignite.sh scripts/3_arch_root.sh scripts/4_gpu.sh scripts/5_aur.sh scripts/6_stop.sh scripts/7_flux_tools.sh scripts/setup_all.sh; do
    if grep -q "$s" README.md; then
        pass "README.md documents $s"
    else
        fail "README.md missing reference to $s"
    fi
done

# 5. Architectural Invariants & Regression Guards (S23 Ultra KernelSU)
if grep -rnE 'pkg[[:space:]]+install.*(\btsu\b.*\bsudo\b|\bsudo\b.*\btsu\b)' install.sh scripts/; then
    fail "REGRESSION: pkg install combines conflicting Termux packages tsu and sudo"
else
    pass "Invariant: zero conflicting Termux tsu+sudo pkg installs"
fi

if grep -rn "scaling_governor" install.sh scripts/; then
    fail "REGRESSION: scaling_governor write found (Samsung RKP hard-reboot hazard)"
else
    pass "Invariant: zero scaling_governor writes"
fi

if grep -rnE "mount[[:space:]]+-o[[:space:]]+[^[:space:]]*loop" install.sh scripts/; then
    fail "REGRESSION: mount -o loop found (Android Toybox incompatibility)"
else
    pass "Invariant: zero mount -o loop calls (manual losetup enforced)"
fi

if grep -rn "/data/data/com.termux/files/usr/var/lib/mld-native" install.sh scripts/; then
    fail "REGRESSION: legacy Termux-internal mld-native path found"
else
    pass "Invariant: persistent /data/local/mld-native path enforced"
fi

if grep -q "set -euo pipefail" install.sh; then
    pass "Invariant: install.sh sets pipefail (tee cannot mask stage exit codes)"
else
    fail "REGRESSION: install.sh missing set -euo pipefail"
fi

if grep -q 'sed -i "/\^Enabled=/d"' scripts/7_flux_tools.sh scripts/setup_all.sh; then
    fail "REGRESSION: destructive global sed /Enabled=/d found in 7_flux_tools.sh"
else
    pass "Invariant: 7_flux_tools.sh uses section-aware kwinrc update"
fi

if grep -q 'pkill -9 -f' scripts/6_stop.sh; then
    fail "REGRESSION: overbroad host-wide pkill -9 -f found in 6_stop.sh"
else
    pass "Invariant: 6_stop.sh uses chroot-scoped /proc/*/root process termination"
fi

for f in scripts/1.sh scripts/2_ignite.sh scripts/3_arch_root.sh scripts/6_stop.sh scripts/setup_all.sh; do
    if grep -q 'sudo env -u LD_PRELOAD' "$f"; then
        pass "Invariant: LD_PRELOAD cleared on sudo boundary in $f"
    else
        fail "REGRESSION: sudo call missing env -u LD_PRELOAD in $f"
    fi
done

for f in scripts/1.sh scripts/2_ignite.sh scripts/3_arch_root.sh scripts/setup_all.sh; do
    if grep -q 'mount -o bind,ro /proc' "$f" && grep -q 'mount -o bind,ro /sys' "$f"; then
        pass "Invariant: RO /proc and /sys bind mounts enforced in $f"
    else
        fail "REGRESSION: missing RO /proc or /sys bind mount in $f"
    fi
done

echo "=== Gate 1 Summary: PASS=$PASS FAIL=$FAIL ==="
[ "$FAIL" -eq 0 ]
