#!/bin/sh
# Build the Blood benchmark into zig-out/bin/blood_bench beside the metallibs.
# Requires the engine archive (blood/build.sh or `zig build engine`) and a Blood compiler:
#   BLOOD=/path/to/blood BLOOD_STD_STORE=/path/to/blood/std-store bench/build_blood.sh
set -eu
cd "$(dirname "$0")/blood"
mkdir -p vendor
cp ../../engine/talk_engine.h vendor/
cp ../../.build/engine/libtalk_engine_all.a vendor/
BLOOD="${BLOOD:-blood}"
"$BLOOD" build . --release -o ../../zig-out/bin/blood_bench
