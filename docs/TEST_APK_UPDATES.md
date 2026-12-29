# Test APK updates

The hand-installed test APK (`com.rsludo.game.debug`) tells the player when a
newer test build is out and installs it. The Play Store build does not have any
of this: Google Play updates it, and Play does not allow apps that install APKs.

## What the player sees

1. A few seconds after RS Ludo starts (and when it comes back after an hour or
   more), it reads `latest.json` from the
   [android-test release](https://github.com/xtremrakib007/RsLUDO/releases/tag/android-test).
2. If that offers a higher build, the **Home** screen shows *New version ready!*
   with **Update** and **Later**. It only ever appears on Home (or after
   **Settings > Check for updates**), so it never interrupts a match.
3. **Update** downloads the APK with a progress bar, checks its size and SHA-256
   fingerprint, and opens Android's installer. The player taps **Install**.
   The first time, Android asks to allow installs from RS Ludo
   (*Settings > Allow from this source*); the popup says so.
4. **Later** hides that build until the next launch. Coins, profile and settings
   stay, because the new APK installs over the old one.

## How a build gets there

`.github/workflows/android.yml`, on every push:

- gives the build the number `100 + run number` (the APK's version code) and
  builds into the game that number, the SHA-256 of its signing key and the
  version file's address (`tools/set_update_info.sh`);
- checks the APK has `REQUEST_INSTALL_PACKAGES`, the right version code and the
  built-in signing key.

On `main` only, the **publish** job uploads `RsLUDO-test-<build>.apk` and then
`latest.json` to the `android-test` release (a pre-release, kept off "Latest"),
moves the tag to the commit, and keeps the newest three APKs. The repository is
public, so the files download without a GitHub sign-in.

`latest.json`:

```json
{"build": 142, "version": "0.2.0", "apk_url": ".../releases/download/android-test/RsLUDO-test-142.apk",
 "size": 69206016, "sha256": "...", "signer_sha256": "...", "page_url": ".../releases/tag/android-test", "commit": "abc1234"}
```

The app only accepts an APK from the same repository's releases.

## Signing key

Android installs an update only when it is signed with the same key. The test
APK's debug key is kept in the GitHub Actions cache (`android-debug-keystore-v1`),
which GitHub deletes after 7 days without a build. If that happens, CI makes a
new key: the app then sees that the new build's key differs and says a fresh
install is needed, with a button that downloads the APK in the browser (download, uninstall, then install).
`page_url` is only for test builds from before that button.
To make the key permanent, it can be stored as a repository secret instead.

## Code

- `scripts/core/update_check.gd`: reading and checking `latest.json` (tested).
- `scripts/autoload/app_updates.gd`: the `AppUpdates` autoload (check, download,
  verify, open the installer). Off unless the export has the `sideload_updates`
  feature and a build number.
- `scripts/ui/update_popup.gd`: the popup; Home and Settings show it.
- `export_presets.cfg`: only the **Android** (test) preset has the
  `sideload_updates` feature and the `REQUEST_INSTALL_PACKAGES` permission
  (in `permissions/custom_permissions`).
- `tests/unit/test_app_updates.gd`.
