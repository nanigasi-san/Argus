#!/usr/bin/env python3
"""Build iOS app once in parallel with Simulator boot, then run XCTest + Flutter E2E."""
import argparse
from concurrent.futures import ThreadPoolExecutor
import json
from pathlib import Path
import re
import shutil
import subprocess
import sys
import time

import generate_e2e_entrypoint
import ios_simulator


REPORT = Path("build/ios-native-tests")
DERIVED_DATA = REPORT / "DerivedData"
E2E_TARGET = "integration_test/ci_all_suites.dart"
SUMMARY_PREFIX = "ARGUS_E2E_SUMMARY_JSON "
SUITE_COUNTS_PREFIX = "ARGUS_E2E_SUITE_COUNTS "


def parse_prefixed_json(output, prefix):
    for line in reversed(output.splitlines()):
        index = line.find(prefix)
        if index != -1:
            payload = line[index + len(prefix):].strip()
            return json.loads(payload)
    return None


def verify_e2e_suites(discovered_suites, results, suite_counts):
    if not results:
        raise ValueError("Flutter E2E summary JSON was not emitted by FlutterIntegrationTests")
    failed = [name for name, status in results.items() if status != "success"]
    if failed:
        raise ValueError(f"Flutter E2E had failing tests: {failed}")
    if not suite_counts:
        raise ValueError("Flutter E2E suite counts were not emitted")
    for suite in discovered_suites:
        count = suite_counts.get(suite, 0)
        if not isinstance(count, int) or count <= 0:
            raise ValueError(f"Discovered E2E suite did not run: {suite}")
    if sum(suite_counts.values()) != len(results):
        raise ValueError(
            f"Suite count sum ({sum(suite_counts.values())}) did not match "
            f"reported test count ({len(results)})"
        )
    return suite_counts


