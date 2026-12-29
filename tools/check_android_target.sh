#!/usr/bin/env bash
# After a Gradle export: checks the app's merged manifest for the Android version
# Google Play asks for, and for what that version changes:
# - Back must still reach the game (enableOnBackInvokedCallback="false");
# - only apps marked as games keep their portrait lock on tablets.
# Also says whether the 64-bit libraries are ready for 16 KB memory pages.
#
#   tools/check_android_target.sh 36 build/app.aab
set -euo pipefail
target="$1"; app="$2"
manifests=$(find android/build/build/intermediates -path '*merged_manifest*' -name AndroidManifest.xml)
[ -n "$manifests" ] || { echo "::error::No merged manifest found"; exit 1; }
while read -r manifest; do
  for want in "android:targetSdkVersion=\"$target\"" 'android:enableOnBackInvokedCallback="false"' 'android:appCategory="game"'; do
    grep -q "$want" "$manifest" || { echo "::error::$want is missing from $manifest"; exit 1; }
  done
done <<< "$manifests"
echo "::notice::The app targets Android API $target, Back reaches the game, and it is marked as a game."
libs=$(mktemp -d)
unzip -q -o "$app" '*arm64-v8a/*.so' -d "$libs"
find "$libs" -name '*.so' | while read -r lib; do
  align=$(readelf -lW "$lib" | awk '$1 == "LOAD" { print $NF }' | sort -u | tr '\n' ' ')
  echo "::notice::$(basename "$lib") is aligned to $align(16 KB pages need 0x4000 or more)"
done
rm -rf "$libs"
