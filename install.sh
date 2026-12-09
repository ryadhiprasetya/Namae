#!/bin/bash
# Namae installer: builds Namae from source into ~/Applications and starts it at login.
#
#   bash install.sh             install or update
#   bash install.sh --no-login  build and open it, without starting at login
#
# Needs macOS 13+ and the Xcode Command Line Tools (for the Swift compiler).
# The first time, it creates a personal code-signing certificate (see setup-signing.sh) so
# that later updates keep Namae's Accessibility permission. Nothing needs admin rights.
set -euo pipefail

LABEL="local.namae"                # login item (LaunchAgent) name
BUNDLE_ID="local.namae.helper"     # changing this makes macOS treat Namae as a new app
OLD_LABEL="local.pathbar"         # remove the previous app's login item on migration
VERSION="1.1.1"
HERE="$(cd "$(dirname "$0")" && pwd)"
APP="$HOME/Applications/Namae.app"
BIN="$APP/Contents/MacOS/Namae"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
LOG="$HOME/Library/Logs/Namae.log"
SIGN_ID="namae Local Signing"   # stable local identity for repeat builds
LSREGISTER=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister

say() { printf '\033[1m%s\033[0m\n' "$*"; }

# --- Checks -------------------------------------------------------------------------------
MACOS_MAJOR="$(sw_vers -productVersion | cut -d. -f1)"
if [ "$MACOS_MAJOR" -lt 13 ]; then
  echo "Namae needs macOS 13 (Ventura) or newer. This Mac runs $(sw_vers -productVersion)."
  exit 1
fi
if ! xcrun --find swiftc >/dev/null 2>&1; then
  echo "The Swift compiler is missing. Install Apple's Command Line Tools (free, no Xcode needed):"
  echo "    xcode-select --install"
  echo "Then run this installer again."
  xcode-select --install >/dev/null 2>&1 || true
  exit 1
fi