def run_build(*, include_e2e=True, device=None, boot_simulator=True):
    REPORT.mkdir(parents=True, exist_ok=True)
    device = device or ios_simulator.select_device()
    started = time.monotonic()

    discovered_suites = []
    target = "lib/main.dart"
    if include_e2e:
        root = Path.cwd()
        discovered_suites = generate_e2e_entrypoint.discover(root)
        if not discovered_suites:
            raise ValueError("No E2E test files found in integration_test/ or e2e/.")
        target_path = root / E2E_TARGET
        target_path.write_text(
            generate_e2e_entrypoint.render(discovered_suites, target_path, root),
            encoding="utf-8",
        )
        (REPORT / "suites.txt").write_text("\n".join(discovered_suites) + "\n", encoding="utf-8")
        print(f"Registered all {len(discovered_suites)} E2E files in {E2E_TARGET}", flush=True)
        for suite in discovered_suites:
            print(suite, flush=True)
        target = E2E_TARGET

    arguments = [
        "-workspace", "ios/Runner.xcworkspace",
        "-scheme", "Runner",
        "-configuration", "Debug",
        "-sdk", "iphonesimulator",
        "-derivedDataPath", str(DERIVED_DATA),
        "CODE_SIGNING_ALLOWED=NO",
        "COMPILER_INDEX_STORE_ENABLE=NO",
    ]
    flutter_cmd = [
        "flutter", "build", "ios", "--simulator", "--debug", "--config-only",
        f"--target={target}",
    ]
    if include_e2e:
        flutter_cmd.append("--dart-define=ARGUS_IOS_SIMULATOR=true")

    # Boot the Simulator in parallel with the Xcode build so cold CI runners
    # overlap device startup with compilation and let installd settle.
    with ThreadPoolExecutor(max_workers=1) as executor:
        boot_future = executor.submit(ios_simulator.boot, device, REPORT) if boot_simulator else None
        try:
            subprocess.run(flutter_cmd, check=True)
            # Target one simulator architecture; generic builds can fail Flutter's
            # framework verification with Xcode 27 even when both slices are present.
            subprocess.run(
                ["xcodebuild", "build-for-testing", *arguments,
                 "-destination", f"platform=iOS Simulator,id={device}"],
                check=True,
            )
            build_seconds = time.monotonic() - started
        finally:
            if boot_future is not None:
                boot_future.result()

    build_and_boot_seconds = time.monotonic() - started
    xcresult = REPORT / "Tests.xcresult"
    if xcresult.exists():
        shutil.rmtree(xcresult)

    tests_started = time.monotonic()
    test_cmd = [
        "xcodebuild", "test-without-building", *arguments,
        "-destination", f"platform=iOS Simulator,id={device}",
        "-parallel-testing-enabled", "NO",
        "-resultBundlePath", str(xcresult),
    ]
    if not include_e2e:
        test_cmd.append("-only-testing:RunnerTests/RunnerTests")

    test_process = subprocess.run(
        test_cmd,
        check=True,
        capture_output=True,
        text=True,
    )
    if test_process.stdout:
        print(test_process.stdout, end="", flush=True)
    if test_process.stderr:
        print(test_process.stderr, end="", file=sys.stderr, flush=True)

    summary = subprocess.run([
        "xcrun", "xcresulttool", "get", "test-results", "summary", "--path",
        str(xcresult),
    ], check=True, capture_output=True, text=True, timeout=30)
    result = json.loads(summary.stdout)
    (REPORT / "test-results.json").write_text(summary.stdout, encoding="utf-8")
    if (result["totalTestCount"] <= 0 or result["failedTests"] != 0
            or result["skippedTests"] != 0
            or result["passedTests"] != result["totalTestCount"]):
        raise ValueError("iOS XCTest did not execute every test successfully")

    suite_counts = {}
    if include_e2e:
        combined_output = f"{test_process.stdout}\n{test_process.stderr}"
        e2e_results = parse_prefixed_json(combined_output, SUMMARY_PREFIX)
        raw_suite_counts = parse_prefixed_json(combined_output, SUITE_COUNTS_PREFIX)
        suite_counts = verify_e2e_suites(discovered_suites, e2e_results, raw_suite_counts)
        (REPORT / "e2e-results.json").write_text(
            json.dumps({
                "totalDartTests": len(e2e_results),
                "suiteCounts": suite_counts,
                "tests": e2e_results,
            }, indent=2, sort_keys=True) + "\n",
            encoding="utf-8",
        )
        print(
            f"[e2e] All {len(e2e_results)} Dart E2E tests passed across "
            f"{len(suite_counts)} suites: {suite_counts}",
            flush=True,
        )

    (REPORT / "timings.json").write_text(json.dumps({
        "device": device,
        "includeE2e": include_e2e,
        "buildSeconds": build_seconds,
        "buildAndBootSeconds": build_and_boot_seconds,
        "testsSeconds": time.monotonic() - tests_started,
        "totalSeconds": time.monotonic() - started,
        "e2eSuiteCounts": suite_counts,
    }, indent=2) + "\n", encoding="utf-8")


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--native-only", action="store_true",
                        help="Run only native RunnerTests without Flutter E2E suites.")
    parser.add_argument("--device", default=None,
                        help="Explicit iOS Simulator UDID.")
    parser.add_argument("--no-boot", action="store_true",
                        help="Assume the target Simulator is already booted.")
    args = parser.parse_args(argv)
    run_build(
        include_e2e=not args.native_only,
        device=args.device,
        boot_simulator=not args.no_boot,
    )


if __name__ == "__main__":
    try:
        main()
    except (subprocess.CalledProcessError, subprocess.TimeoutExpired,
            ValueError, OSError, KeyError, StopIteration) as error:
        if isinstance(error, subprocess.CalledProcessError):
            if error.stdout:
                print(error.stdout, end="", flush=True)
            if error.stderr:
                print(error.stderr, end="", file=sys.stderr, flush=True)
        print(f"[error] {error}", file=sys.stderr)
        sys.exit(error.returncode if isinstance(error, subprocess.CalledProcessError) else 1)
