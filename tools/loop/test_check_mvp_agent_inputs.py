#!/usr/bin/env python3
"""The agent-input check passes on a copy of the real inputs and refuses
planted structural errors in the manifest and the guide.

The manifest pins no file hashes (they were removed with the SMT stack), so
these cases are what keep the check honest: each plant must be refused for
its own reason.
"""

from __future__ import annotations

import json
import shutil
import subprocess
import sys
import tempfile
import tomllib
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
CHECK = ROOT / "tools" / "loop" / "check_mvp_agent_inputs.py"
MANIFEST = ROOT / "tools" / "loop" / "mvp_agent_manifest.toml"


class AgentInputTests(unittest.TestCase):
    def setUp(self) -> None:
        self.tmp = tempfile.TemporaryDirectory()
        self.root = Path(self.tmp.name)
        data = tomllib.loads(MANIFEST.read_text(encoding="utf-8"))
        for relative in [
            "tools/loop/check_mvp_agent_inputs.py",
            "tools/loop/mvp_agent_manifest.toml",
            data["guide_path"],
            *data["inputs"]["interface_paths"],
        ]:
            target = self.root / relative
            target.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(ROOT / relative, target)

    def tearDown(self) -> None:
        self.tmp.cleanup()

    def run_check(self) -> subprocess.CompletedProcess:
        return subprocess.run([sys.executable, str(self.root / "tools/loop/check_mvp_agent_inputs.py")],
                              capture_output=True, text=True)

    def edit(self, relative: str, old: str, new: str) -> None:
        path = self.root / relative
        text = path.read_text(encoding="utf-8")
        self.assertIn(old, text)
        path.write_text(text.replace(old, new, 1), encoding="utf-8")

    def assert_refused(self, needle: str) -> None:
        result = self.run_check()
        self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
        self.assertIn(needle, json.loads(result.stderr)["error"])

    def test_the_real_inputs_pass(self) -> None:
        result = self.run_check()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(json.loads(result.stdout)["status"], "ok")

    def test_a_changed_gamma_profile_is_refused(self) -> None:
        self.edit("tools/loop/mvp_agent_manifest.toml", 'transition = "deterministic-integer-addition-faulting-outside-i64"',
                  'transition = "deterministic-integer-subtraction-faulting-outside-i64"')
        self.assert_refused("gamma.primitive")

    def test_a_changed_schema_is_refused(self) -> None:
        self.edit("tools/loop/mvp_agent_manifest.toml", '"request_id:string",', '"request:string",')
        self.assert_refused("schema")

    def test_a_missing_interface_file_is_refused(self) -> None:
        (self.root / "src/agent/Firth/Agent/Validation.lean").unlink()
        self.assert_refused("missing file")

    def test_an_interface_without_a_role_is_refused(self) -> None:
        self.edit("tools/loop/mvp_agent_manifest.toml", 'role = "envelope-validation"', 'role = ""')
        self.assert_refused("role")

    def test_a_guide_missing_a_required_section_is_refused(self) -> None:
        self.edit("docs/firth-agent-guide.md", "## 3. Stack effects", "## 3. Stack shapes")
        self.assert_refused("missing required section")


if __name__ == "__main__":
    unittest.main()
