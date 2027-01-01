# Releasing Elsewhen for macOS

Run this checklist when shipping a release, updating release notes, or refreshing screenshots and social previews.

## 1. Refresh visuals & docs
1. Render deterministic Retina snapshots:
   ```bash
   swift build && rm -rf /tmp/elsewhen-shots && .build/debug/Elsewhen --snapshot /tmp/elsewhen-shots
   ```
2. Copy the 8 showcase PNGs from `/tmp/elsewhen-shots/` into `docs/screenshots/`:
   - `app_list_dark.png` → `list.png`
   - `app_list_scrubbed_dark.png` → `list-scrubbed.png`
   - `app_transition_mid_dark.png` → `transition.png`
   - `app_inspector_sheet_dark.png` → `inspector.png`
   - `app_globe_v2_world_dark.png` → `globe-world.png`
   - `app_globe_v2_sa_zoom_dark.png` → `globe-zoom.png`
   - `app_globe_jump_dark.png` → `globe-jump.png`
   - `app_settings_dark.png` → `settings.png`
3. Regenerate `docs/social-preview.png` (`1280×640`) whenever headline features or showcase screenshots change, and visually inspect the updated PNGs.
4. Update `README.md` features, privacy/network notes, and screenshot captions to match the release.

## 2. Verify locally before tagging
All checks must pass with zero errors:
```bash
bash -n scripts/build-app.sh scripts/build-dmg.sh
swift test
UNIVERSAL=1 ./scripts/build-app.sh
lipo -info Elsewhen.app/Contents/MacOS/Elsewhen
plutil -lint Elsewhen.app/Contents/Info.plist
codesign --verify --deep --strict Elsewhen.app
```

## 3. Bump version, push `main`, and tag
1. Update `VERSION` to `<major>.<minor>.<patch>` and push to `main`.
2. Create and push an annotated tag matching `VERSION` (`v<version>`):
   ```bash
   git tag -a v<version> -m "Elsewhen v<version>"
   git push origin v<version>
   ```
3. Watch both `Release` and `CI` workflows until they finish (`gh run watch`).
   - If GitHub hosted macOS runners fail to acquire due to capacity, cancel the stalled `Release` run, build locally with `APP_VERSION=<version> UNIVERSAL=1 ./scripts/build-dmg.sh`, and publish with `gh release create v<version> dist/Elsewhen-<version>-universal.dmg dist/Elsewhen-<version>-universal.dmg.sha256`.

## 4. Write human-friendly GitHub Release notes
Edit the published release (`gh release edit v<version>`) so the notes satisfy all of the following:
- **Lead with user value in plain language:** explain what changed for someone using the app (skip internal symbol names, architecture details, and raw commit lists).
- **Include 2–4 inline screenshots pinned to the release tag** (never `main`, so historical releases never drift), laid out cleanly in an HTML `<table>` with `width="320"`:
  ```html
  <img src="https://raw.githubusercontent.com/michaelbrewer/elsewhen-mac/v<version>/docs/screenshots/list.png" alt="..." width="320" />
  ```
- **Include both install paths:** DMG download + Gatekeeper `xattr` one-liner and the Homebrew Cask command.

## 5. Pin Homebrew Cask SHA-256
1. Read the published checksum from the release (`gh release download v<version> -p "*.sha256" -D /tmp` or `gh release view v<version> --json assets`).
2. Update `version` and `sha256` in `Casks/elsewhen.rb`, commit `"Pin v<version> universal DMG SHA-256 in Homebrew Cask"`, push to `main`, and confirm `CI` passes.

## 6. Update GitHub Social Preview & Repo Metadata
- If `docs/social-preview.png` changed, upload it under **Repo Settings → General → Social preview** (GitHub has no API/`gh` endpoint for custom social previews).
- Keep the repository About description (`gh repo edit --description ...`) aligned with headline features.
