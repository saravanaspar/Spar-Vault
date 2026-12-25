# Contributing

Use Flutter **3.47.6** with its Dart **3.13.5** SDK. Keep both `pubspec.lock` files committed. Linux native builds also need GTK3, libfido2 and OpenSSL development packages.

1. Create a branch from `main` and make a focused change.
2. Resolve both packages before analyzing the project:

   ```bash
   flutter pub get --enforce-lockfile
   (cd packages/vault_core && dart pub get --enforce-lockfile)
   flutter analyze
   flutter test
   (cd packages/vault_core && dart analyze && dart test)
   (cd packages/vault_core && dart test -p chrome test/totp_test.dart test/authenticator_import_test.dart)
   python3 -m unittest discover -s browser/tests -v
   python3 -m unittest discover -s scripts/tests -v
   ```

3. Describe the defect and resulting behavior in your pull request, with relevant validation. Changes to platform APIs must compile on their target platform. CI checks every shipped platform.

Authentication must authorize access to the actual protected key. A boolean success callback followed by reading an unprotected saved root key is unacceptable. Test cancellation, lifecycle locking, incorrect credentials, corrupted bindings and enrollment failure. Preserve password/key fallback and reject unsupported hardware rather than weakening protection.

Vault changes must preserve existing-file compatibility or include an explicit migration. Never log passwords, secure keys, OTP seeds, full vaults, native-host tokens or private signing material. Report exploitable vulnerabilities privately as described in [SECURITY.md](SECURITY.md).

## Checking the web app

Build and prepare the web app, then run the browser checks. They use synthetic secrets and temporary profiles.

```bash
flutter build web --release --no-web-resources-cdn
python3 scripts/prepare_web.py build/web
npm install --no-save --no-package-lock --ignore-scripts playwright@1.66.1
npx playwright install chromium
SPAR_START_SERVER=1 node scripts/web_smoke.cjs http://127.0.0.1:8081
node scripts/extension_smoke.cjs
```

`prepare_web.py` stops if the offline list in `web/spar_offline.js` names a file the build does not have, and names the cache after the version and contents. You never set the cache version by hand.

The build also copies Flutter's fallback fonts (about 21 MB) next to the app, so text in any script renders without contacting a font server. Browsers download only the small pieces an item needs. After a Flutter upgrade, run `python3 scripts/prepare_web.py build/web --update-font-lock` and commit `scripts/fallback_fonts.lock`. Use `--skip-fonts` for a quick local build without network access.

## Hosting the web vault

Use the `Web.zip` release asset, or a build prepared as above. It is a static site with no server part. [hosting/README.md](hosting/README.md) describes a ready-made setup for a Raspberry Pi or another server with a Cloudflare Tunnel and optional encrypted cloud backups.

- Serve it over HTTPS, at the root of its own domain or subdomain. The vault lives in the browser's storage for that exact address, so changing the address later leaves the vault behind.
- Do not share the domain with other sites or scripts. Anything on the same origin can read an unlocked vault.
- Cloudflare Pages and Netlify read the included `_headers` file. On other hosts, set the same headers in the server configuration.
- After publishing, open the site, reload it once, go offline and reload again. The unlock screen should still appear.
- Before you replace a live version, tell people to export a backup.

## Releases

Increment `version: X.Y.Z+build` in `pubspec.yaml`, set the same value in `lib/app/version.dart`, record the changes in [CHANGELOG.md](CHANGELOG.md), and merge through a pull request. A successful main build creates the version tag and GitHub release after validation and every platform build passes. Published tags are immutable; use another version for corrections.

Documentation and repository CI-tooling updates can retain the current application version. CI still validates and builds every target, but leaves an already published release unchanged when the complete comparison from its tagged commit contains only permitted repository files. Changes to application code, dependencies, assets, native runners, browser integration, or bundled notices require a new version. An incomplete comparison or an existing draft from another commit is rejected rather than treated as a documentation update.

The workflow packages the complete desktop application bundles and license notices using `scripts/release_tools.py`. Preserve the application IDs and signing identities across updates. Native authentication, camera scanning, autofill, and nearby discovery must also be checked on the affected target devices.

### Update signing

The release job signs `update.json` with the `UPDATE_SIGNING_KEY` repository secret, an Ed25519 private key in PEM format. The app holds only the public half, in `packages/vault_core/lib/src/update.dart`. Publishing stops if the two do not match. Without the secret, a release is still published, but the update button does not find it.

Never commit the private key. Keep an offline copy: installed apps trust only this key, so losing it means every user has to install the next version by hand. To replace it, publish a version that contains the new public key and is still signed with the old one.

### Android development and updates

`flutter run` and `flutter build apk --debug` install **Spar Vault Dev** with application ID `com.bnstechsystems.sable_vault.dev`. Profile builds use the same Dev identity. The release application retains `com.bnstechsystems.sable_vault`, so both applications can remain installed while testing. Their vaults, preferences, and system-authentication bindings are separate; export and restore a backup explicitly if test data is needed. Android permits one selected autofill service at a time.

Update the installed stable application with an APK signed by its original release key and a newer version code:

```bash
flutter build apk --release
adb install -r build/app/outputs/flutter-apk/app-release.apk
```

`adb install -r` replaces the application while retaining its private data. If Android rejects a signature mismatch or version downgrade, resolve the signing/version configuration and retry. Do not uninstall the stable application to work around that failure; uninstalling removes its local vault. Older debug builds that used the stable application ID remain separate from the new Dev application and can be recovered through encrypted backup restore.

### Android signing

For a local release build, create the ignored `android/key.properties` file with your private keystore configuration:

```properties
storeFile=/absolute/path/to/spar-vault-release.jks
storePassword=YOUR_STORE_PASSWORD
keyAlias=YOUR_KEY_ALIAS
keyPassword=YOUR_KEY_PASSWORD
```

Use the existing keystore when updating an installed release. On Windows, use forward slashes in `storeFile`. Keep this file and the keystore private and outside source control. Run `flutter build apk --release` after configuring all four properties. Without a keystore, the local release is unsigned; use `flutter build apk --debug` for development.

For trusted `main` builds, configure these repository Actions secrets:

| Secret | Value |
| --- | --- |
| `ANDROID_KEYSTORE_BASE64` | Base64-encoded release keystore |
| `ANDROID_STORE_PASSWORD` | Keystore password |
| `ANDROID_KEY_PASSWORD` | Signing-key password |
| `ANDROID_KEY_ALIAS` | Signing-key alias |

Secrets are not used for pull-request builds. With no signing secrets, CI produces an explicitly labelled `Android_Test` APK; partial configuration fails. Back up the production keystore privately. A different signing key cannot upgrade an existing Android installation in place.

### Desktop distribution

Build each desktop target on its matching operating system and ship its full bundle. Windows packages are unsigned by default. CI does not build macOS, so check it by hand after changing `macos/`. Production macOS distribution requires the appropriate signing identity and notarization. System lock also requires a valid `com.apple.application-identifier` and Keychain entitlements. Keep signing credentials out of source control.

Contributions are distributed under [MIT](LICENSE). Retain upstream notices.
