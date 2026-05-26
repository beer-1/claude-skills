#!/usr/bin/env bash
# Tiny test framework for the review-loop skill.

# Set by run_all.sh; default for direct test execution.
: "${HELPERS:=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/helpers.sh}"

_pass=0
_fail=0
_failures=()

assert_eq() {
  local got="$1" want="$2" name="${3:-assert_eq}"
  if [ "$got" = "$want" ]; then
    _pass=$((_pass + 1))
    echo "  PASS: $name"
  else
    _fail=$((_fail + 1))
    _failures+=("$name: got '$got', want '$want'")
    echo "  FAIL: $name (got '$got', want '$want')"
  fi
}

assert_exit() {
  local expected="$1" name="$2"
  shift 2
  local actual=0
  "$@" >/dev/null 2>&1 || actual=$?
  if [ "$actual" = "$expected" ]; then
    _pass=$((_pass + 1))
    echo "  PASS: $name (exit=$actual)"
  else
    _fail=$((_fail + 1))
    _failures+=("$name: exit got $actual, want $expected")
    echo "  FAIL: $name (exit got $actual, want $expected)"
  fi
}

summarize() {
  echo
  echo "  Summary: $_pass passed, $_fail failed"
  if [ "$_fail" -gt 0 ]; then
    printf '    - %s\n' "${_failures[@]}"
    exit 1
  fi
}
