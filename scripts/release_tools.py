#!/usr/bin/env python3
"""Version, signing, complete-bundle packaging and immutable GitHub releases."""
import argparse
import base64
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import tarfile
import tempfile
import zipfile

ROOT = Path(__file__).resolve().parents[1]
SIGNING = ("ANDROID_KEYSTORE_BASE64", "ANDROID_STORE_PASSWORD", "ANDROID_KEY_PASSWORD", "ANDROID_KEY_ALIAS")

def version(root=ROOT):
    text = (root / "pubspec.yaml").read_text()
    match = re.search(r"^version: ([0-9]+\.[0-9]+\.[0-9]+)\+([1-9][0-9]*)\s*$", text, re.M)
    if not match:
        raise ValueError("pubspec.yaml needs an exact X.Y.Z+positive-build version.")
    return match.group(1), int(match.group(2))

def prop(value):
    # Java Properties is ISO-8859-1. Escape even passwords containing newlines.
    return "".join("\\u%04x" % unit for unit in
                   [int.from_bytes(value.encode("utf-16-be")[i:i+2], "big")
                    for i in range(0, len(value.encode("utf-16-be")), 2)])

def signing(root=ROOT, environ=None):
    env = os.environ if environ is None else environ
    values = [env.get(k, "") for k in SIGNING]
    if not any(values):
        return "debug"
    if not all(values):
        raise ValueError("Configure all four Android signing secrets or remove the partial configuration.")
    raw = base64.b64decode(values[0], validate=True)
    if not raw or len(raw) > 1024 * 1024:
        raise ValueError("Invalid Android signing keystore.")
    directory = root / "android"
    key = directory / "ci-release.jks"
    key.write_bytes(raw); key.chmod(0o600)
    properties = directory / "key.properties"
    properties.write_text("\n".join(f"{k}={prop(v)}" for k, v in zip(
        ("storeFile", "storePassword", "keyPassword", "keyAlias"),
        (str(key.resolve()), values[1], values[2], values[3]))) + "\n")
    properties.chmod(0o600)
    return "release"

def notices(root):
    names = ["LICENSE", "THIRD_PARTY_NOTICES.md", "assets/fonts/LICENSE.txt"]
    names += [p.relative_to(root).as_posix() for p in sorted((root / "third_party/licenses").glob("*.txt"))]
    for name in names:
        if not (root / name).is_file():
            raise ValueError(f"Missing distribution notice: {name}")
    return names

def desktop_runner_name(root, target):
    cmake = root / target / "CMakeLists.txt"
    names = re.findall(
        r'^[ \t]*set\([ \t]*BINARY_NAME[ \t]+"([A-Za-z0-9][A-Za-z0-9_.-]*)"[ \t]*\)[ \t]*(?:#.*)?$',
        cmake.read_text(), re.M)
    if len(names) != 1:
        raise ValueError(f"Expected one literal BINARY_NAME in {target}/CMakeLists.txt.")
    return names[0] + (".exe" if target == "windows" else "")

def web_files(web):
    """The finished web build. Refuses one that skipped scripts/prepare_web.py."""
    for name in ("index.html", "main.dart.js", "_headers", "404.html"):
        if not (web / name).is_file():
            raise ValueError(f"Prepared web build is missing {name}. Run scripts/prepare_web.py first.")
    if "'spar-static-dev'" in (web / "spar_offline.js").read_text():
        raise ValueError("The offline cache has no version. Run scripts/prepare_web.py first.")
    if not any((web / "assets/fallback_fonts").rglob("*.woff2")):
        raise ValueError("Fallback fonts are missing. Run scripts/prepare_web.py without --skip-fonts.")
    return [(p, p.relative_to(web).as_posix()) for p in sorted(web.rglob("*")) if p.is_file()]

