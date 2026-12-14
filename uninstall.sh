#!/bin/bash
# Removes Namae: stops it, removes the login items and the app.
#   bash uninstall.sh        keep settings and the signing certificate (for reinstalling)
#   bash uninstall.sh --all  also delete its settings and the "namae Local Signing" certificate
set -uo pipefail

[ "$(id -u)" -ne 0 ] || { echo "Run this without sudo."; exit 1; }
case "${1:-}" in
  ""|--all) ;;
  *) echo "Usage: bash uninstall.sh [--all]" >&2; exit 2 ;;
esac

LABEL="local.namae"
OLD_LABEL="local.pathbar"
BUNDLE_ID="local.namae.helper"
SIGN_ID="namae Local Signing"
KEYCHAIN="$HOME/Library/Keychains/login.keychain-db"
UID_VAL="$(id -u)"
FAILED=0

# launchd agents (source installs) and SMAppService login items (first-run/DMG installs) are
# separate mechanisms: remove both, or a dead login item keeps pointing at the removed app.
for label in "$LABEL" "$OLD_LABEL"; do
  launchctl bootout "gui/$UID_VAL/$label" 2>/dev/null || true
  rm -f "$HOME/Library/LaunchAgents/$label.plist"
done
while IFS= read -r job; do
  [ -n "$job" ] || continue
  launchctl bootout "gui/$UID_VAL/$job" 2>/dev/null || true
done < <(launchctl list 2>/dev/null | awk '{print $3}' | grep -E '^application\.local\.(namae|pathbar)\.helper' || true)

pkill -x Namae 2>/dev/null || true
pkill -x namae 2>/dev/null || true
pkill -x PathBar 2>/dev/null || true
sleep 0.3
rm -rf "$HOME/Applications/Namae.app" "$HOME/Applications/namae.app"
# Only remove PathBar.app if it really is the legacy PathBar (same guard as install.sh).
LEGACY_APP="$HOME/Applications/PathBar.app"
if [ -d "$LEGACY_APP" ] && [ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$LEGACY_APP/Contents/Info.plist" 2>/dev/null || true)" = "local.pathbar.helper" ]; then
  rm -rf "$LEGACY_APP"
fi
rm -f "$HOME/Library/Logs/PathBar.log"

if [ "${1:-}" = "--all" ]; then
  defaults delete "$BUNDLE_ID" >/dev/null 2>&1 || true
  rm -f "$HOME/Library/Logs/Namae.log" "$HOME/Library/Logs/Namae.old.log" \
        "$HOME/Library/Logs/Namae-dump.txt" "$HOME/Library/Logs/Namae-snap.png"
  # Delete by hash: -c matches by substring and can be ambiguous when duplicates exist.
  CERT_DELETE_OK=0
  if CERT_LIST="$(security find-certificate -a -c "$SIGN_ID" -Z "$KEYCHAIN" 2>&1)"; then
    while IFS= read -r hash; do
      [ -n "$hash" ] || continue
      if security delete-identity -Z "$hash" "$KEYCHAIN"; then CERT_DELETE_OK=1; else FAILED=1; fi
    done < <(printf '%s\n' "$CERT_LIST" | sed -n 's/.*SHA-1 hash: \([0-9A-Fa-f]*\).*/\1/p')
  else
    echo "Could not read the \"$SIGN_ID\" certificate from the keychain:" >&2
    echo "$CERT_LIST" >&2
    FAILED=1
  fi
  if [ "$FAILED" = 0 ] && [ "$CERT_DELETE_OK" = 1 ]; then echo "Deleted the Namae signing certificate."; fi
fi

if [ "$FAILED" != 0 ]; then echo "Some removals failed; check the messages above."; fi
echo "Namae removed."
echo "Also remove it from System Settings > Privacy & Security > Accessibility (select it, click −)"
echo "and from General > Login Items if a Namae/PathBar entry is still listed there."
exit "$FAILED"
