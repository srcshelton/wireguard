# SPDX-License-Identifier: MIT
import importlib.util
import io
from pathlib import Path
import sys
import unittest
from unittest.mock import patch

script = Path(__file__).resolve().parents[2] / "scripts/test-simulators.py"
spec = importlib.util.spec_from_file_location("simulator_matrix", script)
driver = importlib.util.module_from_spec(spec)
spec.loader.exec_module(driver)


class SimulatorMatrixTests(unittest.TestCase):
    def test_each_destination_runs_all_probes_once(self):
        runtime = {"name": "iOS", "identifier": "runtime", "supportedDeviceTypes": [
            {"name": name, "identifier": name} for name in ("iPhone", "iPad", "iPhone Duo")
        ]}
        udid = "588d3dc3-c64c-4da1-a245-55c0968d1847"
        for family in ("iphone", "ipad", "duo"):
            with self.subTest(family=family), patch.object(sys, "stdout", new_callable=io.StringIO), \
                    patch.object(driver.subprocess, "check_output", return_value=udid), \
                    patch.object(driver.subprocess, "run") as run, patch.object(driver, "test_scan_name") as qr:
                self.assertTrue(driver.test_family(family, [runtime]))
                qr.assert_called_once_with(udid)
                commands = [call.args[0] for call in run.call_args_list]
                for probe in ("test-dns.sh", "test-interface.sh"):
                    self.assertEqual(commands.count([driver.ROOT / "scripts" / probe, udid]), 1)
                self.assertEqual(commands[-1], driver.SIM + ["delete", udid])

    def test_missing_one_family_leaves_qualification_incomplete(self):
        with patch.object(sys, "argv", ["test-simulators.py", "all"]), patch.object(sys, "stderr", new_callable=io.StringIO), \
                patch.object(driver.subprocess, "check_output", return_value='{"runtimes":[]}'), \
                patch.object(driver, "test_family", side_effect=[True, True, False]):
            self.assertEqual(driver.main(), 77)
