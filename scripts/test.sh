#!/bin/bash
# Runs tests on the newest iPhone simulator and prints what matters from the log.
#   scripts/test.sh <log> <xcodebuild arguments…>
# GitHub tells only this script when a run is cancelled, so it stops xcodebuild itself. Otherwise the next run would wait
# for these tests to end.
set -uo pipefail
log=$1; shift
xcodebuild test -destination "id=$("$(dirname "$0")/newest-iphone.sh")" -derivedDataPath build "$@" > "$log" 2>&1 &
work=$!
trap 'kill $work 2>/dev/null; exit 130' INT TERM
wait $work; status=$?
grep -E "error:|warning: .*swift|Test Case .*(passed|failed)|Executed [1-9]|MB file" "$log" | sort -u | head -90
exit $status
