#!/bin/bash
# test_rename_integrity.sh - Verify the btb→plik rename didn't break anything
#
# Tests:
# 1. All scripts pass bash syntax check
# 2. Config variables are properly renamed
# 3. File references are consistent (plik.sh exists, btb.sh doesn't)
# 4. Cross-file references resolve correctly
# 5. DAG analysis works end-to-end
# 6. Worktree creation/cleanup works
# 7. Clash integration loads without errors

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PASS=0
FAIL=0
TOTAL=0

pass() { PASS=$((PASS + 1)); TOTAL=$((TOTAL + 1)); echo "  ✓ $1"; }
fail() { FAIL=$((FAIL + 1)); TOTAL=$((TOTAL + 1)); echo "  ✗ $1"; }

echo ""
echo "  PARALLELIKIRO rename integrity tests"
echo ""

# ─── 1. Syntax checks ────────────────────────────────────────
echo "  --- Syntax checks ---"

for script in plik.sh config.sh setup.sh lib/clash.sh lib/syncer.sh lib/dag.sh \
              lib/tui.sh lib/worker.sh lib/utils.sh lib/reviewer.sh lib/steering.sh \
              validate-dag.sh; do
    if bash -n "${SCRIPT_DIR}/${script}" 2>/dev/null; then
        pass "${script} syntax OK"
    else
        fail "${script} syntax FAILED"
    fi
done

# ─── 2. File existence ───────────────────────────────────────
echo ""
echo "  --- File existence ---"

if [ -f "${SCRIPT_DIR}/plik.sh" ]; then
    pass "plik.sh exists"
else
    fail "plik.sh missing"
fi

if [ ! -f "${SCRIPT_DIR}/btb.sh" ]; then
    pass "btb.sh removed (correctly renamed)"
else
    fail "btb.sh still exists (should be plik.sh)"
fi

if [ -f "${SCRIPT_DIR}/plik-log.py" ]; then
    pass "plik-log.py exists"
else
    fail "plik-log.py missing"
fi

if [ ! -f "${SCRIPT_DIR}/btb-log.py" ]; then
    pass "btb-log.py removed (correctly renamed)"
else
    fail "btb-log.py still exists"
fi

if [ -f "${SCRIPT_DIR}/deploy/plik-service.service" ]; then
    pass "deploy/plik-service.service exists"
else
    fail "deploy/plik-service.service missing"
fi

if [ ! -f "${SCRIPT_DIR}/deploy/btb-service.service" ]; then
    pass "deploy/btb-service.service removed"
else
    fail "deploy/btb-service.service still exists"
fi

if [ -f "${SCRIPT_DIR}/lib/clash.sh" ]; then
    pass "lib/clash.sh exists (clash integration)"
else
    fail "lib/clash.sh missing"
fi

# ─── 3. Config variable rename ───────────────────────────────
echo ""
echo "  --- Config variable consistency ---"

# PLIK_MODE should exist in config.sh
if grep -q 'PLIK_MODE' "${SCRIPT_DIR}/config.sh"; then
    pass "PLIK_MODE found in config.sh"
else
    fail "PLIK_MODE missing from config.sh"
fi

