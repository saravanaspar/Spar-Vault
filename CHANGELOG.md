# Changelog

Notable changes to Spar Vault are recorded here, newest first. The entries below summarize the recorded source updates from 0.2.0 onward.

## Unreleased

### Changed

- Releases after 0.2.10 no longer include a macOS app. It can still be built from the source.

## 0.2.10

### Added

- Sync between your devices, through a Spar Vault site that you host. It is on whenever a device uses your cloud: changes go up at once, and other open devices take them in within about half a minute. The newer edit of an item wins, and the other password stays in the item's history.
- The Android and desktop apps can use your own cloud too. Enter the address of your site and your backup code under Backups. The app has no server built in.
- Restoring an older cloud copy says what happens on your other devices, and asks first.

### Changed

- Backups shows one clear choice: your own cloud, or a folder on this device.
- With phone lock or fingerprint unlock turned on, the app opens straight to that prompt. The password and secure key appear after you dismiss it.
- New automatic copies in a folder end in `.svlt.json`. Cleaning up deletes only older automatic `.json` copies of the same vault, never a secure key, a `.svlt` file or anything else.
- Replacing the secure key first takes in changes from your other devices.

### Fixed

- Android: choosing a backup folder with many old copies froze the app until Android closed it. Folder work no longer blocks the app.
- A copy counts as saved as soon as it is written, even if an old one cannot be deleted.

## 0.2.9

### Added

- Releases now include the prepared web app and the Chrome and Edge extension.
- The app asks before it drops unsaved changes in the item editor.
- A reminder on the first page when the vault has no recent backup.
- The web app asks the browser to protect its storage, and shows the status under Backups.
- Ctrl+F or Cmd+F jumps to search, and Cmd+L locks the vault on macOS.
- Check for updates under Settings > About. An update is used only if it is signed with the project's key and the download matches. The app never checks by itself. Android installs it, desktop apps save it to Downloads, and the web app reloads.
- Self-hosted web vaults can keep encrypted backups in their owner's Cloudflare storage, and restore from it on a new device. See [hosting](hosting/README.md).

### Changed

- Redesigned interface: a compact vault list, clearer pages for codes, security, backups and settings, larger touch targets and higher text contrast. Text now uses the Inter typeface.
- Wrong keys and passwords are explained beside the field. Dialogs stay open so you can correct them.
- Messages appear above dialogs, and a new one replaces the old one.
- Creating a vault asks for the new password twice.
- Codes show the account they belong to, are sorted by name, and copy with one tap.
- The app says why it locked after inactivity. Back returns to the vault list on Android.
- Items marked as short passwords now have fewer than 12 characters, which matches the generator. The limit was 16.
- Website addresses typed without `https://` get it automatically.
- The Android release is an APK, no longer wrapped in a ZIP.
- Automatic copies inside a browser take less space: the newest three are kept, not seven, and none once cloud backup is on.

### Fixed

- Web: authenticator codes always showed "Code unavailable".
- Web: offline mode never installed, because its file list named a file that Flutter no longer writes. Builds now fail if a listed file is missing.
- Web: hosts that redirect `/index.html` no longer break offline mode.
- Web: the page showed nothing while the app downloaded. It now shows a loading screen, and an explanation if loading fails.
- Backups that Android saved as `.svlt.json` can be picked again when restoring.
- Web: Japanese, emoji and other scripts showed as empty boxes. Their fonts are now part of the build, so the app still contacts no other server.
- Long text and large text sizes no longer overflow on small phones.
- Reduced-motion settings are respected.
- Screen readers read headings, fields and list items as separate, complete labels.

## 0.2.8

### Changed

- Replaced the fixed 24-character password generator option in the login editor with **12-character** and **20-character** generation options (`generatePassword` now accepts lengths from 12 to 128, defaulting to 20).
- Increased automatic encrypted backup retention from 5 to **7** copies across Android, desktop, and browser storage, and skipped redundant writes when the latest copy already matches the current vault snapshot.

### Fixed

- Fixed Android automatic backup filename creation (`application/x-spar-vault` instead of `application/json`) so Storage Access Framework providers do not append `.json` and bypass rotation cleanup; cleanup also prunes previously created `.svlt.*` auto-backup files.

## 0.2.7

### Changed

- Secure-key export selects a private folder and replaces `spar-vault-master-key.txt` there instead of creating numbered duplicates. Other folders keep independent copies. Supported browsers use folder saving; browsers without folder access retain download export with an explicit limitation message.
- Android debug and profile builds use the separate `com.bnstechsystems.sable_vault.dev` application ID and **Spar Vault Dev** label. They can coexist with the stable application and keep independent vault storage and device bindings.
- Added development and in-place Android update instructions, including the requirement to retain the original release signing key.

### Fixed

- Late folder-picker results cannot export a secure key after its creation or rotation session has been locked or replaced.
- Desktop key replacement writes a private temporary file before committing it. Android verifies the written key and attempts to restore the previous content if replacement fails.

## 0.2.6

### Added

- Eye control and labelled Copy password action in the login editor, including generated passwords. Revealed passwords hide after 20 seconds and when leaving the Login tab.

### Changed

- Saved-item details show a labelled Copy password action and a prominent Edit item button. Copying uses the existing session checks and timed clipboard cleanup.
- Clarified the repository README's project identity, download instructions, offline operation, encryption, platform authentication, authenticator import, autofill, and recovery answers.

