#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/lib.sh"

tmp=$(mktemp -d -t review-loop-test.XXXXXX)
trap 'rm -rf "$tmp"' EXIT
f="$tmp/r.md"

# Seed: frontmatter only
cat > "$f" <<'EOF'
---
status: claude_reviewing
phase: 1
---
EOF

# Append first phase
printf '## Phase 1 — Claude Review\n\n**Scope**: x\n\n**Findings**:\n- [HIGH] a:1 — issue\n' \
  | bash "$HELPERS" append-phase "$f"

# Body contains the new heading exactly
got=$(grep -c '^## Phase 1 — Claude Review$' "$f")
assert_eq "$got" "1" "heading-present-once"

# Frontmatter preserved
got=$(bash "$HELPERS" get-field "$f" status)
assert_eq "$got" "claude_reviewing" "frontmatter-preserved"

# Separator inserted between frontmatter and section
# (we expect a `---` rule on its own line BEFORE the new section)
# Verify: lines around the new heading.
hr_count=$(grep -c '^---$' "$f")
# 2 from frontmatter open/close, 1 from our separator = 3.
assert_eq "$hr_count" "3" "single-separator-added"

# Append a second phase, separator added again
printf '## Phase 1 — Codex Response\n\nDid stuff.\n\n<!-- CODEX_DONE -->\n' \
  | bash "$HELPERS" append-phase "$f"

hr_count=$(grep -c '^---$' "$f")
assert_eq "$hr_count" "4" "second-separator-added"

# Final non-blank line is the sentinel (sanity)
last=$(awk 'NF { last = $0 } END { print last }' "$f")
assert_eq "$last" "<!-- CODEX_DONE -->" "sentinel-at-end"

summarize
