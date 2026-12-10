#!/bin/sh
# Xcode build phase: Preprocess.js = the desktop extension's page extraction
# (integrations/browser/lib/text.js) + ios/preprocess-tail.js, so
# Safari shares and fetched links use the same reading of a page.
set -eu
DEST="$TARGET_BUILD_DIR/$UNLOCALIZED_RESOURCES_FOLDER_PATH"
mkdir -p "$DEST"
cat "$SRCROOT/../integrations/browser/lib/text.js" "$SRCROOT/preprocess-tail.js" > "$DEST/Preprocess.js"
