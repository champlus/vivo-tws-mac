#!/usr/bin/env bash
set -euo pipefail

# Build VivoTWS.app (macOS Menu Bar App + Native WidgetKit Extension)
# Usage:
#   ./build-mac.sh                 # Build native architecture (arm64 or x86_64)
#   ./build-mac.sh --universal     # Build Universal Binary (arm64 + x86_64)
#   ./build-mac.sh --install       # Build and install to /Applications/VivoTWS.app

ROOT_DIR="$(cd "$(dirname "$0")" && pwd)"
BUILD_DIR="$ROOT_DIR/build"
APP_BUNDLE="$BUILD_DIR/VivoTWS.app"
APPEX_BUNDLE="$APP_BUNDLE/Contents/PlugIns/VivoTWSWidget.appex"
INSTALL_APP="/Applications/VivoTWS.app"

APP_VERSION="${APP_VERSION:-1.0.0}"
BUILD_NUMBER="${BUILD_NUMBER:-8}"
MIN_MACOS="14.0"

UNIVERSAL=0
DO_INSTALL=0
for arg in "$@"; do
  case "$arg" in
    --universal) UNIVERSAL=1 ;;
    --install) DO_INSTALL=1 ;;
    -h|--help)
      echo "Usage: $0 [--universal] [--install]"
      exit 0
      ;;
  esac
done

# Auto-select macOS SDK matching host OS when available (avoids linking against a newer SDK than host macOS)
SDK_PATH=""
for candidate in \
  "/Library/Developer/CommandLineTools/SDKs/MacOSX15.5.sdk" \
  "/Library/Developer/CommandLineTools/SDKs/MacOSX15.4.sdk" \
  "/Library/Developer/CommandLineTools/SDKs/MacOSX14.5.sdk"; do
  if [ -d "$candidate" ]; then
    SDK_PATH="$candidate"
    break
  fi
done
if [ -z "$SDK_PATH" ]; then
  SDK_PATH="$(xcrun --sdk macosx --show-sdk-path)"
fi
SDK_VERSION="$(/usr/libexec/PlistBuddy -c 'Print :Version' "$SDK_PATH/SDKSettings.plist" 2>/dev/null || python3 -c "import json; print(json.load(open('$SDK_PATH/SDKSettings.json'))['Version'])" 2>/dev/null || echo "15.0")"
export SDKROOT="$SDK_PATH"

# Code signing identity: respect SIGN_IDENTITY env var, else first valid codesigning cert, else ad-hoc "-"
SIGN_ID="${SIGN_IDENTITY:-}"
if [ -z "$SIGN_ID" ]; then
  SIGN_ID="$(security find-identity -v -p codesigning 2>/dev/null | sed -n 's/.*"\(.*\)".*/\1/p' | head -n 1 || true)"
fi
if [ -z "$SIGN_ID" ]; then
  SIGN_ID="-"
fi

echo "Building VivoTWS v${APP_VERSION} (${BUILD_NUMBER})"
echo "  SDK: $SDK_PATH (macOS $SDK_VERSION)"
echo "  CodeSign: $SIGN_ID"
echo "  Arch: $([ "$UNIVERSAL" -eq 1 ] && echo "universal (arm64 + x86_64)" || uname -m)"

rm -rf "$BUILD_DIR"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources" \
         "$APPEX_BUNDLE/Contents/MacOS" "$APPEX_BUNDLE/Contents/Resources"

