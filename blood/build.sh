#!/bin/sh
# Build the native Blood app and assemble zig-out/TalkToMe.app.
# Set BLOOD_APP_OUT to build the bundle elsewhere (for comparison builds).
#
#   zig build --release lib   # once on the build machine (builds libtalk + engine)
#   BLOOD=/path/to/blood blood/build.sh
#
# Pass BUILD_ENGINE=1 to run `zig build --release lib` from this script.
set -eu
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT/blood"
if [ "${BUILD_ENGINE:-0}" = "1" ] || [ ! -f "$ROOT/zig-out/lib/libtalk.a" ] || [ ! -f "$ROOT/zig-out/lib/libtalk_engine_all.a" ]; then
    (cd "$ROOT" && zig build --release lib)
fi
mkdir -p vendor
cp "$ROOT/include/talk.h" vendor/
cp "$ROOT/zig-out/lib/libtalk.a" vendor/
cp "$ROOT/zig-out/lib/libtalk_engine_all.a" vendor/
if [ ! -f "$ROOT/zig-out/bin/default.metallib" ]; then
    cp "$ROOT/.build/engine/bin/default.metallib" "$ROOT/.build/engine/bin/ggml-tensor.metallib" "$ROOT/zig-out/bin/"
fi
BLOOD="${BLOOD:-blood}"
"$BLOOD" build . --release -o "$ROOT/zig-out/bin/talktome-blood"
echo "built zig-out/bin/talktome-blood"

# Bundle the Blood binary with the shaders, CLI, integrations and Info.plist.
APP="${BLOOD_APP_OUT:-$ROOT/zig-out/TalkToMe.app}"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$ROOT/zig-out/bin/talktome-blood" "$APP/Contents/MacOS/TalkToMe"
cp "$ROOT/blood/Resources/Info.plist" "$APP/Contents/Info.plist"
cp "$ROOT/zig-out/bin/default.metallib" "$ROOT/zig-out/bin/ggml-tensor.metallib" "$APP/Contents/Resources/"
if [ -f "$ROOT/zig-out/bin/talktome" ]; then
    cp "$ROOT/zig-out/bin/talktome" "$APP/Contents/Resources/talktome"
fi
if [ -d "$ROOT/integrations" ]; then
    cp -R "$ROOT/integrations" "$APP/Contents/Resources/integrations"
fi
if [ -f "$ROOT/zig-out/talk-to-me.vsix" ]; then
    cp "$ROOT/zig-out/talk-to-me.vsix" "$APP/Contents/Resources/talk-to-me.vsix"
fi
if [ -f "$ROOT/macos/Resources/AppIcon.icns" ]; then
    cp "$ROOT/macos/Resources/AppIcon.icns" "$APP/Contents/Resources/"
fi

IDENTITY="${TALKTOME_SIGN_IDENTITY:-}"
if [ -z "$IDENTITY" ]; then
    IDS=$(security find-identity -v -p codesigning 2>/dev/null || true)
    for name in "Talk to Me Dev" "Apple Development"; do
        line=$(printf '%s\n' "$IDS" | grep -m1 "\"$name" || true)
        if [ -n "$line" ]; then
            IDENTITY=$(printf '%s\n' "$line" | awk '{print $2}')
            break
        fi
    done
fi
if [ -n "$IDENTITY" ]; then
    codesign --force --deep --sign "$IDENTITY" "$APP" >/dev/null
    echo "built $APP (signed with $IDENTITY)"
else
    codesign --force --deep --sign - "$APP" >/dev/null
    echo "built $APP (ad hoc signed)"
fi
