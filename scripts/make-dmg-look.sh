#!/bin/zsh
# Remake the install window's look, the two files scripts/make-dmg.sh copies
# into every DMG:
#
#   Resources/DMG/background.tiff  the picture, 640×400 plus its 2× copy,
#                                  drawn from scripts/dmg-look.html
#   Resources/DMG/DS_Store         Finder's saved layout: window size, icon
#                                  size and places, which picture
#
#   zsh scripts/make-dmg-look.sh
#
# Run it only after changing the page, the icon places or the volume name.
# Needs Google Chrome, the website folder (for its fonts and sky), a logged-in
# Mac, and permission for this Terminal to control Finder.
set -euo pipefail
cd "$(dirname "$0")/.."

CHROME="/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
SITE="${AIRLOCK_SITE_DIR:-../website}"
[[ -x "$CHROME" ]] || { print -u2 "✗ needs Google Chrome"; exit 1 }
[[ -d "$SITE/assets" ]] || { print -u2 "✗ no website at $SITE (set AIRLOCK_SITE_DIR)"; exit 1 }
# Finder finds the disk by its name, so a second "Airlock" disk would get the
# layout instead.
[[ -e /Volumes/Airlock ]] && { print -u2 "✗ A disk called Airlock is open. Eject it, then re-run."; exit 1 }

TMP="$(mktemp -d)"
trap 'hdiutil detach /Volumes/Airlock >/dev/null 2>&1 || true; rm -rf "$TMP"' EXIT

# ── The picture. The page loads assets/… beside itself.
cp scripts/dmg-look.html "$TMP/"
ln -s "$(cd "$SITE" && pwd)/assets" "$TMP/assets"
for scale in 1 2; do
  "$CHROME" --headless=new --allow-file-access-from-files --force-device-scale-factor=$scale --window-size=640,400 \
    --virtual-time-budget=3000 --screenshot="$TMP/bg@${scale}x.png" \
    "file://$TMP/dmg-look.html" >/dev/null 2>&1
  sips -s dpiWidth $((72 * scale)) -s dpiHeight $((72 * scale)) "$TMP/bg@${scale}x.png" >/dev/null
done
mkdir -p Resources/DMG
tiffutil -cathidpicheck "$TMP/bg@1x.png" "$TMP/bg@2x.png" -out Resources/DMG/background.tiff

# ── The layout. Finder lays out a stand-in disk with the same names, and its
#    .DS_Store is kept. Bounds are the whole window (picture plus title bar);
#    positions are icon centres in the picture, matching the page.
mkdir -p "$TMP/stage/Airlock.app" "$TMP/stage/.background"
ln -s /Applications "$TMP/stage/Applications"
cp Resources/DMG/background.tiff "$TMP/stage/.background/background.tiff"
hdiutil create -volname Airlock -srcfolder "$TMP/stage" -format UDRW -fs HFS+ "$TMP/look.dmg" >/dev/null
hdiutil attach "$TMP/look.dmg" -readwrite -noverify -noautoopen -mountpoint /Volumes/Airlock >/dev/null
osascript <<'EOF'
tell application "Finder"
  tell disk "Airlock"
    open
    set current view of container window to icon view
    set toolbar visible of container window to false
    set statusbar visible of container window to false
    set bounds of container window to {200, 120, 840, 548}
    set opts to icon view options of container window
    set arrangement of opts to not arranged
    set icon size of opts to 128
    set text size of opts to 13
    set background picture of opts to file ".background:background.tiff"
    set position of item "Airlock.app" of container window to {160, 190}
    set position of item "Applications" of container window to {480, 190}
    close
    open
    delay 1
    close
  end tell
end tell
EOF
# Finder writes the .DS_Store late; ejecting makes it finish. Read it back
# from a second, hidden mount.
hdiutil detach /Volumes/Airlock >/dev/null
hdiutil attach "$TMP/look.dmg" -nobrowse -noautoopen -mountpoint "$TMP/mnt" >/dev/null
cp "$TMP/mnt/.DS_Store" Resources/DMG/DS_Store
hdiutil detach "$TMP/mnt" >/dev/null
echo "✓ Resources/DMG/background.tiff and Resources/DMG/DS_Store"
