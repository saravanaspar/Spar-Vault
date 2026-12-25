#!/usr/bin/env python3
"""Finish a Flutter web build for hosting.

Checks the offline file list against the build, stamps the cache name, bundles
the fallback fonts, and writes the security headers and the 404 page.
"""
import argparse
from concurrent.futures import ThreadPoolExecutor
import hashlib
import json
from pathlib import Path
import re
import shutil
import sys
import time
import urllib.request

sys.path.insert(0, str(Path(__file__).resolve().parent))
from web_headers import headers_file  # noqa: E402

ROOT = Path(__file__).resolve().parents[1]
FONT_LOCK = Path(__file__).with_name("fallback_fonts.lock")
FONT_HOST = "https://fonts.gstatic.com/s/"
FONT_PATH = re.compile(r"[a-z0-9]+/v[0-9]+/[A-Za-z0-9_.-]+\.woff2")
CACHE_NAME = re.compile(r"^const CACHE = '[^']*';$", re.M)
# Debug symbols and renderers that the JavaScript CanvasKit build never loads.
UNUSED = ("canvaskit/**/*.symbols", "canvaskit/skwasm*", "canvaskit/wimp*", "canvaskit/webparagraph")
NOT_FOUND = """<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="UTF-8">
  <meta name="viewport" content="width=device-width, initial-scale=1">
  <title>Page not found - Spar Vault</title>
  <style>
    body { margin: 0; min-height: 100vh; display: grid; place-content: center; gap: 12px;
      text-align: center; background: #0E1018; color: #F2F1ED; font: 16px/1.5 system-ui, sans-serif; }
    a { color: #E0BB83; }
  </style>
</head>
<body><h1>Page not found</h1><a href="/">Open Spar Vault</a></body>
</html>
"""


def offline_files(worker):
    """Every file named in the offline worker's lists."""
    files = []
    for name in ("CORE", "OPTIONAL", "CANVASKIT", "CANVASKIT_CHROMIUM"):
        match = re.search(rf"^const {name} = \[(.*?)\];", worker, re.M | re.S)
        if not match:
            raise SystemExit(f"spar_offline.js has no {name} list.")
        files += re.findall(r"'([^']*)'", match.group(1))
    return files


def stamp_worker(web):
    """Fail on a missing file, then name the cache after its exact contents."""
    path = web / "spar_offline.js"
    worker = path.read_text()
    files = offline_files(worker)
    missing = [name for name in files if name and not (web / name).is_file()]
    if missing:
        raise SystemExit("The offline list names files this build does not have: " + ", ".join(missing))
    digest = hashlib.sha256()
    for name in sorted(files):
        digest.update(name.encode() + b"\0" + (web / (name or "index.html")).read_bytes())
    info = json.loads((web / "version.json").read_text())
    cache = f"spar-static-{info['version']}-{info['build_number']}-{digest.hexdigest()[:12]}"
    worker, count = CACHE_NAME.subn(f"const CACHE = '{cache}';", worker)
    if count != 1:
        raise SystemExit("spar_offline.js needs exactly one CACHE name.")
    path.write_text(worker)
    return cache


def wanted_fonts(web):
    return sorted(set(FONT_PATH.findall((web / "main.dart.js").read_text())))


def read_lock(path=None):
    pairs = (line.split("  ", 1) for line in (path or FONT_LOCK).read_text().splitlines() if line)
    return {name: digest for digest, name in pairs}


def download(name):
    for attempt in range(4):
        try:
            with urllib.request.urlopen(FONT_HOST + name, timeout=30) as response:
                return response.read()
        except OSError:
            if attempt == 3:
                raise
            time.sleep(2 ** attempt)


def bundle_fonts(web, cache, update_lock=False):
    """Self-host Flutter's fallback fonts so the app never contacts a font server."""
    names = wanted_fonts(web)
    lock = {} if update_lock else read_lock()
    if not update_lock and set(names) != set(lock):
        raise SystemExit("Flutter's fallback fonts changed. Review and rerun with --update-font-lock.")

    def fetch(name):
        saved = cache / name
        data = saved.read_bytes() if saved.is_file() else None
        if data is None or (name in lock and hashlib.sha256(data).hexdigest() != lock[name]):
            data = download(name)
        digest = hashlib.sha256(data).hexdigest()
        if name in lock and digest != lock[name]:
            raise SystemExit(f"Fallback font does not match its recorded checksum: {name}")
        for target in (saved, web / "assets/fallback_fonts" / name):
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_bytes(data)
        return f"{digest}  {name}\n"

    with ThreadPoolExecutor(16) as pool:
        lines = list(pool.map(fetch, names))
    if update_lock:
        FONT_LOCK.write_text("".join(lines))
    return len(lines)


def prepare(web, fonts=True, font_cache=None, update_lock=False):
    if not (web / "index.html").is_file() or not (web / "spar_offline.js").is_file():
        raise SystemExit("Build the Flutter web app first, including spar_offline.js.")
    for pattern in UNUSED:
        for path in list(web.glob(pattern)):
            shutil.rmtree(path) if path.is_dir() else path.unlink()
    cache = stamp_worker(web)
    count = bundle_fonts(web, font_cache or ROOT / "build/fallback_fonts", update_lock) if fonts else 0
    (web / "_headers").write_text(headers_file())
    (web / "404.html").write_text(NOT_FOUND)
    return cache, count


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", nargs="?", default="build/web")
    parser.add_argument("--skip-fonts", action="store_true",
                        help="local builds without network: some scripts and emoji show as boxes")
    parser.add_argument("--font-cache", type=Path, help="keep downloaded fonts here")
    parser.add_argument("--update-font-lock", action="store_true",
                        help="record new checksums after a Flutter upgrade")
    args = parser.parse_args()
    cache, count = prepare(Path(args.directory).resolve(), not args.skip_fonts,
                           args.font_cache, args.update_font_lock)
    print(f"Ready to host: offline cache {cache}, {count} fallback fonts, headers and 404 page.")


if __name__ == "__main__":
    main()
