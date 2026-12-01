#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")" && pwd)"
BUILD_DIR="$ROOT_DIR/build"
APP_DIR="$BUILD_DIR/ManualDuplexPrompt.app"

rm -rf "$BUILD_DIR"
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources"

echo "[1/3] Building CUPS backend (manualduplex)..."
swiftc -O \
    -framework PDFKit \
    -framework CoreGraphics \
    -framework SystemConfiguration \
    "$ROOT_DIR/Sources/Shared/DuplexModels.swift" \
    "$ROOT_DIR/Sources/ManualDuplexBackend/main.swift" \
    -o "$BUILD_DIR/manualduplex"

echo "[2/3] Building ManualDuplexPrompt.app..."
swiftc -O \
    -framework Cocoa \
    -framework PDFKit \
    -framework CoreGraphics \
    "$ROOT_DIR/Sources/Shared/DuplexModels.swift" \
    "$ROOT_DIR/Sources/ManualDuplexPrompt/main.swift" \
    -o "$APP_DIR/Contents/MacOS/ManualDuplexPrompt"

cp "$ROOT_DIR/Resources/PromptInfo.plist" "$APP_DIR/Contents/Info.plist"
codesign --force --sign - "$APP_DIR" >/dev/null 2>&1 || true

echo "[3/3] Copying LaunchAgent plist..."
cp "$ROOT_DIR/Resources/com.local.manualduplex.ui.plist" "$BUILD_DIR/com.local.manualduplex.ui.plist"

echo "Build succeeded -> $BUILD_DIR"
