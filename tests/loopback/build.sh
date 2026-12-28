#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
out=$1
sdk=$(xcrun --sdk macosx --show-sdk-path)
driver="$PWD/ios/Vendor/MongoCDriver.xcframework/ios-arm64-maccatalyst"
ssl="$PWD/ios/Vendor/OpenSSLiOS.xcframework/ios-arm64_x86_64-maccatalyst"
core=ios/ClusterLens/Core
target=arm64-apple-ios17.0-macabi
xcrun clang -target "$target" -isysroot "$sdk" -I "$driver/Headers" \
  -c "$core/MongoBridge.c" -o "$out/bridge.o"
xcrun swiftc -target "$target" -sdk "$sdk" -swift-version 5 -j 3 -DCLUSTERLENS_PORTABLE \
  -I "$sdk/System/iOSSupport/usr/include" -F "$sdk/System/iOSSupport/System/Library/Frameworks" \
  -L "$sdk/System/iOSSupport/usr/lib" -F "$ssl" -framework OpenSSL -Xlinker -rpath -Xlinker "$ssl" \
  -import-objc-header "$core/MongoBridge.h" "$core"/*.swift tests/loopback/Loopback.swift \
  "$out/bridge.o" "$driver/libMongoCDriver-catalyst.a" -o "$out/Loopback"
