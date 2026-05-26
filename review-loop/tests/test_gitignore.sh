#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/lib.sh"

tmp=$(mktemp -d -t review-loop-test.XXXXXX)
trap 'rm -rf "$tmp"' EXIT

# Case 1: no .gitignore exists → created with single line
bash "$HELPERS" ensure-gitignore "$tmp"
got=$(cat "$tmp/.gitignore")
assert_eq "$got" ".codex-review-loop/" "created-from-scratch"

# Case 2: line already present → idempotent
bash "$HELPERS" ensure-gitignore "$tmp"
lines=$(wc -l < "$tmp/.gitignore" | tr -d ' ')
assert_eq "$lines" "1" "idempotent-no-duplicate"

# Case 3: pre-existing .gitignore without our line → append
rm "$tmp/.gitignore"
printf 'node_modules/\n*.log\n' > "$tmp/.gitignore"
bash "$HELPERS" ensure-gitignore "$tmp"
got=$(tail -1 "$tmp/.gitignore")
assert_eq "$got" ".codex-review-loop/" "appended-to-existing"

# Case 4: line present in middle → idempotent
rm "$tmp/.gitignore"
printf 'node_modules/\n.codex-review-loop/\n*.log\n' > "$tmp/.gitignore"
bash "$HELPERS" ensure-gitignore "$tmp"
count=$(grep -c '^\.codex-review-loop/$' "$tmp/.gitignore")
assert_eq "$count" "1" "idempotent-existing-middle"

summarize
