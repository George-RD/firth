#!/usr/bin/env python3
"""The export manifest is read strictly: a wrong `instances` is named."""

import json
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parent))
import update_kernel_exports as exports


class ManifestTests(unittest.TestCase):
    def load(self, **extra):
        entry = {"source": "examples/programs/generic-seqs.firth", "module": "Programs.GenericSeqs", **extra}
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "manifest.json"
            path.write_text(json.dumps([entry]), encoding="utf-8")
            with patch.object(exports, "MANIFEST", path):
                return exports.load_manifest()

    def test_instances_are_optional_names(self) -> None:
        self.assertEqual(self.load()[0][2], [])
        self.assertEqual(self.load(instances=["map[Int,Int]"])[0][2], ["map[Int,Int]"])

    def test_instances_that_are_not_a_list_of_names_are_refused(self) -> None:
        for bad in ("map[Int,Int]", None, {"map": 1}, [1], ["map[Int,Int]", None]):
            with self.subTest(bad=bad), self.assertRaisesRegex(SystemExit, "the instances of Programs.GenericSeqs are not a list of names"):
                self.load(instances=bad)


if __name__ == "__main__":
    unittest.main()
