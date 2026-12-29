"""Exercise both driver entry points without Docker, the network or a host package install."""
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest


SCRIPTS = Path(__file__).resolve().parents[1] / 'scripts'


class DependencyDirectory(unittest.TestCase):
    def setUp(self):
        area = tempfile.TemporaryDirectory()
        self.addCleanup(area.cleanup)
        self.root = Path(area.name)
        self.env = dict(PATH=str(self.root) + ':/usr/bin:/bin', TMPDIR=area.name,
                        WORK_DIR=str(self.root / 'work'), OUTPUT_DIR=str(self.root / 'out'),
                        ROS_DISTRO='noetic', XGC2_DEB_ARCH='amd64')
        self.old = self.root / 'work/xgc2-product-debs'
        self.old.mkdir(parents=True)
        (self.old / 'previous.deb').write_bytes(b'prior')

    def test_unexpected_entries_and_links_are_not_fetched_into(self):
        hidden = self.root / 'hidden'
        hidden.mkdir()
        (hidden / '.interrupted').touch()
        link = self.root / 'linked'
        empty = self.root / 'empty'
        empty.mkdir()
        link.symlink_to(empty, target_is_directory=True)
        # A future regression must fail locally, never call a repository.
        shutil.copy(SCRIPTS / 'fetch_runtime_debs.sh', self.root)
        for path in [self.old, hidden, link]:
            with self.subTest(path=path):
                got = subprocess.run(['bash', self.root / 'fetch_runtime_debs.sh', path],
                                     env=self.env, capture_output=True, text=True)
                self.assertEqual(got.returncode, 1)
                self.assertIn('empty private download directory', got.stderr)
        self.assertEqual((self.old / 'previous.deb').read_bytes(), b'prior')

    def test_fresh_per_call_and_cleanup_after_interrupted_download(self):
        docker = self.root / 'docker'
        docker.write_text("""#!/bin/sh
case "$*" in
  pull*) exit 0 ;;
  *ROS_DISTRO*) echo noetic ;;
  *--print-architecture*) echo amd64 ;;
  *) exit 90 ;;
esac
""")
        fetch = self.root / 'fetch_runtime_debs.sh'
        fetch.write_text("""#!/bin/bash
set -eu
test -d "$1"
test -z "$(ls -A "$1")"
echo "$1" >> "$TMPDIR/log"
touch "$1/test.deb"
exit 72
""")
        for path in (docker, fetch):
            path.chmod(0o755)
        for entry in ('build_debs_in_docker.sh', 'check_source_workspace_in_docker.sh'):
            copied = shutil.copy(SCRIPTS / entry, self.root)
            result = subprocess.run(['bash', copied], env=self.env, capture_output=True, text=True)
            self.assertEqual(result.returncode, 72, result.stderr)
        paths = (self.root / 'log').read_text().splitlines()
        self.assertEqual(len(set(paths)), 2)
        for path in paths:
            self.assertEqual(Path(path).parent, self.root)
            self.assertFalse(Path(path).exists())
        self.assertEqual((self.old / 'previous.deb').read_bytes(), b'prior')


if __name__ == '__main__':
    unittest.main()
