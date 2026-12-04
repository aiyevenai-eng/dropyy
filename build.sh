#!/bin/sh
set -eu
cd "$(dirname "$0")"

APP="dropyy.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp Info.plist "$APP/Contents/Info.plist"

compile() {
  arch="$1"
  out="$2"
  swiftc -O -target "${arch}-apple-macosx12.0" \
    -framework Cocoa \
    -framework AVFoundation \
    -framework PDFKit \
    -framework Quartz \
    -framework Carbon \
    -framework ServiceManagement \
    -o "$out" \
    dropyy.swift
}

compile arm64 "$APP/Contents/MacOS/Qingfang-arm64"
if compile x86_64 "$APP/Contents/MacOS/Qingfang-x64"; then
  lipo -create -output "$APP/Contents/MacOS/Qingfang" \
    "$APP/Contents/MacOS/Qingfang-arm64" \
    "$APP/Contents/MacOS/Qingfang-x64"
  rm -f "$APP/Contents/MacOS/Qingfang-arm64" "$APP/Contents/MacOS/Qingfang-x64"
else
  mv "$APP/Contents/MacOS/Qingfang-arm64" "$APP/Contents/MacOS/Qingfang"
fi

codesign --force --sign - "$APP"
echo "已生成 ${APP}，双击即可打开。"
