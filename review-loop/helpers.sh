#!/usr/bin/env bash
# Subcommand-dispatched helpers for the review-loop skill.
# Usage: bash helpers.sh <subcommand> [args...]

set -euo pipefail

cmd="${1:-}"
shift || true

case "$cmd" in
  ""|help|-h|--help)
    cat <<'USAGE'
Usage: bash helpers.sh <subcommand> [args...]
Subcommands: sanitize-topic | ensure-gitignore | get-field | set-field |
             compute-sha | sentinel-present | append-phase | check-integrity |
             init-loop | stop-flag-set | stop-flag-check | stop-flag-clear |
             codex-start-new | codex-start-resume | resolve-last-session |
             summarize-loop
USAGE
    ;;
  ensure-gitignore)
    root="${1:?ensure-gitignore: repo root required}"
    gi="$root/.gitignore"
    line=".codex-review-loop/"
    if [ -f "$gi" ]; then
      if grep -qxF "$line" "$gi"; then
        :  # already present
      else
        # Ensure final newline before appending.
        [ -z "$(tail -c 1 "$gi")" ] || printf '\n' >> "$gi"
        printf '%s\n' "$line" >> "$gi"
      fi
    else
      printf '%s\n' "$line" > "$gi"
    fi
    ;;
  sanitize-topic)
    name="${1:-}"
    # 1) Lowercase. 2) Replace any char outside [A-Za-z0-9._-] with `-`.
    # 3) Collapse consecutive `-`. 4) Trim leading/trailing `-`.
    printf '%s' "$name" \
      | tr '[:upper:]' '[:lower:]' \
      | sed -E 's/[^a-z0-9._-]+/-/g; s/-+/-/g; s/^-//; s/-$//'
    echo
    ;;
  get-field)
    file="${1:?get-field: file required}"
    key="${2:?get-field: key required}"
    [ -r "$file" ] || exit 1
    # Read frontmatter (lines between the first two `---` markers).
    # Match `<key>:` and print everything after the first colon+space.
    # Strip surrounding double quotes from the value.
    awk -v k="$key" '
      BEGIN { in_fm = 0; done = 0 }
      /^---[[:space:]]*$/ {
        if (in_fm == 0) { in_fm = 1; next }
        else { done = 1; exit }
      }
      in_fm == 1 && done == 0 {
        # Match leading "key:" and capture remainder.
        if (match($0, "^" k "[[:space:]]*:[[:space:]]*")) {
          v = substr($0, RLENGTH + 1)
          # Strip trailing whitespace.
          sub(/[[:space:]]+$/, "", v)
          # Strip surrounding double quotes (only if both ends are quoted).
          if (v ~ /^".*"$/) {
            v = substr(v, 2, length(v) - 2)
          }
          print v
          exit
        }
      }
    ' "$file"
    ;;
  set-field)
    file="${1:?set-field: file required}"
    key="${2:?set-field: key required}"
    value="${3:?set-field: value required}"
    [ -w "$file" ] || { echo "set-field: file not writable: $file" >&2; exit 1; }

    tmp_out=$(mktemp -t review-loop-fm.XXXXXX)
    # Decide quoting: timestamps, UUIDs, SHAs, statuses don't need quotes for our
    # consumer (get-field strips them anyway). Use quotes for ISO timestamps and
    # session UUIDs to be safe; leave numerics/null/bare words bare.
    case "$value" in
      null|true|false)                       q="$value" ;;
      *[!0-9]*|"")                           q="\"$value\"" ;;   # any non-digit → quoted
      *)                                     q="$value" ;;        # all digits → bare
    esac

    found=0
    awk -v k="$key" -v v="$q" '
      BEGIN { in_fm = 0; done = 0; found = 0 }
      /^---[[:space:]]*$/ {
        if (in_fm == 0) { in_fm = 1; print; next }
        else if (done == 0) { done = 1; print; next }
        else { print; next }
      }
      in_fm == 1 && done == 0 {
        if (match($0, "^" k "[[:space:]]*:")) {
          printf "%s: %s\n", k, v
          found = 1
          next
        }
      }
      { print }
      END { exit (found ? 0 : 1) }
    ' "$file" > "$tmp_out" && found=1 || found=0

    if [ "$found" -eq 0 ]; then
      rm -f "$tmp_out"
      echo "set-field: key '$key' not present in frontmatter" >&2
      exit 1
    fi
    mv "$tmp_out" "$file"
    ;;
  compute-sha)
    python3 <(cat <<'PY'
import hashlib, re, sys
lines = []
for raw in sys.stdin:
    s = raw.rstrip()
    # Only keep bullet lines starting with "- ["
    if not s.lstrip().startswith("- ["):
        continue
    # Collapse internal whitespace; strip leading "- " for normalization stability
    s = re.sub(r"\s+", " ", s).strip()
    lines.append(s)
lines.sort()
joined = "\n".join(lines).encode("utf-8")
print(hashlib.sha256(joined).hexdigest()[:8])
PY
)
    ;;
  sentinel-present)
    file="${1:?sentinel-present: file required}"
    [ -r "$file" ] || exit 1
    # Read all lines, keep the last non-blank one.
    last=$(awk 'NF { last = $0 } END { print last }' "$file")
    [ "$last" = "<!-- CODEX_DONE -->" ]
    ;;
  append-phase)
    file="${1:?append-phase: file required}"
    [ -f "$file" ] || { echo "append-phase: file does not exist" >&2; exit 1; }
    # Ensure trailing newline before separator.
    [ -z "$(tail -c 1 "$file")" ] || printf '\n' >> "$file"
    printf '\n---\n\n' >> "$file"
    cat >> "$file"
    # Final newline.
    [ -z "$(tail -c 1 "$file")" ] || printf '\n' >> "$file"
    ;;
  check-integrity)
    file="${1:?check-integrity: file required}"
    [ -r "$file" ] || { echo "check-integrity: cannot read $file" >&2; exit 1; }
    python3 <(cat <<'PY'
import re, sys
path = sys.argv[1]
text = open(path).read()

# Split frontmatter and body
m = re.match(r'^---\s*\n(.*?)\n---\s*\n', text, re.DOTALL)
if not m:
    print("check-integrity: missing or malformed frontmatter", file=sys.stderr)
    sys.exit(1)
fm_text = m.group(1)
body = text[m.end():]

required = [
    "session_id", "status", "phase", "topic", "base_ref",
    "last_claude_review_sha", "created_at", "updated_at",
    "termination_reason",
]
fm_keys = set()
for line in fm_text.splitlines():
    mk = re.match(r'\s*([A-Za-z_][A-Za-z0-9_]*)\s*:', line)
    if mk:
        fm_keys.add(mk.group(1))
missing = [k for k in required if k not in fm_keys]
if missing:
    print(f"check-integrity: frontmatter missing keys: {','.join(missing)}", file=sys.stderr)
    sys.exit(1)

# Parse phase number from frontmatter
m_phase = re.search(r'^\s*phase\s*:\s*(\d+)', fm_text, re.MULTILINE)
if not m_phase:
    print("check-integrity: phase not numeric", file=sys.stderr)
    sys.exit(1)
phase = int(m_phase.group(1))

# Find all phase headings in body, in document order.
EM = "—"  # em dash
heading_re = re.compile(rf'^## Phase (\d+) {EM} (Claude Review|Codex Response)\s*$', re.MULTILINE)
found = [(int(mm.group(1)), mm.group(2), mm.start()) for mm in heading_re.finditer(body)]

# Expected sequence: for i in 1..phase: (i, "Claude Review"), (i, "Codex Response")
expected = []
for i in range(1, phase + 1):
    expected.append((i, "Claude Review"))
    expected.append((i, "Codex Response"))

if len(found) != len(expected):
    print(f"check-integrity: expected {len(expected)} phase headings, found {len(found)}", file=sys.stderr)
    sys.exit(1)

for (gi, gt, _), (ei, et) in zip(found, expected):
    if (gi, gt) != (ei, et):
        print(f"check-integrity: heading mismatch: found Phase {gi} {gt}, expected Phase {ei} {et}", file=sys.stderr)
        sys.exit(1)

# Verify each Codex Response section ends with sentinel before the next heading (or EOF).
positions = [pos for _, _, pos in found] + [len(body)]
for idx, (i, kind, pos) in enumerate(found):
    if kind != "Codex Response":
        continue
    end = positions[idx + 1]
    section = body[pos:end]
    last = None
    for ln in section.splitlines():
        stripped = ln.strip()
        if stripped and stripped != "---":
            last = ln
    if last != "<!-- CODEX_DONE -->":
        print(f"check-integrity: Phase {i} Codex Response missing sentinel as final non-blank line (got: {last!r})", file=sys.stderr)
        sys.exit(1)

sys.exit(0)
PY
) "$file"
    ;;
  init-loop)
    file="${1:?init-loop: file required}"
    topic="${2:?init-loop: topic required}"
    base_ref="${3:?init-loop: base_ref required}"
    [ -e "$file" ] && { echo "init-loop: file already exists: $file" >&2; exit 1; }
    mkdir -p "$(dirname "$file")"
    now=$(date -u +%Y-%m-%dT%H:%M:%SZ)
    cat > "$file" <<EOF