def extension_files(root):
    folder = root / "browser"
    if not (folder / "extension/manifest.json").is_file():
        raise ValueError("Browser extension missing.")
    names = ["README.md", "host.py", "install_host.py"]
    names += [p.relative_to(folder).as_posix() for p in sorted((folder / "extension").iterdir()) if p.is_file()]
    return [(folder / name, "browser/" + name) for name in names]

def package(target, mode="release", root=ROOT):
    release, _ = version(root)
    output = root / "dist"; output.mkdir(exist_ok=True)
    prefix = f"Spar_Vault_{release}"
    license_files = notices(root)
    if target == "android":
        # A bare APK installs straight from the phone's browser. Its notices are
        # inside, under Settings > Open-source licenses.
        apk = root / f"build/app/outputs/flutter-apk/app-{mode}.apk"
        if not apk.is_file(): raise ValueError("Android APK missing.")
        dest = output / f"{prefix}_Android{'_Test' if mode == 'debug' else ''}.apk"
        shutil.copyfile(apk, dest)
    elif target == "linux":
        bundle = root / "build/linux/x64/release/bundle"
        runner = desktop_runner_name(root, target)
        if not (bundle / runner).is_file():
            raise ValueError(f"Linux runner missing: {runner}")
        dest = output / f"{prefix}_Linux_x64.tar.gz"
        with tarfile.open(dest, "w:gz") as archive:
            archive.add(bundle, arcname="Spar_Vault")
            for name in license_files:
                archive.add(root / name, arcname=f"Spar_Vault/notices/{name}")
    elif target == "macos":
        apps = list((root / "build/macos/Build/Products/Release").glob("*.app"))
        if len(apps) != 1:
            raise ValueError("Expected one complete macOS app.")
        stage = output / "macos-stage"
        if stage.exists(): shutil.rmtree(stage)
        stage.mkdir()
        shutil.copytree(apps[0], stage / apps[0].name, symlinks=True)
        for name in license_files:
            file = stage / "notices" / name; file.parent.mkdir(parents=True, exist_ok=True); shutil.copyfile(root / name, file)
        dest = output / f"{prefix}_macOS.zip"
        subprocess.run(["ditto", "-c", "-k", "--sequesterRsrc", "--keepParent", str(stage), str(dest)], check=True)
        shutil.rmtree(stage)
    else:
        names = {"windows": "Windows_x64", "web": "Web", "extension": "Browser_Extension"}
        if target not in names: raise ValueError("Unknown build target.")
        dest = output / f"{prefix}_{names[target]}.zip"
        if target == "windows":
            bundle = root / "build/windows/x64/runner/Release"
            runner = desktop_runner_name(root, target)
            if not (bundle / runner).is_file(): raise ValueError(f"Windows runner missing: {runner}")
            files = [(p, "Spar_Vault/" + p.relative_to(bundle).as_posix()) for p in bundle.rglob("*") if p.is_file()]
        elif target == "web":
            files = web_files(root / "build/web")
        else:
            files = extension_files(root)
        with zipfile.ZipFile(dest, "w", zipfile.ZIP_DEFLATED) as archive:
            for path, name in files: archive.write(path, name)
            for name in license_files: archive.write(root / name, "notices/" + name)
    return dest

UPDATE_KEY = "packages/vault_core/lib/src/update.dart"
UPDATE_FILES = {"android": "Android.apk", "linux": "Linux_x64.tar.gz", "macos": "macOS.zip", "windows": "Windows_x64.zip"}

