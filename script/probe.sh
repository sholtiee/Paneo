#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
engine="${1:-paneo}"
[[ "$engine" == paneo || "$engine" == rectangle ]] || exit 64
app="$PWD/.build/WindowProbe.app"
mkdir -p "$app/Contents/MacOS" work
xcrun swiftc -O script/WindowProbe.swift -o "$app/Contents/MacOS/WindowProbe"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>WindowProbe</string>
<key>CFBundleName</key><string>Paneo Window Probe</string>
<key>CFBundleIdentifier</key><string>io.github.sholtiee.Paneo.WindowProbe</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleVersion</key><string>1</string>
</dict></plist>
PLIST
codesign --force --sign - "$app"
report="$PWD/work/probe-$engine.txt"
: > "$report"
open -n -W "$app" --args "$engine" "$report"
cat "$report"
grep -qx PASS "$report"
