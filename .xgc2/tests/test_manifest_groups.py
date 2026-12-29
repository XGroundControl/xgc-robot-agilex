#!/usr/bin/env python3
"""Exercise independent build groups using real minimal Debian packages."""
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

TOOL = Path(__file__).resolve().parents[1] / "scripts/xgc2_artifact_manifest.py"


class Groups(unittest.TestCase):
    def test_disjoint_groups_and_collision(self):
        args = ["--source-sha", "a" * 40, "--distribution", "focal", "--architecture", "amd64",
                "--product", "xgc-agilex-onboard-ros1", "--product-version", "0.2.0-41",
                "--ci-run-id", "test"]
        tool = [sys.executable, str(TOOL)]
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            manifests = []
            for part in ["chassis", "sensors"]:
                lane = root / "inputs" / part
                (lane / "debs").mkdir(parents=True)
                meta = lane / "source/DEBIAN"
                meta.mkdir(parents=True)
                meta.chmod(0o755)
                (meta / "control").write_text(
                    f"Package: test-{part}\nVersion: 0.2.0-41\nArchitecture: amd64\n"
                    "Maintainer: XGroundControl Maintainers <apt@xgroundcontrol.com>\n"
                    "Description: Local manifest test\n")
                subprocess.run(["dpkg-deb", "--build", str(meta.parent),
                                str(lane / "debs" / (part + ".deb"))], check=True)
                subprocess.run([*tool, "build", *args, "--deb-dir", str(lane / "debs"),
                                "--output-dir", str(lane / "claims"), "--ci-workflow", "test",
                                "--ci-workflow-ref", "test-ref"], check=True)
                source, = (lane / "claims").glob("*.json")
                manifests.append(source)
            self.assertEqual(manifests[0].name, manifests[1].name)
            cmd = [*tool, "verify-build", *args, "--artifact-dir", str(root / "inputs"),
                   "--deb-output-dir", str(root / "packages"),
                   "--manifest-output-dir", str(root / "claims")]
            subprocess.run(cmd, check=True)
            subprocess.run(cmd, check=True)
            claims = list((root / "claims").glob("*.json"))
            self.assertEqual(len(claims), 2)
            self.assertEqual({p.read_bytes() for p in claims}, {p.read_bytes() for p in manifests})
            self.assertEqual({e["file"] for p in claims for e in json.loads(p.read_text())["debs"]},
                             {p.name for p in (root / "packages").glob("*.deb")})
            claims[0].write_text("preserved")
            result = subprocess.run(cmd, capture_output=True, text=True)
            self.assertNotEqual(result.returncode, 0)
            self.assertIn("conflicting build output", result.stderr)
            self.assertEqual(claims[0].read_text(), "preserved")


if __name__ == "__main__":
    unittest.main()