---
session_id: ""
status: claude_reviewing
phase: 1
topic: "$topic"
base_ref: "$base_ref"
last_claude_review_sha: ""
created_at: "$now"
updated_at: "$now"
termination_reason: null
---
EOF
    ;;
  stop-flag-set)
    base="${1:?stop-flag-set: base path required}"
    mkdir -p "$(dirname "$base")"
    touch "$base.stop"
    ;;
  stop-flag-check)
    base="${1:?stop-flag-check: base path required}"
    [ -f "$base.stop" ]
    ;;
  stop-flag-clear)
    base="${1:?stop-flag-clear: base path required}"
    rm -f "$base.stop"
    ;;
  codex-start-new)
    prompt_file="${1:?codex-start-new: prompt file required}"
    log_file="${2:?codex-start-new: log file required}"
    [ -r "$prompt_file" ] || { echo "codex-start-new: prompt unreadable" >&2; exit 1; }
    if ! codex exec \
        --sandbox workspace-write \
        --skip-git-repo-check \
        --json \
        "$(cat "$prompt_file")" \
        > "$log_file" 2>&1; then
      echo "codex-start-new: codex exec failed (see $log_file)" >&2
      exit 1
    fi
    # `|| true` on each pipeline so a non-matching grep does not trip
    # set -e + pipefail inside the command substitution and skip later fallbacks.
    sid=$(grep -o '"session_id":"[0-9a-f-]\{8,\}"' "$log_file" \
            | head -1 \
            | cut -d'"' -f4 || true)
    if [ -z "$sid" ]; then
      # codex >= 0.125 emits {"type":"thread.started","thread_id":"<uuid>"} in --json mode.
      sid=$(grep -o '"thread_id":"[0-9a-f-]\{8,\}"' "$log_file" \
              | head -1 \
              | cut -d'"' -f4 || true)
    fi
    if [ -z "$sid" ]; then
      sid=$(grep -Eo '[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}' "$log_file" | head -1 || true)
    fi
    if [ -z "$sid" ]; then
      echo "codex-start-new: could not extract session_id (see $log_file)" >&2
      exit 1
    fi
    printf '%s\n' "$sid"
    ;;
  codex-start-resume)
    sid="${1:?codex-start-resume: session_id required}"
    prompt_file="${2:?codex-start-resume: prompt file required}"
    log_file="${3:?codex-start-resume: log file required}"
    [ -r "$prompt_file" ] || { echo "codex-start-resume: prompt unreadable" >&2; exit 1; }
    # --sandbox / --skip-git-repo-check are flags on the parent `codex exec`
    # command, not on the `resume` subcommand. They must come before `resume`,
    # otherwise codex errors with `unexpected argument '--sandbox'`.
    codex exec \
      --sandbox workspace-write \
      --skip-git-repo-check \
      resume "$sid" \
      "$(cat "$prompt_file")" \
      > "$log_file" 2>&1
    ;;
  summarize-loop)
    # Print a per-phase digest of a review file: for every Codex Response
    # section, emit one short headline + the "Files changed" line. Ends with an
    # aggregate file count. Used at every termination point.
    file="${1:?summarize-loop: file required}"
    [ -r "$file" ] || { echo "summarize-loop: cannot read $file" >&2; exit 1; }
    python3 - "$file" <<'PY'