# 1. Host App Info.plist
cat > "$APP_BUNDLE/Contents/Info.plist" << EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleLocalizations</key>
    <array>
        <string>en</string>
        <string>zh-Hans</string>
    </array>
    <key>CFBundleDisplayName</key>
    <string>vivo TWS</string>
    <key>CFBundleExecutable</key>
    <string>VivoTWS</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>com.cham.vivotws.mac</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>VivoTWS</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${APP_VERSION}</string>
    <key>CFBundleSupportedPlatforms</key>
    <array>
        <string>MacOSX</string>
    </array>
    <key>CFBundleVersion</key>
    <string>${BUILD_NUMBER}</string>
    <key>DTPlatformName</key>
    <string>macosx</string>
    <key>DTPlatformVersion</key>
    <string>${SDK_VERSION}</string>
    <key>DTSDKName</key>
    <string>macosx${SDK_VERSION}</string>
    <key>LSMinimumSystemVersion</key>
    <string>${MIN_MACOS}</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSBluetoothAlwaysUsageDescription</key>
    <string>Used to connect to vivo / iQOO TWS earbuds and control Noise Cancellation, Transparency, and Off modes.</string>
    <key>CFBundleURLTypes</key>
    <array>
        <dict>
            <key>CFBundleURLName</key>
            <string>com.cham.vivotws.mac.url</string>
            <key>CFBundleURLSchemes</key>
            <array>
                <string>vivotws</string>
            </array>
        </dict>
    </array>
</dict>
</plist>
EOF

# 2. Widget Extension Info.plist
cat > "$APPEX_BUNDLE/Contents/Info.plist" << EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleLocalizations</key>
    <array>
        <string>en</string>
        <string>zh-Hans</string>
    </array>
    <key>CFBundleDisplayName</key>
    <string>vivo TWS</string>
    <key>CFBundleExecutable</key>
    <string>VivoTWSWidget</string>
    <key>CFBundleIdentifier</key>
    <string>com.cham.vivotws.mac.widget</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>VivoTWSWidget</string>
    <key>CFBundlePackageType</key>
    <string>XPC!</string>
    <key>CFBundleSupportedPlatforms</key>
    <array>
        <string>MacOSX</string>
    </array>
    <key>CFBundleShortVersionString</key>
    <string>${APP_VERSION}</string>
    <key>CFBundleVersion</key>
    <string>${BUILD_NUMBER}</string>
    <key>DTPlatformName</key>
    <string>macosx</string>
    <key>DTPlatformVersion</key>
    <string>${SDK_VERSION}</string>
    <key>DTSDKName</key>
    <string>macosx${SDK_VERSION}</string>
    <key>LSMinimumSystemVersion</key>
    <string>${MIN_MACOS}</string>
    <key>NSExtension</key>
    <dict>
        <key>NSExtensionPointIdentifier</key>
        <string>com.apple.widgetkit-extension</string>
    </dict>
</dict>
</plist>
EOF

# 3. Entitlements
cat > "$BUILD_DIR/Host.entitlements" << 'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>com.apple.security.device.bluetooth</key>
    <true/>
</dict>
</plist>
EOF

cat > "$BUILD_DIR/Widget.entitlements" << 'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>com.apple.security.app-sandbox</key>
    <true/>
    <key>com.apple.security.temporary-exception.files.home-relative-path.read-only</key>
    <array>
        <string>/Library/Application Support/VivoTWS/</string>
    </array>
    <key>com.apple.security.temporary-exception.shared-preference.read-only</key>
    <array>
        <string>com.cham.vivotws.mac</string>
    </array>
</dict>
</plist>
EOF

if [ -f "$ROOT_DIR/AppIcon.icns" ]; then
  cp "$ROOT_DIR/AppIcon.icns" "$APP_BUNDLE/Contents/Resources/AppIcon.icns"
fi
if [ -d "$ROOT_DIR/Resources" ]; then
  cp -R "$ROOT_DIR/Resources/"*.lproj "$APP_BUNDLE/Contents/Resources/"
  cp -R "$ROOT_DIR/Resources/"*.lproj "$APPEX_BUNDLE/Contents/Resources/"
fi

