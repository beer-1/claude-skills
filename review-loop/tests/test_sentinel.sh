#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/lib.sh"

tmp=$(mktemp -d -t review-loop-test.XXXXXX)
trap 'rm -rf "$tmp"' EXIT

# Sentinel as final non-blank line → exit 0
cat > "$tmp/a.md" <<'EOF'
body
<!-- CODEX_DONE -->
EOF
assert_exit 0 "final-line" bash "$HELPERS" sentinel-present "$tmp/a.md"

# Sentinel as final non-blank line, with trailing blanks → exit 0
cat > "$tmp/b.md" <<'EOF'
body
<!-- CODEX_DONE -->


EOF
assert_exit 0 "final-after-blanks" bash "$HELPERS" sentinel-present "$tmp/b.md"

# Sentinel in middle, more content after → exit 1
cat > "$tmp/c.md" <<'EOF'
body
<!-- CODEX_DONE -->
more text
EOF
assert_exit 1 "midfile-rejected" bash "$HELPERS" sentinel-present "$tmp/c.md"

# No sentinel at all → exit 1
cat > "$tmp/d.md" <<'EOF'
body only
EOF
assert_exit 1 "absent" bash "$HELPERS" sentinel-present "$tmp/d.md"

# Sentinel as final line but with trailing whitespace on the line → exit 1
# (we require exact match for safety)
printf 'body\n<!-- CODEX_DONE -->   \n' > "$tmp/e.md"
assert_exit 1 "trailing-ws-on-sentinel-line-rejected" bash "$HELPERS" sentinel-present "$tmp/e.md"

# Empty file → exit 1
: > "$tmp/f.md"
assert_exit 1 "empty-file" bash "$HELPERS" sentinel-present "$tmp/f.md"

# Missing file → exit 1 (not a crash)
assert_exit 1 "missing-file" bash "$HELPERS" sentinel-present "$tmp/no-such.md"

summarize
