#!/bin/bash
# Build SlimSkydive.app into app/build/ and register the local Python brain path.
set -eu
cd "$(dirname "$0")/.."
ROOT="$(cd .. && pwd)"

CONFIG="${SKYDIVE_CONFIG:-release}"
SIGN_ID="${SKYDIVE_SIGN_ID:-}"
if [ -z "$SIGN_ID" ]; then
  # Auto-use a local self-signed dev cert if present so macOS TCC preserves permissions across rebuilds
  if security find-identity -v -p codesigning 2>/dev/null | grep -q '"SlimSkydive Dev"'; then
    SIGN_ID="SlimSkydive Dev"
  fi
fi
OUT="build"
if [[ ${1:-} == --preview ]]; then
  OUT="build/preview"
fi

mkdir -p "$OUT"
stage="$(mktemp -d "$PWD/$OUT/.bundle.XXXXXXXX")"
trap 'rm -rf "$stage"' EXIT
build_with_swiftpm() {
  echo "==> Building SlimSkydiveApp with SwiftPM ($CONFIG)"
  swift build -c "$CONFIG" --product SlimSkydiveApp &&
    BIN="$(swift build -c "$CONFIG" --show-bin-path)"
}

if [[ ${SKYDIVE_USE_SWIFTC:-0} != 1 ]] && build_with_swiftpm 2>"$stage/swiftpm.log"; then
  cat "$stage/swiftpm.log" >&2
else
  if [[ -s "$stage/swiftpm.log" ]]; then
    if grep -q '^dyld\[' "$stage/swiftpm.log"; then
      echo "==> SwiftPM failed to load (dyld). Falling back to the Swift compiler." >&2
    else
      cat "$stage/swiftpm.log" >&2
    fi
  fi
  echo "==> Building SlimSkydiveApp with swiftc ($CONFIG)"
  BIN="$stage"
  target="$(uname -m)-apple-macosx14.0"
  SDKROOT="$(xcrun --show-sdk-path)"
  # CLT can have a newer, incompatible beta SDK next to its supported SDK.
  # Use the toolchain's default symlink if xcrun selected that newer SDK.
  default_sdk="$(dirname "$SDKROOT")/MacOSX.sdk"
  if [[ -d "$default_sdk" && ! "$SDKROOT" -ef "$default_sdk" ]] &&
     ! swiftc -sdk "$SDKROOT" -target "$target" -typecheck - </dev/null >/dev/null 2>&1; then
    SDKROOT="$default_sdk"
  fi
  export SDKROOT
  flags=(-sdk "$SDKROOT" -target "$target" -swift-version 5 -I "$BIN")
  if [[ "$CONFIG" == debug ]]; then
    flags+=(-Onone -g -D DEBUG)
  else
    flags+=(-O)
  fi
  shopt -s nullglob
  for module in SlimSkydiveKit; do
    echo "==> Compiling $module"
    swiftc "${flags[@]}" -module-name "$module" -parse-as-library \
      -emit-module -emit-module-path "$BIN/$module.swiftmodule" \
      -emit-library -static -o "$BIN/lib$module.a" Sources/"$module"/*/*.swift
  done
  swiftc "${flags[@]}" -module-name SlimSkydiveApp Sources/SlimSkydiveApp/*.swift \
    -L "$BIN" -lSlimSkydiveKit -framework ScreenCaptureKit \
    -framework AVFoundation -framework ApplicationServices -framework AppKit \
    -framework Carbon -framework Security -framework Metal -framework MetalKit \
    -framework QuartzCore -framework CoreText -framework NaturalLanguage -o "$BIN/SlimSkydiveApp"
fi

APP="$OUT/SlimSkydive.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN/SlimSkydiveApp" "$APP/Contents/MacOS/SlimSkydive"
cp "Resources/SlimSkydive-Info.plist" "$APP/Contents/Info.plist"
cp "$ROOT/LICENSE" "$ROOT/NOTICE" "$APP/Contents/Resources/"
if [ ! -f "Resources/AppIcon.icns" ] || [ ! -f "Resources/BrandMark.png" ]; then
  swift scripts/render_mark.swift
fi
if [ -f "Resources/AppIcon.icns" ]; then
  cp "Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
fi
if [ -f "Resources/BrandMark.png" ]; then
  cp "Resources/BrandMark.png" "$APP/Contents/Resources/BrandMark.png"
fi
printf 'APPL????' > "$APP/Contents/PkgInfo"

if [ -n "$SIGN_ID" ]; then
  codesign --force --options runtime --timestamp --entitlements "Resources/SlimSkydive.entitlements" --sign "$SIGN_ID" "$APP"
else
  codesign --force --options runtime --entitlements "Resources/SlimSkydive.entitlements" --sign - "$APP"
fi
codesign --verify --strict "$APP"
plutil -lint "$APP/Contents/Info.plist" >/dev/null

if [[ ${1:-} == --preview ]]; then
  echo "==> preview: $ROOT/app/$APP"
  exit 0
fi

# Register the project root & venv Python so SlimSkydive.app always finds its brain
SUPPORT_DIR="$HOME/Library/Application Support/SlimSkydive"
mkdir -p "$SUPPORT_DIR"
cat > "$SUPPORT_DIR/brain.json" <<JSON
{
  "python": "$ROOT/.venv/bin/python",
  "root": "$ROOT"
}
JSON

echo "==> done: $ROOT/app/$APP"
echo "    registered brain: $ROOT/.venv/bin/python"
