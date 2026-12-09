#!/bin/bash
# Shared Info.plist template for source installs and the DMG. Keeps bundle id/version/flags in
# one place: install.sh and make-dmg.sh both call this with the version and bundle identifier.
set -euo pipefail
VERSION="${1:?usage: make-info-plist.sh VERSION BUNDLE_ID}"
BUNDLE_ID="${2:?usage: make-info-plist.sh VERSION BUNDLE_ID}"
cat <<PLISTEOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
    <key>CFBundleName</key><string>Namae</string>
    <key>CFBundleDisplayName</key><string>Namae</string>
    <key>CFBundleExecutable</key><string>Namae</string>
    <key>CFBundleIconFile</key><string>Namae</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>$VERSION</string>
    <key>CFBundleVersion</key><string>$VERSION</string>
    <key>LSMinimumSystemVersion</key><string>13.0</string>
    <key>LSUIElement</key><true/>
    <key>NSHumanReadableCopyright</key><string>A path and filename editor for macOS Save dialogs. MIT licensed.</string>
</dict>
</plist>
PLISTEOF
