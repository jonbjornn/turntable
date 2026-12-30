#!/bin/bash
# Runs tests on the newest iPhone simulator and prints what matters from the log.
#   scripts/test.sh <log> <xcodebuild arguments…>
# The simulator starts while the tests are built, and they wait until it's ready. On GitHub's Macs that takes minutes, and
# an app that's launched in the middle of it can time out.
# GitHub tells only this script when a run is cancelled, so it stops everything itself. Otherwise the next run would wait
# for these tests to end.
set -uo pipefail
log=$1; shift
phone=$("$(dirname "$0")/newest-iphone.sh") || exit 1
trap 'kill $(jobs -p) 2>/dev/null; exit 130' INT TERM
work() {
  xcodebuild "$@" -destination "id=$phone" -derivedDataPath build >> "$log" 2>&1 &
  wait $!
}
: > "$log"
xcrun simctl bootstatus "$phone" -b >> "$log" 2>&1 &
ready=$!
work build-for-testing "$@" && wait $ready && work test-without-building "$@"
status=$?
grep -E "error:|warning: .*swift|Test Case .*(passed|failed)|Executed [1-9]|MB file" "$log" | sort -u | head -90
exit $status
