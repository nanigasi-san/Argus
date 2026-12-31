#!/usr/bin/env bash
# Run all native XCTest + Flutter E2E suites on an iOS Simulator via xcodebuild.
set -euo pipefail
device_id="${1:?Usage: bash scripts/run_ios_e2e.sh <simulator-udid>}"
suite_timeout="${E2E_IOS_SUITE_TIMEOUT_SECONDS:-1200}"
runner=(python3 scripts/run_ios_build.py --device "$device_id")
if [ "${E2E_IOS_BOOT_SIMULATOR:-false}" != true ]; then
  runner+=(--no-boot)
fi
python3 scripts/run_with_timeout.py "$suite_timeout" "${runner[@]}"
