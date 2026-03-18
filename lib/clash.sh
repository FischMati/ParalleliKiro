#!/bin/bash
# lib/clash.sh - Clash integration for early merge conflict detection
#
# Uses clash-sh (https://github.com/clash-sh/clash) to detect merge
# conflicts between active worktrees BEFORE attempting git merge.
# This prevents wasted compute on doomed merges and enables smarter
# conflict resolution strategies (e.g., preemptive rebase, additive
# merge for package.json).
#
# If clash is not installed, all functions gracefully degrade to no-ops
# and plik falls back to its existing merge-then-resolve flow.

set -euo pipefail

# ─── Clash availability check ────────────────────────────────
CLASH_AVAILABLE=false
if command -v clash &>/dev/null; then
    CLASH_AVAILABLE=true
fi

# Check if clash is available (called by setup.sh for status reporting)
clash_is_available() {
    [ "$CLASH_AVAILABLE" = true ]
}

# ─── Core: get conflict status as JSON ───────────────────────
# Returns clash status JSON for all active worktrees.
# Output: JSON string or empty string if clash unavailable/failed.
clash_get_status() {
    [ "$CLASH_AVAILABLE" = true ] || return 0
    clash status --json 2>/dev/null || echo ""
}

# ─── Check if a specific branch conflicts with main ──────────
# Args: $1 = branch name (e.g., ralph/task-2-1)
# Returns: 0 if no conflicts, 1 if conflicts detected
# Outputs: JSON conflict details to stdout if conflicts found
clash_check_branch() {
    local branch_name="$1"
    [ "$CLASH_AVAILABLE" = true ] || return 0

    local status_json
    status_json=$(clash status --json 2>/dev/null) || return 0

    if [ -z "$status_json" ]; then
        return 0
    fi

    # Parse the JSON to find conflicts involving this branch
    local has_conflicts
    has_conflicts=$(python3 -c "
import sys, json

try:
    data = json.loads('''${status_json}''')
except:
    # Try reading from a temp approach if inline fails
    sys.exit(0)

branch = '${branch_name}'
conflicts = data.get('conflicts', data.get('pairs', []))

for conflict in conflicts:
    branches = conflict.get('branches', [])
    branch_a = conflict.get('branch_a', conflict.get('worktree_a', ''))
    branch_b = conflict.get('branch_b', conflict.get('worktree_b', ''))

    if branch in branches or branch == branch_a or branch == branch_b:
        files = conflict.get('conflicting_files', conflict.get('files', []))
        if files:
            print(json.dumps({'branch': branch, 'files': files}))
            sys.exit(1)

sys.exit(0)
" 2>/dev/null) || true

    if [ $? -ne 0 ] && [ -n "$has_conflicts" ]; then
        echo "$has_conflicts"
        return 1
    fi
    return 0
}

# ─── Check conflicts between two specific worktrees ──────────
# Uses git merge-tree directly (doesn't require clash binary).
# This is the fallback and also more targeted than full clash status.
# Args: $1 = branch to merge, $2 = target branch (default: primary)
# Returns: 0 if clean merge, 1 if conflicts
# Outputs: list of conflicting files to stdout
check_merge_conflicts() {
    local source_branch="$1"
    local target_branch="${2:-$(git branch --show-current 2>/dev/null || echo main)}"

    # git merge-tree does a three-way merge simulation without touching the index
    local merge_base
    merge_base=$(git merge-base "$target_branch" "$source_branch" 2>/dev/null) || return 0

    local merge_result
    merge_result=$(git merge-tree "$merge_base" "$target_branch" "$source_branch" 2>/dev/null) || return 0

    # Check for conflict markers in the merge-tree output
    if echo "$merge_result" | grep -q "^+<<<<<<< "; then
        # Extract conflicting file names
        echo "$merge_result" | grep "^changed in both" | sed 's/^changed in both//' | awk '{print $1}' | sort -u
        return 1
    fi
    return 0
}

# ─── Preemptive rebase for a worktree ────────────────────────
# If a running worktree's branch has conflicts with the updated main,
# rebase it onto main before the worker finishes. This reduces the
# chance of a conflict at merge time.
# Args: $1 = task_id, $2 = worktree_path
# Returns: 0 on success, 1 on failure (rebase conflict too complex)
preemptive_rebase() {
    local task_id="$1"
    local worktree_path="$2"
    local branch_name="ralph/task-${task_id//\./-}"

    # Only attempt if the worktree exists and has a branch
    [ -d "$worktree_path" ] || return 1

    # Try rebasing the worktree branch onto current main
    (
        cd "$worktree_path"
        local primary
        primary=$(git rev-parse --abbrev-ref origin/HEAD 2>/dev/null | sed 's|origin/||' || echo "main")

        # Fetch latest main
        git fetch origin "$primary" --quiet 2>/dev/null || true

        # Attempt rebase
        if git rebase "origin/${primary}" --quiet 2>/dev/null; then
            return 0
        else
            # Rebase failed — abort and let normal merge handle it
            git rebase --abort 2>/dev/null || true
            return 1
        fi
    ) 2>/dev/null
}

# ─── Additive merge for package.json ─────────────────────────
# When two branches both add dependencies to package.json, this is
# a mechanical merge — combine both additions. No agent needed.
# Args: $1 = file path (must be package.json or similar)
# Returns: 0 if auto-merged, 1 if not applicable
try_additive_merge_package_json() {
    local file="$1"

    # Only handle package.json files
    case "$file" in
        *package.json) ;;
        *) return 1 ;;
    esac

    # Check if the file has conflict markers
    if ! grep -q "^<<<<<<< " "$file" 2>/dev/null; then
        return 1
    fi

    python3 -c "
import json, re, sys

