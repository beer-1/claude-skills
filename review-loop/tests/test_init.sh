#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/lib.sh"

tmp=$(mktemp -d -t review-loop-test.XXXXXX)
trap 'rm -rf "$tmp"' EXIT
f="$tmp/r.md"

bash "$HELPERS" init-loop "$f" "feat-x" "HEAD"

# File exists
[ -f "$f" ] || { echo "FAIL: file not created"; exit 1; }
echo "  PASS: file-created"

# All required keys present and correctly initialized
assert_eq "$(bash "$HELPERS" get-field "$f" status)" "claude_reviewing" "status-init"
assert_eq "$(bash "$HELPERS" get-field "$f" phase)" "1" "phase-init"
assert_eq "$(bash "$HELPERS" get-field "$f" topic)" "feat-x" "topic-init"
assert_eq "$(bash "$HELPERS" get-field "$f" base_ref)" "HEAD" "base-ref-init"
assert_eq "$(bash "$HELPERS" get-field "$f" session_id)" "" "session-id-empty"
assert_eq "$(bash "$HELPERS" get-field "$f" last_claude_review_sha)" "" "sha-empty"
assert_eq "$(bash "$HELPERS" get-field "$f" termination_reason)" "null" "term-reason-null"

# Timestamps look like ISO 8601 Z
created=$(bash "$HELPERS" get-field "$f" created_at)
echo "$created" | grep -Eq '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$' \
  || { echo "FAIL: created_at format: $created"; exit 1; }
echo "  PASS: created-at-format"

# Refuses overwrite
assert_exit 1 "no-overwrite" bash "$HELPERS" init-loop "$f" "feat-x" "HEAD"

# Body is empty after frontmatter
body=$(awk '/^---[[:space:]]*$/{c++; next} c==2' "$f")
assert_eq "$body" "" "body-empty-after-init"

summarize
