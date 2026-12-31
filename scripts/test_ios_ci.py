"""Regression tests for sequential preparation and complete native test results."""
import json
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import patch

import ios_simulator
import run_ios_build as native


class SimulatorTests(unittest.TestCase):
    def test_selects_only_available_iphones_from_ios_runtimes(self):
        devices = {"devices": {
            "tvOS-26": [{"udid": "tv", "isAvailable": True,
                          "deviceTypeIdentifier": "Apple-TV"}],
            "iOS-26": [
                {"udid": "unavailable", "isAvailable": False,
                 "deviceTypeIdentifier": "iPhone-17-Pro"},
                {"udid": "tablet", "isAvailable": True, "deviceTypeIdentifier": "iPad-Pro"},
                {"udid": "phone", "isAvailable": True, "deviceTypeIdentifier": "iPhone-17-Pro"},
            ],
        }}
        with patch.object(ios_simulator.subprocess, "run", return_value=
                          subprocess.CompletedProcess([], 0, json.dumps(devices))) as run:
            self.assertEqual(ios_simulator.select_device(), "phone")
        self.assertEqual(run.call_count, 1)
        self.assertEqual(run.call_args.kwargs["timeout"], 300)

    def run_boot(self, state="Shutdown", boot_failure=False, gui_failure=False):
        devices = {"devices": {"iOS-26": [{"udid": "device", "state": state}]}}
        commands = []

        def execute(command, **kwargs):
            commands.append((command, kwargs))
            if command[:3] == ["xcrun", "simctl", "boot"] and boot_failure:
                raise subprocess.CalledProcessError(1, command)
            if command[0] == "open" and gui_failure:
                raise subprocess.CalledProcessError(1, command)
            return subprocess.CompletedProcess(command, 0, json.dumps(devices))

        with tempfile.TemporaryDirectory() as directory, \
                patch.object(ios_simulator.subprocess, "run", side_effect=execute):
            ios_simulator.boot("device", Path(directory))
            self.assertTrue(json.loads(Path(directory, "simulator-boot.json").read_text())["ready"])
            if gui_failure:
                self.assertFalse(json.loads(Path(directory, "simulator-boot.json").read_text())["guiOpened"])
        return commands

    def test_cold_boot_requires_bounded_readiness(self):
        commands = self.run_boot()
        self.assertTrue(any(command[:3] == ["xcrun", "simctl", "boot"]
                            for command, _ in commands))
        boot_index = next(index for index, (command, _) in enumerate(commands)
                          if command[:3] == ["xcrun", "simctl", "boot"])
        gui_index = next(index for index, (command, _) in enumerate(commands)
                         if command[0] == "open")
        self.assertLess(boot_index, gui_index, "Simulator GUI must not race simctl boot")
        readiness_index = next(index for index, (command, _) in enumerate(commands)
                               if "bootstatus" in command)
        self.assertLess(readiness_index, gui_index, "Device startup must finish before GUI launch")
        self.assertEqual(commands[readiness_index],
                         (["xcrun", "simctl", "bootstatus", "device", "-b"],
                          {"check": True, "timeout": 420}))
        self.assertEqual(commands[gui_index][1], {"check": True, "timeout": 120})

    def test_already_booted_device_still_requires_readiness(self):
        commands = self.run_boot(state="Booted")
        self.assertFalse(any(command[:3] == ["xcrun", "simctl", "boot"]
                             for command, _ in commands))
        self.assertTrue(any("bootstatus" in command for command, _ in commands))

    def test_boot_errors_are_not_ignored(self):
        with self.assertRaises(subprocess.CalledProcessError):
            self.run_boot(boot_failure=True)

    def test_missing_simulator_gui_does_not_block_xctest(self):
        self.run_boot(gui_failure=True)


