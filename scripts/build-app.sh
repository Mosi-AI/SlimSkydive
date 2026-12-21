#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
swift build -c release --product SlimSkydive
bin="$(swift build -c release --show-bin-path)/SlimSkydive"
mkdir -p dist
stage="$(mktemp -d .build/pack.XXXXXX)"
trap 'rm -rf "$stage"' EXIT
bundle="$stage/SlimSkydive.app"
mkdir -p "$bundle/Contents/MacOS" "$bundle/Contents/Resources" "$stage/SlimSkydive.iconset"
cp "$bin" "$bundle/Contents/MacOS/"
cp Resources/Info.plist "$bundle/Contents/"
plutil -lint "$bundle/Contents/Info.plist"
swift scripts/icon.swift "$stage/SlimSkydive.iconset"
iconutil -c icns "$stage/SlimSkydive.iconset" -o "$bundle/Contents/Resources/SlimSkydive.icns"
codesign --force --sign "${SIGN_IDENTITY:--}" --timestamp=none "$bundle"
codesign --verify --strict "$bundle"
if [ -d dist/SlimSkydive.app ]; then
    if [ "$(plutil -extract CFBundleIdentifier raw dist/SlimSkydive.app/Contents/Info.plist)" != "dev.slimskydive.mac" ]; then
        echo "目标应用标识不匹配，已停止。" >&2
        exit 1
    fi
    mv dist/SlimSkydive.app "$stage/previous.app"
fi
mv "$bundle" dist/
echo "$PWD/dist/SlimSkydive.app"
