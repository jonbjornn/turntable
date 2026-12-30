#!/bin/bash
# Runs tests on the newest iPhone simulator and prints what matters from the log.
#   scripts/test.sh <log> <xcodebuild arguments…>
# The tests wait until the simulator is ready, because an app that's launched while it starts can time out. It starts after
# the build: on GitHub's Macs, building beside a simulator that has just started takes twice as long.
# GitHub tells only this script when a run is cancelled, so it stops everything itself. Otherwise the next run would wait
# for these tests to end.
set -uo pipefail
log=$1; shift
phone=$("$(dirname "$0")/newest-iphone.sh") || exit 1
trap 'kill $(jobs -p) 2>/dev/null; exit 130' INT TERM
logged() { "$@" >> "$log" 2>&1 & wait $!; }
tests() { logged xcodebuild "$@" -destination "id=$phone" -derivedDataPath build; }
: > "$log"
tests build-for-testing "$@" && logged xcrun simctl bootstatus "$phone" -b && tests test-without-building "$@"
status=$?
grep -E "error:|warning: .*swift|Test Case .*(passed|failed)|Executed [1-9]|MB file" "$log" | sort -u | head -90
exit $status