def signed_update(files, release, build, private_key, root=ROOT):
    """What the app's update button reads. The app accepts nothing without this signature."""
    entries = {}
    for platform, ending in UPDATE_FILES.items():
        # A debug-signed Android_Test APK cannot replace the installed app, so it is left out.
        for path in files:
            if path.name == f"Spar_Vault_{release}_{ending}":
                entries[platform] = {"name": path.name, "size": path.stat().st_size,
                                     "sha256": hashlib.sha256(path.read_bytes()).hexdigest()}
    update = json.dumps({"app": "spar-vault", "version": release, "build": build, "files": entries}, separators=(",", ":"))
    expected = re.search(r"updatePublicKey\s*=\s*'([A-Za-z0-9+/=]{44})'", (root / UPDATE_KEY).read_text())
    if not expected: raise ValueError("The app has no update key.")
    with tempfile.TemporaryDirectory() as folder:
        key, text = Path(folder) / "key.pem", Path(folder) / "update"
        key.touch(0o600)
        key.write_text(private_key.strip() + "\n")
        text.write_text(update)
        def openssl(*args):
            return subprocess.run(["openssl", *args], check=True, capture_output=True).stdout
        public = openssl("pkey", "-in", str(key), "-pubout", "-outform", "DER")[-32:]
        if base64.b64encode(public).decode() != expected.group(1):
            raise ValueError("UPDATE_SIGNING_KEY does not belong to the key built into the app.")
        signature = openssl("pkeyutl", "-sign", "-rawin", "-inkey", str(key), "-in", str(text))
    return json.dumps({"update": update, "signature": base64.b64encode(signature).decode()})

def gh(*args, data=None):
    command = ["gh", *args]
    return subprocess.run(command, input=data, text=True, check=True, capture_output=True).stdout

def repository_only_update(repo, base, head):
    """Allow an existing release to survive changes outside application inputs."""
    if not re.fullmatch(r"[0-9a-f]{40}", base):
        return False
    comparison = json.loads(gh("api", f"repos/{repo}/compare/{base}...{head}"))
    if not isinstance(comparison, dict) or comparison.get("status") != "ahead":
        return False
    for field in ("base_commit", "merge_base_commit"):
        commit = comparison.get(field)
        if not isinstance(commit, dict) or commit.get("sha") != base:
            return False
    files = comparison.get("files")
    # GitHub comparison responses include at most 300 files. At that boundary
    # we cannot prove there are no omitted application changes.
    if not isinstance(files, list) or not files or len(files) >= 300:
        return False
    documents = {"README.md", "CHANGELOG.md", "CONTRIBUTING.md", "SECURITY.md", "AUTHORS.md"}
    def allowed(name):
        return isinstance(name, str) and (
            name in documents or name.startswith("docs/") and name.endswith(".md") or
            name.startswith((".github/", "hosting/")) or name == "scripts/release_tools.py" or
            name.startswith("scripts/tests/") and name.endswith((".py", ".cjs")))
    return all(isinstance(file, dict) and allowed(file.get("filename")) and
               ("previous_filename" not in file or allowed(file["previous_filename"]))
               for file in files)

