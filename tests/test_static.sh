#!/usr/bin/env bash
# Gate 1: Static Analysis, Syntax, Embedded Heredoc Validation & Architectural Invariants for udm.sh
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

TEST_SCRIPTS=(
    "tests/test_static.sh"
    "tests/test_behavioral.sh"
    "tests/test_chroot_smoke.sh"
)

echo "=== Gate 1: Static Analysis & Architectural Invariant Audit (udm.sh) ==="

# 1. Core file presence, executable bit, LF endings, Termux shebang, bash -n
for doc in README.md CHANGELOG.md LICENSE docs/TROUBLESHOOTING.md; do
    if [ -f "$doc" ]; then
        pass "Repository doc present: $doc"
    else
        fail "Missing repository doc: $doc"
    fi
done

if [ ! -f udm.sh ]; then
    fail "Missing udm.sh"
else
    if [ -x udm.sh ]; then
        pass "Executable bit set: udm.sh"
    else
        fail "udm.sh is not executable (+x)"
    fi
    if grep -q $'\r' udm.sh; then
        fail "CRLF line endings detected in udm.sh"
    else
        pass "LF line endings clean: udm.sh"
    fi
    first_line="$(head -n1 udm.sh)"
    if [ "$first_line" = "#!/data/data/com.termux/files/usr/bin/bash" ]; then
        pass "Termux bash shebang verified: udm.sh"
    else
        fail "Unexpected shebang in udm.sh: $first_line"
    fi
    if bash -n udm.sh; then
        pass "bash -n syntax valid: udm.sh"
    else
        fail "bash -n syntax error in udm.sh"
    fi
fi

for f in "${TEST_SCRIPTS[@]}"; do
    if bash -n "$f"; then
        pass "bash -n syntax valid: $f"
    else
        fail "bash -n syntax error in: $f"
    fi
done

# 2. Extract and syntax-check all 8 embedded heredoc payloads inside udm.sh
echo "--- Checking embedded heredoc payloads in udm.sh ---"
if python3 - << 'PYEOF'
import pathlib, re, subprocess, sys, tempfile

markers = {"LIB_EOF", "START_EOF", "ROOTSH_EOF", "BASE_EOF", "SESS_EOF", "GPULAUNCH", "NOSANDBOX", "AUR_EOF"}
lines = pathlib.Path("udm.sh").read_text(encoding="utf-8").splitlines()
found = set()
errors = 0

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
            print(f"Unterminated heredoc {marker} in udm.sh", file=sys.stderr)
            errors += 1
            break
        body = "\n".join(lines[start:end]) + "\n"
        with tempfile.NamedTemporaryFile("w", suffix=".sh", delete=False) as tf:
            tf.write(body)
            tmp_name = tf.name
        res = subprocess.run(["bash", "-n", tmp_name], capture_output=True, text=True)
        pathlib.Path(tmp_name).unlink(missing_ok=True)
        found.add(marker)
        if res.returncode != 0:
            print(f"Heredoc {marker} failed bash -n:\n{res.stderr}", file=sys.stderr)
            errors += 1
        else:
            print(f"[PASS] Embedded heredoc {marker} passed bash -n")
    i += 1

missing = markers - found
if missing:
    print(f"Missing expected heredocs: {sorted(missing)}", file=sys.stderr)
    errors += 1
if errors > 0:
    sys.exit(1)
print(f"Verified all {len(found)} embedded heredoc payloads.")
PYEOF
then
    pass "All 8 embedded heredoc payloads in udm.sh passed bash -n"
else
    fail "One or more embedded heredoc payloads failed bash -n"
fi

# 3. ShellCheck
if command -v shellcheck >/dev/null 2>&1; then
    if shellcheck -x -S warning udm.sh "${TEST_SCRIPTS[@]}"; then
        pass "ShellCheck (-S warning) clean across udm.sh and tests"
    else
        fail "ShellCheck reported warnings or errors"
    fi
else
    fail "shellcheck is not installed"
fi

# 4. S23 Ultra / KernelSU / Termux Architectural Invariants
if grep -rn "scaling_governor" udm.sh; then
    fail "REGRESSION: scaling_governor write found (Samsung RKP hard-reboot hazard)"
else
    pass "Invariant: zero scaling_governor writes"
fi

if grep -rnE "mount[[:space:]]+-o[[:space:]]+[^[:space:]]*loop" udm.sh; then
    fail "REGRESSION: mount -o loop found (Android Toybox incompatibility)"
else
    pass "Invariant: zero mount -o loop calls (manual losetup enforced)"
fi

if grep -rn "/data/data/com.termux/files/usr/var/lib/mld-native" udm.sh; then
    fail "REGRESSION: legacy Termux-internal mld-native path found"
else
    pass "Invariant: persistent /data/local/mld-native path enforced"
fi

if grep -rnE '(pkg|apt-get)[[:space:]]+.*install.*(\btsu\b.*\bsudo\b|\bsudo\b.*\btsu\b)' udm.sh; then
    fail "REGRESSION: combined tsu + sudo install found (Termux Conflicts: tsu)"
else
    pass "Invariant: zero conflicting Termux tsu+sudo installs"
fi

if grep -q 'dpkg -s sudo' udm.sh && grep -q 'dpkg -s tsu' udm.sh; then
    pass "Invariant: dpkg sudo/tsu conflict guard present"
else
    fail "REGRESSION: missing dpkg sudo/tsu guard in udm.sh"
fi

if grep -q 'sudo env -u LD_PRELOAD' udm.sh; then
    pass "Invariant: LD_PRELOAD cleared on sudo boundary"
else
    fail "REGRESSION: missing env -u LD_PRELOAD on sudo boundary"
fi

if grep -rn "mount --bind" udm.sh; then
    fail "REGRESSION: GNU mount --bind found (use Toybox-safe mount -o bind)"
else
    pass "Invariant: Toybox-safe mount -o bind enforced"
fi

if grep -q 'mount -o rprivate none' udm.sh; then
    pass "Invariant: Toybox 2-arg rprivate fallback present (avoids /etc/fstab error)"
else
    fail "REGRESSION: missing Toybox 2-arg rprivate fallback in udm.sh"
fi

if grep -q 'mount -o bind,ro /sys' udm.sh; then
    pass "Invariant: RO /sys bind mount fallback enforced"
else
    fail "REGRESSION: missing RO /sys bind mount fallback"
fi

if grep -q 'sed -i "/\^Enabled=/d"' udm.sh; then
    fail "REGRESSION: destructive global sed /Enabled=/d found in udm.sh"
else
    pass "Invariant: section-aware awk kwinrc update enforced"
fi

for de in plasma xfce mate lxqt lxde enlightenment openbox; do
    if grep -q "${de})" udm.sh; then
        pass "Desktop profile present in udm.sh: $de"
    else
        fail "Missing desktop profile in udm.sh: $de"
    fi
done

echo "=== Gate 1 Summary: PASS=$PASS FAIL=$FAIL ==="
[ "$FAIL" -eq 0 ]
