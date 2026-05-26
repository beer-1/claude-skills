#!/usr/bin/env bash
# Symlink every skill directory in this repo into ~/.claude/skills/.
# Idempotent: skips symlinks that already point to the right place;
# refuses to overwrite real directories or wrong symlinks.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TARGET_DIR="$HOME/.claude/skills"
mkdir -p "$TARGET_DIR"

count_ok=0
count_skip=0
count_conflict=0

for src in "$REPO_ROOT"/*/; do
  [ -d "$src" ] || continue
  [ -f "$src/SKILL.md" ] || continue   # only treat dirs with SKILL.md as skills
  name="$(basename "$src")"
  src_abs="${src%/}"
  dest="$TARGET_DIR/$name"

  if [ -L "$dest" ]; then
    current="$(readlink "$dest")"
    if [ "$current" = "$src_abs" ]; then
      echo "  ok      $name (already linked)"
      count_skip=$((count_skip + 1))
      continue
    fi
    echo "  CONFLICT $name: symlink points to $current — leaving untouched"
    count_conflict=$((count_conflict + 1))
    continue
  fi

  if [ -e "$dest" ]; then
    echo "  CONFLICT $name: $dest exists and is not a symlink — leaving untouched"
    count_conflict=$((count_conflict + 1))
    continue
  fi

  ln -s "$src_abs" "$dest"
  echo "  linked  $name -> $src_abs"
  count_ok=$((count_ok + 1))
done

echo
echo "Done: $count_ok new, $count_skip already linked, $count_conflict conflict(s)."
[ "$count_conflict" -eq 0 ]
