#!/usr/bin/env bash
# Builds the real AdMob IDs into the game for the Google Play build. Used by
# .github/workflows/play-release.yml with these repository variables
# (Settings > Secrets and variables > Actions > Variables):
#   ADMOB_APP_ID               ca-app-pub-XXXXXXXXXXXXXXXX~YYYYYYYYYY
#   ADMOB_REWARDED_UNIT        ca-app-pub-XXXXXXXXXXXXXXXX/ZZZZZZZZZZ
#   ADMOB_INTERSTITIAL_UNIT    ca-app-pub-XXXXXXXXXXXXXXXX/ZZZZZZZZZZ
# Each one left empty keeps Google's test ID that is already in project.godot.
# Test APKs never use this, so they always show test ads.
set -euo pipefail
file="${1:-project.godot}"

set_value() {
  local key="$1" value="$2" pattern="$3" name="$4"
  if [ -z "$value" ]; then
    echo "$name is not set: keeping Google's test ID for rsludo/$key."
    return
  fi
  if ! printf '%s' "$value" | grep -Eq "$pattern"; then
    echo "$name does not look like an AdMob ID (expected ${pattern})."
    exit 1
  fi
  grep -v "^$key=" "$file" > "$file.tmp" || true
  mv "$file.tmp" "$file"
  sed -i "/^\[rsludo\]/a $key=\"$value\"" "$file"
  echo "Built in $name for rsludo/$key."
}

grep -q '^\[rsludo\]' "$file" || printf '\n[rsludo]\n' >> "$file"
set_value ads/android_app_id "${ADMOB_APP_ID:-}" '^ca-app-pub-[0-9]{16}~[0-9]{10}$' ADMOB_APP_ID
set_value ads/android_rewarded_unit "${ADMOB_REWARDED_UNIT:-}" '^ca-app-pub-[0-9]{16}/[0-9]{10}$' ADMOB_REWARDED_UNIT
set_value ads/android_interstitial_unit "${ADMOB_INTERSTITIAL_UNIT:-}" '^ca-app-pub-[0-9]{16}/[0-9]{10}$' ADMOB_INTERSTITIAL_UNIT
