#!/usr/bin/env bash
# Installs Godot's Android Gradle build template into android/build (what
# Project > Install Android Build Template does in the editor). It
# compiles against Android 16 (API 36), the target SDK Google Play asks for, which the
# export preset sets too.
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
grep -qE "compileSdk *: *36," "$build/config.gradle" || { echo "The template does not compile against API 36"; exit 1; }
grep -q '^android.suppressUnsupportedCompileSdk=' "$build/gradle.properties" \
  || printf '\n# The app compiles against API 36; this template plugin (AGP 8.6) predates it.\nandroid.suppressUnsupportedCompileSdk=36\n' >> "$build/gradle.properties"
grep -nE "compileSdk|buildTools" "$build/config.gradle" | head -n 3
echo "Android build template $(cat "$root/android/.build_version") installed in android/build"
