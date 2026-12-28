#!/bin/sh
# Build the native Blood app and CLI, and assemble zig-out/TalkToMe.app.
# Set BLOOD_APP_OUT to build the bundle elsewhere (for comparison builds).
# Set BUILD_ENGINE=1 to (re)build the native C/C++ engine archive first.
set -eu
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
ENGINE_DIR="$ROOT/.build/engine"
ENGINE_LIB="$ENGINE_DIR/libtalk_engine_all.a"

if [ "${BUILD_ENGINE:-0}" = "1" ] || [ ! -f "$ENGINE_LIB" ]; then
    cmake -S "$ROOT/engine" -B "$ENGINE_DIR" -G Ninja -DCMAKE_BUILD_TYPE=Release
    cmake --build "$ENGINE_DIR" --target talk_engine_all
fi

mkdir -p "$ROOT/blood/vendor" "$ROOT/zig-out/bin" "$ROOT/zig-out/share/talk-to-me"
cp "$ENGINE_LIB" "$ROOT/blood/vendor/libtalk_engine_all.a"
for m in default.metallib ggml-tensor.metallib; do
    if [ -f "$ENGINE_DIR/bin/$m" ]; then
        cp "$ENGINE_DIR/bin/$m" "$ROOT/zig-out/bin/$m"
    fi
done

# Integration files next to the standalone CLI (and bundled in the app).
rm -rf "$ROOT/zig-out/share/talk-to-me/integrations"
cp -R "$ROOT/integrations" "$ROOT/zig-out/share/talk-to-me/integrations"

# VS Code / Cursor extension package (no runtime or npm dependencies).
rm -f "$ROOT/zig-out/talk-to-me.vsix"
( cd "$ROOT/integrations/vscode" && /usr/bin/zip -q -X "$ROOT/zig-out/talk-to-me.vsix" \
    "[Content_Types].xml" extension.vsixmanifest extension/package.json extension/extension.js )

BLOOD="${BLOOD:-blood}"
cd "$ROOT/blood"
"$BLOOD" build talktome_cli.main --release -o "$ROOT/zig-out/bin/talktome"
echo "built zig-out/bin/talktome"
"$BLOOD" build . --release -o "$ROOT/zig-out/bin/talktome-blood"
echo "built zig-out/bin/talktome-blood"

# Bundle the Blood binary with the shaders, CLI, integrations, VSIX and Info.plist.
APP="${BLOOD_APP_OUT:-$ROOT/zig-out/TalkToMe.app}"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$ROOT/zig-out/bin/talktome-blood" "$APP/Contents/MacOS/TalkToMe"
cp "$ROOT/blood/Resources/Info.plist" "$APP/Contents/Info.plist"
cp "$ROOT/zig-out/bin/default.metallib" "$ROOT/zig-out/bin/ggml-tensor.metallib" "$APP/Contents/Resources/"
cp "$ROOT/zig-out/bin/talktome" "$APP/Contents/Resources/talktome"
cp -R "$ROOT/integrations" "$APP/Contents/Resources/integrations"
cp "$ROOT/zig-out/talk-to-me.vsix" "$APP/Contents/Resources/talk-to-me.vsix"
if [ -f "$ROOT/blood/Resources/AppIcon.icns" ]; then
    cp "$ROOT/blood/Resources/AppIcon.icns" "$APP/Contents/Resources/"
elif [ -f "$ROOT/macos/Resources/AppIcon.icns" ]; then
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
