#!/bin/sh
set -eu
cd "$(dirname "$0")"

APP="dropyy.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp Info.plist "$APP/Contents/Info.plist"

swiftc -O \
  -framework Cocoa \
  -framework AVFoundation \
  -framework PDFKit \
  -framework Quartz \
  -framework Carbon \
  -framework ServiceManagement \
  -o "$APP/Contents/MacOS/Qingfang" \
  dropyy.swift

codesign --force --sign - "$APP"
echo "已生成 ${APP}，双击即可打开。"
