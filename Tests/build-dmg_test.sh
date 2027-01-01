#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/test-build-dmg.XXXXXX")"
trap 'rm -rf "$TMP_DIR"' EXIT

assert_eq() {
  local expected="$1"
  local actual="$2"
  local label="$3"
  if [[ "$expected" != "$actual" ]]; then
    echo "FAIL ($label): expected '$expected', got '$actual'" >&2
    exit 1
  fi
}

setup_fixture() {
  local case_dir="$1"
  mkdir -p "$case_dir/repo/scripts" "$case_dir/bin"
  cp "$REPO_ROOT/scripts/build-dmg.sh" "$case_dir/repo/scripts/build-dmg.sh"
  chmod +x "$case_dir/repo/scripts/build-dmg.sh"
  echo "9.9.9" > "$case_dir/repo/VERSION"

  cat > "$case_dir/repo/scripts/build-app.sh" << 'EOF'
#!/usr/bin/env bash
set -euo pipefail
ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
mkdir -p "$ROOT_DIR/Elsewhen.app/Contents/MacOS"
echo "stub" > "$ROOT_DIR/Elsewhen.app/Contents/MacOS/Elsewhen"
EOF
  chmod +x "$case_dir/repo/scripts/build-app.sh"
}

test_diskutil_branch() {
  local case_dir="$TMP_DIR/diskutil"
  setup_fixture "$case_dir"

  cat > "$case_dir/bin/diskutil" << EOF
#!/usr/bin/env bash
set -euo pipefail
if [[ "\$*" == "image create from --help" ]]; then
  exit 0
fi
printf '%s\n' "\$@" > "$case_dir/diskutil.args"
src="\${@: -2:1}"
dst="\${@: -1}"
test -d "\$src/Elsewhen.app"
test "\$(readlink "\$src/Applications")" = "/Applications"
echo "fake-diskutil-dmg" > "\$dst"
EOF
  chmod +x "$case_dir/bin/diskutil"

  cat > "$case_dir/bin/hdiutil" << 'EOF'
#!/usr/bin/env bash
echo "hdiutil should not be called when diskutil image create is available" >&2
exit 99
EOF
  chmod +x "$case_dir/bin/hdiutil"

  PATH="$case_dir/bin:$PATH" "$case_dir/repo/scripts/build-dmg.sh" >/dev/null

  assert_eq "image" "$(sed -n '1p' "$case_dir/diskutil.args")" "diskutil arg1"
  assert_eq "create" "$(sed -n '2p' "$case_dir/diskutil.args")" "diskutil arg2"
  assert_eq "from" "$(sed -n '3p' "$case_dir/diskutil.args")" "diskutil arg3"
  assert_eq "--volumeName" "$(sed -n '4p' "$case_dir/diskutil.args")" "diskutil arg4"
  assert_eq "Elsewhen 9.9.9" "$(sed -n '5p' "$case_dir/diskutil.args")" "diskutil volumeName"
  assert_eq "--format" "$(sed -n '6p' "$case_dir/diskutil.args")" "diskutil arg6"
  assert_eq "UDZO" "$(sed -n '7p' "$case_dir/diskutil.args")" "diskutil format"
  (cd "$case_dir/repo/dist" && shasum -a 256 -c Elsewhen-9.9.9-universal.dmg.sha256 >/dev/null)
  echo "PASS: test_diskutil_branch"
}

test_hdiutil_fallback_branch() {
  local case_dir="$TMP_DIR/hdiutil"
  setup_fixture "$case_dir"

  cat > "$case_dir/bin/diskutil" << 'EOF'
#!/usr/bin/env bash
exit 1
EOF
  chmod +x "$case_dir/bin/diskutil"

  cat > "$case_dir/bin/hdiutil" << EOF
#!/usr/bin/env bash
set -euo pipefail
printf '%s\n' "\$@" > "$case_dir/hdiutil.args"
dst="\${@: -1}"
echo "fake-hdiutil-dmg" > "\$dst"
EOF
  chmod +x "$case_dir/bin/hdiutil"

  PATH="$case_dir/bin:$PATH" "$case_dir/repo/scripts/build-dmg.sh" >/dev/null

  assert_eq "create" "$(sed -n '1p' "$case_dir/hdiutil.args")" "hdiutil arg1"
  assert_eq "-volname" "$(sed -n '2p' "$case_dir/hdiutil.args")" "hdiutil arg2"
  assert_eq "Elsewhen 9.9.9" "$(sed -n '3p' "$case_dir/hdiutil.args")" "hdiutil volname"
  assert_eq "-srcfolder" "$(sed -n '4p' "$case_dir/hdiutil.args")" "hdiutil arg4"
  assert_eq "-ov" "$(sed -n '6p' "$case_dir/hdiutil.args")" "hdiutil arg6"
  assert_eq "-format" "$(sed -n '7p' "$case_dir/hdiutil.args")" "hdiutil arg7"
  assert_eq "UDZO" "$(sed -n '8p' "$case_dir/hdiutil.args")" "hdiutil format"
  (cd "$case_dir/repo/dist" && shasum -a 256 -c Elsewhen-9.9.9-universal.dmg.sha256 >/dev/null)
  echo "PASS: test_hdiutil_fallback_branch"
}

test_diskutil_branch
test_hdiutil_fallback_branch
