#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/lib.sh"

TMP=$(mktemp -d -t review-loop-summary.XXXXXX)
trap 'rm -rf "$TMP"' EXIT

# Build a fake completed review file with two phases.
F="$TMP/loop.md"
cat > "$F" <<'MD'
---
session_id: "deadbeef"
status: done
phase: 2
topic: "demo"
base_ref: "HEAD"
last_claude_review_sha: "abc"
created_at: "2026-05-16T00:00:00Z"
updated_at: "2026-05-16T01:00:00Z"
termination_reason: lgtm
---

## Phase 1 — Claude Review

**Scope**: initial review

**Findings**:
- [HIGH] src/a.go:10 — missing nil check

---

## Phase 1 — Codex Response

Added nil check before dereferencing the pointer and a guard test.

**Files changed**: src/a.go, src/a_test.go

<!-- CODEX_DONE -->

---

## Phase 2 — Claude Review

**Previously raised**:
- ✓ src/a.go:10 — resolved

**New findings**:
- [MED] src/b.go:42 — unbounded slice

---

## Phase 2 — Codex Response

Bounded the slice to cap N and clarified the iteration comment.

**Files changed**: src/b.go

<!-- CODEX_DONE -->
MD

out=$(bash "$HELPERS" summarize-loop "$F")

# Header line shows 2 phases and 3 distinct files (a.go, a_test.go, b.go).
header=$(printf '%s\n' "$out" | head -1)
assert_eq "$header" "Phases run: 2    Files touched: 3" "header-counts"

# Each phase's headline appears.
echo "$out" | grep -q "Added nil check before dereferencing" \
  && { _pass=$((_pass + 1)); echo "  PASS: phase1-headline-present"; } \
  || { _fail=$((_fail + 1)); _failures+=("phase1-headline-present"); echo "  FAIL: phase1-headline-present"; }

echo "$out" | grep -q "Bounded the slice to cap N" \
  && { _pass=$((_pass + 1)); echo "  PASS: phase2-headline-present"; } \
  || { _fail=$((_fail + 1)); _failures+=("phase2-headline-present"); echo "  FAIL: phase2-headline-present"; }

# Files lines appear.
echo "$out" | grep -q "Files: src/a.go, src/a_test.go" \
  && { _pass=$((_pass + 1)); echo "  PASS: phase1-files-line"; } \
  || { _fail=$((_fail + 1)); _failures+=("phase1-files-line"); echo "  FAIL: phase1-files-line"; }

echo "$out" | grep -q "Files: src/b.go" \
  && { _pass=$((_pass + 1)); echo "  PASS: phase2-files-line"; } \
  || { _fail=$((_fail + 1)); _failures+=("phase2-files-line"); echo "  FAIL: phase2-files-line"; }

# Empty / pre-codex file: header says no codex responses.
EMPTY="$TMP/empty.md"
cat > "$EMPTY" <<'MD'
---
session_id: ""
status: claude_reviewing
phase: 1
topic: "x"
base_ref: "HEAD"
last_claude_review_sha: ""
created_at: "2026-05-16T00:00:00Z"
updated_at: "2026-05-16T00:00:00Z"
termination_reason: null
---

## Phase 1 — Claude Review

**Findings**:
- [HIGH] x:1 — y
MD

out=$(bash "$HELPERS" summarize-loop "$EMPTY")
assert_eq "$out" "(no codex responses recorded)" "no-responses-message"

summarize
