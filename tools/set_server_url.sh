#!/usr/bin/env bash
# Builds the online server address into the game, so players connect without
# typing it. Used by the build workflows with the repository variable
# RSLUDO_SERVER_URL (Settings > Secrets and variables > Actions > Variables),
# e.g. wss://ludo.example.com. Does nothing when the variable is empty.
set -euo pipefail
url="${RSLUDO_SERVER_URL:-}"
if [ -z "$url" ]; then
  echo "RSLUDO_SERVER_URL is not set: players enter the server address in the app."
  exit 0
fi
case "$url" in
  ws://*|wss://*) ;;
  *) echo "RSLUDO_SERVER_URL must start with wss:// (or ws:// for testing)"; exit 1 ;;
esac
case "$url" in
  *'"'*|*'\'*|*' '*) echo "RSLUDO_SERVER_URL contains characters that are not allowed"; exit 1 ;;
esac
file="${1:-project.godot}"
grep -v '^online/server_url=' "$file" > "$file.tmp" || true
mv "$file.tmp" "$file"
if grep -q '^\[rsludo\]' "$file"; then
  sed -i "/^\[rsludo\]/a online/server_url=\"$url\"" "$file"
else
  printf '\n[rsludo]\n\nonline/server_url="%s"\n' "$url" >> "$file"
fi
echo "Online server address built in: $url"
