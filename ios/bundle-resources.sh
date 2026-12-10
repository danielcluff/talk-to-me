#!/bin/sh
# Xcode build phase: copy the engine's Metal libraries for the SDK being built
# and the Kokoro model (downloaded by the desktop app) into the app bundle.
set -eu
if [ "$PLATFORM_NAME" = iphoneos ]; then kind=device; else kind=sim; fi
ENGINE="$SRCROOT/../.build/engine-ios-$kind"
MODELS="$HOME/Library/Application Support/TalkToMe/models/kokoro"
DEST="$TARGET_BUILD_DIR/$UNLOCALIZED_RESOURCES_FOLDER_PATH"

if [ ! -f "$ENGINE/libtalk_engine_all.a" ]; then
    echo "error: engine not built for iOS ($kind). Run ios/build-engine.sh first."
    exit 1
fi
for f in Kokoro-82M-F32.gguf mmproj-Kokoro-82M-F16.gguf; do
    if [ ! -f "$MODELS/$f" ]; then
        echo "error: $MODELS/$f missing. Run: zig-out/bin/talktome models download kokoro"
        exit 1
    fi
done

mkdir -p "$DEST"
cp "$ENGINE/bin/default.metallib" "$DEST/"
[ -f "$ENGINE/bin/ggml-tensor.metallib" ] && cp "$ENGINE/bin/ggml-tensor.metallib" "$DEST/"
for f in Kokoro-82M-F32.gguf mmproj-Kokoro-82M-F16.gguf; do
    # 270 MB: copy only when the bundle's copy is missing or older.
    if [ ! -f "$DEST/$f" ] || [ "$MODELS/$f" -nt "$DEST/$f" ]; then
        cp "$MODELS/$f" "$DEST/"
    fi
done
