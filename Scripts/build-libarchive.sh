#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
VENDOR="$ROOT/Vendor"
BUILD="$(mktemp -d)"
trap 'rm -rf "$BUILD"' EXIT

cd "$VENDOR"
shasum -a 256 -c libarchive.sha256
mkdir "$BUILD/source" "$BUILD/headers"
tar -xJf libarchive-3.8.12.tar.xz --strip-components 1 -C "$BUILD/source"
cp "$BUILD/source/libarchive/"{archive.h,archive_entry.h} "$BUILD/headers/"

build_slice() {
    local name="$1" system="$2" sdk="$3" architectures="$4" minimum="$5"
    cmake -S "$BUILD/source" -B "$BUILD/$name" \
        -DCMAKE_SYSTEM_NAME="$system" \
        -DCMAKE_OSX_SYSROOT="$(xcrun --sdk "$sdk" --show-sdk-path)" \
        -DCMAKE_OSX_ARCHITECTURES="$architectures" \
        -DCMAKE_OSX_DEPLOYMENT_TARGET="$minimum" \
        -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=OFF \
        -DENABLE_TEST=OFF -DENABLE_INSTALL=OFF \
        -DENABLE_TAR=OFF -DENABLE_CPIO=OFF -DENABLE_CAT=OFF -DENABLE_UNZIP=OFF \
        -DENABLE_OPENSSL=OFF -DENABLE_MD=OFF -DENABLE_LIBB2=OFF \
        -DENABLE_LZ4=OFF -DENABLE_LZMA=OFF -DENABLE_ZSTD=OFF \
        -DENABLE_ZLIB=OFF -DENABLE_BZip2=OFF -DENABLE_LIBXML2=OFF \
        -DENABLE_EXPAT=OFF -DENABLE_PCREPOSIX=OFF -DENABLE_PCRE2POSIX=OFF \
        -DENABLE_ACL=OFF -DENABLE_XATTR=OFF \
        > "$BUILD/$name-config.log" 2>&1 || { cat "$BUILD/$name-config.log"; return 1; }
    cmake --build "$BUILD/$name" --target archive_static --parallel 6
}

build_slice mac Darwin macosx 'arm64;x86_64' 14.0 & mac_pid=$!
build_slice phone iOS iphoneos arm64 17.0 & phone_pid=$!
build_slice sim iOS iphonesimulator 'arm64;x86_64' 17.0 & sim_pid=$!
failed=0
for pid in "$mac_pid" "$phone_pid" "$sim_pid"; do
    wait "$pid" || failed=1
done
if ((failed)); then exit 1; fi

xcodebuild -create-xcframework \
    -library "$BUILD/mac/libarchive/libarchive.a" -headers "$BUILD/headers" \
    -library "$BUILD/phone/libarchive/libarchive.a" -headers "$BUILD/headers" \
    -library "$BUILD/sim/libarchive/libarchive.a" -headers "$BUILD/headers" \
    -output "$BUILD/LibArchive.xcframework"
rm -rf "$VENDOR/LibArchive.xcframework"
mv "$BUILD/LibArchive.xcframework" "$VENDOR/"