compile_host() {
  local arch="$1"
  local out="$2"
  swiftc \
    -wmo \
    -parse-as-library \
    -sdk "$SDK_PATH" \
    -target "${arch}-apple-macosx${MIN_MACOS}" \
    -Xlinker -platform_version -Xlinker macos -Xlinker "$MIN_MACOS" -Xlinker "$SDK_VERSION" \
    -framework AppKit \
    -framework SwiftUI \
    -framework IOBluetooth \
    -framework WidgetKit \
    "$ROOT_DIR/Shared/GaiaProtocol.swift" \
    "$ROOT_DIR/Shared/TwsState.swift" \
    "$ROOT_DIR/HostApp/TwsBluetoothManager.swift" \
    "$ROOT_DIR/HostApp/VivoTWSApp.swift" \
    -o "$out"
}

compile_widget() {
  local arch="$1"
  local out="$2"
  swiftc \
    -wmo \
    -parse-as-library \
    -application-extension \
    -sdk "$SDK_PATH" \
    -target "${arch}-apple-macosx${MIN_MACOS}" \
    -Xlinker -e -Xlinker _NSExtensionMain \
    -Xlinker -platform_version -Xlinker macos -Xlinker "$MIN_MACOS" -Xlinker "$SDK_VERSION" \
    -framework Foundation \
    -framework AppKit \
    -framework SwiftUI \
    -framework WidgetKit \
    "$ROOT_DIR/Shared/TwsState.swift" \
    "$ROOT_DIR/WidgetExtension/VivoTWSWidget.swift" \
    -o "$out"
}

echo "[1/4] Compiling VivoTWS host app..."
if [ "$UNIVERSAL" -eq 1 ]; then
  compile_host arm64 "$BUILD_DIR/VivoTWS-arm64"
  compile_host x86_64 "$BUILD_DIR/VivoTWS-x86_64"
  lipo -create -output "$APP_BUNDLE/Contents/MacOS/VivoTWS" "$BUILD_DIR/VivoTWS-arm64" "$BUILD_DIR/VivoTWS-x86_64"
else
  compile_host "$(uname -m)" "$APP_BUNDLE/Contents/MacOS/VivoTWS"
fi

echo "[2/4] Compiling VivoTWSWidget extension..."
if [ "$UNIVERSAL" -eq 1 ]; then
  compile_widget arm64 "$BUILD_DIR/VivoTWSWidget-arm64"
  compile_widget x86_64 "$BUILD_DIR/VivoTWSWidget-x86_64"
  lipo -create -output "$APPEX_BUNDLE/Contents/MacOS/VivoTWSWidget" "$BUILD_DIR/VivoTWSWidget-arm64" "$BUILD_DIR/VivoTWSWidget-x86_64"
else
  compile_widget "$(uname -m)" "$APPEX_BUNDLE/Contents/MacOS/VivoTWSWidget"
fi

echo "[3/4] Code signing extension and host app..."
codesign --force --sign "$SIGN_ID" --entitlements "$BUILD_DIR/Widget.entitlements" --timestamp=none "$APPEX_BUNDLE"
codesign --force --sign "$SIGN_ID" --entitlements "$BUILD_DIR/Host.entitlements" --timestamp=none "$APP_BUNDLE"

echo "[4/4] Verifying signatures..."
codesign --verify --deep --strict "$APP_BUNDLE"
echo "Build succeeded: $APP_BUNDLE"

if [ "$DO_INSTALL" -eq 1 ]; then
  echo "Installing to $INSTALL_APP..."
  pkill -x VivoTWS 2>/dev/null || true
  pkill -x VivoTWSWidget 2>/dev/null || true
  rm -rf "$INSTALL_APP"
  cp -R "$APP_BUNDLE" "$INSTALL_APP"
  /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -u "$APP_BUNDLE" 2>/dev/null || true
  /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f -R -trusted "$INSTALL_APP"
  pluginkit -a "$INSTALL_APP/Contents/PlugIns/VivoTWSWidget.appex"
  pluginkit -e use -i com.cham.vivotws.mac.widget
  open "$INSTALL_APP"
  echo "Installed and launched: $INSTALL_APP"
fi
