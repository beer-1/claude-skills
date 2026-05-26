---
name: review-loop
description: Iterative Claude↔Codex review loop on uncommitted working-tree changes. Use when you want an automated multi-phase review/fix cycle: Claude writes a structured review, delegates fixes to a specific Codex session, and polls until LGTM or stalemate. Invoked as /review-loop with optional --session/--topic/--base/--interval/--stop/--resume arguments.
---

# Review Loop

You are entering or re-entering the review-loop skill. Your job is to drive an iterative review dialogue between yourself and a Codex session, persisted in a single markdown file under `.codex-review-loop/<topic>.md` in the current repo.

Skill helpers live at `~/.claude/skills/review-loop/helpers.sh`. All bash commands below use absolute paths.

## Step 1: Parse Arguments and Determine Mode

Inputs come from the slash-command invocation (e.g., `/review-loop --session abc --topic foo`).

| Flag | Stored as | Default |
|---|---|---|
| `--session <uuid\|last>` | `$SESSION_ARG` | empty (new session) |
| `--topic <name>` | `$TOPIC_ARG` | empty (auto from branch) |
| `--base <ref>` | `$BASE_ARG` | `HEAD` |
| `--interval <sec>` | `$INTERVAL_ARG` | `60` |
| `--stop` | `$MODE=stop` | — |
| `--resume` | `$MODE=resume` | — |
| `--wakeup` | `$WAKEUP_FLAG=1` | unset (only set by ScheduleWakeup re-fires) |

Default `$MODE=start` if neither `--stop` nor `--resume` is present.

Reject `--interval` values outside `[60, 270]` with a clear error message.

`--session last` is sugar for "the codex session I was just talking to in this repo." Resolve it in Step 2 once `$REPO_ROOT` is known.

### Wake-up cadence (overrides ScheduleWakeup's general guidance)

Every `ScheduleWakeup` issued by this skill MUST use `delaySeconds=$INTERVAL_ARG` (default 60s, capped at 270s). Do NOT substitute the 1200s+ "idle fallback" recommended by ScheduleWakeup's generic docs.

Rationale: even though the Codex Bash task is harness-tracked and you'll be re-invoked on its completion, the user wants short, visible "still alive" ticks so a hang is caught within a minute rather than 20+ minutes. The cache cost of a 60s tick is acceptable; treat it as a feature, not waste.

## Step 2: Resolve Topic and Paths

```bash
REPO_ROOT=$(git rev-parse --show-toplevel)
LOOP_DIR="$REPO_ROOT/.codex-review-loop"

if [ -n "$TOPIC_ARG" ]; then
  TOPIC=$(bash ~/.claude/skills/review-loop/helpers.sh sanitize-topic "$TOPIC_ARG")
else
  BRANCH=$(git symbolic-ref --short HEAD 2>/dev/null || true)
  TOPIC=$(bash ~/.claude/skills/review-loop/helpers.sh sanitize-topic "$BRANCH")
  if [ -z "$TOPIC" ]; then
    TOPIC="loop-$(date -u +%Y%m%d-%H%M%S)"
  fi
fi

REVIEW_FILE="$LOOP_DIR/$TOPIC.md"
STOP_BASE="$LOOP_DIR/$TOPIC"
CODEX_LOG="/tmp/codex-loop-$TOPIC.log"
PROMPT_FILE="/tmp/codex-loop-$TOPIC.prompt.txt"
```

