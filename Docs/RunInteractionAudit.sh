#!/bin/bash
set -eu
sourceApp="${1:-/Applications/Weekharbor.app}"
[[ "$sourceApp" == /* ]] || sourceApp="$PWD/$sourceApp"
cd "$(dirname "$0")/.."
# Two GUI runs can steal focus from one another during a drag or status menu test.
lock="${TMPDIR:-/tmp}/WeekharborInteraction.$UID.lock"
if ! mkdir "$lock" 2>/dev/null; then
  echo "GUI audit lock exists at $lock. Run one suite at a time." >&2
  exit 1
fi
trap 'rmdir "$lock"' EXIT
dest=$(mktemp -d "${TMPDIR:-/tmp}/WHInteraction.XXXXXXXX")
trap 'rm -rf "$dest"; rmdir "$lock"' EXIT
app="$dest/WeekharborQA.app"
ditto --norsrc "$sourceApp" "$app"
plutil -replace CFBundleIdentifier -string cloud.framewright.weekharbor.uitest "$app/Contents/Info.plist"
codesign -fs - "$app"
swift Docs/InteractionAudit.swift "$app"
