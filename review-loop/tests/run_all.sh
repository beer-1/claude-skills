#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
export HELPERS="$(cd .. && pwd)/helpers.sh"

total_pass=0
total_fail=0
fail_list=()

for t in test_*.sh; do
  [ -f "$t" ] || continue
  echo "==> $t"
  if bash "$t"; then
    total_pass=$((total_pass + 1))
  else
    total_fail=$((total_fail + 1))
    fail_list+=("$t")
  fi
done

echo
echo "============================================"
echo "Files: $total_pass passed, $total_fail failed"
if [ "$total_fail" -gt 0 ]; then
  printf '  Failed: %s\n' "${fail_list[@]}"
  exit 1
fi
