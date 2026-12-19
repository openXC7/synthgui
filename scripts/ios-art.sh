#!/bin/sh
# Writes the iOS app icon and launch-screen images into assets/ios/Assets.xcassets from logo.h, with a desktop build of
# synthgui (the images are committed, so an iOS build needs none of this):
#     scripts/ios-art.sh [path/to/synthgui]        default build/synthgui
set -e
here=$(cd "$(dirname "$0")/.." && pwd)
app=${1:-"$here/build/synthgui"}
[ -x "$app" ] || app="$app.app/Contents/MacOS/synthgui"
QT_QPA_PLATFORM=offscreen "$app" --ios-art "$here/assets/ios/Assets.xcassets"
ls -l "$here"/assets/ios/Assets.xcassets/*/*.png
