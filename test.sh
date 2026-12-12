#!/bin/sh
# Runs the test suite. Usage: ./test.sh [swift test arguments…]
#
# With only the Command Line Tools installed (no Xcode), SwiftPM doesn't find
# Swift Testing on its own: the generated test runner compiles without it and
# `swift test` "passes" having run nothing. This adds the CLT framework path,
# turns off cross-import overlays (the CLT's _Testing_Foundation overlay ships
# without its module), and fails if no test actually ran.
set -eu
cd "$(dirname "$0")"

FLAGS=""
CLT=/Library/Developer/CommandLineTools
if [ "$(xcode-select -p)" = "$CLT" ]; then
  FW="$CLT/Library/Developer/Frameworks"
  FLAGS="-Xswiftc -F -Xswiftc $FW -Xswiftc -Xfrontend -Xswiftc -disable-cross-import-overlays -Xlinker -rpath -Xlinker $FW"
fi

LOG="$(mktemp)"
trap 'rm -f "$LOG"' EXIT
# shellcheck disable=SC2086
swift test $FLAGS "$@" 2>&1 | tee "$LOG"
STATUS=$(grep -c "Test run with" "$LOG" || true)
if grep -qE "Test run with .* (failed|issue)" "$LOG"; then exit 1; fi
if [ "$STATUS" = "0" ]; then
  echo "test.sh: no tests ran" >&2
  exit 1
fi
