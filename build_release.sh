#!/bin/bash
set -e
export COPYFILE_DISABLE=1

# Define variables
APP_NAME="BetterHangul"
BUILD_DIR=".build/release"
LEGACY_PAYLOAD_DIR="Packaging/Payload"
TMP_ROOT=$(mktemp -d "${TMPDIR:-/tmp}/pritype-release-payload.XXXXXX")
PAYLOAD_DIR="$TMP_ROOT/Payload"
INSTALL_DIR="/Library/Input Methods"
APP_BUNDLE="${APP_NAME}.app"
CONTENTS_DIR="${PAYLOAD_DIR}/${APP_BUNDLE}/Contents"
MACOS_DIR="${CONTENTS_DIR}/MacOS"
RESOURCES_DIR="${CONTENTS_DIR}/Resources"
PKG_OUTPUT="BetterHangul.pkg"
# A run that stops partway must not leave the last run's package to be taken for
# this one's.
rm -f "$PKG_OUTPUT"
COMPONENT_PLIST="BetterHangul_components.plist"
LAUNCHER_COMPONENT_PLIST="BetterHangul_app_components.plist"
# Signing is chosen by the caller, not discovered from the keychain:
#   APP_SIGN_IDENTITY  codesign identity for the app. Defaults to "-" (ad-hoc).
#                      Any fixed certificate, even a self-signed one, keeps
#                      Accessibility and Input Monitoring grants across updates;
#                      ad-hoc signing makes macOS ask for them again every time.
#   PKG_SIGN_IDENTITY  Developer ID Installer identity. Unset leaves the pkg unsigned.
#   KEYCHAIN_PROFILE   notarytool profile. Notarizes only with a Developer ID
#                      app and a signed pkg.
APP_SIGN_IDENTITY="${APP_SIGN_IDENTITY:--}"
PKG_SIGN_IDENTITY="${PKG_SIGN_IDENTITY:-}"
KEYCHAIN_PROFILE="${KEYCHAIN_PROFILE:-}"

cleanup() {
    /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister \
        -u "$PAYLOAD_DIR/$APP_BUNDLE" >/dev/null 2>&1 || true
    /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister \
        -u "$TMP_ROOT/LauncherPayload/$APP_BUNDLE" >/dev/null 2>&1 || true
    rm -rf "$TMP_ROOT"
    rm -f "$COMPONENT_PLIST" "$LAUNCHER_COMPONENT_PLIST"
}
trap cleanup EXIT

echo "=========================================="
echo "    PriType Release Build & Packaging     "
echo "=========================================="

echo "[1/6] Building release..."
swift build -c release

echo "[2/6] Creating bundle structure..."
if [ -d "$LEGACY_PAYLOAD_DIR/$APP_BUNDLE" ]; then
    /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister \
        -u "$LEGACY_PAYLOAD_DIR/$APP_BUNDLE" >/dev/null 2>&1 || true
fi
rm -rf "$LEGACY_PAYLOAD_DIR"
mkdir -p "$MACOS_DIR"
mkdir -p "$RESOURCES_DIR"

# The bundle launches what Info.plist names, so the two must agree.
PLIST_EXECUTABLE=$(/usr/libexec/PlistBuddy -c "Print :CFBundleExecutable" Info.plist)
if [ "$PLIST_EXECUTABLE" != "$APP_NAME" ]; then
    echo "Error: Info.plist names the executable $PLIST_EXECUTABLE, but the bundle gets $APP_NAME." >&2
    exit 1
fi

# Copy executable and Info.plist
cp "$BUILD_DIR/PriType" "$MACOS_DIR/$APP_NAME"
Tools/stamp_sdk_version.sh "$MACOS_DIR/$APP_NAME"
cp Info.plist "$CONTENTS_DIR/"