def publish(root=ROOT):
    if os.environ.get("GITHUB_REF") != "refs/heads/main":
        raise ValueError("Releases may be published only from main.")
    release, build = version(root)
    repo, sha = os.environ["GITHUB_REPOSITORY"], os.environ["GITHUB_SHA"]
    if not re.fullmatch(r"[0-9a-f]{40}", sha): raise ValueError("Invalid tested commit.")
    output = root / "dist"
    files = sorted(p for p in output.iterdir() if p.is_file() and p.suffix in (".zip", ".gz", ".apk"))
    for platform in ("Android", "Linux", "Windows", "macOS", "Web", "Browser_Extension"):
        if sum(f"_{platform}" in p.name for p in files) != 1: raise ValueError(f"Expected one {platform} release artifact.")
    apk = next(p for p in files if "_Android" in p.name)
    if apk.suffix != ".apk" or not zipfile.is_zipfile(apk):
        raise ValueError("The Android artifact is not an APK.")
    with zipfile.ZipFile(apk) as z:
        if "AndroidManifest.xml" not in z.namelist(): raise ValueError("The Android artifact is not an APK.")
    tag = "v" + release
    refs = json.loads(gh("api", f"repos/{repo}/git/matching-refs/tags/{tag}"))
    exact = next((r for r in refs if r["ref"] == "refs/tags/" + tag), None)
    releases = json.loads(gh("api", "--paginate", "--slurp", f"repos/{repo}/releases?per_page=100"))
    existing = next((r for page in releases for r in page if r["tag_name"] == tag), None)
    if exact:
        if (exact["object"]["type"] == "commit" and exact["object"]["sha"] != sha and
                existing and not existing["draft"] and
                repository_only_update(repo, exact["object"]["sha"], sha)):
            print(f"{tag} is already published; repository-only changes leave its tag and assets unchanged.")
            return
        if exact["object"]["type"] != "commit" or exact["object"]["sha"] != sha:
            raise ValueError("Existing tag points at another commit. Bump pubspec.yaml; published tags are never moved.")
    else:
        gh("api", "--method", "POST", f"repos/{repo}/git/refs", "--input", "-", data=json.dumps({"ref": "refs/tags/" + tag, "sha": sha}))
    if existing and not existing["draft"]:
        print(f"{tag} is already published; leaving it unchanged."); return
    sums = output / "SHA256SUMS.txt"
    sums.write_text("".join(hashlib.sha256(p.read_bytes()).hexdigest() + "  " + p.name + "\n" for p in files))
    extra = [sums]
    if os.environ.get("UPDATE_SIGNING_KEY"):
        info = output / "update.json"
        info.write_text(signed_update(files, release, build, os.environ["UPDATE_SIGNING_KEY"], root))
        extra.append(info)
    else:
        print("::warning::UPDATE_SIGNING_KEY is not set, so the app's update button will not find this release.")
    notes = output / "release-notes.txt"
    android_note = (
        "Android_Test uses debug signing and installs separately as Spar Vault Dev with its own vault data. "
        "Configure all four Android signing secrets for a production APK. "
        if apk.stem.endswith("_Android_Test") else
        "Android is a release build signed with the configured release key. "
    )
    notes.write_text(
        "Builds of the tested main commit. On Android, open the APK to install it.\n\n" + android_note +
        "Keep the same release key for upgrades. Back up your vault before switching signing keys.\n\n"
        "Windows is unsigned; macOS is ad-hoc signed and not notarized. macOS System lock requires a valid application identifier and Keychain signing entitlements. "
        "Linux requires GTK3, libfido2 and OpenSSL; System lock needs a PIN-configured FIDO2 hmac-secret key.\n\n"
        "Web is the static site for your own HTTPS host. Browser_Extension holds the Chrome and Edge autofill extension with its setup guide.\n")
    if not existing:
        gh("release", "create", tag, "--repo", repo, "--target", sha, "--verify-tag", "--draft", "--title", f"Spar Vault {release}", "--notes-file", str(notes))
    gh("release", "upload", tag, *map(str, files), *map(str, extra), "--repo", repo, "--clobber")
    gh("release", "edit", tag, "--repo", repo, "--draft=false")

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("command", choices=("metadata", "signing", "package", "publish"))
    parser.add_argument("--target", choices=("android", "linux", "windows", "macos", "web", "extension"))
    parser.add_argument("--mode", default="release", choices=("debug", "release"))
    args = parser.parse_args()
    if args.command == "metadata":
        name, build = version()
        data = f"version={name}\nbuild={build}\ntag=v{name}\n"
        if os.environ.get("GITHUB_OUTPUT"):
            with open(os.environ["GITHUB_OUTPUT"], "a") as file: file.write(data)
        print(data, end="")
    elif args.command == "signing":
        mode = signing()
        if os.environ.get("GITHUB_OUTPUT"):
            with open(os.environ["GITHUB_OUTPUT"], "a") as file: file.write(f"mode={mode}\n")
        print("Android build mode:", mode)
    elif args.command == "package": print(package(args.target, args.mode))
    else: publish()

if __name__ == "__main__": main()

