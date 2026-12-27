#!/usr/bin/env bash
# Numbers a test APK build so the app's update check works (docs/TEST_APK_UPDATES.md):
# sets the test preset's version code, and builds into the game its build number,
# the SHA-256 of the key that signs it and the address of the version file.
#
#   tools/set_update_info.sh BUILD SIGNER_SHA256 MANIFEST_URL
set -euo pipefail
build="${1:?usage: tools/set_update_info.sh BUILD SIGNER_SHA256 MANIFEST_URL}"
signer="${2:-}"
url="${3:-}"
case "$build" in ''|*[!0-9]*) echo "BUILD must be a whole number"; exit 1 ;; esac
signer="$(printf '%s' "$signer" | tr -d ': ' | tr 'A-F' 'a-f')"
case "$signer" in ''|*[!0-9a-f]*) echo "SIGNER_SHA256 must be hex"; exit 1 ;; esac
[ "${#signer}" -eq 64 ] || { echo "SIGNER_SHA256 must be 64 hex digits"; exit 1; }
case "$url" in https://*) ;; *) echo "MANIFEST_URL must start with https://"; exit 1 ;; esac
case "$url" in *'"'*|*'\'*|*' '*) echo "MANIFEST_URL contains characters that are not allowed"; exit 1 ;; esac

presets="export_presets.cfg"
project="project.godot"
# Only the test preset ([preset.0], up to [preset.1]) gets this version code.
sed -i "/^\[preset.0.options\]/,/^\[preset.1\]/ s/^version\/code=.*/version\/code=${build}/" "$presets"
grep -vE '^updates/(build|signer_sha256|manifest_url)=' "$project" > "$project.tmp" || true
mv "$project.tmp" "$project"
grep -q '^\[rsludo\]' "$project" || printf '\n[rsludo]\n' >> "$project"
sed -i "/^\[rsludo\]/a updates/build=${build}\nupdates/signer_sha256=\"${signer}\"\nupdates/manifest_url=\"${url}\"" "$project"
echo "Test build ${build}, signed by ${signer:0:16}..., version file ${url}"
grep -n "version/code" "$presets"
