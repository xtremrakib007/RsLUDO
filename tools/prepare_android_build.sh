#!/usr/bin/env bash
# Installs Godot's Android Gradle build template into android/build (what
# Project > Install Android Build Template does in the editor), and raises its
# compile SDK to Android 16 (API 36), to match the target SDK Google Play asks for
# (AdMob needs at least 35).
# Godot 4.4's template compiles against API 34; the app's target SDK is still
# set by the export preset.
#
#   tools/prepare_android_build.sh TEMPLATES_DIR
#
# TEMPLATES_DIR holds android_source.zip and version.txt from Godot's export templates.
set -euo pipefail
templates="${1:?usage: tools/prepare_android_build.sh TEMPLATES_DIR}"
root="$(cd "$(dirname "$0")/.." && pwd)"
build="$root/android/build"
mkdir -p "$build"
unzip -q -o "$templates/android_source.zip" -d "$build"
printf '%s' "$(cat "$templates/version.txt")" > "$root/android/.build_version"
touch "$build/.gdignore"
chmod +x "$build/gradlew"
sed -i -E "s/compileSdk( *): *34,/compileSdk\1: 36,/; s/buildTools( *): *'34\.0\.0'/buildTools\1: '36.0.0'/" "$build/config.gradle"
grep -q '^android.suppressUnsupportedCompileSdk=' "$build/gradle.properties" \
  || printf '\n# The app compiles against API 36; this template plugin (AGP 8.2) predates it.\nandroid.suppressUnsupportedCompileSdk=36\n' >> "$build/gradle.properties"
grep -nE "compileSdk|buildTools" "$build/config.gradle" | head -n 3
echo "Android build template $(cat "$root/android/.build_version") installed in android/build"
