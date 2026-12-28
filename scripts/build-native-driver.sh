#!/usr/bin/env bash
set -euo pipefail

PROJECT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUILD_ROOT="${PROJECT_ROOT}/.native-build"
DRIVER_SOURCE="${BUILD_ROOT}/mongo-c-driver"
OPENSSL_ROOT="${BUILD_ROOT}/openssl"
VENDOR_ROOT="${PROJECT_ROOT}/ios/Vendor"
DRIVER_TAG="2.3.3"
DRIVER_COMMIT="8e4e0494ae425b5b5297bab81ea8fac8786ede78"
OPENSSL_TAG="3.6.3000"
OPENSSL_CHECKSUM="6c4b064d12b8de2ae77ac59fbcbbd1c20b4fecfb7fc50b8ab326347c52ecbf0c"

for command_name in cmake git curl unzip xcodebuild xcrun; do
  command -v "${command_name}" >/dev/null || {
    echo "Missing required command: ${command_name}" >&2
    exit 1
  }
done

if [[ $# -gt 1 || ( $# -gt 0 && "$1" != "--catalyst-only" ) ]]; then
  echo "Usage: $0 [--catalyst-only]" >&2
  exit 2
fi

mkdir -p "${BUILD_ROOT}" "${OPENSSL_ROOT}"

if [[ ! -d "${DRIVER_SOURCE}/.git" ]]; then
  git clone --depth 1 --branch "${DRIVER_TAG}" https://github.com/mongodb/mongo-c-driver.git "${DRIVER_SOURCE}"
fi
if [[ "$(git -C "$DRIVER_SOURCE" rev-parse HEAD)" != "$DRIVER_COMMIT" ]]; then
  echo "Expected MongoDB C driver $DRIVER_TAG at $DRIVER_COMMIT." >&2
  exit 1
fi
patch="$PROJECT_ROOT/driver-patches/ios-compat.patch"
if ! git -C "$DRIVER_SOURCE" apply --reverse --check "$patch" 2>/dev/null; then
  git -C "$DRIVER_SOURCE" apply "$patch"
fi

OPENSSL_ZIP="${BUILD_ROOT}/OpenSSL.xcframework.zip"
if [[ ! -f "${OPENSSL_ZIP}" ]]; then
  curl -fL "https://github.com/krzyzanowskim/OpenSSL/releases/download/${OPENSSL_TAG}/OpenSSL.xcframework.zip" -o "${OPENSSL_ZIP}"
fi
echo "${OPENSSL_CHECKSUM}  ${OPENSSL_ZIP}" | shasum -a 256 -c -

if [[ ! -d "${OPENSSL_ROOT}/OpenSSL.xcframework" ]]; then
  unzip -q "${OPENSSL_ZIP}" -d "${OPENSSL_ROOT}"
fi

mkdir -p "${BUILD_ROOT}/openssl-include"
ln -sfn "${OPENSSL_ROOT}/OpenSSL.xcframework/ios-arm64/OpenSSL.framework/Headers" "${BUILD_ROOT}/openssl-include/OpenSSL"

build_slice() {
  local slice_name="$1"
  local sdk_name="$2"
  local openssl_binary="$3"
  local build_dir="${BUILD_ROOT}/make-${slice_name}"
  local install_dir="${BUILD_ROOT}/install-${slice_name}"

  local -a platform_args
  local flags="\"-ffile-prefix-map=$BUILD_ROOT=.\""
  if [[ "$slice_name" == "catalyst" ]]; then
    local sdk
    sdk="$(xcrun --sdk macosx --show-sdk-path)"
    # The macOS SDK contains Catalyst's iOSSupport overlay. Target the macabi
    # ABI explicitly so all archive members link on Apple silicon Macs.
    flags="-target arm64-apple-ios17.0-macabi -isystem \"$sdk/System/iOSSupport/usr/include\" -iframework \"$sdk/System/iOSSupport/System/Library/Frameworks\" $flags"
    platform_args=(-DCMAKE_SYSTEM_NAME=Darwin -DCMAKE_OSX_DEPLOYMENT_TARGET=""
      -DCMAKE_EXE_LINKER_FLAGS="-L\"$sdk/System/iOSSupport/usr/lib\"")
  else
    platform_args=(-DCMAKE_SYSTEM_NAME=iOS -DCMAKE_OSX_DEPLOYMENT_TARGET=17.0)
  fi
  cmake -S "$DRIVER_SOURCE" -B "$build_dir" -G "Unix Makefiles" "${platform_args[@]}" \
    -DCMAKE_BUILD_TYPE=Release -DCMAKE_C_COMPILER="$(xcrun -f clang)" \
    -DCMAKE_C_FLAGS="$flags" \
    -DCMAKE_OSX_SYSROOT="${sdk_name}" \
    -DCMAKE_OSX_ARCHITECTURES=arm64 \
    -DENABLE_MONGOC=ON \
    -DENABLE_STATIC=ON \
    -DENABLE_SHARED=OFF \
    -DENABLE_TESTS=OFF \
    -DENABLE_EXAMPLES=OFF \
    -DENABLE_MAN_PAGES=OFF \
    -DENABLE_HTML_DOCS=OFF \
    -DENABLE_SSL=OPENSSL \
    -DENABLE_SRV=OFF \
    -DENABLE_SASL=OFF \
    -DENABLE_SNAPPY=OFF \
    -DENABLE_ZSTD=OFF \
    -DENABLE_ZLIB=OFF \
    -DENABLE_CLIENT_SIDE_ENCRYPTION=OFF \
    -DENABLE_MONGODB_AWS_AUTH=OFF \
    -DENABLE_SHM_COUNTERS=OFF \
    -DENABLE_TRACING=OFF \
    -DENABLE_MAINTAINER_FLAGS=OFF \
    -DOPENSSL_INCLUDE_DIR="${BUILD_ROOT}/openssl-include" \
    -DOPENSSL_SSL_LIBRARY="${openssl_binary}" \
    -DOPENSSL_CRYPTO_LIBRARY="${openssl_binary}"

  # The driver exposes build flags in its handshake metadata. Keep absolute
  # SDK, compiler and checkout paths out of both headers and archives.
  sed -i '' -E \
    -e 's/^#define MONGOC_USER_SET_CFLAGS .*/#define MONGOC_USER_SET_CFLAGS ""/' \
    -e 's/^#define MONGOC_USER_SET_LDFLAGS .*/#define MONGOC_USER_SET_LDFLAGS ""/' \
    -e 's/^#define MONGOC_CC .*/#define MONGOC_CC "clang"/' \
    "$build_dir/src/libmongoc/src/mongoc/mongoc-config.h"

  cmake --build "${build_dir}" --config Release --target mongoc_static --parallel 2
  cmake --install "${build_dir}" --config Release --prefix "${install_dir}"
}

assemble_slice() {
  local name="$1"
  local prefix="${BUILD_ROOT}/install-${name}"
  local headers="${BUILD_ROOT}/combined/${name}/Headers"
  mkdir -p "${headers}"
  cp -R "${prefix}/include/mongoc-${DRIVER_TAG}/mongoc" "${headers}/"
  cp -R "${prefix}/include/bson-${DRIVER_TAG}/bson" "${headers}/"
  xcrun libtool -static -o "${BUILD_ROOT}/combined/${name}/libMongoCDriver-${name}.a" \
    "${prefix}/lib/libmongoc2.a" "${prefix}/lib/libbson2.a"
}

SSL="${OPENSSL_ROOT}/OpenSSL.xcframework"
CATALYST_SSL="${SSL}/ios-arm64_x86_64-maccatalyst/OpenSSL.framework"
build_slice catalyst macosx "${CATALYST_SSL}/OpenSSL"
assemble_slice catalyst
if [[ "${1:-}" == "--catalyst-only" ]]; then
  device="${VENDOR_ROOT}/MongoCDriver.xcframework/ios-arm64"
  simulator="${VENDOR_ROOT}/MongoCDriver.xcframework/ios-arm64-simulator"
  SSL="${VENDOR_ROOT}/OpenSSLiOS.xcframework"
else
  build_slice simulator iphonesimulator "${SSL}/ios-arm64_x86_64-simulator/OpenSSL.framework/OpenSSL"
  build_slice device iphoneos "${SSL}/ios-arm64/OpenSSL.framework/OpenSSL"
  assemble_slice simulator
  assemble_slice device
  device="${BUILD_ROOT}/combined/device"
  simulator="${BUILD_ROOT}/combined/simulator"
fi

out="$(mktemp -d "${BUILD_ROOT}/xcframework.XXXXXX")"
trap 'rm -rf "$out"' EXIT
xcodebuild -create-xcframework \
  -library "$device/libMongoCDriver-device.a" -headers "$device/Headers" \
  -library "$simulator/libMongoCDriver-simulator.a" -headers "$simulator/Headers" \
  -library "$BUILD_ROOT/combined/catalyst/libMongoCDriver-catalyst.a" -headers "$BUILD_ROOT/combined/catalyst/Headers" \
  -output "${out}/MongoCDriver.xcframework"
xcodebuild -create-xcframework \
  -framework "${SSL}/ios-arm64/OpenSSL.framework" \
  -framework "${SSL}/ios-arm64_x86_64-simulator/OpenSSL.framework" \
  -framework "${CATALYST_SSL}" \
  -output "${out}/OpenSSLiOS.xcframework"

for name in MongoCDriver OpenSSLiOS; do
  rm -rf "${VENDOR_ROOT}/${name}.xcframework"
  mv "${out}/${name}.xcframework" "${VENDOR_ROOT}/"
done
echo "Native frameworks are ready in ${VENDOR_ROOT}."