class NativeTests(unittest.TestCase):
    def run_native(self, summary=None, failing_action=None, include_e2e=True,
                   e2e_stdout=None):
        if summary is None:
            summary = {"totalTestCount": 5 if include_e2e else 4,
                       "passedTests": 5 if include_e2e else 4,
                       "failedTests": 0, "skippedTests": 0}
        if e2e_stdout is None:
            e2e_stdout = (
                'ARGUS_E2E_SUITE_COUNTS {"integration_test/a_test.dart": 1}\n'
                'ARGUS_E2E_SUMMARY_JSON {"test a": "success"}\n'
            )
        commands = []
        events = []

        def boot(*args):
            events.append("boot")
            if failing_action == "boot":
                raise TimeoutError("boot failed")

        def execute(command, **kwargs):
            commands.append(command)
            if command[:2] == ["flutter", "build"]:
                action = "--config-only"
            elif command[0] == "xcodebuild":
                action = command[1]
            else:
                action = "summary"
            events.append(action)
            if failing_action == action:
                raise subprocess.CalledProcessError(7, command)
            if action == "test-without-building":
                return subprocess.CompletedProcess(command, 0, e2e_stdout, "")
            return subprocess.CompletedProcess(command, 0, json.dumps(summary), "")

        with tempfile.TemporaryDirectory() as directory:
            report = Path(directory)
            e2e_target = report / "ci_all_suites.dart"
            with patch.object(native, "REPORT", report), \
                    patch.object(native, "DERIVED_DATA", report / "DerivedData"), \
                    patch.object(native, "E2E_TARGET", str(e2e_target)), \
                    patch.object(native.generate_e2e_entrypoint, "discover",
                                 return_value=["integration_test/a_test.dart"]), \
                    patch.object(native.generate_e2e_entrypoint, "render",
                                 return_value="// generated\n"), \
                    patch.object(native.ios_simulator, "select_device", return_value="device"), \
                    patch.object(native.ios_simulator, "boot", side_effect=boot), \
                    patch.object(native.subprocess, "run", side_effect=execute):
                if failing_action:
                    with self.assertRaises((subprocess.CalledProcessError, TimeoutError)):
                        native.run_build(include_e2e=include_e2e)
                else:
                    native.run_build(include_e2e=include_e2e)
                    self.assertEqual(json.loads((report / "test-results.json").read_text()), summary)
                    if include_e2e:
                        e2e_report = json.loads((report / "e2e-results.json").read_text())
                        self.assertEqual(e2e_report["totalDartTests"], 1)
                        self.assertEqual(
                            e2e_report["suiteCounts"],
                            {"integration_test/a_test.dart": 1},
                        )
        return commands, events

    def test_unified_run_builds_once_then_boots_and_runs_all_tests(self):
        commands, events = self.run_native(include_e2e=True)
        self.assertEqual(
            events,
            ["--config-only", "build-for-testing", "boot", "test-without-building", "summary"],
        )
        self.assertIn("--config-only", commands[0])
        self.assertIn("--dart-define=ARGUS_IOS_SIMULATOR=true", commands[0])
        self.assertEqual(commands[1][:2], ["xcodebuild", "build-for-testing"])
        self.assertEqual(commands[2][:2], ["xcodebuild", "test-without-building"])
        self.assertIn("platform=iOS Simulator,id=device", commands[1])
        for command in commands[1:3]:
            self.assertFalse(any(arg.startswith(("-only-testing", "-skip-testing")) for arg in command))
        self.assertEqual(commands[1][commands[1].index("-derivedDataPath") + 1],
                         commands[2][commands[2].index("-derivedDataPath") + 1])
        self.assertEqual(commands[2][commands[2].index("-parallel-testing-enabled") + 1], "NO")

    def test_native_only_filters_to_native_runner_tests(self):
        commands, _ = self.run_native(include_e2e=False)
        self.assertIn("--target=lib/main.dart", commands[0])
        self.assertIn("-only-testing:RunnerTests/RunnerTests", commands[2])

    def test_native_failure_at_each_step_prevents_every_later_step(self):
        for step in ("--config-only", "build-for-testing", "boot", "test-without-building", "summary"):
            with self.subTest(step=step):
                _, events = self.run_native(failing_action=step)
                self.assertIn(step, events)
                if step in ("--config-only", "build-for-testing", "boot"):
                    self.assertNotIn("test-without-building", events)
                if step == "test-without-building":
                    self.assertNotIn("summary", events)

    def test_empty_skipped_failed_or_incomplete_results_fail(self):
        summaries = [
            {"totalTestCount": 0, "passedTests": 0, "failedTests": 0, "skippedTests": 0},
            {"totalTestCount": 5, "passedTests": 4, "failedTests": 0, "skippedTests": 1},
            {"totalTestCount": 5, "passedTests": 4, "failedTests": 1, "skippedTests": 0},
            {"totalTestCount": 5, "passedTests": 4, "failedTests": 0, "skippedTests": 0},
        ]
        for summary in summaries:
            with self.subTest(summary=summary), self.assertRaises(ValueError):
                self.run_native(summary=summary)

    def test_missing_discovered_suite_in_e2e_summary_fails(self):
        with self.assertRaises(ValueError):
            self.run_native(
                include_e2e=True,
                e2e_stdout='ARGUS_E2E_SUMMARY_JSON {"test a": "success"}\n',
            )


if __name__ == "__main__":
    unittest.main()