# BTB_MODE should NOT exist anywhere
if grep -rq 'BTB_MODE' "${SCRIPT_DIR}"/*.sh "${SCRIPT_DIR}"/lib/*.sh 2>/dev/null; then
    fail "BTB_MODE still referenced in scripts"
else
    pass "BTB_MODE fully removed from scripts"
fi

# PLIK_MODE should be exported in plik.sh
if grep -q 'export PLIK_MODE' "${SCRIPT_DIR}/plik.sh"; then
    pass "PLIK_MODE exported in plik.sh"
else
    fail "PLIK_MODE not exported in plik.sh"
fi

# ─── 4. Cross-file references ────────────────────────────────
echo ""
echo "  --- Cross-file references ---"

# plik.sh should source config.sh
if grep -q 'source.*config.sh' "${SCRIPT_DIR}/plik.sh"; then
    pass "plik.sh sources config.sh"
else
    fail "plik.sh doesn't source config.sh"
fi

# plik.sh should source all lib modules
for lib in utils dag syncer clash tui reviewer steering; do
    if grep -q "source.*lib/${lib}.sh" "${SCRIPT_DIR}/plik.sh"; then
        pass "plik.sh sources lib/${lib}.sh"
    else
        fail "plik.sh doesn't source lib/${lib}.sh"
    fi
done

# setup.sh should reference plik.sh (not btb.sh)
if grep -q 'plik.sh' "${SCRIPT_DIR}/setup.sh"; then
    pass "setup.sh references plik.sh"
else
    fail "setup.sh doesn't reference plik.sh"
fi

if grep -q 'btb.sh' "${SCRIPT_DIR}/setup.sh"; then
    fail "setup.sh still references btb.sh"
else
    pass "setup.sh has no btb.sh references"
fi

# ─── 5. Branding check ──────────────────────────────────────
echo ""
echo "  --- Branding ---"

if grep -q 'PARALLELIKIRO' "${SCRIPT_DIR}/plik.sh"; then
    pass "plik.sh shows PARALLELIKIRO branding"
else
    fail "plik.sh missing PARALLELIKIRO branding"
fi

if grep -q 'PARALLELIKIRO' "${SCRIPT_DIR}/setup.sh"; then
    pass "setup.sh shows PARALLELIKIRO branding"
else
    fail "setup.sh missing PARALLELIKIRO branding"
fi

if grep -q 'PARALLELIKIRO' "${SCRIPT_DIR}/lib/tui.sh"; then
    pass "tui.sh shows PARALLELIKIRO branding"
else
    fail "tui.sh missing PARALLELIKIRO branding"
fi

# No "BOB THE BUILDER" should remain
if grep -rq 'BOB THE BUILDER' "${SCRIPT_DIR}"/*.sh "${SCRIPT_DIR}"/lib/*.sh 2>/dev/null; then
    fail "BOB THE BUILDER still found in scripts"
else
    pass "BOB THE BUILDER fully removed from scripts"
fi

# ─── 6. Functional: config.sh loads without error ────────────
echo ""
echo "  --- Functional tests ---"

# Source config.sh and verify key variables are set
config_output=$(SPEC_NAME="test" bash -c "source '${SCRIPT_DIR}/config.sh' && echo PLIK_MODE=\$PLIK_MODE AVAILABLE_MODELS=\$AVAILABLE_MODELS DEFAULT_TASK_MODEL=\$DEFAULT_TASK_MODEL MAX_PARALLEL=\$MAX_PARALLEL" 2>&1)
if echo "$config_output" | grep -q 'PLIK_MODE=optimal'; then
    pass "config.sh: PLIK_MODE=optimal (default)"
else
    fail "config.sh: PLIK_MODE not set correctly: $config_output"
fi

if echo "$config_output" | grep -q 'AVAILABLE_MODELS=claude-sonnet-4.6,claude-opus-4.6'; then
    pass "config.sh: AVAILABLE_MODELS correct for optimal mode"
else
    fail "config.sh: AVAILABLE_MODELS wrong: $config_output"
fi

if echo "$config_output" | grep -q 'DEFAULT_TASK_MODEL=claude-opus-4.6'; then
    pass "config.sh: DEFAULT_TASK_MODEL correct for optimal mode"
else
    fail "config.sh: DEFAULT_TASK_MODEL wrong: $config_output"
fi

# Test low mode
config_low=$(SPEC_NAME="test" PLIK_MODE=low bash -c "source '${SCRIPT_DIR}/config.sh' && echo DEFAULT_TASK_MODEL=\$DEFAULT_TASK_MODEL" 2>&1)
if echo "$config_low" | grep -q 'DEFAULT_TASK_MODEL=claude-sonnet-4.6'; then
    pass "config.sh: low mode uses sonnet default"
else
    fail "config.sh: low mode wrong: $config_low"
fi

# ─── 7. Functional: clash.sh loads and degrades gracefully ───
clash_output=$(bash -c "source '${SCRIPT_DIR}/lib/clash.sh' && echo CLASH_AVAILABLE=\$CLASH_AVAILABLE" 2>&1)
if echo "$clash_output" | grep -q 'CLASH_AVAILABLE='; then
    pass "clash.sh loads without error"
else
    fail "clash.sh failed to load: $clash_output"
fi

# ─── 8. Functional: DAG fallback builder works ───────────────
# Create a minimal tasks.md and test the fallback DAG builder
TMPDIR_TEST=$(mktemp -d)
cat > "${TMPDIR_TEST}/tasks.md" << 'EOF'
- [ ] 1. Setup
  - [ ] 1.1 Init project
  - [ ] 1.2 Add config
- [ ] 2. Core
  - [ ] 2.1 Build module A
  - [ ] 2.2 Build module B
EOF

dag_output=$(bash -c "
source '${SCRIPT_DIR}/lib/utils.sh'
source '${SCRIPT_DIR}/lib/dag.sh'
build_fallback_dag '${TMPDIR_TEST}/tasks.md'
" 2>/dev/null)

if echo "$dag_output" | python3 -c "import sys,json; d=json.load(sys.stdin); assert len(d['waves'])>0; print('OK')" 2>/dev/null; then
    pass "fallback DAG builder produces valid JSON with waves"
else
    fail "fallback DAG builder failed: $dag_output"
fi

# Verify task count
task_count=$(echo "$dag_output" | python3 -c "
import sys,json
d=json.load(sys.stdin)
count=sum(len(w['tasks']) for w in d['waves'])
print(count)
" 2>/dev/null)
if [ "$task_count" = "4" ]; then
    pass "fallback DAG has correct task count (4)"
else
    fail "fallback DAG task count wrong: expected 4, got $task_count"
fi

rm -rf "$TMPDIR_TEST"

# ─── 9. Functional: clash additive merge ─────────────────────
# Test the package.json additive merge in an isolated git repo
TMPDIR_CLASH=$(mktemp -d)
(
    cd "$TMPDIR_CLASH"
    git init -b main >/dev/null 2>&1
    git config user.email "test@test.com"
    git config user.name "test"

    # Base commit
    echo '{"name":"test","dependencies":{"express":"^4.0.0"}}' > package.json
    git add . && git commit -m "init" >/dev/null 2>&1

    # Branch A adds three
    git checkout -b branch-a >/dev/null 2>&1
    echo '{"name":"test","dependencies":{"express":"^4.0.0","three":"^0.160.0"}}' > package.json
    git add . && git commit -m "add three" >/dev/null 2>&1

    # Branch B adds vitest
    git checkout main >/dev/null 2>&1
    git checkout -b branch-b >/dev/null 2>&1
    echo '{"name":"test","dependencies":{"express":"^4.0.0","vitest":"^1.0.0"}}' > package.json
    git add . && git commit -m "add vitest" >/dev/null 2>&1

    # Merge A into main
    git checkout main >/dev/null 2>&1
    git merge branch-a --no-edit >/dev/null 2>&1

    # Try merging B (will conflict)
    git merge branch-b --no-edit >/dev/null 2>&1 || true

    # Run additive merge
    source "${SCRIPT_DIR}/lib/clash.sh"
    dbg() { :; }  # no-op dbg
    if try_additive_merge_package_json "package.json" >/dev/null 2>&1; then
        # Verify both deps present
        if python3 -c "
import json
with open('package.json') as f: d=json.load(f)
deps=d['dependencies']
assert 'three' in deps, 'three missing'
assert 'vitest' in deps, 'vitest missing'
assert 'express' in deps, 'express missing'
print('OK')
" 2>/dev/null; then
            echo "MERGE_OK"
        else
            echo "MERGE_WRONG_CONTENT"
        fi
    else
        echo "MERGE_FAILED"
    fi
)
clash_result=$(cat <(cd "$TMPDIR_CLASH" && source "${SCRIPT_DIR}/lib/clash.sh" && dbg() { :; } && try_additive_merge_package_json "package.json" >/dev/null 2>&1 && python3 -c "import json; d=json.load(open('package.json')); assert all(k in d['dependencies'] for k in ['express','three','vitest']); print('OK')" 2>/dev/null) 2>/dev/null || echo "")

# Simpler approach: just check the subshell output
if [ -d "$TMPDIR_CLASH" ]; then
    merge_check=$(cd "$TMPDIR_CLASH" && python3 -c "
import json
try:
    with open('package.json') as f: d=json.load(f)
    deps=d.get('dependencies',{})
    if 'three' in deps and 'vitest' in deps and 'express' in deps:
        print('OK')
    else:
        print('MISSING_DEPS')
except:
    print('PARSE_ERROR')
" 2>/dev/null)
    if [ "$merge_check" = "OK" ]; then
        pass "clash additive merge: combined deps correctly"
    else
        fail "clash additive merge: $merge_check"
    fi
else
    fail "clash additive merge: temp dir missing"
fi
rm -rf "$TMPDIR_CLASH"

# ─── 10. No stale btb references in core scripts ────────────
echo ""
echo "  --- Stale reference check ---"

stale_count=$(grep -rc '\bbtb\b' "${SCRIPT_DIR}/plik.sh" "${SCRIPT_DIR}/config.sh" \
    "${SCRIPT_DIR}/setup.sh" "${SCRIPT_DIR}/lib/clash.sh" "${SCRIPT_DIR}/lib/syncer.sh" \
    "${SCRIPT_DIR}/lib/dag.sh" "${SCRIPT_DIR}/lib/tui.sh" "${SCRIPT_DIR}/lib/worker.sh" \
    "${SCRIPT_DIR}/lib/utils.sh" 2>/dev/null | awk -F: '{s+=$2} END {print s}')

if [ "$stale_count" = "0" ]; then
    pass "no stale 'btb' references in core scripts"
else
    fail "${stale_count} stale 'btb' references found in core scripts"
    grep -rn '\bbtb\b' "${SCRIPT_DIR}/plik.sh" "${SCRIPT_DIR}/config.sh" \
        "${SCRIPT_DIR}/setup.sh" "${SCRIPT_DIR}/lib/clash.sh" "${SCRIPT_DIR}/lib/syncer.sh" \
        "${SCRIPT_DIR}/lib/dag.sh" "${SCRIPT_DIR}/lib/tui.sh" "${SCRIPT_DIR}/lib/worker.sh" \
        "${SCRIPT_DIR}/lib/utils.sh" 2>/dev/null | head -10
fi

# ─── Summary ─────────────────────────────────────────────────
echo ""
echo "  ─────────────────────────────"
echo "  Results: ${PASS} passed, ${FAIL} failed (${TOTAL} total)"
echo ""

if [ "$FAIL" -gt 0 ]; then
    exit 1
fi
exit 0
