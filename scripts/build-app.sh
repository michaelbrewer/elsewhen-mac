#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

CODESIGN_IDENTITY="${CODESIGN_IDENTITY:--}"
DEFAULT_VERSION="$(tr -d '[:space:]' < "$ROOT_DIR/VERSION" 2>/dev/null || echo "1.0.0")"
APP_VERSION="${APP_VERSION:-$DEFAULT_VERSION}"
APP_BUNDLE_ID="${APP_BUNDLE_ID:-io.github.michaelbrewer.elsewhen}"
UNIVERSAL="${UNIVERSAL:-0}"

ARCH_FLAGS=()
if [[ "$UNIVERSAL" == "1" ]]; then
  ARCH_FLAGS=(--arch arm64 --arch x86_64)
  echo "Building Elsewhen v${APP_VERSION} (universal: arm64 + x86_64)..."
else
  echo "Building Elsewhen v${APP_VERSION} (release)..."
fi

swift build -c release "${ARCH_FLAGS[@]}"
BIN_DIR="$(swift build -c release "${ARCH_FLAGS[@]}" --show-bin-path)"

APP_DIR="$ROOT_DIR/Elsewhen.app"
BIN_SRC="$BIN_DIR/Elsewhen"
RES_BUNDLE="$BIN_DIR/Elsewhen_ElsewhenCore.bundle"

rm -rf "$APP_DIR"
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources"

cp "$BIN_SRC" "$APP_DIR/Contents/MacOS/Elsewhen"
cp -R "$RES_BUNDLE" "$APP_DIR/Contents/Resources/"
if [[ -f "$ROOT_DIR/Resources/AppIcon.icns" ]]; then
  cp "$ROOT_DIR/Resources/AppIcon.icns" "$APP_DIR/Contents/Resources/AppIcon.icns"
fi
cp "$ROOT_DIR/LICENSE" "$APP_DIR/Contents/Resources/LICENSE"
cp "$ROOT_DIR/THIRD_PARTY_LICENSES.md" "$APP_DIR/Contents/Resources/THIRD_PARTY_LICENSES.md"

cat > "$APP_DIR/Contents/Info.plist" << EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleExecutable</key>
    <string>Elsewhen</string>
    <key>CFBundleIdentifier</key>
    <string>${APP_BUNDLE_ID}</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>Elsewhen</string>
    <key>CFBundleDisplayName</key>
    <string>Elsewhen</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${APP_VERSION}</string>
    <key>CFBundleVersion</key>
    <string>${APP_VERSION}</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSLocationUsageDescription</key>
    <string>Elsewhen uses a one-shot location fix (coarsened to ~1 km neighborhood resolution and matched offline) to show your current local time, daylight strip, and weather alongside your Home and saved world cities.</string>
    <key>NSLocationWhenInUseUsageDescription</key>
    <string>Elsewhen uses a one-shot location fix (coarsened to ~1 km neighborhood resolution and matched offline) to show your current local time, daylight strip, and weather alongside your Home and saved world cities.</string>
</dict>
</plist>
EOF

echo "Signing Elsewhen.app (identity: ${CODESIGN_IDENTITY})..."
codesign --force --deep --sign "$CODESIGN_IDENTITY" "$APP_DIR"
codesign --verify --deep --strict "$APP_DIR"

echo "Done! Built $(file -b "$APP_DIR/Contents/MacOS/Elsewhen")"
echo "Launch with: open \"$APP_DIR\""
