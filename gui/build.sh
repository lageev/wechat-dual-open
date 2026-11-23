#!/bin/bash
# 构建 macOS 图形界面。需要 Xcode 命令行工具。
set -euo pipefail
cd "$(dirname "$0")"

SDK="$(xcrun --show-sdk-path)"
ARCH="$(uname -m)"
APP="WeChatDual.app"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
xcrun swiftc -parse-as-library -swift-version 5 -O -sdk "$SDK" \
    -target "${ARCH}-apple-macosx14.0" \
    -framework SwiftUI -framework AppKit \
    -o "$APP/Contents/MacOS/WeChatDual" \
    Sources/Model.swift Sources/ContentView.swift
cp Info.plist "$APP/Contents/Info.plist"
codesign --force --deep --sign - "$APP"
echo "已生成 $(pwd)/$APP"
