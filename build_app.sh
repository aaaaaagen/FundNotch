#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")" && pwd)"
OUTPUT_DIR="$ROOT_DIR/dist"
APP_DIR="${1:-$OUTPUT_DIR/今日基金.app}"
if [[ "$APP_DIR" != *.app || "$APP_DIR" == "/" ]]; then
  echo "Refusing unsafe output path: $APP_DIR" >&2
  exit 2
fi
CONTENTS_DIR="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"
PLUGINS_DIR="$CONTENTS_DIR/PlugIns"
WIDGET_DIR="$PLUGINS_DIR/今日基金组合.appex"
WIDGET_CONTENTS_DIR="$WIDGET_DIR/Contents"
WIDGET_MACOS_DIR="$WIDGET_CONTENTS_DIR/MacOS"

cd "$ROOT_DIR"
DEVELOPER_PATH="$(xcode-select -p)"
FALLBACK_SDK="/Library/Developer/CommandLineTools/SDKs/MacOSX15.4.sdk"
if [[ "$DEVELOPER_PATH" == "/Library/Developer/CommandLineTools" && -d "$FALLBACK_SDK" ]]; then
  export SDKROOT="$FALLBACK_SDK"
fi
export CLANG_MODULE_CACHE_PATH="$ROOT_DIR/.build/clang-module-cache"
export SWIFTPM_MODULECACHE_OVERRIDE="$CLANG_MODULE_CACHE_PATH"
swift build -c release

rm -rf -- "$APP_DIR"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR" "$WIDGET_MACOS_DIR"

cp ".build/release/FundNotch" "$MACOS_DIR/FundNotch"
cp ".build/release/FundNotchWidgetExtension" "$WIDGET_MACOS_DIR/FundNotchWidgetExtension"
cp "Sources/FundNotch/Resources/holdings.json" "$RESOURCES_DIR/holdings.json"
cp "Sources/FundNotch/Resources/traffic-red.png" "$RESOURCES_DIR/traffic-red.png"
cp "Sources/FundNotch/Resources/traffic-yellow.png" "$RESOURCES_DIR/traffic-yellow.png"
cp "Sources/FundNotch/Resources/traffic-green.png" "$RESOURCES_DIR/traffic-green.png"
cp "LICENSE" "$RESOURCES_DIR/LICENSE"
cp "THIRD_PARTY_NOTICES.md" "$RESOURCES_DIR/THIRD_PARTY_NOTICES.md"

cat > "$CONTENTS_DIR/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN"
  "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key>
  <string>zh_CN</string>
  <key>CFBundleExecutable</key>
  <string>FundNotch</string>
  <key>CFBundleIdentifier</key>
  <string>local.codex.FundNotch</string>
  <key>CFBundleName</key>
  <string>FundNotch</string>
  <key>CFBundleDisplayName</key>
  <string>今日基金</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleInfoDictionaryVersion</key>
  <string>6.0</string>
  <key>CFBundleSupportedPlatforms</key>
  <array>
    <string>MacOSX</string>
  </array>
  <key>CFBundleShortVersionString</key>
  <string>0.19.0</string>
  <key>CFBundleVersion</key>
  <string>76</string>
  <key>LSMinimumSystemVersion</key>
  <string>14.0</string>
  <key>LSUIElement</key>
  <true/>
  <key>NSHighResolutionCapable</key>
  <true/>
  <key>CFBundleURLTypes</key>
  <array>
    <dict>
      <key>CFBundleURLName</key>
      <string>local.codex.FundNotch</string>
      <key>CFBundleURLSchemes</key>
      <array>
        <string>fundnotch</string>
      </array>
    </dict>
  </array>
</dict>
</plist>
PLIST

cat > "$WIDGET_CONTENTS_DIR/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN"
  "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key>
  <string>zh_CN</string>
  <key>CFBundleExecutable</key>
  <string>FundNotchWidgetExtension</string>
  <key>CFBundleIdentifier</key>
  <string>local.codex.FundNotch.widget</string>
  <key>CFBundleDisplayName</key>
  <string>今日基金组合</string>
  <key>CFBundleName</key>
  <string>FundNotchWidgetExtension</string>
  <key>CFBundlePackageType</key>
  <string>XPC!</string>
  <key>CFBundleInfoDictionaryVersion</key>
  <string>6.0</string>
  <key>CFBundleSupportedPlatforms</key>
  <array>
    <string>MacOSX</string>
  </array>
  <key>CFBundleShortVersionString</key>
  <string>0.19.0</string>
  <key>CFBundleVersion</key>
  <string>76</string>
  <key>LSMinimumSystemVersion</key>
  <string>14.0</string>
  <key>LSApplicationCategoryType</key>
  <string>NSExtension</string>
  <key>NSExtension</key>
  <dict>
    <key>NSExtensionPointIdentifier</key>
    <string>com.apple.widgetkit-extension</string>
  </dict>
</dict>
</plist>
PLIST

xattr -cr "$APP_DIR"
codesign \
  --force \
  --sign - \
  --entitlements "$ROOT_DIR/Config/FundNotchWidget.entitlements" \
  "$WIDGET_DIR"
codesign --force --sign - "$APP_DIR"

echo "$APP_DIR"
