#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/lib.sh"

mock_dir="$(cd "$(dirname "$0")/mock_codex" && pwd)"
export PATH="$mock_dir:$PATH"

tmp=$(mktemp -d -t review-loop-test.XXXXXX)
trap 'rm -rf "$tmp"' EXIT

prompt="$tmp/prompt.txt"
log="$tmp/codex.log"
printf 'do stuff\n' > "$prompt"

# codex-start-new prints the session_id on success
sid=$(bash "$HELPERS" codex-start-new "$prompt" "$log")
echo "$sid" | grep -Eq '^[0-9a-f-]+$' || { echo "FAIL: session_id not UUID-ish: '$sid'"; exit 1; }
echo "  PASS: codex-start-new prints sid"

# Log file is populated
[ -s "$log" ] || { echo "FAIL: log empty"; exit 1; }
echo "  PASS: log written"

# Failure case: MOCK_CODEX_FAIL=1 → exit 1
MOCK_CODEX_FAIL=1 assert_exit 1 "codex-fail-propagates" bash "$HELPERS" codex-start-new "$prompt" "$tmp/log2.log"

# Failure case: no session_id in output → exit 1
MOCK_CODEX_NO_SESSION=1 assert_exit 1 "no-session-id" bash "$HELPERS" codex-start-new "$prompt" "$tmp/log3.log"

# codex-start-resume returns 0 and writes log
log4="$tmp/log4.log"
bash "$HELPERS" codex-start-resume "$sid" "$prompt" "$log4"
[ -s "$log4" ] || { echo "FAIL: resume log empty"; exit 1; }
echo "  PASS: codex-start-resume writes log"

summarize
