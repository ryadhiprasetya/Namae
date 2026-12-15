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

[ "$(id -u)" -ne 0 ] || { echo "Run this installer without sudo — it installs into your home folder."; exit 1; }
case "${1:-}" in
  ""|--no-login) ;;
  *) echo "Usage: bash install.sh [--no-login]" >&2; exit 2 ;;
esac

LABEL="local.namae"                # login item (LaunchAgent) name
BUNDLE_ID="local.namae.helper"     # changing this makes macOS treat Namae as a new app
OLD_LABEL="local.pathbar"         # remove the previous app's login item on migration
VERSION="1.2.2"
HERE="$(cd "$(dirname "$0")" && pwd)"
APP="$HOME/Applications/Namae.app"
BIN="$APP/Contents/MacOS/Namae"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
LOG="$HOME/Library/Logs/Namae.log"
SIGN_ID="namae Local Signing"   # stable local identity for repeat builds
LSREGISTER=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister

say() { printf '\033[1m%s\033[0m\n' "$*"; }
xml_escape() { printf '%s' "$1" | sed 's/&/\&amp;/g; s/</\&lt;/g; s/>/\&gt;/g'; }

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

shopt -s nullglob
SOURCES=("$HERE"/Sources/*.swift)
if [ "${#SOURCES[@]}" -eq 0 ]; then echo "No Swift sources found under $HERE/Sources" >&2; exit 1; fi
# Hash each input with its name (no concatenation boundary games), plus the compiler version.
SRC_HASH="$({
  for f in "${SOURCES[@]}" "$HERE/install.sh" "$HERE/setup-signing.sh" "$HERE/LICENSE" \
           "$HERE/Resources/make-info-plist.sh" "$HERE/Resources/Namae-icon.png" \
           "$HERE/Resources/Namae-menubar-icon.png" "$HERE/Resources/build-app-icon.sh"; do
    printf '%s  %s\n' "$(shasum -a 256 "$f" | cut -d' ' -f1)" "$(basename "$f")"
  done
  xcrun swiftc --version | head -1
} | shasum -a 256 | cut -c1-40)"
STAMP="$APP/Contents/Resources/source-hash"
SIGNING_STAMP="$APP/Contents/Resources/signing-hash"
STAGE="$APP.build"
STAGE_BIN="$STAGE/Contents/MacOS/Namae"
KEYCHAIN="$HOME/Library/Keychains/login.keychain-db"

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

# Read the certificate hash only now that setup-signing has settled (created/rotated or kept):
# the designated requirement pins this SHA-1, so a rotation must force a re-sign below.
CERT_HASH="$(security find-certificate -a -c "$SIGN_ID" -Z "$KEYCHAIN" 2>/dev/null | sed -n 's/.*SHA-1 hash: \([0-9A-Fa-f]*\).*/\1/p' | head -1)"
if [ -z "$CERT_HASH" ]; then
  echo "Could not read the \"$SIGN_ID\" certificate hash from the login keychain."
  exit 1
fi

mkdir -p "$HOME/Library/LaunchAgents" "$HOME/Library/Logs" "$HOME/Applications"

# How macOS currently identifies an installed Namae (empty if none).
requirement() { codesign -dr - "$1" 2>/dev/null | sed -n 's/^#* *designated => //p' || true; }
OLD_REQ="$(requirement "$APP")"
OLD_ID="$(codesign -dv "$APP" 2>&1 | sed -n 's/^Identifier=//p' || true)"

NEED_BUILD=1
# Fast path only for a bundle that proves itself: stamps match, the seal verifies, and the
# designated requirement pins the *current* certificate (an ad-hoc or stale-signed app rebuilds).
if [ -x "$BIN" ] && [ "$(cat "$STAMP" 2>/dev/null)" = "$SRC_HASH" ] \
   && [ "$(cat "$SIGNING_STAMP" 2>/dev/null)" = "$CERT_HASH" ] \
   && codesign --verify --deep --strict "$APP" >/dev/null 2>&1 \
   && echo "$OLD_REQ" | grep -q 'certificate leaf'; then NEED_BUILD=0; fi

# --- Build --------------------------------------------------------------------------------
if [ "$NEED_BUILD" = 0 ]; then
  say "Namae ${VERSION} is already up to date."
else
  say "Building Namae ${VERSION}…"
  rm -rf "$STAGE"
  mkdir -p "$STAGE/Contents/MacOS" "$STAGE/Contents/Resources"
  xcrun swiftc -O -swift-version 5 "${SOURCES[@]}" -o "$STAGE_BIN"
  "$STAGE_BIN" --selftest >/dev/null || { echo "Self-test failed; not installing."; exit 1; }
  bash "$HERE/Resources/build-app-icon.sh" "$HERE/Resources/Namae-icon.png" "$STAGE/Contents/Resources/Namae.icns"
  cp "$HERE/Resources/Namae-menubar-icon.png" "$STAGE/Contents/Resources/Namae-menubar-icon.png"
  cp "$HERE/LICENSE" "$STAGE/Contents/Resources/LICENSE"

bash "$HERE/Resources/make-info-plist.sh" "$VERSION" "$BUNDLE_ID" > "$STAGE/Contents/Info.plist"

  # Stamps go in BEFORE signing: anything added to a sealed bundle afterwards breaks its seal.
  echo "$SRC_HASH" > "$STAGE/Contents/Resources/source-hash"
  echo "$CERT_HASH" > "$STAGE/Contents/Resources/signing-hash"

  echo "Signing… (if macOS asks whether \"codesign\" may use the Namae key, enter your Mac password and click Always Allow)"
  if ! SIGN_OUT="$(codesign --force --sign "$SIGN_ID" --identifier "$BUNDLE_ID" "$STAGE" 2>&1)"; then
    printf '%s\n' "$SIGN_OUT"
    echo "Signing failed; the installed Namae was left untouched."
    exit 1
  fi
  NEW_REQ="$(requirement "$STAGE")"
  if ! codesign --verify --deep --strict "$STAGE" >/dev/null 2>&1; then
    echo "Signature verification failed; the installed Namae was left untouched."
    exit 1
  fi

  # Only now, with a fully built and signed replacement ready, stop the old copy and swap.
  launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
  launchctl bootout "gui/$(id -u)/$OLD_LABEL" 2>/dev/null || true
  pkill -x Namae 2>/dev/null || true
  pkill -x namae 2>/dev/null || true
  pkill -x PathBar 2>/dev/null || true
  # SIGTERM is asynchronous: wait (bounded) for the old copy to exit before touching files.
  for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20 21 22 23 24 25 26 27 28 29 30 31 32 33 34 35 36 37 38 39 40 41 42 43 44 45 46 47 48 49 50; do
    pgrep -x Namae >/dev/null 2>&1 || break
    sleep 0.1
  done
  if pgrep -x Namae >/dev/null 2>&1; then pkill -9 -x Namae 2>/dev/null || true; sleep 0.3; fi
  rm -f "$HOME/Library/LaunchAgents/$OLD_LABEL.plist"
  # Swap via a backup rename, so a failed move restores the previous install instead of none.
  BACKUP="$APP.old.$$"
  if [ -d "$APP" ]; then mv "$APP" "$BACKUP"; fi
  if ! mv "$STAGE" "$APP"; then
    if [ -d "$BACKUP" ]; then mv "$BACKUP" "$APP"; fi
    echo "Could not install the new Namae; the previous version was restored."
    exit 1
  fi
  rm -rf "$BACKUP"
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

# Retire the prior installation only after Namae has built (or verified up to date).
LEGACY_APP="$HOME/Applications/PathBar.app"
if [ -d "$LEGACY_APP" ] && [ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$LEGACY_APP/Contents/Info.plist" 2>/dev/null || true)" = "local.pathbar.helper" ]; then
  for job in $(launchctl list 2>/dev/null | awk '{print $3}' | grep '^application\.local\.pathbar\.helper' || true); do
    launchctl bootout "gui/$(id -u)/$job" 2>/dev/null || true
  done
  pkill -x PathBar 2>/dev/null || true
  sleep 0.3
  rm -rf "$LEGACY_APP" || echo "warning: could not remove the old PathBar.app"
fi
LOG_BEFORE="$(wc -l < "$LOG" 2>/dev/null || echo 0)"
# --- Start --------------------------------------------------------------------------------
if [ "${1:-}" = "--no-login" ]; then
  # Also unload any previously bootstrapped agent; deleting the plist alone leaves it loaded.
  launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
  for job in $(launchctl list 2>/dev/null | awk '{print $3}' | grep '^application\.local\.namae\.helper' || true); do
    launchctl bootout "gui/$(id -u)/$job" 2>/dev/null || true
  done
  rm -f "$PLIST"
  # The app normally registers itself with SMAppService on first launch. That would silently
  # install a login item even with --no-login, so mark it as already handled before opening.
  # A pre-existing SMAppService entry cannot be removed from a shell script; if one exists it
  # stays listed under Login Items until removed there.
  defaults write "$BUNDLE_ID" loginItemSet -bool true || echo "warning: could not pre-mark the login item setting"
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
    <array><string>$(xml_escape "$BIN")</string></array>
    <key>EnvironmentVariables</key>
    <dict><key>NAMAE_LAUNCHD</key><string>1</string></dict>
    <key>RunAtLoad</key><true/>
    <key>KeepAlive</key>
    <dict><key>SuccessfulExit</key><false/></dict>
    <key>ThrottleInterval</key><integer>30</integer>
    <key>ProcessType</key><string>Interactive</string>
    <key>LimitLoadToSessionType</key><string>Aqua</string>
    <key>StandardOutPath</key><string>$(xml_escape "$LOG")</string>
    <key>StandardErrorPath</key><string>$(xml_escape "$LOG")</string>
</dict>
</plist>
PLISTEOF
  if ! BOOT_OUT="$(launchctl bootstrap "gui/$(id -u)" "$PLIST" 2>&1)"; then
    echo "$BOOT_OUT"
    # A previously loaded job makes bootstrap fail even though the login item is installed.
    if ! KICK_OUT="$(launchctl kickstart -k "gui/$(id -u)/$LABEL" 2>&1)"; then
      echo "$KICK_OUT"
      echo "Could not start the Namae login item; run 'launchctl bootstrap gui/\$(id -u)' \"\$PLIST\" to retry."
      exit 1
    fi
  fi
  say "Installed Namae ${VERSION} (folder icon in the menu bar). It starts at login."
fi

sleep 2
RUNNING_PID="$(pgrep -x Namae | head -1 || true)"
# Only lines written by THIS launch count (LOG_BEFORE was taken before starting).
NEW_LOG="$(tail -n "+$((LOG_BEFORE + 1))" "$LOG" 2>/dev/null || true)"
if [ -z "$RUNNING_PID" ]; then
  echo
  echo "Namae did not start. Its log is at: $LOG"
  echo "Try opening $APP manually; if it still fails, the log shows why."
elif echo "$NEW_LOG" | grep -q "started (pid $RUNNING_PID), accessibility granted"; then
  echo "Accessibility permission: already granted. Open any Save dialog to try it."
elif echo "$NEW_LOG" | grep -q "started (pid $RUNNING_PID), accessibility NOT granted"; then
  echo
  say "One last step: allow Accessibility."
  echo "macOS shows \"Namae would like to control this computer\": click Open System Settings"
  echo "and switch Namae on (System Settings > Privacy & Security > Accessibility)."
else
  echo "Namae is running (pid $RUNNING_PID) but its startup line was not in the log yet."
  echo "If the permission prompt does not appear, check System Settings > Privacy & Security > Accessibility."
fi
