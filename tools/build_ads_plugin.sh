#!/usr/bin/env bash
# Builds RS Ludo's AdMob Android plugin (addons/rsludo_ads/android) into
# addons/rsludo_ads/bin/rsludo-ads-{debug,release}.aar, which the export plugin
# adds to Gradle builds of the Android app.
#
#   tools/build_ads_plugin.sh [GRADLE]
#
# GRADLE: the Gradle to use, by default the Godot Gradle build template's own
# wrapper (android/build/gradlew, installed by tools/prepare_android_build.sh),
# so the plugin is built with the same Gradle as the app. Needs Java 17 and
# the Android SDK (ANDROID_HOME or ANDROID_SDK_ROOT).
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
gradle="${1:-$root/android/build/gradlew}"
src="$root/addons/rsludo_ads/android"
out="$root/addons/rsludo_ads/bin"
if [ ! -x "$gradle" ] && ! command -v "$gradle" > /dev/null; then
  echo "Gradle not found at $gradle. Run tools/prepare_android_build.sh first, or pass a Gradle."
  exit 1
fi
sdk="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-}}"
if [ -n "$sdk" ] && [ ! -f "$src/local.properties" ]; then
  printf 'sdk.dir=%s\n' "$sdk" > "$src/local.properties"
fi
"$gradle" --no-daemon --quiet -p "$src" assembleDebug assembleRelease
mkdir -p "$out"
for variant in debug release; do
  aar=$(ls "$src"/build/outputs/aar/*-"$variant".aar | head -n 1)
  cp "$aar" "$out/rsludo-ads-$variant.aar"
done
ls -la "$out"
