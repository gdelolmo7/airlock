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
#
# In TWO steps, and that is the point. `hdiutil create -srcfolder` straight to
# ULMO leaves dead space between the pieces it compresses, a different amount
# each run: 1.6.0 first came out at 52 MB holding 18 MB of app. Converting a
# finished uncompressed image packs the pieces end to end, the same size every
# time. The step in between lives outside $OUT, because generate_appcast reads
# every image it finds there.
DMG="$OUT/Airlock-${VERSION}.dmg"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
hdiutil create -volname "Airlock" -srcfolder "$STAGE" -format UDRO \
  "$WORK/plain.dmg" > /dev/null
hdiutil convert "$WORK/plain.dmg" -format ULMO -tasks 1 -ov -o "$DMG" > /dev/null
rm -rf "$STAGE"

# The website host refuses any file over 25 MiB (26,214,400 bytes). Said here,
# before the image goes to Apple, with room left for its signature and ticket.
SIZE="$(/usr/bin/stat -f %z "$DMG")"
if (( SIZE > 26000000 )); then
  print -u2 "✗ $DMG is $SIZE bytes; the website can't host a file over 25 MiB."
  exit 1
fi
