#!/bin/sh
# Builds libtalk_engine_all.a and the Metal libraries for iPhone and the
# iOS simulator (arm64 only), into .build/engine-ios-{device,sim}.
set -eu
cd "$(dirname "$0")/.."
MIN_IOS=${MIN_IOS:-17.0}
for kind in device sim; do
    if [ "$kind" = device ]; then sdk=iphoneos; else sdk=iphonesimulator; fi
    dir=.build/engine-ios-$kind
    cmake -S engine -B "$dir" -G Ninja -DCMAKE_BUILD_TYPE=Release \
        -DCMAKE_SYSTEM_NAME=iOS -DCMAKE_OSX_SYSROOT=$sdk \
        -DCMAKE_OSX_DEPLOYMENT_TARGET=$MIN_IOS -DCMAKE_OSX_ARCHITECTURES=arm64
    cmake --build "$dir" --target talk_engine_all
done
