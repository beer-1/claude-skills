#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/lib.sh"

# Build an isolated fake ~/.codex/sessions tree under a temp HOME so we don't
# poke the user's real sessions or depend on what's there.
TMP=$(mktemp -d -t review-loop-resolve.XXXXXX)
trap 'rm -rf "$TMP"' EXIT

FAKE_HOME="$TMP/home"
SESS="$FAKE_HOME/.codex/sessions/2026/05/15"
mkdir -p "$SESS"

REPO="$TMP/repo"
OTHER_REPO="$TMP/other"
mkdir -p "$REPO" "$OTHER_REPO"

make_session() {
  # $1 = uuid, $2 = cwd, $3 = mtime offset seconds (later = newer)
  local uuid="$1" cwd="$2" off="$3"
  local f="$SESS/rollout-2026-05-15T10-00-00-$uuid.jsonl"
  printf '{"timestamp":"2026-05-15T10:00:00Z","type":"session_meta","payload":{"id":"%s","cwd":"%s"}}\n' \
    "$uuid" "$cwd" > "$f"
  touch -t "20260515$(printf '%04d' "$off")" "$f"
}

OLDER_UUID="019e2ac7-baeb-74f1-8193-baef61308a56"
NEWER_UUID="019e2ad0-1234-7000-8000-aabbccddeeff"
OTHER_UUID="019e2af0-9999-7000-8000-112233445566"

make_session "$OLDER_UUID" "$REPO"          1000
make_session "$NEWER_UUID" "$REPO/subdir"   1500   # newer, inside repo via subdir
make_session "$OTHER_UUID" "$OTHER_REPO"    2000   # newest, but wrong repo

# Newest session whose cwd is inside REPO should win, even from a subdir.
got=$(HOME="$FAKE_HOME" bash "$HELPERS" resolve-last-session "$REPO")
assert_eq "$got" "$NEWER_UUID" "picks-newest-in-repo-including-subdir"

# Wrong repo path returns empty, not the unrelated session.
got=$(HOME="$FAKE_HOME" bash "$HELPERS" resolve-last-session "$TMP/nope")
assert_eq "$got" "" "empty-when-no-match"

# Exact-repo-root match still works.
got=$(HOME="$FAKE_HOME" bash "$HELPERS" resolve-last-session "$OTHER_REPO")
assert_eq "$got" "$OTHER_UUID" "matches-exact-cwd"

# Missing sessions dir is a no-op, not an error.
rm -rf "$FAKE_HOME/.codex"
got=$(HOME="$FAKE_HOME" bash "$HELPERS" resolve-last-session "$REPO")
assert_eq "$got" "" "no-sessions-dir-is-empty"

summarize