import re, sys

text = open(sys.argv[1]).read()
parts = re.split(r'(?m)^## Phase (\d+) — Codex Response\s*$', text)
# parts = [preamble, phase_n, body, phase_n, body, ...]
phases = []
for i in range(1, len(parts), 2):
    phase = int(parts[i])
    body = parts[i + 1]
    end = body.find("\n## Phase ")
    if end != -1:
        body = body[:end]
    files = ""
    headline = ""
    for line in body.splitlines():
        s = line.strip()
        if not s or s == "---" or s == "<!-- CODEX_DONE -->":
            continue
        m = re.match(r'\*\*Files changed\*\*:\s*(.*)', s)
        if m:
            if not files:
                files = m.group(1).strip()
            continue
        if s.startswith("**") and s.endswith("**"):
            continue
        if not headline:
            headline = s
    phases.append((phase, headline, files))

if not phases:
    print("(no codex responses recorded)")
    sys.exit(0)

all_files = set()
for _, _, files in phases:
    for f in (x.strip() for x in files.split(",")):
        if f:
            all_files.add(f)

print(f"Phases run: {len(phases)}    Files touched: {len(all_files)}")
print()
for phase, headline, files in phases:
    print(f"Phase {phase}:")
    if headline:
        # Trim very long headlines so the digest stays scannable.
        if len(headline) > 200:
            headline = headline[:197] + "..."
        print(f"  • {headline}")
    if files:
        print(f"  Files: {files}")
