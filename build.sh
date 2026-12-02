#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
APP="$ROOT/build/Valkyrie For Mac Control.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

# 1. 生成图标
swift "$ROOT/Assets/make_icon.swift" "$ROOT/Assets/icon_1024.png"

ICONSET="$ROOT/Assets/AppIcon.iconset"
rm -rf "$ICONSET"
mkdir -p "$ICONSET"
for size in 16 32 64 128 256 512; do
    sips -z "$size" "$size" "$ROOT/Assets/icon_1024.png" --out "$ICONSET/icon_${size}x${size}.png" >/dev/null
    half=$((size / 2))
    if [ "$size" -le 512 ]; then
        double=$((size * 2))
        sips -z "$double" "$double" "$ROOT/Assets/icon_1024.png" --out "$ICONSET/icon_${size}x${size}@2x.png" >/dev/null
    fi
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"

# 2. 编译（USB 驱动 + 原生传感器均为 ObjC/C，先编成 .o）
OBJS=()
for SRC in "$ROOT"/Sources/*.m; do
    OBJ="$ROOT/build/$(basename "${SRC%.m}").o"
    clang -O -c "$SRC" -o "$OBJ" -fobjc-arc -mmacosx-version-min=12.0
    OBJS+=("$OBJ")
done

swiftc -O -parse-as-library -swift-version 5 \
    -target x86_64-apple-macosx12.0 \
    "$ROOT"/Sources/*.swift "${OBJS[@]}" \
    -o "$APP/Contents/MacOS/ValkyrieForMacControl" \
    -framework SwiftUI -framework AppKit -framework IOKit \
    -framework IOUSBHost -framework CoreText -framework Combine \
    -framework CoreAudio

# 3. 打包
cp "$ROOT/Info.plist" "$APP/Contents/Info.plist"
codesign --force --deep --sign - "$APP" 2>/dev/null || true

echo "BUILD OK: $APP"
