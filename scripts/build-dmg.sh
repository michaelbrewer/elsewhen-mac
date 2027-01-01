#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

APP_VERSION="${APP_VERSION:-$(tr -d '[:space:]' < "$ROOT_DIR/VERSION")}"
UNIVERSAL="${UNIVERSAL:-1}"

UNIVERSAL="$UNIVERSAL" APP_VERSION="$APP_VERSION" "$ROOT_DIR/scripts/build-app.sh"

DIST_DIR="$ROOT_DIR/dist"
SUFFIX=$([[ "$UNIVERSAL" == "1" ]] && echo "universal" || uname -m)
DMG_NAME="Elsewhen-${APP_VERSION}-${SUFFIX}.dmg"
DMG_PATH="$DIST_DIR/$DMG_NAME"
SHA_PATH="${DMG_PATH}.sha256"

STAGE_DIR="$(mktemp -d "${TMPDIR:-/tmp}/elsewhen-dmg.XXXXXX")"
trap 'rm -rf "$STAGE_DIR"' EXIT

mkdir -p "$DIST_DIR"
rm -f "$DMG_PATH" "$SHA_PATH"

cp -R "$ROOT_DIR/Elsewhen.app" "$STAGE_DIR/"
ln -s /Applications "$STAGE_DIR/Applications"

echo "Creating ${DMG_NAME}..."
if diskutil image create from --help >/dev/null 2>&1; then
  diskutil image create from \
    --volumeName "Elsewhen ${APP_VERSION}" \
    --format UDZO \
    "$STAGE_DIR" \
    "$DMG_PATH"
else
  hdiutil create \
    -volname "Elsewhen ${APP_VERSION}" \
    -srcfolder "$STAGE_DIR" \
    -ov \
    -format UDZO \
    "$DMG_PATH"
fi

(
  cd "$DIST_DIR"
  shasum -a 256 "$DMG_NAME" > "$(basename "$SHA_PATH")"
)

echo "Created:"
echo "  $DMG_PATH"
echo "  $SHA_PATH ($(cat "$SHA_PATH"))"
