#!/bin/zsh
# Wrap an .app in a DMG that opens as Airlock's install window: the sky
# picture behind, Airlock on the left, the Applications folder on the right.
#
#   zsh scripts/make-dmg.sh <path-to-.app> <version>
#
# Its own script because the DMG has to be built TWICE in a release: once is
# useless, since the app inside must already carry its notarization ticket. See
# scripts/release.sh.
#
# The window's look is two committed files in Resources/DMG: the picture and
# Finder's saved layout (window size, icon size and places, which picture).
# Both are made by scripts/make-dmg-look.sh, so building a DMG never needs
# Finder.
set -euo pipefail
cd "$(dirname "$0")/.."

APP="$1"
VERSION="$2"
OUT="$(dirname "$APP")"
STAGE="$OUT/dmg-stage"

rm -rf "$STAGE"
mkdir -p "$STAGE/.background"
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
cp Resources/DMG/background.tiff "$STAGE/.background/background.tiff"
cp Resources/DMG/DS_Store "$STAGE/.DS_Store"
# ULMO (LZMA) rather than UDZO (zlib): 1.5.0 came out at 26.6 MB as UDZO,
# over the website host's 25 MiB limit per file, and 16.3 MB as ULMO. Any
# macOS from 10.15 opens it.
hdiutil create -volname "Airlock" -srcfolder "$STAGE" -ov -format ULMO \
  "$OUT/Airlock-${VERSION}.dmg" > /dev/null
rm -rf "$STAGE"
