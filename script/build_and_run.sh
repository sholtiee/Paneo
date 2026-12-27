#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
mode="${1:-run}"
case "$mode" in
  run|--verify|--debug|--logs|--telemetry) ;;
  *) echo "Usage: $0 [--debug|--logs|--telemetry|--verify]" >&2; exit 64 ;;
esac
out=.build/DerivedData
app="$out/Build/Products/Debug/Paneo.app"
if pgrep -f "^$PWD/$app/Contents/MacOS/Paneo$" >/dev/null; then
    osascript -e 'tell application id "io.github.sholtiee.Paneo.debug" to quit'
fi
xcodebuild -project Paneo.xcodeproj -scheme Paneo -configuration Debug -destination 'platform=macOS' -derivedDataPath "$out" build
if [[ "$mode" == --debug ]]; then
    exec xcrun lldb "$app/Contents/MacOS/Paneo"
fi
open -n "$app"
case "$mode" in
    --verify) sleep 2; pgrep -fx "$PWD/$app/Contents/MacOS/Paneo" ;;
    --logs) exec log stream --style compact --predicate 'process == "Paneo"' ;;
    --telemetry) exec log stream --style compact --predicate 'subsystem BEGINSWITH "io.github.sholtiee.Paneo"' ;;
esac