SOURCES=("$HERE"/Sources/*.swift)
SRC_HASH="$(cat "${SOURCES[@]}" "$HERE/install.sh" "$HERE/LICENSE" "$HERE/Resources/make-info-plist.sh" "$HERE/Resources/Namae-icon.png" "$HERE/Resources/Namae-menubar-icon.png" "$HERE/Resources/build-app-icon.sh" | shasum -a 256 | cut -c1-40)"
STAMP="$APP/Contents/Resources/source-hash"
SIGNING_STAMP="$APP/Contents/Resources/signing-hash"
STAGE="$APP.build"
STAGE_BIN="$STAGE/Contents/MacOS/Namae"
KEYCHAIN="$HOME/Library/Keychains/login.keychain-db"
# The designated requirement pins the certificate's SHA-1, so a rotated certificate must force
# a re-sign even when the source hash is unchanged.
CERT_HASH="$(security find-certificate -a -c "$SIGN_ID" -Z "$KEYCHAIN" 2>/dev/null | sed -n 's/.*SHA-1 hash: \([0-9A-Fa-f]*\).*/\1/p' | head -1)"

# --- Signing certificate (once) -------------------------------------------------------------
# setup-signing.sh is idempotent: it checks by actually signing a throwaway binary, because
# `security find-identity` does not list self-signed certificates as valid identities.
say "Preparing your Namae signing certificate (one time)…"
echo "If macOS asks whether \"codesign\" may use the key, enter your Mac password and click Always Allow."
if ! bash "$HERE/setup-signing.sh"; then
  echo
  echo "A stable signing certificate is required. Without it macOS treats every rebuild"
  echo "as a new app and forgets the Accessibility permission each time."
  echo "Run 'bash setup-signing.sh' yourself, resolve the keychain prompt, then install again."
  exit 1
fi

mkdir -p "$HOME/Library/LaunchAgents" "$HOME/Library/Logs" "$HOME/Applications"

# How macOS currently identifies an installed Namae (empty if none).
requirement() { codesign -dr - "$1" 2>/dev/null | sed -n 's/^#* *designated => //p' || true; }
OLD_REQ="$(requirement "$APP")"
OLD_ID="$(codesign -dv "$APP" 2>&1 | sed -n 's/^Identifier=//p' || true)"

NEED_BUILD=1
if [ -x "$BIN" ] && [ "$(cat "$STAMP" 2>/dev/null)" = "$SRC_HASH" ] \
   && [ "$(cat "$SIGNING_STAMP" 2>/dev/null)" = "$CERT_HASH" ]; then NEED_BUILD=0; fi
# An ad-hoc signed app has no certificate leaf: re-sign with the stable identity.
if [ -n "$OLD_REQ" ] && ! echo "$OLD_REQ" | grep -q 'certificate leaf'; then NEED_BUILD=1; fi

# --- Build --------------------------------------------------------------------------------
if [ "$NEED_BUILD" = 0 ]; then
  say "Namae ${VERSION} is already up to date."
else
  say "Building Namae ${VERSION}…"
  rm -rf "$STAGE"
  mkdir -p "$STAGE/Contents/MacOS" "$STAGE/Contents/Resources"
  xcrun swiftc -O -swift-version 5 "${SOURCES[@]}" -o "$STAGE_BIN"
  "$STAGE_BIN" --selftest >/dev/null || { echo "Self-test failed; not installing."; exit 1; }
  "$HERE/Resources/build-app-icon.sh" "$HERE/Resources/Namae-icon.png" "$STAGE/Contents/Resources/Namae.icns"
  cp "$HERE/Resources/Namae-menubar-icon.png" "$STAGE/Contents/Resources/Namae-menubar-icon.png"
  cp "$HERE/LICENSE" "$STAGE/Contents/Resources/LICENSE"

bash "$HERE/Resources/make-info-plist.sh" "$VERSION" "$BUNDLE_ID" > "$STAGE/Contents/Info.plist"

  echo "Signing… (if macOS asks whether \"codesign\" may use the Namae key, enter your Mac password and click Always Allow)"
  if ! SIGN_OUT="$(codesign --force --sign "$SIGN_ID" --identifier "$BUNDLE_ID" "$STAGE" 2>&1)"; then
    printf '%s\n' "$SIGN_OUT"
    echo "Signing failed; the installed Namae was left untouched."
    exit 1
  fi
  NEW_REQ="$(requirement "$STAGE")"

  # Only now, with a fully built and signed replacement ready, stop the old copy and swap.
  launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
  launchctl bootout "gui/$(id -u)/$OLD_LABEL" 2>/dev/null || true
  pkill -x Namae 2>/dev/null || true
  pkill -x namae 2>/dev/null || true
  pkill -x PathBar 2>/dev/null || true
  rm -f "$HOME/Library/LaunchAgents/$OLD_LABEL.plist"
  rm -rf "$APP"
  mv "$STAGE" "$APP"
  # Stamps are written last: a finished bundle is the only one that can look up to date.
  echo "$SRC_HASH" > "$STAMP"
  echo "$CERT_HASH" > "$SIGNING_STAMP"
  # Tell macOS's app index about the app, or System Settings may not find it.
  for reg in "$LSREGISTER" /System/Library/Frameworks/CoreServices.framework/Versions/A/Frameworks/LaunchServices.framework/Versions/A/Support/lsregister; do
    if [ -x "$reg" ]; then "$reg" -f "$APP" >/dev/null 2>&1 && break; fi
  done

  if [ -n "$OLD_REQ" ] && [ "$OLD_ID" = "$BUNDLE_ID" ] && [ "$OLD_REQ" != "$NEW_REQ" ]; then
    # macOS keeps the permission tied to the old signature. This happens on the first install
    # with the certificate or when the certificate is rotated; never resets it automatically.
    say "Namae's signature changed (e.g. the first install with a certificate)."
    echo "macOS will ask for Accessibility permission once more. If System Settings is open,"
    echo "quit it (⌘Q) first, then switch Namae on again under"
    echo "System Settings → Privacy & Security → Accessibility."
  fi
fi

# Retire the prior installation only after Namae has built successfully.
LEGACY_APP="$HOME/Applications/PathBar.app"
if [ -d "$LEGACY_APP" ] && [ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$LEGACY_APP/Contents/Info.plist" 2>/dev/null || true)" = "local.pathbar.helper" ]; then
  rm -rf "$LEGACY_APP"
fi
# --- Start --------------------------------------------------------------------------------
if [ "${1:-}" = "--no-login" ]; then
  rm -f "$PLIST"
  # The app normally registers itself with SMAppService on first launch. That would silently
  # install a login item even with --no-login, so mark it as already handled before opening.
  defaults write "$BUNDLE_ID" loginItemSet -bool true
  open "$APP"
  say "Built and opened Namae (folder icon in the menu bar). It won't start at login."
else
cat > "$PLIST" <<PLISTEOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key><string>$LABEL</string>
    <key>ProgramArguments</key>
    <array><string>$BIN</string></array>
    <key>EnvironmentVariables</key>
    <dict><key>NAMAE_LAUNCHD</key><string>1</string></dict>
    <key>RunAtLoad</key><true/>
    <key>KeepAlive</key>
    <dict><key>SuccessfulExit</key><false/></dict>
    <key>ThrottleInterval</key><integer>30</integer>
    <key>ProcessType</key><string>Interactive</string>
    <key>LimitLoadToSessionType</key><string>Aqua</string>
    <key>StandardOutPath</key><string>$LOG</string>
    <key>StandardErrorPath</key><string>$LOG</string>
</dict>
</plist>
PLISTEOF
  if ! BOOT_OUT="$(launchctl bootstrap "gui/$(id -u)" "$PLIST" 2>&1)"; then
    echo "$BOOT_OUT"
    # A previously loaded job makes bootstrap fail even though the login item is installed.
    if ! launchctl kickstart -k "gui/$(id -u)/$LABEL" 2>/dev/null; then
      echo "Could not start the Namae login item; run 'launchctl bootstrap gui/\$(id -u) $PLIST' to retry."
      exit 1
    fi
  fi
  say "Installed Namae ${VERSION} (folder icon in the menu bar). It starts at login."
fi

sleep 2
RUNNING_PID="$(pgrep -x Namae | head -1 || true)"
if [ -n "$RUNNING_PID" ] && grep -q "started (pid $RUNNING_PID), accessibility granted" "$LOG" 2>/dev/null; then
  echo "Accessibility permission: already granted. Open any Save dialog to try it."
else
  echo
  say "One last step: allow Accessibility."
  echo "macOS shows \"Namae would like to control this computer\": click Open System Settings"
  echo "and switch Namae on (System Settings > Privacy & Security > Accessibility)."
fi
