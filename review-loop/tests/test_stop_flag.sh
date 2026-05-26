#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/lib.sh"

tmp=$(mktemp -d -t review-loop-test.XXXXXX)
trap 'rm -rf "$tmp"' EXIT

base="$tmp/feat-x"

# Initially absent
assert_exit 1 "absent-initially" bash "$HELPERS" stop-flag-check "$base"

# Set
bash "$HELPERS" stop-flag-set "$base"
[ -f "$base.stop" ] || { echo "FAIL: file not created"; exit 1; }
echo "  PASS: file-created"

# Check returns 0
assert_exit 0 "present-after-set" bash "$HELPERS" stop-flag-check "$base"

# Idempotent set
bash "$HELPERS" stop-flag-set "$base"
assert_exit 0 "still-present-after-second-set" bash "$HELPERS" stop-flag-check "$base"

# Clear
bash "$HELPERS" stop-flag-clear "$base"
assert_exit 1 "absent-after-clear" bash "$HELPERS" stop-flag-check "$base"

# Clear is idempotent (no error when already absent)
bash "$HELPERS" stop-flag-clear "$base"
echo "  PASS: clear-idempotent"

summarize
