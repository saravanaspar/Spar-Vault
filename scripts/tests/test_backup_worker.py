"""Run cloud-copy tests without third-party dependencies."""
from pathlib import Path
import shutil
import subprocess
import unittest


class BackupWorkerTests(unittest.TestCase):
    @unittest.skipUnless(shutil.which('node'), 'Node.js is needed for browser regression tests')
    def test_backup_worker(self):
        result = subprocess.run(
            ['node', '--test', str(Path(__file__).with_name('backup_worker_test.cjs'))],
            capture_output=True, text=True,
        )
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)


if __name__ == '__main__':
    unittest.main()
