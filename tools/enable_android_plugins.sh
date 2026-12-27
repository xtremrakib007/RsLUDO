#!/usr/bin/env bash
# Turns on the editor plugins that add Android features (invite links, ads...)
# for a Gradle build. Godot applies these plugins only to Gradle builds and
# refuses other Android exports while one is on, so they are turned on by the
# build workflows and not in project.godot.
#
#   tools/enable_android_plugins.sh rsludo_links rsludo_ads
set -euo pipefail
file="project.godot"
list=""
for name in "$@"; do
  [ -f "addons/$name/plugin.cfg" ] || { echo "No plugin at addons/$name"; exit 1; }
  list="${list:+$list, }\"res://addons/$name/plugin.cfg\""
done
printf '\n[editor_plugins]\n\nenabled=PackedStringArray(%s)\n' "$list" >> "$file"
echo "Turned on: $list"