### Fixed

- The vault page indicator wraps on narrow mobile screens instead of overflowing horizontally.
- Documentation and CI-tooling updates can complete main-branch CI without moving an existing release tag or republishing its assets. Application changes still require a new version.

## 0.2.5

### Fixed

- Release notes now distinguish Android builds signed with the configured release key from debug-signed `Android_Test` builds, instead of describing every Android package as a test build.

## 0.2.4

### Added

- Desktop System lock: hardware-backed Windows Hello, macOS Keychain user presence, and compatible FIDO2 security keys on Linux.
- GitHub Actions validation and Android, Windows, Linux, and macOS builds, with version tagging, complete release bundles, license notices, and SHA-256 checksums.
- Android release-keystore configuration and CI signing support. When signing secrets are absent, CI produces an explicitly labelled `Android_Test` APK; partially configured signing secrets are rejected.
- MIT license, author attribution, contributor guidance, third-party notices, and issue and pull-request templates.
- An in-app open-source licenses page.
- This changelog, covering the recorded 0.2.0–0.2.4 update history.

### Changed

- Renamed the shared device unlock option from **Phone screen lock** to **System lock**.
- Removed obsolete audit and update reports from the maintained documentation.
- Rewrote the README around application features, platform support, development, and builds.
- Consolidated Android signing and release configuration in the contributor guide.

### Fixed

- Desktop native key handling copies platform response bytes into owned, writable buffers before cleanup.
- Linux and Windows release packaging reads the executable name from the platform CMake configuration, fixing rejected bundles that contain the existing `sable_vault` runner.

### Removed

- One-time repository administration helpers: `protect_main.py`, `cleanup_docs.py`, and `setup_android_signing.py`.
- Tests that depended on the removed branch-protection helper. Build, packaging, and web tooling remain supported.

## 0.2.3

### Added

- Nearby device discovery and direct transfer of selected or all items on a shared Wi-Fi network or hotspot, with pairing-number confirmation on both devices.
- Offline Android camera and image QR scanning for TOTP.
- Google Authenticator export import, including multi-page exports and selected-account or full import. Unsupported HOTP accounts are rejected.
- Installed-app selection for Android autofill, with automatic signing-certificate binding.

### Changed

- Split item creation into **Add login** and **Add secure note**.
- Organized the login editor into Login, Extra notes, 2FA, Files, and Autofill tabs; standalone notes open directly in their note editor.
- Replaced the separate file/code and local-network transfer controls with the nearby Send/Receive flow on native platforms.
- Allowed screenshots across application pages and the Android autofill confirmation screen.

### Fixed

- Android unlock failures caused by attempting to wipe read-only method-channel key buffers.
- Narrow-screen overflow in Security results and cramped mobile editor layouts.
- The OTP widget regression test's lookup of the period indicator.
- Dependency setup instructions now resolve the core package before root analysis, preventing missing `package:test` errors in nested tests.

## 0.2.2

### Fixed

- Android protected-cipher authentication now applies authenticated data after the operating system authorizes the cipher operation.
- Recognized the documented per-use Keystore authentication duration and improved hardware-key fallback, binding replacement, and non-secret error diagnostics.
- Rejected late key-picker results after session locking.
- Enabled authenticated backup recovery from a bounded, malformed stored vault snapshot.
- Prevented deletion-history overflow from dropping tombstones and allowing old items to reappear during merges.
- Corrected overlapping local-transfer lifecycle and cleanup races.
- Retried failed automatic backups instead of treating the failed snapshot as completed.
- Reloaded edited TOTP configurations and used each account's configured period for code progress.
- Prevented stale Android certificate lookups from binding a different app package.
- Removed competing offline worker registration and included the application icon in the public asset cache.
- Corrected password-health wording and improved error popup text contrast.

### Changed

- New Android system-credential bindings authorize the protected cipher on each use. Older timed bindings remain readable until replaced.

## 0.2.1

### Added

- An independent Android Phone screen lock option using strong biometrics or the system PIN, pattern, or password.
- Android authentication setup guidance and autofill service selection/status checks.
- Device and interface labels for the original local-network transfer flow.
- Public-asset caching for offline web reloads.

### Fixed

- Prevented system authentication prompts from cancelling themselves during expected activity transitions, while preserving manual and inactivity locking.
- Improved authentication cancellation, timeout, lockout, and invalidation messages.
- Corrected transfer-dialog keyboard layout and controller lifetime handling.

## 0.2.0

### Added

- Optional password unlock using Argon2id and authenticated root-key wrapping, alongside secure-key unlock and key-file import.
- Configurable inactivity locking, optional immediate background locking, and a background privacy cover.
- Vault, Codes, Security, Backups, and Settings sections, with search, filters, favorites, and pagination.
- Encrypted password history, attachments, secure notes, offline TOTP, and password-health checks.
- Authenticated backup restore, automatic encrypted backup copies, paired transfers, item merging, and root-key rotation.
- Android biometric unlock and certificate-bound native-app autofill.
- Confirmed browser autofill through an extension and native-host or web-tab connection.

### Changed

- Introduced schema-2 vault data while retaining read support for legacy v1 backups. Older applications cannot read newly saved schema-2 data.
- Restores reset device-specific backup and autofill integrations so they can be enabled explicitly on the destination.
