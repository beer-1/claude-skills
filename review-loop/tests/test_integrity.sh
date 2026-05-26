#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/lib.sh"

tmp=$(mktemp -d -t review-loop-test.XXXXXX)
trap 'rm -rf "$tmp"' EXIT

make_valid() {
  cat > "$1" <<'EOF'
---
session_id: "01927f3a-aaaa"
status: codex_working
phase: 2
topic: "t"
base_ref: "HEAD"
last_claude_review_sha: "ab12cd34"
created_at: "2026-05-15T10:00:00Z"
updated_at: "2026-05-15T10:30:00Z"
termination_reason: null
---

## Phase 1 — Claude Review

stuff

---

## Phase 1 — Codex Response

did stuff

<!-- CODEX_DONE -->

---

## Phase 2 — Claude Review

more stuff

---

## Phase 2 — Codex Response

more done

<!-- CODEX_DONE -->
EOF
}

# Valid file passes
make_valid "$tmp/v.md"
assert_exit 0 "valid" bash "$HELPERS" check-integrity "$tmp/v.md"

# Missing required frontmatter key → fail
make_valid "$tmp/m.md"
# Strip last_claude_review_sha line
sed -i.bak '/^last_claude_review_sha:/d' "$tmp/m.md" && rm "$tmp/m.md.bak"
assert_exit 1 "missing-fm-key" bash "$HELPERS" check-integrity "$tmp/m.md"

# Missing Phase 1 — Codex Response → fail
make_valid "$tmp/h.md"
# Delete the Phase 1 Codex Response section heading and its body
awk '
  /^## Phase 1 — Codex Response$/ { skip = 1; next }
  /^## Phase 2 — Claude Review$/ { skip = 0 }
  skip { next }
  { print }
' "$tmp/h.md" > "$tmp/h2.md" && mv "$tmp/h2.md" "$tmp/h.md"
assert_exit 1 "missing-codex-section" bash "$HELPERS" check-integrity "$tmp/h.md"

# Codex Response 1 missing sentinel → fail
make_valid "$tmp/s.md"
python3 - <<PY
p = "$tmp/s.md"
text = open(p).read()
text = text.replace("<!-- CODEX_DONE -->\n", "DONE\n", 1)
open(p, "w").write(text)
PY
assert_exit 1 "first-codex-missing-sentinel" bash "$HELPERS" check-integrity "$tmp/s.md"

# Out-of-order phase headings → fail
cat > "$tmp/o.md" <<'EOF'
---
session_id: "x"
status: codex_working
phase: 2
topic: "t"
base_ref: "HEAD"
last_claude_review_sha: "x"
created_at: "x"
updated_at: "x"
termination_reason: null
---

## Phase 2 — Claude Review

stuff

## Phase 1 — Claude Review

other
EOF
assert_exit 1 "out-of-order" bash "$HELPERS" check-integrity "$tmp/o.md"

summarize
