#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/lib.sh"

tmp=$(mktemp -d -t review-loop-test.XXXXXX)
trap 'rm -rf "$tmp"' EXIT
f="$tmp/review.md"

# Fixture
cat > "$f" <<'EOF'
---
session_id: "01927f3a-aaaa-bbbb-cccc-deadbeef0001"
status: codex_working
phase: 3
topic: "feature-x"
base_ref: "HEAD"
last_claude_review_sha: "ab12cd34"
created_at: "2026-05-15T10:00:00Z"
updated_at: "2026-05-15T11:23:45Z"
termination_reason: null
---

## Phase 1 — Claude Review

body here
EOF

# get-field: simple value
got=$(bash "$HELPERS" get-field "$f" status)
assert_eq "$got" "codex_working" "get-status"

# get-field: quoted value (quotes stripped)
got=$(bash "$HELPERS" get-field "$f" session_id)
assert_eq "$got" "01927f3a-aaaa-bbbb-cccc-deadbeef0001" "get-session-id-unquoted"

# get-field: numeric
got=$(bash "$HELPERS" get-field "$f" phase)
assert_eq "$got" "3" "get-phase"

# get-field: null
got=$(bash "$HELPERS" get-field "$f" termination_reason)
assert_eq "$got" "null" "get-null"

# get-field: missing key
got=$(bash "$HELPERS" get-field "$f" nonexistent)
assert_eq "$got" "" "get-missing"

# set-field: update existing
bash "$HELPERS" set-field "$f" status done
got=$(bash "$HELPERS" get-field "$f" status)
assert_eq "$got" "done" "set-then-get"

# set-field: preserves body
body_line=$(grep '^body here$' "$f" || echo MISSING)
assert_eq "$body_line" "body here" "body-preserved"

# set-field: update phase to a number
bash "$HELPERS" set-field "$f" phase 4
got=$(bash "$HELPERS" get-field "$f" phase)
assert_eq "$got" "4" "set-numeric"

# set-field: termination_reason from null to a value
bash "$HELPERS" set-field "$f" termination_reason lgtm
got=$(bash "$HELPERS" get-field "$f" termination_reason)
assert_eq "$got" "lgtm" "set-from-null"

# set-field: missing key → exit 1
assert_exit 1 "set-missing-key-errors" bash "$HELPERS" set-field "$f" nonexistent value

summarize