# Copy resources
cp -R Resources/* "$RESOURCES_DIR/" 2>/dev/null || true
Tools/compile_app_icon.sh "$RESOURCES_DIR"
cp "icon.tiff" "$RESOURCES_DIR/" 2>/dev/null || true
cp "input-ko.tiff" "$RESOURCES_DIR/" 2>/dev/null || true
cp "input-en.tiff" "$RESOURCES_DIR/" 2>/dev/null || true
if [ ! -d "$BUILD_DIR/PriType_PriTypeCore.bundle" ]; then
    # L10n cannot start without it: the app would crash at launch on every Mac but
    # this one, where the build path still resolves.
    echo "Error: PriType_PriTypeCore.bundle not found." >&2
    exit 1
fi
cp -R "$BUILD_DIR/PriType_PriTypeCore.bundle" "$RESOURCES_DIR/"
find "$PAYLOAD_DIR" -name '._*' -delete
xattr -cr "$PAYLOAD_DIR/$APP_BUNDLE" 2>/dev/null || true

# Code Signing the App
echo "[3/6] Code Signing the .app bundle..."
# Hardened runtime with every identity, ad-hoc included. PriType holds
# Accessibility and Input Monitoring; without it dyld honours
# DYLD_INSERT_LIBRARIES, and injected code would run with those grants.
SIGN_ARGS=(--force --options runtime --sign "$APP_SIGN_IDENTITY")
if [[ "$APP_SIGN_IDENTITY" == "Developer ID Application:"* ]]; then
    # Apple's timestamp service only accepts Apple-issued certificates.
    SIGN_ARGS+=(--timestamp)
fi
echo "Using App Identity: $APP_SIGN_IDENTITY"
codesign "${SIGN_ARGS[@]}" "$PAYLOAD_DIR/$APP_BUNDLE"
codesign --verify --strict --verbose=2 "$PAYLOAD_DIR/$APP_BUNDLE"
if ! codesign --display --verbose=1 "$PAYLOAD_DIR/$APP_BUNDLE" 2>&1 | grep -q '^CodeDirectory .*flags=.*runtime'; then
    echo "Error: $APP_BUNDLE is not signed with the hardened runtime" >&2
    exit 1
fi
codesign --display --requirements - "$PAYLOAD_DIR/$APP_BUNDLE" 2>&1 | grep designated || true

# /Applications/BetterHangul.app opens the input method's settings. Signed
# like the input method, so both carry the same identity.
LAUNCHER_PAYLOAD_DIR="$TMP_ROOT/LauncherPayload"
Tools/assemble_launcher.sh "$BUILD_DIR" "$LAUNCHER_PAYLOAD_DIR/$APP_BUNDLE"
find "$LAUNCHER_PAYLOAD_DIR" -name '._*' -delete
xattr -cr "$LAUNCHER_PAYLOAD_DIR/$APP_BUNDLE" 2>/dev/null || true
codesign "${SIGN_ARGS[@]}" "$LAUNCHER_PAYLOAD_DIR/$APP_BUNDLE"
codesign --verify --strict --verbose=2 "$LAUNCHER_PAYLOAD_DIR/$APP_BUNDLE"

# Building the PKG
APP_VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" Info.plist)
PKG_VERSION="${APP_VERSION}"

echo "[4/6] Building the PKG installer..."

# One component per install location, joined into a product archive.
#
# Relocation is off for every bundle: the installer would otherwise install
# over a copy of the same bundle id wherever the user moved it.
# Version checks are off too. The installer skips a bundle whose installed
# copy reports a newer version, which here can only ever leave the Mac with no
# input method at all: preinstall has already deleted the old app by the time
# that decision is made. Reproduced going from an installed 2.8.0 to a 2.7.9
# package — the installer reported success and "/Library/Input Methods" was
# left empty. Downgrades are the realistic case: a beta tester moving back to
# stable.
component_plist() {
    pkgbuild --analyze --root "$1" "$2"
    local i=0
    while plutil -extract "$i" xml1 -o /dev/null "$2" 2>/dev/null; do
        plutil -replace "$i.BundleIsRelocatable" -bool NO "$2"
        plutil -replace "$i.BundleIsVersionChecked" -bool NO "$2"
        i=$((i + 1))
    done
}
component_plist "$PAYLOAD_DIR" "$COMPONENT_PLIST"
component_plist "$LAUNCHER_PAYLOAD_DIR" "$LAUNCHER_COMPONENT_PLIST"

# PriType packages used com.meapri.PriTypeV2. A new identifier only leaves their
# receipt behind: relocation is off and preinstall removes the old app either way.
pkgbuild --root "$PAYLOAD_DIR" \
         --component-plist "$COMPONENT_PLIST" \
         --install-location "$INSTALL_DIR" \
         --scripts "Packaging/scripts" \
         --identifier "io.github.ghostface2232.pkg.BetterHangul" \
         --version "$PKG_VERSION" \
         "$TMP_ROOT/BetterHangul-InputMethod.pkg"
pkgbuild --root "$LAUNCHER_PAYLOAD_DIR" \
         --component-plist "$LAUNCHER_COMPONENT_PLIST" \
         --install-location "/Applications" \
         --identifier "io.github.ghostface2232.pkg.BetterHangul.app" \
         --version "$PKG_VERSION" \
         "$TMP_ROOT/BetterHangul-App.pkg"

PKG_SIGN_ARGS=()
if [ -n "$PKG_SIGN_IDENTITY" ]; then
    echo "Using Installer Identity: $PKG_SIGN_IDENTITY"
    PKG_SIGN_ARGS=(--sign "$PKG_SIGN_IDENTITY")
else
    echo "Leaving the PKG unsigned"
fi
productbuild --package "$TMP_ROOT/BetterHangul-InputMethod.pkg" \
             --package "$TMP_ROOT/BetterHangul-App.pkg" \
             "${PKG_SIGN_ARGS[@]}" \
             "$PKG_OUTPUT"

if [ -n "$KEYCHAIN_PROFILE" ]; then
    if [ -z "$PKG_SIGN_IDENTITY" ] || [[ "$APP_SIGN_IDENTITY" != "Developer ID Application:"* ]]; then
        echo "Error: notarization needs a Developer ID Application identity and a signed PKG." >&2
        exit 1
    fi
    echo "[5/6] Submitting for Notarization..."
    xcrun notarytool submit "$PKG_OUTPUT" --keychain-profile "$KEYCHAIN_PROFILE" --wait
    echo "Stapling Notarization Ticket..."
    xcrun stapler staple "$PKG_OUTPUT"
else
    echo "[5/6] Skipping notarization (KEYCHAIN_PROFILE not set)"
fi

echo "[6/6] Validating the package..."
EXPANDED_DIR="$TMP_ROOT/Expanded"
pkgutil --expand-full "$PKG_OUTPUT" "$EXPANDED_DIR"
for executable in \
    "BetterHangul-InputMethod.pkg/Payload/$APP_BUNDLE/Contents/MacOS/$APP_NAME" \
    "BetterHangul-App.pkg/Payload/$APP_BUNDLE/Contents/MacOS/BetterHangulLauncher"; do
    if [ ! -x "$EXPANDED_DIR/$executable" ]; then
        echo "Error: the PKG is missing $executable." >&2
        exit 1
    fi
done
# What L10n and the Hanja lookup load, not just the bundle's directory.
CORE_RESOURCES="$EXPANDED_DIR/BetterHangul-InputMethod.pkg/Payload/$APP_BUNDLE/Contents/Resources/PriType_PriTypeCore.bundle/Contents/Resources"
for resource in ko.lproj/Localizable.strings en.lproj/Localizable.strings hanja.dat; do
    if [ ! -f "$CORE_RESOURCES/$resource" ]; then
        echo "Error: the PKG payload is missing $resource in PriType_PriTypeCore.bundle." >&2
        exit 1
    fi
done
if [ ! -x "$EXPANDED_DIR/BetterHangul-InputMethod.pkg/Scripts/preinstall" ]; then
    echo "Error: the input method component lost its install scripts." >&2
    exit 1
fi
if [ -n "$PKG_SIGN_IDENTITY" ]; then
    pkgutil --check-signature "$PKG_OUTPUT"
fi
if [ -n "$KEYCHAIN_PROFILE" ]; then
    xcrun stapler validate "$PKG_OUTPUT"
    spctl -a -vv -t install "$PKG_OUTPUT"
fi
shasum -a 256 "$PKG_OUTPUT"

echo "=========================================="
echo "    Done! PKG created: $PKG_OUTPUT"
echo "=========================================="
