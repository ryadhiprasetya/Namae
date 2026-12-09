#!/bin/bash
# Builds a ready-to-run installer, dist/Namae-<version>.dmg, for people who don't want to build
# from source: one app for Apple Silicon and Intel Macs, macOS 13+. They drag it to Applications
# and open it; it adds itself to the login items and asks for Accessibility.
#
# Signed with your "namae Local Signing" certificate (setup-signing.sh) when you have it, so
# people keep their Accessibility permission when they install a later DMG made the same way.
# It is not notarized by Apple (that needs a paid developer account), so macOS asks people to
# confirm the first open; "Read Me First" in the DMG explains how.
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
VERSION="$(sed -n 's/^VERSION="\([^"]*\)"/\1/p' "$HERE/install.sh" | head -1)"
if [ -z "$VERSION" ]; then echo "Could not read VERSION from install.sh" >&2; exit 1; fi
BUNDLE_ID="local.namae.helper"
SIGN_ID="namae Local Signing"
OUT="$HERE/dist"
STAGE="$OUT/stage"
APP="$STAGE/Namae.app"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP" "$STAGE"' EXIT

rm -rf "$STAGE"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

echo "Building Namae $VERSION for Apple Silicon and Intel…"
for arch in arm64 x86_64; do
  xcrun swiftc -O -swift-version 5 -target "$arch-apple-macos13.0" "$HERE"/Sources/*.swift -o "$TMP/Namae-$arch"
done
lipo -create "$TMP/Namae-arm64" "$TMP/Namae-x86_64" -output "$APP/Contents/MacOS/Namae"

if ! SELFTEST_OUT="$("$APP/Contents/MacOS/Namae" --selftest 2>&1)"; then
  printf '%s\n' "$SELFTEST_OUT" >&2
  echo "Self-test failed; not creating DMG." >&2
  exit 1
fi

"$HERE/Resources/build-app-icon.sh" "$HERE/Resources/Namae-icon.png" "$APP/Contents/Resources/Namae.icns"
cp "$HERE/Resources/Namae-menubar-icon.png" "$APP/Contents/Resources/Namae-menubar-icon.png"
cp "$HERE/LICENSE" "$APP/Contents/Resources/LICENSE"

bash "$HERE/Resources/make-info-plist.sh" "$VERSION" "$BUNDLE_ID" > "$APP/Contents/Info.plist"

# `security find-identity -p codesigning` never lists our self-signed certificate: test it by
# actually signing a throwaway binary, the same way setup-signing.sh does.
if printf 'int main(void){return 0;}\n' > "$TMP/sign-test.c" \
   && xcrun clang "$TMP/sign-test.c" -o "$TMP/sign-test" 2>/dev/null \
   && codesign --force --sign "$SIGN_ID" "$TMP/sign-test" 2>/dev/null; then
  echo "Signing with \"$SIGN_ID\"…"
  codesign --force --sign "$SIGN_ID" --identifier "$BUNDLE_ID" "$APP"
else
  echo "No usable \"$SIGN_ID\" certificate (run setup-signing.sh); signing without one."
  codesign --force --sign - --identifier "$BUNDLE_ID" "$APP"
fi
codesign --verify --deep --strict "$APP"

ln -s /Applications "$STAGE/Applications"
cat > "$STAGE/Read Me First.txt" <<EOF
Namae $VERSION
A floating filename and path bar for macOS Save dialogs.
Works on Apple Silicon and Intel Macs with macOS 13 Ventura or newer.

INSTALL
1. Drag Namae onto the Applications folder in this window.
2. Open Applications and double-click Namae.

3. macOS says "Apple could not verify Namae…" (it's a free app, not sold through
   Apple, so it isn't notarized). Click Done, then:
   System Settings → Privacy & Security → scroll down → "Namae was blocked…"
   → click Open Anyway → enter your password → Open.
   (You only do this once.)

4. macOS asks: "Namae would like to control this computer using accessibility
   features". Click Open System Settings and switch Namae ON.
   Namae needs this to see Save dialogs and switch folders for you.

Done. A folder icon appears in the menu bar, and Namae starts by itself at login.

USE
- Save dialogs (browser downloads, Save As…): Namae appears below (or above) the
  dialog with the filename selected and ready to type.
- Press Return to save, or Esc to cancel. Your filename stays put even if you switch
  file formats.
- Click any folder in the path bar to jump there, press ⌘↑ to go up one level, or
  drag a folder from Finder onto the bar.
- Menu bar folder icon: toggle Show Namae / Show Path Bar, choose Position, Text Size,
  or Theme, enable Open at Login, or Quit.

REMOVE
Quit Namae from its menu, drag it from Applications to the Bin, and remove it from
System Settings → Privacy & Security → Accessibility and → General → Login Items.

Namae is an MIT-licensed fork of PathBar by Roshan (editorroshan).
See Namae.app/Contents/Resources/LICENSE for full copyright and license details.
EOF

DMG="$OUT/Namae-$VERSION.dmg"
rm -f "$DMG"
hdiutil create -quiet -volname "Namae $VERSION" -srcfolder "$STAGE" -ov -format UDZO "$DMG"
rm -rf "$STAGE"
echo "Done: $DMG"
