#!/bin/bash
# Builds the manager app, the octopus and the icons into the given folder.
set -euo pipefail
OUT=${1:?output dir}
SRC=$(cd "$(dirname "$0")/../Sources" && pwd)
mkdir -p "$(dirname "$OUT")"
TMP=$(mktemp -d "$OUT.XXXXXX")
trap 'rm -rf "$TMP"' EXIT
APP="$TMP/Bouncopus.app/Contents"
mkdir -p "$APP/MacOS" "$TMP/icons"
FLAGS=(-O -swift-version 5 -parse-as-library -target "$(uname -m)-apple-macos13.0")

xcrun swiftc "${FLAGS[@]}" "$SRC/Octo.swift" -o "$TMP/octo" & octo=$!
xcrun swiftc "${FLAGS[@]}" "$SRC/Manager.swift" "$SRC/Terminal.swift" -o "$APP/MacOS/manager"
wait $octo

"$TMP/octo" --iconsets "$TMP/icons"
for i in "$TMP"/icons/*.iconset; do iconutil -c icns "$i" -o "${i%.iconset}.icns"; done
rm -rf "$TMP"/icons/*.iconset

cat > "$APP/Info.plist" <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>io.github.olgaysezgin.bouncopus</string>
<key>CFBundleName</key><string>Bouncopus</string>
<key>CFBundleExecutable</key><string>manager</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>LSMinimumSystemVersion</key><string>13.0</string>
<key>LSUIElement</key><true/>
<key>NSAppleEventsUsageDescription</key><string>Bouncopus opens the terminal tab of the octopus you click, and stays still for the tab you are looking at.</string>
</dict></plist>
P
codesign --force --sign - "$TMP/Bouncopus.app"
mv "$TMP" "$OUT"
trap - EXIT
