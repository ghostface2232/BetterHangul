#!/bin/bash
# Assemble /Applications/BetterHangul.app, which opens the input method's
# settings (Sources/BetterHangulLauncher). Signing is the caller's.
#
# Its version is the input method's, copied from the root Info.plist, so the
# two are always released together.
set -e

BUILD_DIR="$1"
APP_BUNDLE="$2"
if [ -z "$BUILD_DIR" ] || [ -z "$APP_BUNDLE" ]; then
    echo "Usage: $0 <swift build dir> <path/to/BetterHangul.app>" >&2
    exit 1
fi

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
CONTENTS_DIR="$APP_BUNDLE/Contents"

rm -rf "$APP_BUNDLE"
mkdir -p "$CONTENTS_DIR/MacOS" "$CONTENTS_DIR/Resources"

# Not "BetterHangul": that is the input method's process, which the install
# scripts find and kill by name.
cp "$BUILD_DIR/BetterHangulLauncher" "$CONTENTS_DIR/MacOS/BetterHangulLauncher"
"$ROOT_DIR/Tools/stamp_sdk_version.sh" "$CONTENTS_DIR/MacOS/BetterHangulLauncher"

cp "$ROOT_DIR/Launcher/Info.plist" "$CONTENTS_DIR/"
for key in CFBundleShortVersionString CFBundleVersion; do
    value=$(/usr/libexec/PlistBuddy -c "Print :$key" "$ROOT_DIR/Info.plist")
    /usr/libexec/PlistBuddy -c "Set :$key $value" "$CONTENTS_DIR/Info.plist"
done

"$ROOT_DIR/Tools/compile_app_icon.sh" "$CONTENTS_DIR/Resources"