PY
    ;;
  resolve-last-session)
    # Print the UUID of the most-recently-active codex session whose recorded
    # cwd is inside the given repo root. Empty stdout (exit 0) if none found —
    # the caller decides whether that's fatal.
    repo_root="${1:?resolve-last-session: repo root required}"
    sess_dir="$HOME/.codex/sessions"
    [ -d "$sess_dir" ] || exit 0
    python3 - "$repo_root" "$sess_dir" <<'PY'
import json, os, re, sys, glob

repo_root = sys.argv[1].rstrip("/")
sess_dir = sys.argv[2]
files = glob.glob(os.path.join(sess_dir, "**", "rollout-*.jsonl"), recursive=True)
files.sort(key=os.path.getmtime, reverse=True)
uuid_re = re.compile(r'([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})\.jsonl$')

for f in files:
    try:
        with open(f, "r", encoding="utf-8", errors="replace") as fp:
            first = fp.readline()
        if not first.strip():
            continue
        rec = json.loads(first)
    except Exception:
        continue
    if rec.get("type") != "session_meta":
        continue
    cwd = (rec.get("payload") or {}).get("cwd") or ""
    if cwd == repo_root or cwd.startswith(repo_root + "/"):
        m = uuid_re.search(f)
        if m:
            print(m.group(1))
            break
PY
    ;;
  *)
    echo "helpers.sh: unknown subcommand: $cmd" >&2
    exit 2
    ;;
esac