If `$SESSION_ARG == "last"`, resolve it now (Codex stores `cwd` in each session's `session_meta` record, so the lookup naturally scopes to this repo):

```bash
if [ "$SESSION_ARG" = "last" ]; then
  RESOLVED=$(bash ~/.claude/skills/review-loop/helpers.sh resolve-last-session "$REPO_ROOT")
  if [ -z "$RESOLVED" ]; then
    echo "No prior codex session found under $REPO_ROOT. Drop --session to start a new one, or pass --session <uuid> explicitly." >&2
    exit 1
  fi
  SESSION_ARG="$RESOLVED"
  echo "Resolved --session last → $SESSION_ARG"
fi
```

## Step 3: Dispatch on Mode

- `$WAKEUP_FLAG = 1` (this is a scheduled re-entry, NOT a user invocation):
  - If `$REVIEW_FILE` does not exist: stale wakeup → print `Stale wakeup for topic 'X' — no review file. Ignoring.` and exit 0. Do NOT register another wakeup.
  - If `status == done`: stale wakeup → print `Stale wakeup for topic 'X' (status=done, reason=<termination_reason>). Ignoring.` and exit 0. Do NOT register another wakeup.
  - If `status == codex_working`: → **Wake Handler Flow**.
  - If `status == claude_reviewing`: unusual (crashed mid-write); surface to user, do not auto-recover, exit.
- `$MODE = stop` → **Stop Flow**.
- `$MODE = resume` → **Resume Flow**.
- `$MODE = start`:
  - If `$REVIEW_FILE` does not exist → **Phase 1 Init Flow**.
  - If `$REVIEW_FILE` exists and `status != done`: refuse — instruct user to use `--resume` or `--stop`.
  - If `$REVIEW_FILE` exists and `status == done`:
    - Resolve the session to reopen with:
      - `STORED_SID=$(bash ~/.claude/skills/review-loop/helpers.sh get-field "$REVIEW_FILE" session_id)`
      - If `$SESSION_ARG` is non-empty: `SID="$SESSION_ARG"` (lets the user point this topic at a different codex session if they really mean it).
      - Else: `SID="$STORED_SID"` — the topic's last-known session is the obvious default; no need to make the user retype it.
    - If `$SID` is still empty (file has no recorded session AND none passed): refuse — the file is malformed; suggest deleting it and starting fresh.
    - Otherwise → **Reopen Flow** with `$SID`.

The `--wakeup` flag is the ONLY way to enter Wake Handler Flow. ScheduleWakeup invocations registered by this skill MUST always include `--wakeup` in the prompt so they can never be confused with a user-initiated reopen.

---

## Phase 1 Init Flow

### 1.1 Prepare directory and gitignore

```bash
mkdir -p "$LOOP_DIR"
bash ~/.claude/skills/review-loop/helpers.sh ensure-gitignore "$REPO_ROOT"
```

### 1.2 Capture the diff

```bash
git diff "$BASE_ARG" > "/tmp/codex-loop-$TOPIC.diff"
```

If empty, abort with "No uncommitted changes against $BASE_ARG."

### 1.3 Write the Phase 1 Claude Review

Read the diff and referenced files. Produce a structured review (substitute `<...>`):

```
## Phase 1 — Claude Review

**Scope**: <one-line summary>

**Findings**:
- [HIGH] <file>:<line> — <description>
- [MED]  <file>:<line> — <description>
- [LOW]  <file>:<line> — <description>

**Diff context (truncated)**:
```diff
<relevant hunks; truncate if oversized>
```
```

The em-dash MUST be U+2014 (`—`).

Write to `/tmp/review-loop-phase1.md`.

### 1.4 Initialize the loop file

```bash
bash ~/.claude/skills/review-loop/helpers.sh init-loop "$REVIEW_FILE" "$TOPIC" "$BASE_ARG"
bash ~/.claude/skills/review-loop/helpers.sh append-phase "$REVIEW_FILE" < /tmp/review-loop-phase1.md
```

### 1.5 Compute findings SHA

```bash
awk '/^\*\*Findings\*\*:/{flag=1; next} /^\*\*/{flag=0} flag' /tmp/review-loop-phase1.md \
  | bash ~/.claude/skills/review-loop/helpers.sh compute-sha > /tmp/review-loop-sha.txt
SHA=$(cat /tmp/review-loop-sha.txt)
bash ~/.claude/skills/review-loop/helpers.sh set-field "$REVIEW_FILE" last_claude_review_sha "$SHA"
```

### 1.6 Write the Codex prompt to $PROMPT_FILE

```bash
cat > "$PROMPT_FILE" <<PROMPT
You are being invoked by Claude Code, which is acting as your reviewer in an
automated Claude↔Codex review loop. Claude has written a structured review of
the current working-tree diff and is delegating the fixes to you.

Review file:

    $REVIEW_FILE

Your task:

1. Read the entire review file.
2. Focus on the most recent "## Phase 1 — Claude Review" section.
3. Address every finding in that section by editing the working tree
   (uncommitted changes only — do NOT commit).
4. When done, APPEND a new section to the same file with this exact format:

       ## Phase 1 — Codex Response

       <free-form description of what you changed and why>

       **Files changed**: <comma-separated list>

       <!-- CODEX_DONE -->

5. The final line MUST be exactly \`<!-- CODEX_DONE -->\` on its own line.
6. If you cannot address some findings, STILL append your response section
   explaining why, then write the sentinel.
7. Do NOT modify any earlier "Phase" section.
8. Do NOT modify the YAML frontmatter.
9. Do NOT add the sentinel anywhere except as the final line.

Phase number to use: 1
Review file: $REVIEW_FILE
PROMPT
```

Em-dashes in the heading examples are U+2014.

### 1.7 Start Codex

**Resume case** (`$SESSION_ARG` set): launch in background via the Bash tool's `run_in_background: true`. NOTE: `--sandbox` and `--skip-git-repo-check` are flags on the parent `codex exec` command and MUST come before the `resume` subcommand — placing them after `resume` makes Codex reject `--sandbox` with `unexpected argument`.

```bash
codex exec \
  --sandbox workspace-write \
  --skip-git-repo-check \
  resume "$SESSION_ARG" \
  "$(cat "$PROMPT_FILE")" \
  > "$CODEX_LOG" 2>&1
```

Set `SID="$SESSION_ARG"`.

**New-session case** (`$SESSION_ARG` empty): foreground via helper (need session_id before scheduling):

```bash
SID=$(bash ~/.claude/skills/review-loop/helpers.sh codex-start-new "$PROMPT_FILE" "$CODEX_LOG")
if [ -z "$SID" ]; then
  if bash ~/.claude/skills/review-loop/helpers.sh sentinel-present "$REVIEW_FILE"; then
    echo "Codex completed work but session_id could not be extracted — see $CODEX_LOG."
    echo "Review file preserved at: $REVIEW_FILE"
    echo "Recover the session UUID from ~/.codex/sessions/ (matches the rollout-*-<uuid>.jsonl filename) and resume with --session <uuid>."
  else
    rm -f "$REVIEW_FILE"
    echo "Codex failed to start — see $CODEX_LOG. Loop aborted."
  fi
  exit 1
fi
```

In this branch, Codex has already finished Phase 1 when the helper returns. Skip `ScheduleWakeup` in Step 1.9 and jump to **Wake Handler Flow** to process the response.

### 1.8 Update frontmatter

```bash
NOW=$(date -u +%Y-%m-%dT%H:%M:%SZ)
bash ~/.claude/skills/review-loop/helpers.sh set-field "$REVIEW_FILE" session_id "$SID"
bash ~/.claude/skills/review-loop/helpers.sh set-field "$REVIEW_FILE" status codex_working
bash ~/.claude/skills/review-loop/helpers.sh set-field "$REVIEW_FILE" updated_at "$NOW"
```

### 1.9 Notify and schedule

Tell user: "Phase 1 review written to `<REVIEW_FILE>`. Codex session `<SID>` invoked. Polling every `<INTERVAL>`s; 30-minute timeout per phase."

Resume case: register `ScheduleWakeup(delaySeconds=<INTERVAL>, prompt="/review-loop --wakeup --topic <TOPIC>", reason="poll codex phase 1")`.

New-session case: jump to Wake Handler immediately.

---

## Reopen Flow

A previously-finished loop (`status: done`) is being re-run by the user against the same codex session for another round — typically after `lgtm` once they've made more working-tree changes. Same review file, fresh phase, same codex session.

### R.1 Read prior state

```bash
PREV_PHASE=$(bash ~/.claude/skills/review-loop/helpers.sh get-field "$REVIEW_FILE" phase)
NEW_PHASE=$((PREV_PHASE + 1))
# $SID was resolved during dispatch (either from --session or from the file's
# stored session_id). If it differs from the stored value, the user pointed the
# topic at a different codex session — record that in R.4.
```

### R.2 Capture the diff

```bash
git diff "$BASE_ARG" > "/tmp/codex-loop-$TOPIC.diff"
```

If empty, abort with "No uncommitted changes against $BASE_ARG — nothing to review."

### R.3 Write the Phase N Claude Review

Same shape as the Phase 1 review (Scope / Findings / Diff context) — just substitute `$NEW_PHASE` for the phase number. No "Previously raised" section: the prior round closed with LGTM, so any new findings are fresh.

Write to `/tmp/review-loop-reopen.md`.

### R.4 Append, compute SHA, update frontmatter

```bash
bash ~/.claude/skills/review-loop/helpers.sh append-phase "$REVIEW_FILE" < /tmp/review-loop-reopen.md

awk '/^\*\*Findings\*\*:/{flag=1; next} /^\*\*/{flag=0} flag' /tmp/review-loop-reopen.md \
  | bash ~/.claude/skills/review-loop/helpers.sh compute-sha > /tmp/review-loop-reopen-sha.txt
SHA=$(cat /tmp/review-loop-reopen-sha.txt)

NOW=$(date -u +%Y-%m-%dT%H:%M:%SZ)
bash ~/.claude/skills/review-loop/helpers.sh set-field "$REVIEW_FILE" phase "$NEW_PHASE"
bash ~/.claude/skills/review-loop/helpers.sh set-field "$REVIEW_FILE" last_claude_review_sha "$SHA"
bash ~/.claude/skills/review-loop/helpers.sh set-field "$REVIEW_FILE" status codex_working
bash ~/.claude/skills/review-loop/helpers.sh set-field "$REVIEW_FILE" termination_reason null
bash ~/.claude/skills/review-loop/helpers.sh set-field "$REVIEW_FILE" base_ref "$BASE_ARG"
bash ~/.claude/skills/review-loop/helpers.sh set-field "$REVIEW_FILE" session_id "$SID"
bash ~/.claude/skills/review-loop/helpers.sh set-field "$REVIEW_FILE" updated_at "$NOW"
```

### R.5 Write the prompt and fire codex

Generate `$PROMPT_FILE` using the same template as **Wake Handler 2.6**, substituting `$NEW_PHASE`. Then fire codex in background with the corrected flag ordering:

```bash
codex exec \
  --sandbox workspace-write \
  --skip-git-repo-check \
  resume "$SID" \
  "$(cat "$PROMPT_FILE")" \
  > "$CODEX_LOG" 2>&1
```

### R.6 Notify and schedule

Tell user: "Reopened topic `<TOPIC>` for phase `<NEW_PHASE>` against codex session `<SID>`. Polling every `<INTERVAL>`s; 30-minute timeout per phase."

Register `ScheduleWakeup(delaySeconds=<INTERVAL>, prompt="/review-loop --wakeup --topic <TOPIC>", reason="poll codex phase <NEW_PHASE> (reopen)")`.

---

## Wake Handler Flow

### 2.1 Stop-flag check

```bash
if bash ~/.claude/skills/review-loop/helpers.sh stop-flag-check "$STOP_BASE"; then
  NOW=$(date -u +%Y-%m-%dT%H:%M:%SZ)
  bash ~/.claude/skills/review-loop/helpers.sh set-field "$REVIEW_FILE" status done
  bash ~/.claude/skills/review-loop/helpers.sh set-field "$REVIEW_FILE" termination_reason aborted
  bash ~/.claude/skills/review-loop/helpers.sh set-field "$REVIEW_FILE" updated_at "$NOW"
  bash ~/.claude/skills/review-loop/helpers.sh stop-flag-clear "$STOP_BASE"
  echo "Loop aborted by user."
  echo
  bash ~/.claude/skills/review-loop/helpers.sh summarize-loop "$REVIEW_FILE"
  echo
  echo "Transcript: $REVIEW_FILE"
  exit 0
fi
```

### 2.2 Sentinel check + timeout

```bash
if ! bash ~/.claude/skills/review-loop/helpers.sh sentinel-present "$REVIEW_FILE"; then
  UPDATED=$(bash ~/.claude/skills/review-loop/helpers.sh get-field "$REVIEW_FILE" updated_at)
  ELAPSED=$(python3 -c "
import datetime
u = datetime.datetime.fromisoformat('$UPDATED'.replace('Z','+00:00'))
n = datetime.datetime.now(datetime.timezone.utc)
print(int((n - u).total_seconds()))
")
  if [ "$ELAPSED" -gt 1800 ]; then
    NOW=$(date -u +%Y-%m-%dT%H:%M:%SZ)
    bash ~/.claude/skills/review-loop/helpers.sh set-field "$REVIEW_FILE" status done
    bash ~/.claude/skills/review-loop/helpers.sh set-field "$REVIEW_FILE" termination_reason aborted_timeout
    bash ~/.claude/skills/review-loop/helpers.sh set-field "$REVIEW_FILE" updated_at "$NOW"
    echo "Codex timed out after 30 minutes."
    echo
    bash ~/.claude/skills/review-loop/helpers.sh summarize-loop "$REVIEW_FILE"
    echo
    echo "Transcript: $REVIEW_FILE"
    exit 0
  fi
  PHASE=$(bash ~/.claude/skills/review-loop/helpers.sh get-field "$REVIEW_FILE" phase)
  echo "Phase $PHASE: still waiting for Codex (${ELAPSED}s elapsed)."
  # Register next ScheduleWakeup with the --wakeup flag so the next re-entry
  # is unambiguously identified as a scheduled poll, not a user invocation.
  # ScheduleWakeup(delaySeconds=$INTERVAL_ARG,
  #                prompt="/review-loop --wakeup --topic <TOPIC>",
  #                reason="poll codex phase <PHASE>")
  exit 0
fi
```

Do NOT mutate the review file while still waiting.

### 2.3 Integrity check

```bash
if ! bash ~/.claude/skills/review-loop/helpers.sh check-integrity "$REVIEW_FILE" 2>/tmp/review-loop-int-err.txt; then
  NOW=$(date -u +%Y-%m-%dT%H:%M:%SZ)
  bash ~/.claude/skills/review-loop/helpers.sh set-field "$REVIEW_FILE" status done
  bash ~/.claude/skills/review-loop/helpers.sh set-field "$REVIEW_FILE" termination_reason corrupted
  bash ~/.claude/skills/review-loop/helpers.sh set-field "$REVIEW_FILE" updated_at "$NOW"
  echo "Review file integrity check failed: $(cat /tmp/review-loop-int-err.txt)"
  echo
  # Best-effort digest even though the file is suspect.
  bash ~/.claude/skills/review-loop/helpers.sh summarize-loop "$REVIEW_FILE" 2>/dev/null || true
  echo
  echo "Transcript: $REVIEW_FILE"
  exit 0
fi
```

### 2.4 Verify response and decide

Read the file. Locate the most recent `## Phase N — Codex Response`. Compare `git diff $BASE_ARG` against the previous Claude review's findings.

For each previous finding: ✓ resolved or ✗ still present.

Scan diff for NEW issues from Codex's edits.

**LGTM** — all resolved, no new issues:

```bash
NOW=$(date -u +%Y-%m-%dT%H:%M:%SZ)
PHASE=$(bash ~/.claude/skills/review-loop/helpers.sh get-field "$REVIEW_FILE" phase)
bash ~/.claude/skills/review-loop/helpers.sh set-field "$REVIEW_FILE" status done
bash ~/.claude/skills/review-loop/helpers.sh set-field "$REVIEW_FILE" termination_reason lgtm
bash ~/.claude/skills/review-loop/helpers.sh set-field "$REVIEW_FILE" updated_at "$NOW"
echo "LGTM. Loop complete after phase $PHASE."
echo
bash ~/.claude/skills/review-loop/helpers.sh summarize-loop "$REVIEW_FILE"
echo
echo "Transcript: $REVIEW_FILE"
exit 0
```

**Continue** — proceed to 2.5.

### 2.5 Draft next review; stalemate check

```bash
CURRENT_PHASE=$(bash ~/.claude/skills/review-loop/helpers.sh get-field "$REVIEW_FILE" phase)
NEW_PHASE=$((CURRENT_PHASE + 1))
```

Compose Phase `$NEW_PHASE`:

```
## Phase <NEW_PHASE> — Claude Review

**Previously raised**:
- ✓ <file>:<line> — resolved
- ✗ <file>:<line> — still present

**New findings**:
- [HIGH] <file>:<line> — <new>

**Diff context (truncated)**:
```diff
<...>
```
```

Write to `/tmp/review-loop-next.md`. Compute SHA:

```bash
awk '/^\*\*New findings\*\*:/{flag=1; next} /^\*\*/{flag=0} flag' /tmp/review-loop-next.md \
  | bash ~/.claude/skills/review-loop/helpers.sh compute-sha > /tmp/review-loop-newsha.txt
NEW_SHA=$(cat /tmp/review-loop-newsha.txt)
PREV_SHA=$(bash ~/.claude/skills/review-loop/helpers.sh get-field "$REVIEW_FILE" last_claude_review_sha)

if [ "$NEW_SHA" = "$PREV_SHA" ]; then
  NOW=$(date -u +%Y-%m-%dT%H:%M:%SZ)
  bash ~/.claude/skills/review-loop/helpers.sh set-field "$REVIEW_FILE" status done
  bash ~/.claude/skills/review-loop/helpers.sh set-field "$REVIEW_FILE" termination_reason stalemate
  bash ~/.claude/skills/review-loop/helpers.sh set-field "$REVIEW_FILE" updated_at "$NOW"
  echo "Stalemate detected. Loop terminated."
  echo
  bash ~/.claude/skills/review-loop/helpers.sh summarize-loop "$REVIEW_FILE"
  echo
  echo "Transcript: $REVIEW_FILE"
  exit 0
fi
```

### 2.6 Append, regenerate prompt, invoke Codex, schedule

```bash
bash ~/.claude/skills/review-loop/helpers.sh append-phase "$REVIEW_FILE" < /tmp/review-loop-next.md
SID=$(bash ~/.claude/skills/review-loop/helpers.sh get-field "$REVIEW_FILE" session_id)
```

Regenerate prompt (rewrite from template; do not patch):

```bash
cat > "$PROMPT_FILE" <<PROMPT
You are being invoked by Claude Code, which is acting as your reviewer in an
automated Claude↔Codex review loop. Claude has written a follow-up review of
the current working-tree diff and is delegating the next round of fixes to you.

Review file:

    $REVIEW_FILE

Your task:

1. Read the entire review file.
2. Focus on the most recent "## Phase $NEW_PHASE — Claude Review" section.
3. Address every finding in that section by editing the working tree
   (uncommitted changes only — do NOT commit).
4. When done, APPEND a new section to the same file with this exact format:

       ## Phase $NEW_PHASE — Codex Response

       <free-form description of what you changed and why>

       **Files changed**: <comma-separated list>

       <!-- CODEX_DONE -->

5. The final line MUST be exactly \`<!-- CODEX_DONE -->\` on its own line.
6. If you cannot address some findings, STILL append your response section
   explaining why, then write the sentinel.
7. Do NOT modify any earlier "Phase" section.
8. Do NOT modify the YAML frontmatter.
9. Do NOT add the sentinel anywhere except as the final line.

Phase number to use: $NEW_PHASE
Review file: $REVIEW_FILE
PROMPT
```

Fire codex in background via Bash tool with `run_in_background: true`. Flag ordering matters: `--sandbox` / `--skip-git-repo-check` belong to `codex exec` and MUST precede the `resume` subcommand.

```bash
codex exec \
  --sandbox workspace-write \
  --skip-git-repo-check \
  resume "$SID" \
  "$(cat "$PROMPT_FILE")" \
  > "$CODEX_LOG" 2>&1
```

Update frontmatter:

```bash
NOW=$(date -u +%Y-%m-%dT%H:%M:%SZ)
bash ~/.claude/skills/review-loop/helpers.sh set-field "$REVIEW_FILE" phase "$NEW_PHASE"
bash ~/.claude/skills/review-loop/helpers.sh set-field "$REVIEW_FILE" last_claude_review_sha "$NEW_SHA"
bash ~/.claude/skills/review-loop/helpers.sh set-field "$REVIEW_FILE" status codex_working
bash ~/.claude/skills/review-loop/helpers.sh set-field "$REVIEW_FILE" updated_at "$NOW"
```

Register next wake-up:
```
ScheduleWakeup(delaySeconds=<INTERVAL_ARG>, prompt="/review-loop --wakeup --topic <TOPIC>", reason="poll codex phase <NEW_PHASE>")
```

---

## Stop Flow

`--stop` does NOT mutate the review file directly (avoids racing with Codex):

```bash
if [ ! -f "$REVIEW_FILE" ]; then
  echo "No active loop for topic '$TOPIC'."
  exit 0
fi
STATUS=$(bash ~/.claude/skills/review-loop/helpers.sh get-field "$REVIEW_FILE" status)
if [ "$STATUS" = "done" ]; then
  echo "Loop for topic '$TOPIC' already finished."
  exit 0
fi
bash ~/.claude/skills/review-loop/helpers.sh stop-flag-set "$STOP_BASE"
echo "Stop requested for topic '$TOPIC'. Loop will terminate on the next wake-up."
```

Do NOT register a wake-up; do NOT modify the review file.

---

## Resume Flow

```bash
if [ ! -f "$REVIEW_FILE" ]; then
  echo "No review file at $REVIEW_FILE — nothing to resume."
  exit 1
fi
STATUS=$(bash ~/.claude/skills/review-loop/helpers.sh get-field "$REVIEW_FILE" status)
if [ "$STATUS" = "done" ]; then
  echo "Loop for topic '$TOPIC' is already done. Start a new loop instead."
  exit 0
fi
```

If `status == codex_working`: jump to **Wake Handler Flow**.

If `status == claude_reviewing`: unusual (crashed mid-write). Surface to user; suggest manual file inspection.

---

## Errors and Edge Cases

- `git rev-parse` fails (not in a repo): abort.
- `--interval` outside `[60, 270]`: reject.
- Diff empty on Phase 1 init: don't create the file.
- Active loop exists for `start` mode: tell user to `--resume` or `--stop`.
- Concurrent topic clash: v1 supports only one active loop.

## End-of-Skill Reminders

- Always re-register `ScheduleWakeup` exactly once when continuing the loop. `delaySeconds` MUST equal `$INTERVAL_ARG` (60–270s) — never substitute the 1200s+ idle default; the user wants minute-grained "still alive" signals. The prompt MUST be `/review-loop --wakeup --topic <TOPIC>` — the `--wakeup` flag prevents a stale re-fire after termination from being mistaken for a user-initiated reopen.
- Never modify the body of an earlier phase section.
- Never modify the frontmatter outside of `set-field` calls.
- At EVERY termination (`lgtm`, `stalemate`, `aborted`, `aborted_timeout`, `corrupted`), run `summarize-loop` to print a per-phase digest of what Codex fixed, then report the final transcript path. The user should not have to open the file to know what changed.
