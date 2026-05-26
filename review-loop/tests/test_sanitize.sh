#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/lib.sh"

# Basic sanitization
got=$(bash "$HELPERS" sanitize-topic "feature/foo-bar")
assert_eq "$got" "feature-foo-bar" "slash-to-dash"

# Lowercase
got=$(bash "$HELPERS" sanitize-topic "FEATURE/Bar")
assert_eq "$got" "feature-bar" "lowercased"

# Allowed chars preserved
got=$(bash "$HELPERS" sanitize-topic "feat_123.v2-rc")
assert_eq "$got" "feat_123.v2-rc" "allowed-chars-preserved"

# Repeated dashes collapsed
got=$(bash "$HELPERS" sanitize-topic "feature///bar")
assert_eq "$got" "feature-bar" "collapsed-repeats"

# Empty input → empty output (caller decides fallback)
got=$(bash "$HELPERS" sanitize-topic "")
assert_eq "$got" "" "empty-input"

# Special chars to dashes
got=$(bash "$HELPERS" sanitize-topic 'foo bar@baz!')
assert_eq "$got" "foo-bar-baz" "special-to-dash-then-collapse"

summarize
