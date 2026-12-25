import importlib.util
import json
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch

SCRIPTS = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(SCRIPTS))
spec = importlib.util.spec_from_file_location("prepare_web", SCRIPTS / "prepare_web.py")
prepare = importlib.util.module_from_spec(spec)
spec.loader.exec_module(prepare)
import web_headers  # noqa: E402

FONT = "notosansjp/v52/abc-DEF_1.woff2"


def build(root):
    """A minimal build that contains every file the real worker lists."""
    worker = (SCRIPTS.parent / "web/spar_offline.js").read_text()
    for name in prepare.offline_files(worker):
        file = root / (name or "index.html")
        file.parent.mkdir(parents=True, exist_ok=True)
        file.write_text(name)
    (root / "main.dart.js").write_text(f'x="{FONT}"')
    (root / "spar_offline.js").write_text(worker)
    (root / "version.json").write_text(json.dumps({"version": "0.2.4", "build_number": "7"}))


class PrepareWebTests(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.web = Path(folder.name) / "web"
        self.fonts = Path(folder.name) / "fonts"
        self.lock = Path(folder.name) / "fonts.lock"
        self.web.mkdir()
        build(self.web)
        self.enterContext(patch.object(prepare, "FONT_LOCK", self.lock))

    def test_cache_name_follows_version_and_content(self):
        first = prepare.stamp_worker(self.web)
        self.assertRegex(first, r"^spar-static-0\.2\.4-7-[0-9a-f]{12}$")
        self.assertIn(f"const CACHE = '{first}';", (self.web / "spar_offline.js").read_text())
        self.assertEqual(prepare.stamp_worker(self.web), first)
        (self.web / "main.dart.js").write_text("changed")
        self.assertNotEqual(prepare.stamp_worker(self.web), first)

    def test_a_listed_file_missing_from_the_build_stops_the_release(self):
        # 0.2.8 listed a file Flutter no longer writes, so offline mode never installed.
        (self.web / "assets/NOTICES").unlink()
        with self.assertRaisesRegex(SystemExit, "assets/NOTICES"):
            prepare.stamp_worker(self.web)

    def test_every_listed_app_asset_is_declared_in_pubspec(self):
        pubspec = (SCRIPTS.parent / "pubspec.yaml").read_text()
        for name in prepare.offline_files((SCRIPTS.parent / "web/spar_offline.js").read_text()):
            if name.startswith(("assets/assets/", "assets/third_party/")):
                source = name.removeprefix("assets/")
                self.assertTrue((SCRIPTS.parent / source).is_file(), source)
                self.assertTrue(source in pubspec or source.rsplit("/", 1)[0] + "/" in pubspec, source)

    def test_fonts_are_pinned_and_served_locally(self):
        with patch.object(prepare, "download", return_value=b"font") as download:
            self.assertEqual(prepare.bundle_fonts(self.web, self.fonts, update_lock=True), 1)
            self.assertEqual((self.web / "assets/fallback_fonts" / FONT).read_bytes(), b"font")
            self.assertEqual(prepare.bundle_fonts(self.web, self.fonts), 1)
            download.assert_called_once()
        (self.fonts / FONT).unlink()
        with patch.object(prepare, "download", return_value=b"tampered"):
            with self.assertRaisesRegex(SystemExit, "recorded checksum"):
                prepare.bundle_fonts(self.web, self.fonts)
        (self.web / "main.dart.js").write_text("no fonts")
        with self.assertRaisesRegex(SystemExit, "--update-font-lock"):
            prepare.bundle_fonts(self.web, self.fonts)

    def test_committed_lock_is_complete(self):
        lock = prepare.read_lock(SCRIPTS / "fallback_fonts.lock")
        self.assertGreater(len(lock), 100)
        for name, digest in lock.items():
            self.assertRegex(name, prepare.FONT_PATH)
            self.assertRegex(digest, r"^[0-9a-f]{64}$")

    def test_hosted_build_gets_headers_and_a_404_page(self):
        prepare.prepare(self.web, fonts=False)
        headers = (self.web / "_headers").read_text()
        self.assertTrue(headers.startswith("/*\n"))
        for name, value in {**web_headers.HEADERS, **web_headers.HOSTED_ONLY}.items():
            self.assertIn(f"  {name}: {value}\n", headers)
        self.assertIn("frame-ancestors 'none'", headers)
        self.assertIn("Page not found", (self.web / "404.html").read_text())


if __name__ == "__main__":
    unittest.main()
