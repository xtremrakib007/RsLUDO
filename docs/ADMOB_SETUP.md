# AdMob ads in RS Ludo

The Android app shows Google AdMob ads. The web game shows none.

## What players see

| Ad | Where | How often |
| --- | --- | --- |
| Rewarded video, **+50 coins** | Rewards > Free coins | Player's choice, up to 5 a day |
| Rewarded video, **double your coins** | Result screen, after a match that gave coins (not cups) | Player's choice, once per match, up to 10 a day, at most +100 |
| Full-screen ad (interstitial) | When leaving the result screen: Play Again or Home after an offline match, Home after an online match | At most once every 3 finished matches, 4 minutes apart, none in the app's first 3 minutes and none within 2 minutes of a video |

Never during a turn, an online match, a cup, Rematch or the online lobby. No banners.
Ads are not loaded while a match is on screen, so loading never makes play stutter.
The numbers are in `scripts/core/ad_rules.gd`.

## Test ads first

Every build uses Google's official test IDs until you add your own. Test ads say
"Test Ad" and earn nothing, so they are safe to tap. The test APK
(**Android debug APK** workflow) always uses test IDs, even after you add real ones.
Never tap real ads on your own phone: AdMob can close accounts for that.

## Your real IDs

1. In [AdMob](https://admob.google.com), add the app (Android, "RS Ludo", link it to the Play Store listing once it is live).
2. Create two ad units for it: **Rewarded** and **Interstitial**.
3. In GitHub: **Settings > Secrets and variables > Actions > Variables**, add:

   | Variable | Example |
   | --- | --- |
   | `ADMOB_APP_ID` | `ca-app-pub-1234567890123456~1234567890` (note the `~`) |
   | `ADMOB_REWARDED_UNIT` | `ca-app-pub-1234567890123456/1234567890` |
   | `ADMOB_INTERSTITIAL_UNIT` | `ca-app-pub-1234567890123456/0987654321` |

   These are not secret (they are inside every app), so they are variables.
   The next Play Store build (push to `main`) builds them in. Any left empty stays a test ID.

To try real ads on your own phone without risk, add your phone as a test device in
AdMob (Settings > Test devices), or put its ID in `rsludo/ads/test_device_ids` in `project.godot`.

## Consent (Google UMP)

The app asks Google's consent service at start. Players in regions with privacy
laws (EEA, UK, Switzerland, some US states) see Google's consent message; elsewhere
nothing is shown. For that message to appear:

- AdMob > **Privacy & messaging**: create a **European regulations** (GDPR) message
  and, if you like, a **US states** message, for the RS Ludo app, and publish them.
- Settings > Ads > **Ad privacy choices** appears in the app when Google says the
  player must be able to change their choice.

## Play Console

- **App content > Ads**: answer **Yes, my app contains ads**.
- **App content > Advertising ID**: **Yes**, used for **Advertising or marketing**
  (the AdMob SDK adds the `AD_ID` permission).
- **App content > Data safety**: declare what the AdMob SDK collects (device or other
  IDs, approximate location, app interactions, diagnostics), shared with Google for
  advertising and analytics. Google's guide: <https://developers.google.com/admob/android/privacy/play-data-disclosure>.
- **Target audience**: keep it **13 and over**. Choosing children's ages puts the app
  under the Families policy, which needs different ad settings. Ads are limited to
  content rated **T** (teen) or lower (`rsludo/ads/max_content_rating`).

## app-ads.txt

AdMob asks for an `app-ads.txt` file on the developer website named in the Play
Store listing, at the root of that domain, for example
`https://example.com/app-ads.txt`, with this one line (your publisher ID from
AdMob > Settings):

```
google.com, pub-1234567890123456, DIRECT, f08c47fec0942fa0
```

The web game's GitHub Pages address is a folder (`/RsLUDO/`), not a domain root,
so it can't hold this file. Use your own domain, or a GitHub Pages user site
(a repository named `<username>.github.io`) with the file at its top.

## How it is built

- `addons/rsludo_ads/android/`: a small Java Godot plugin around the AdMob SDK
  (24.9.0) and Google's consent SDK (UMP 4.0.0).
- `tools/build_ads_plugin.sh` builds it; `tools/prepare_android_build.sh` installs
  Godot's Gradle template and raises its compile SDK to 36 (AdMob needs at least 35).
- `addons/rsludo_ads/ads_export_plugin.gd` adds the plugin, the SDKs and the app ID
  to the app's manifest. The workflows turn it on with `tools/enable_android_plugins.sh`.
- `scripts/net/ads.gd` (autoload `Ads`) runs everything in the game, and does nothing
  without the plugin (web, desktop).
- Building locally in the Godot editor: run `tools/prepare_android_build.sh` with
  your export templates folder, then `tools/build_ads_plugin.sh`, and turn on the
  "RS Ludo ads" plugin in Project Settings > Plugins.
