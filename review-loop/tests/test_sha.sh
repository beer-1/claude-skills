#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/lib.sh"

# Baseline
sha1=$(printf '%s\n' \
  "- [HIGH] foo.go:10 — bad thing" \
  "- [MED] bar.go:20 — minor thing" \
  | bash "$HELPERS" compute-sha)

# Reordered → same SHA
sha2=$(printf '%s\n' \
  "- [MED] bar.go:20 — minor thing" \
  "- [HIGH] foo.go:10 — bad thing" \
  | bash "$HELPERS" compute-sha)
assert_eq "$sha1" "$sha2" "order-invariant"

# Extra whitespace inside → same SHA
sha3=$(printf '%s\n' \
  "- [HIGH] foo.go:10 —   bad   thing" \
  "- [MED]  bar.go:20 — minor thing" \
  | bash "$HELPERS" compute-sha)
assert_eq "$sha1" "$sha3" "whitespace-collapsed"

# Trailing whitespace → same SHA
sha4=$(printf '%s\n' \
  "- [HIGH] foo.go:10 — bad thing   " \
  "- [MED] bar.go:20 — minor thing" \
  | bash "$HELPERS" compute-sha)
assert_eq "$sha1" "$sha4" "trailing-trim"

# Non-bullet lines ignored
sha5=$(printf '%s\n' \
  "**Findings**:" \
  "- [HIGH] foo.go:10 — bad thing" \
  "" \
  "Some other prose" \
  "- [MED] bar.go:20 — minor thing" \
  | bash "$HELPERS" compute-sha)
assert_eq "$sha1" "$sha5" "non-bullets-ignored"

# Different content → different SHA
sha6=$(printf '%s\n' \
  "- [HIGH] foo.go:11 — bad thing" \
  "- [MED] bar.go:20 — minor thing" \
  | bash "$HELPERS" compute-sha)
[ "$sha1" != "$sha6" ] || { echo "FAIL: distinct content should differ"; exit 1; }
echo "  PASS: distinct-differs"

# Length is exactly 8 hex chars
len=${#sha1}
assert_eq "$len" "8" "sha-length"

summarize
