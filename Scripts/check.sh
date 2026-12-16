#!/bin/bash
# Quality gate: generate, format, lint, build and test. Exits non-zero on the first failure.
set -euo pipefail

cd "$(dirname "$0")/.."
export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"

SCHEME=AtelierGallery
UI_SCHEME=AtelierGalleryUITests
RUNTIME_PREFIX="com.apple.CoreSimulator.SimRuntime.iOS-27-2"
PREFERRED_DEVICES=("iPhone 17" "iPhone 18 Pro" "iPhone Air")

step() { printf '\n==> %s\n' "$1"; }

step "xcodegen generate"
xcodegen generate --quiet

step "swift-format"
xcrun swift-format format --in-place --recursive --parallel AtelierGallery AtelierGalleryTests
xcrun swift-format lint --strict --recursive --parallel AtelierGallery AtelierGalleryTests

step "swiftlint"
swiftlint lint --strict --quiet

step "simulator"
# Only the generic iOS 27.2 runtime: device-specific 27.2 runtimes share the version but not the device set.
devices_json=$(xcrun simctl list devices available --json)
pick_device() {
  jq -r --arg prefix "$RUNTIME_PREFIX" --arg name "$1" '
    .devices | to_entries[]
    | select(.key == $prefix)
    | .value[]
    | select(.isAvailable and ($name == "" and (.name | startswith("iPhone")) or .name == $name))
    | "\(.udid)\t\(.name)"' <<<"$devices_json" | head -n 1
}
device=""
if [[ -n "${CHECK_SIMULATOR_UDID:-}" ]]; then
  # A dedicated simulator, so the gate doesn't share one that is in use elsewhere.
  device=$(jq -r --arg prefix "$RUNTIME_PREFIX" --arg udid "$CHECK_SIMULATOR_UDID" '
    .devices[$prefix][]? | select(.isAvailable and .udid == $udid) | "\(.udid)\t\(.name)"' <<<"$devices_json")
  if [[ -z "$device" ]]; then
    echo "error: CHECK_SIMULATOR_UDID $CHECK_SIMULATOR_UDID is not an available iOS 27.2 simulator" >&2
    exit 1
  fi
fi
for name in "${PREFERRED_DEVICES[@]}" ""; do
  [[ -n "$device" ]] && break
  device=$(pick_device "$name")
done
if [[ -z "$device" ]]; then
  echo "error: no available iPhone simulator on the iOS 27.2 runtime" >&2
  exit 1
fi
udid=${device%%$'\t'*}
echo "Using ${device#*$'\t'} (iOS 27.2, $udid)"
destination="platform=iOS Simulator,id=$udid"

run_xcodebuild() {
  if command -v xcbeautify >/dev/null; then
    xcodebuild "$@" 2>&1 | xcbeautify --quieter
  else
    xcodebuild -quiet "$@" 2>&1 | sed -E '/IDETestOperationsObserverDebug|^Testing started$|^Writing result bundle|xcresult$|^$/d'
  fi
}

results_dir=$(mktemp -d)
trap 'rm -rf "$results_dir"' EXIT

# The UI tests only build here, so they can't rot. They build first because both schemes share the app product,
# and the unit-test build must be the one that embeds its test bundle.
step "build-for-testing (UI tests, not run)"
run_xcodebuild build-for-testing -scheme "$UI_SCHEME" -destination "$destination"

step "build-for-testing"
run_xcodebuild build-for-testing -scheme "$SCHEME" -destination "$destination"

step "test-without-building"
run_xcodebuild test-without-building -scheme "$SCHEME" -destination "$destination" \
  -resultBundlePath "$results_dir/Tests.xcresult"

summary=$(xcrun xcresulttool get test-results summary --path "$results_dir/Tests.xcresult")
passed=$(jq -r '.passedTests' <<<"$summary")
total=$(jq -r '.totalTestCount' <<<"$summary")
if [[ "$passed" != "$total" || "$total" == "0" ]]; then
  echo "check.sh: FAIL, $passed of $total tests passed" >&2
  exit 1
fi
echo
echo "check.sh: PASS, $total tests"
