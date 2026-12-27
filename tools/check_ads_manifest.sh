#!/usr/bin/env bash
# After a Gradle export: checks that the app's merged manifest has the AdMob
# app ID and registers RS Ludo's ads plugin, so the app neither crashes at
# start-up (missing app ID) nor quietly ships without ads.
#
#   tools/check_ads_manifest.sh test   # the app ID must be Google's test app ID
#   tools/check_ads_manifest.sh any    # any well-formed app ID
set -euo pipefail
mode="${1:-any}"
test_id="ca-app-pub-3940256099942544~3347511713"
dir="android/build/build/intermediates"
manifest=$(grep -rl --include=AndroidManifest.xml 'org.godotengine.plugin.v2.RsLudoAds' "$dir" 2>/dev/null | grep -i merged | head -n 1 || true)
[ -n "$manifest" ] || manifest=$(grep -rl --include=AndroidManifest.xml 'org.godotengine.plugin.v2.RsLudoAds' "$dir" 2>/dev/null | head -n 1 || true)
if [ -z "$manifest" ]; then
  echo "The ads plugin is not registered in the app's manifest."
  exit 1
fi
line=$(grep -A1 'com.google.android.gms.ads.APPLICATION_ID' "$manifest" | tr -d '\n' || true)
app_id=$(printf '%s' "$line" | grep -oE 'ca-app-pub-[0-9]{16}~[0-9]{10}' | head -n 1 || true)
if [ -z "$app_id" ]; then
  echo "The AdMob app ID is missing from $manifest; the app would close at start-up."
  exit 1
fi
if [ "$mode" = "test" ] && [ "$app_id" != "$test_id" ]; then
  echo "This build must use Google's test app ID, not $app_id."
  exit 1
fi
if [ "$app_id" = "$test_id" ]; then
  echo "AdMob found in $manifest (Google's test app ID: test ads only)."
else
  echo "AdMob found in $manifest (your AdMob app ID)."
fi
