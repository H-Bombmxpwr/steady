#!/bin/bash
# Retakes the pictures in docs/images, with invented data (75/App/DocsSeed.swift).
# Usage: scripts/docs-screenshots.sh [simulator name or id] [output folder] [one test, such as testAthlete]
set -euo pipefail
cd "$(dirname "$0")/.."
sim="${1:-iPhone 18 Pro}"
out="${2:-docs/images}"
work="$(mktemp -d)"
trap 'xcrun simctl status_bar "$sim" clear || true; rm -rf "$work"' EXIT

case "$sim" in *-*-*-*-*) dest="id=$sim" ;; *) dest="platform=iOS Simulator,name=$sim" ;; esac
xcrun simctl boot "$sim" 2>/dev/null || true
xcrun simctl bootstatus "$sim" >/dev/null
xcrun simctl status_bar "$sim" override --batteryState discharging --batteryLevel 100 --wifiBars 3 --cellularBars 4 --cellularMode active

mkdir -p "$work/shots" "$out"
TEST_RUNNER_DOCS_SHOTS=1 TEST_RUNNER_SHOTS="$work/shots" xcodebuild test -project 75.xcodeproj -scheme 75 -destination "$dest" \
  ${DERIVED_DATA:+-derivedDataPath "$DERIVED_DATA"} -resultBundlePath "$work/r.xcresult" -parallel-testing-enabled NO \
  -only-testing:75UITests/DocsShots${3:+/$3} > "$work/log" 2>&1 &
run=$!
# xcodebuild can sit for minutes after the last test, so this doesn't wait for it.
while kill -0 $run 2>/dev/null; do
  if grep -q "Test Suite 'Selected tests' \(passed\|failed\)" "$work/log"; then sleep 5; kill -9 $run 2>/dev/null || true; break; fi
  sleep 2
done
wait $run 2>/dev/null || true
grep -E "error:|Executed .* tests" "$work/log" | sort -u || true

for picture in "$work"/shots/*.png; do
  name="$(basename "$picture" .png)"
  sips -s format jpeg -s formatOptions 82 --resampleWidth 660 "$picture" --out "$out/$name.jpg" >/dev/null
  echo "$name"
done
