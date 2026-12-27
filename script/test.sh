#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
exec xcodebuild -project Paneo.xcodeproj -scheme Paneo -configuration Debug -destination "platform=macOS,arch=$(uname -m)" -parallel-testing-enabled NO -derivedDataPath .build/DerivedData test "$@"
