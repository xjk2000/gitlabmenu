#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
PROJECT="$ROOT_DIR/GitLabMenu.xcodeproj"
SCHEME="GitLabMenu"
CONFIGURATION="${CONFIGURATION:-Release}"
DESTINATION="platform=macOS"
DERIVED_DATA="$ROOT_DIR/.build/DerivedData"
DIST_DIR="$ROOT_DIR/../dist"
APP_NAME="GitLabMenu.app"
BUILT_APP="$DERIVED_DATA/Build/Products/$CONFIGURATION/$APP_NAME"
DIST_APP="$DIST_DIR/$APP_NAME"
PLIST_BUDDY="/usr/libexec/PlistBuddy"

usage() {
  cat <<'USAGE'
Usage: script/build_and_run.sh [--build-only] [--verify]

Builds GitLabMenu, copies it to ../dist/GitLabMenu.app, and launches it.

Options:
  --build-only   Build and copy the app, but do not launch it.
  --verify       Launch and verify the GitLabMenu process is running.
USAGE
}

build_only=false
verify=false

while [[ $# -gt 0 ]]; do
  case "$1" in
    --build-only)
      build_only=true
      ;;
    --verify)
      verify=true
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "Unknown option: $1" >&2
      usage >&2
      exit 2
      ;;
  esac
  shift
done

if pgrep -x GitLabMenu >/dev/null 2>&1; then
  osascript -e 'tell application "GitLabMenu" to quit' >/dev/null 2>&1 || true
  sleep 1
fi

xcodebuild \
  -project "$PROJECT" \
  -scheme "$SCHEME" \
  -configuration "$CONFIGURATION" \
  -destination "$DESTINATION" \
  -derivedDataPath "$DERIVED_DATA" \
  build

mkdir -p "$DIST_DIR"
rm -rf "$DIST_APP"
ditto "$BUILT_APP" "$DIST_APP"

commit_hash="$(git -C "$ROOT_DIR" rev-parse --short HEAD 2>/dev/null || echo unknown)"
dist_info_plist="$DIST_APP/Contents/Info.plist"
if [[ -f "$dist_info_plist" ]]; then
  "$PLIST_BUDDY" -c "Set :GIT_COMMIT_HASH $commit_hash" "$dist_info_plist" 2>/dev/null || \
    "$PLIST_BUDDY" -c "Add :GIT_COMMIT_HASH string $commit_hash" "$dist_info_plist"
  /usr/bin/codesign --force --sign - "$DIST_APP"
fi

echo "Built app: $DIST_APP"

if [[ "$build_only" == false ]]; then
  /usr/bin/open -n "$DIST_APP"
fi

if [[ "$verify" == true ]]; then
  for _ in {1..20}; do
    if pgrep -x GitLabMenu >/dev/null 2>&1; then
      echo "GitLabMenu is running."
      exit 0
    fi
    sleep 0.25
  done
  echo "GitLabMenu did not start." >&2
  exit 1
fi
