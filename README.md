# RS Ludo

A family-friendly Ludo game for Android, built with **Godot 4** and **GDScript**. All tools and libraries are free and open source.

- **Classic Ludo**: 2 to 6 players (five and six play on a six-sided board), traditional rules (configurable). The match goes on after the first player finishes until every place (1st, 2nd, 3rd) is decided.
- **Snakes & Ladders**: the traditional 1-100 race, one character per player, with five boards to choose from.
- Offline pass-and-play remains available. Online Classic Ludo (rooms, quick match, invites, tournaments, Google sign-in) connects to the game's server at `wss://rsludo-online.xtremrakib.workers.dev`, which is built into every build (see `server/README.md` and `docs/ONLINE_ARCHITECTURE.md`).

Current status: **Phase 2 (playable Classic Ludo and Snakes & Ladders, pass and play)**. See `docs/DEVELOPMENT_PLAN.md`.

## Open the project

1. Install Godot **4.6.3** (standard build, not .NET): https://godotengine.org/download
2. In the Godot Project Manager choose **Import** and pick `project.godot` in this repository.
3. Press **F5** to run. The window opens at phone proportions (portrait, 720 x 1280 design size).

Escape on desktop acts like the Android back button.

## Run the tests

```sh
godot --headless --path . --import
godot --headless --path . res://tests/test_runner.tscn
```

The runner prints `PASS`/`FAIL` per test and exits with code 1 if anything fails. GitHub Actions runs the same commands on every push and pull request (`.github/workflows/tests.yml`).

The tests do not need any add-on; the runner is `tests/test_runner.gd`. Add a suite by creating `tests/unit/test_<name>.gd` that extends `res://tests/test_case.gd` and has `test_*` methods.

## Google Play (automatic updates)

See `docs/PLAY_STORE_SETUP.md`: every change merged into `main` is uploaded to Google Play closed testing, and testers' phones update automatically.

New players are offered a one-minute first-match lesson on Home (`scripts/ui/screens/tutorial_screen.gd`); it is also under Rules.

The app speaks English and Bangla (Settings, or a phone set to Bangla). Screens are written in English; `scripts/core/phrase_book.gd` translates what is shown from `assets/translations/bn.json`, so new or changed text needs its line there. Bangla letters use Baloo Da 2 and Hind Siliguri (SIL Open Font License).

Events, prizes, messages and feature switches can be changed without an app update: see `docs/LIVE_SETTINGS.md`.

## Android test APK

Every push builds a debug APK (`.github/workflows/android.yml`). The newest build from `main` is on the [android-test release](https://github.com/xtremrakib007/RsLUDO/releases/tag/android-test): download `RsLUDO-test-<build>.apk` on the phone and open it. After that, the app tells you on its Home screen when a newer test build is out and installs it in a tap or two ([docs/TEST_APK_UPDATES.md](docs/TEST_APK_UPDATES.md)). Builds of other branches are under **Actions** as `RsLUDO-debug-apk`. Debug builds use a throwaway key; signing keys and passwords must **never** be committed (`.gitignore` excludes `*.keystore`, `*.jks` and `export_credentials.cfg`). A signed release build is part of Phase 5.

## iPhone, iPad and browsers (web app)

Every change merged into `main` is published to GitHub Pages (`.github/workflows/web.yml`), at https://rsludo.com/ (the custom domain in the Pages settings). The web version is an installable app (PWA):

- **iPhone / iPad:** open the page in Safari, tap **Share**, then **Add to Home Screen**. RS Ludo then opens full screen from its own icon, and the page shows this tip until it is closed.
- **Android / desktop Chrome or Edge:** use **Install app** in the browser menu.

The installed app keeps the game files, so offline matches start without a connection; online play needs one. The settings are in the `Web` preset of `export_presets.cfg` (home-screen icons in `assets/pwa/`, made from `icon.svg` with square corners), and the web CI job fails if the build stops being installable.

## Being found in search

A game drawn on a canvas is blank to search engines, so `tools/add_site_pages.py` runs after the web export and adds a title, description, share picture and structured data to the game's page, plus the plain pages in `web/` (Ludo rules, Snakes & Ladders) and `sitemap.xml`. Edit the words in `web/index_extra.json` and `web/*/index.html`; keep them true to the rules in the game.

## Accounts, deletion and privacy

Players delete their account under **Profile > Delete account** (`DELETE_ACCOUNT` in `server/README.md`). The privacy policy and the "delete your account" page Google Play asks for are in `web/privacy/` and `web/delete-account/`. To publish them, fill in `web/contact.json` (developer name, public contact email, date) and set `rsludo/online/privacy_url` in `project.godot`, which shows the links in the app. Keep the policy true: update it when the game starts to collect, keep or share something new.

## Invite links

In a private room or a Team Up party that is waiting for a friend, **SHARE INVITE** sends a link like `https://rsludo.com/?join=AB12CD34` (code in `scripts/net/invite_link.gd`):

- **Sharing:** the Android app and phone browsers open the phone's share sheet; where there is none, WhatsApp opens with the invite typed in. The invite is always copied as well, and it includes the code for typing by hand.
- **Opening:** the link opens the web game straight into the room, joining as a guest if needed. In Chrome on Android, the page first offers **Open in the app**, which opens the room in the RS Ludo app (`rsludo://join/<code>`) or carries on in the browser when the app is not installed.
- **App side:** `addons/rsludo_links` adds the `rsludo://join` intent filter to the app's manifest. Godot only does this in Gradle builds, so the Play Store build (`play-release.yml` turns the plugin on and checks the manifest) opens links and the debug APK does not.
- The link's address comes from the page the web game runs on, or from the `rsludo/online/invite_url` project setting in the app.

## Screenshots

The `Screenshots for review` CI job renders the main screens with `tools/screenshots.tscn` and puts them on the `ci-screenshots` branch.

## Folder layout

```
project.godot        engine settings, autoloads, portrait mobile display
scenes/screens/      one scene per screen (root Control + script)
scripts/autoload/    AppState (session), SceneRouter (navigation, back button), UiTheme
scripts/core/        rules-free logic: board geometry, rules config, players, match setup
scripts/modes/       Classic and Snake mode descriptions and default rules
scripts/board/       board drawing and pawn placeholders (presentation only)
scripts/ui/          palette, UI kit, reusable widgets, screen scripts
scripts/animations/  character/laser/snake animations (Phases 3-4)
scripts/net/         online boundary (Phase 6; does nothing offline)
assets/              replaceable art and sound, by area
tests/               test runner and unit suites
docs/                architecture and plan
```