filepath = '${file}'
with open(filepath) as f:
    content = f.read()

# Check for conflict markers
if '<<<<<<< ' not in content:
    sys.exit(1)

# Extract ours and theirs versions from git stages
import subprocess

try:
    ours = json.loads(subprocess.check_output(
        ['git', 'show', ':2:${file}'], stderr=subprocess.DEVNULL, text=True))
    theirs = json.loads(subprocess.check_output(
        ['git', 'show', ':3:${file}'], stderr=subprocess.DEVNULL, text=True))
    base = json.loads(subprocess.check_output(
        ['git', 'show', ':1:${file}'], stderr=subprocess.DEVNULL, text=True))
except (subprocess.CalledProcessError, json.JSONDecodeError):
    sys.exit(1)

# Merge strategy: for each dep section, union the additions from both sides
dep_keys = ['dependencies', 'devDependencies', 'peerDependencies', 'optionalDependencies']
merged = dict(ours)  # Start with ours as base

for key in dep_keys:
    base_deps = base.get(key, {})
    ours_deps = ours.get(key, {})
    theirs_deps = theirs.get(key, {})

    # Find additions from each side (not in base)
    ours_added = {k: v for k, v in ours_deps.items() if k not in base_deps}
    theirs_added = {k: v for k, v in theirs_deps.items() if k not in base_deps}

    # Find modifications (in base but changed)
    ours_modified = {k: v for k, v in ours_deps.items() if k in base_deps and v != base_deps[k]}
    theirs_modified = {k: v for k, v in theirs_deps.items() if k in base_deps and v != base_deps[k]}

    # Check for true conflicts: same key modified differently by both sides
    for k in set(ours_modified) & set(theirs_modified):
        if ours_modified[k] != theirs_modified[k]:
            # Real conflict — can't auto-merge
            sys.exit(1)

    # Merge: start with ours, add theirs' additions and non-conflicting modifications
    result_deps = dict(ours_deps)
    result_deps.update(theirs_added)
    result_deps.update(theirs_modified)

    if result_deps:
        merged[key] = dict(sorted(result_deps.items()))
    elif key in merged:
        del merged[key]

# Also merge scripts additively
for key in ['scripts']:
    base_val = base.get(key, {})
    ours_val = ours.get(key, {})
    theirs_val = theirs.get(key, {})

    theirs_added = {k: v for k, v in theirs_val.items() if k not in base_val}
    result = dict(ours_val)
    result.update(theirs_added)
    if result:
        merged[key] = result

with open(filepath, 'w') as f:
    json.dump(merged, f, indent=2)
    f.write('\n')

print('OK')
" 2>/dev/null

    if [ $? -eq 0 ]; then
        return 0
    fi
    return 1
}

# ─── Smart conflict resolution ───────────────────────────────
# Attempts mechanical resolution before falling back to agent.
# Handles: package.json additive merges, lockfile regeneration,
# tasks.md union merges (already in syncer.sh).
# Args: $1 = task_id, $2 = list of conflicting files (newline-separated)
# Returns: 0 if all conflicts resolved mechanically, 1 if agent needed
try_mechanical_resolution() {
    local task_id="$1"
    local conflicted_files="$2"
    local needs_agent=false

    for file in $conflicted_files; do
        case "$file" in
            *package.json)
                if try_additive_merge_package_json "$file"; then
                    git add "$file" 2>/dev/null || true
                    dbg "clash: auto-merged ${file} (additive package.json merge)"
                else
                    needs_agent=true
                fi
                ;;
            *package-lock.json|*pnpm-lock.yaml|*yarn.lock|*bun.lockb)
                # Lockfiles: take theirs and regenerate
                git checkout --theirs -- "$file" 2>/dev/null || true
                git add "$file" 2>/dev/null || true
                dbg "clash: auto-resolved ${file} (lockfile — took theirs)"
                ;;
            *tasks.md)
                # Already handled by merge_tasks_md_smart in syncer.sh
                needs_agent=true
                ;;
            dist/*|build/*|out/*|.next/*)
                # Build artifacts: take theirs
                git checkout --theirs -- "$file" 2>/dev/null || true
                git add "$file" 2>/dev/null || true
                dbg "clash: auto-resolved ${file} (build artifact — took theirs)"
                ;;
            *)
                needs_agent=true
                ;;
        esac
    done

    if [ "$needs_agent" = true ]; then
        return 1
    fi
    return 0
}

# ─── Pre-merge conflict check ────────────────────────────────
# Called before sync_task_to_main attempts the merge.
# Returns conflict info so the syncer can choose the best strategy.
# Args: $1 = task_id
# Outputs to stdout: JSON with conflict details or "clean"
# Return: 0 = clean or auto-resolvable, 1 = needs agent
pre_merge_check() {
    local task_id="$1"
    local branch_name="ralph/task-${task_id//\./-}"

    local conflicting_files
    conflicting_files=$(check_merge_conflicts "$branch_name" 2>/dev/null) || true

    if [ -z "$conflicting_files" ]; then
        echo "clean"
        return 0
    fi

    # Classify conflicts
    local auto_resolvable=true
    for file in $conflicting_files; do
        case "$file" in
            *package.json|*package-lock.json|*pnpm-lock.yaml|*yarn.lock|*bun.lockb)
                ;; # auto-resolvable
            dist/*|build/*|out/*|.next/*)
                ;; # auto-resolvable
            *)
                auto_resolvable=false
                ;;
        esac
    done

    local file_list
    file_list=$(echo "$conflicting_files" | tr '\n' ',' | sed 's/,$//')

    if [ "$auto_resolvable" = true ]; then
        echo "auto:${file_list}"
        return 0
    else
        echo "agent:${file_list}"
        return 1
    fi
}
