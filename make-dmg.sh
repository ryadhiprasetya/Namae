#!/bin/bash
# Builds a ready-to-run installer, dist/Namae-<version>.dmg, for people who don't want to build
# from source: one app for Apple Silicon and Intel Macs, macOS 13+. They drag it to Applications
# and open it; it adds itself to the login items and asks for Accessibility.
#
# Signed with your "namae Local Signing" certificate (setup-signing.sh), so people keep their
# Accessibility permission when they install a later DMG made the same way. If the certificate
# cannot be used the build fails instead of silently shipping an ad-hoc signature — pass
# --ad-hoc only if you really mean it (recipients then lose the permission on every update).
# It is not notarized by Apple (that needs a paid developer account), so macOS asks people to
# confirm the first open; "Read Me First" in the DMG explains how.
set -euo pipefail

case "${1:-}" in
  ""|--ad-hoc) ;;
  *) echo "Usage: bash make-dmg.sh [--ad-hoc]" >&2; exit 2 ;;
esac

HERE="$(cd "$(dirname "$0")" && pwd)"
# Single source of truth: version, bundle id and signing identity are parsed from install.sh
# so a source install and a DMG install can never drift into different identities.
# awk -F'"' (field 2 is the quoted value): BSD sed's BRE bracket handling here would
# greedily swallow the trailing comment after the closing quote on those lines.
VERSION="$(awk -F'"' '/^VERSION=/{print $2; exit}' "$HERE/install.sh")"
BUNDLE_ID="$(awk -F'"' '/^BUNDLE_ID=/{print $2; exit}' "$HERE/install.sh")"
SIGN_ID="$(awk -F'"' '/^SIGN_ID=/{print $2; exit}' "$HERE/install.sh")"
case "$VERSION" in
  ""|*[!0-9A-Za-z.+-]*) echo "Could not read a sane VERSION from install.sh (got: $VERSION)" >&2; exit 1 ;;
esac
if [ -z "$BUNDLE_ID" ] || [ -z "$SIGN_ID" ]; then echo "Could not read BUNDLE_ID/SIGN_ID from install.sh" >&2; exit 1; fi
OUT="$HERE/dist"
STAGE="$OUT/stage"
APP="$STAGE/Namae.app"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP" "$STAGE"; rm -f "$OUT"/.Namae-*.tmp.dmg' EXIT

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

bash "$HERE/Resources/build-app-icon.sh" "$HERE/Resources/Namae-icon.png" "$APP/Contents/Resources/Namae.icns"
cp "$HERE/Resources/Namae-menubar-icon.png" "$APP/Contents/Resources/Namae-menubar-icon.png"
cp "$HERE/LICENSE" "$APP/Contents/Resources/LICENSE"

bash "$HERE/Resources/make-info-plist.sh" "$VERSION" "$BUNDLE_ID" > "$APP/Contents/Info.plist"

# `security find-identity -p codesigning` never lists our self-signed certificate: test it by
# actually signing a throwaway binary, the same way setup-signing.sh does, and confirm the
# requirement really pins a certificate leaf before trusting it.
SIGNING_OK=0
if printf 'int main(void){return 0;}\n' > "$TMP/sign-test.c" \
   && xcrun clang "$TMP/sign-test.c" -o "$TMP/sign-test" 2>"$TMP/clang.err" \
   && codesign --force --sign "$SIGN_ID" "$TMP/sign-test" 2>"$TMP/sign.err" \
   && codesign -dr - "$TMP/sign-test" 2>/dev/null | grep -q 'certificate leaf'; then
  SIGNING_OK=1
fi
DMG_SUFFIX=""
if [ "$SIGNING_OK" = 1 ]; then
  echo "Signing with \"$SIGN_ID\"…"
  codesign --force --sign "$SIGN_ID" --identifier "$BUNDLE_ID" "$APP"
elif [ "${1:-}" = "--ad-hoc" ]; then
  echo "WARNING: signing ad-hoc (--ad-hoc). Recipients will lose their Accessibility" >&2
  echo "permission on every update and see Gatekeeper warnings." >&2
  DMG_SUFFIX="-adhoc"
  codesign --force --sign - --identifier "$BUNDLE_ID" "$APP"
else
  echo "The \"$SIGN_ID\" certificate could not be used; refusing to ship an ad-hoc DMG." >&2
  [ -s "$TMP/clang.err" ] && cat "$TMP/clang.err" >&2
  [ -s "$TMP/sign.err" ] && cat "$TMP/sign.err" >&2
  echo "Run 'bash setup-signing.sh' first, or pass --ad-hoc if you really mean it." >&2
  exit 1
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

NOTES
- If Little Snitch warns that Namae is a "suspicious process" because of its code
  signature: that is expected. Namae is signed with a personal self-signed certificate
  (no paid Apple Developer account), and this is the only network connection Namae ever
  makes — the manual Check for Updates asking api.github.com whether a newer release
  exists. If you got this DMG from the official GitHub Releases page, click Allow with
  "Only domain github.com" selected. Deny is also safe: Namae then simply cannot check
  for updates, everything else works offline as usual.

REMOVE
Quit Namae from its menu, drag it from Applications to the Bin, and remove it from
System Settings → Privacy & Security → Accessibility and → General → Login Items.

Namae is an MIT-licensed fork of PathBar by Roshan (editorroshan).
See Namae.app/Contents/Resources/LICENSE for full copyright and license details.
EOF

cp "$HERE/LICENSE" "$STAGE/LICENSE"

DMG="$OUT/Namae-$VERSION$DMG_SUFFIX.dmg"
DMG_TMP="$OUT/.Namae-$VERSION$DMG_SUFFIX.tmp.dmg"
rm -f "$DMG" "$DMG_TMP"
hdiutil create -volname "Namae $VERSION" -srcfolder "$STAGE" -ov -format UDZO "$DMG_TMP"
hdiutil verify "$DMG_TMP" >/dev/null
mv "$DMG_TMP" "$DMG"
rm -rf "$STAGE"
echo "Done: $DMG"
