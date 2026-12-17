#!/bin/zsh
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

# Preserve this Mac's enrolled development identity, including when a caller passes "-".
PIN_FILE="$HOME/Library/Application Support/SlimSkydive/signing-identity"
if [[ -f "$PIN_FILE" ]]; then
    PINNED_IDENTITY="$(cat "$PIN_FILE")"
    if [[ -z "$PINNED_IDENTITY" ]] || ! security find-identity -v -p codesigning | awk -v id="$PINNED_IDENTITY" '$2 == id { found=1 } END { exit !found }'; then
        echo "找不到这台 Mac 已绑定的签名证书，已停止打包。" >&2
        exit 1
    fi
    export OPENSKYDIVE_CODESIGN_IDENTITY="$PINNED_IDENTITY"
fi

echo "🔨 Building SlimSkydive (release)..."
swift build --disable-sandbox -c release

APP_DIR="$ROOT_DIR/dist/SlimSkydive.app"
CONTENTS_DIR="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"

rm -rf "$APP_DIR"
mkdir -p "$MACOS_DIR"

cp "$ROOT_DIR/.build/release/OpenSkydive" "$MACOS_DIR/OpenSkydive"

mkdir -p "$CONTENTS_DIR/Resources"
cp "$ROOT_DIR/Sources/OpenSkydiveCore/asr_worker.py" "$CONTENTS_DIR/Resources/"

cat > "$CONTENTS_DIR/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>zh_CN</string>
    <key>CFBundleDisplayName</key>
    <string>SlimSkydive</string>
    <key>CFBundleExecutable</key>
    <string>OpenSkydive</string>
    <key>CFBundleIdentifier</key>
    <string>dev.openskydive.gemini-mvp</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>SlimSkydive</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>0.5.0</string>
    <key>CFBundleVersion</key>
    <string>5</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSScreenCaptureUsageDescription</key>
    <string>SlimSkydive 使用屏幕采集以实时观察桌面并协助完成操作。</string>
    <key>NSAccessibilityUsageDescription</key>
    <string>SlimSkydive 使用辅助功能模拟点击与键入，并在检测到您触碰鼠标或键盘时立即急停退让。</string>
    <key>NSMicrophoneUsageDescription</key>
    <string>SlimSkydive 使用麦克风进行 Gemini Live 全双工实时语音对话与桌面操控。</string>
</dict>
</plist>
PLIST

# Prefer stable local/developer code-signing certificate so macOS TCC permissions persist permanently across rebuilds!
SIGN_IDENTITY="${OPENSKYDIVE_CODESIGN_IDENTITY:-}"
if [[ -z "$SIGN_IDENTITY" ]]; then
    AVAILABLE_IDS="$(security find-identity -v -p codesigning 2>/dev/null || true)"
    if echo "$AVAILABLE_IDS" | grep -q "OpenSkydive Local Dev"; then
        SIGN_IDENTITY="OpenSkydive Local Dev"
    elif echo "$AVAILABLE_IDS" | grep -q "Apple Development"; then
        SIGN_IDENTITY="$(echo "$AVAILABLE_IDS" | grep -m1 'Apple Development' | sed -E 's/.*"([^"]+)".*/\1/')"
    fi
fi

if [[ -n "$SIGN_IDENTITY" ]]; then
    echo "🔒 使用固定证书签名: $SIGN_IDENTITY (重编译后 macOS 辅助功能/录屏权限永久保留)"
    codesign --force --deep --sign "$SIGN_IDENTITY" "$APP_DIR"
else
    echo "ℹ️ 当前使用临时 ad-hoc 签名 (运行一次 ./scripts/setup-cert.sh 可安装固定本地证书，以后重编译免重复授权)"
    codesign --force --deep --sign - "$APP_DIR"
fi

echo "✅ 已打包生成: $APP_DIR"
echo "👉 运行方式: open \"$APP_DIR\""
