#!/bin/bash
# Kill-Dialog · macOS 构建脚本（零外部依赖：只用 Xcode 自带的 swiftc）
# 用法: ./build.sh
set -euo pipefail
cd "$(dirname "$0")"

ROOT="$(pwd)"
BUILD="$ROOT/build"
APP="$BUILD/KillDialog.app"
CACHE="$ROOT/.cache"

echo "▸ 清理"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/ui" "$CACHE"

echo "▸ 生成图标"
if [ ! -f "$CACHE/AppIcon.icns" ]; then
  swift "$ROOT/../../tools/make-icon.swift" "$CACHE" >/dev/null
  iconutil -c icns "$CACHE/AppIcon.iconset" -o "$CACHE/AppIcon.icns"
fi
cp "$CACHE/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"

echo "▸ 编译 Swift"
BIN="$APP/Contents/MacOS/KillDialog"
PARTS=( "$BUILD/KillDialog.arm64" "$BUILD/KillDialog.x86_64" )
trap 'rm -f "${PARTS[@]}"' EXIT
for arch in arm64 x86_64; do
  swiftc -O -swift-version 5 \
    -target "$arch-apple-macos13.0" \
    -framework AppKit -framework WebKit -framework ApplicationServices -framework CoreGraphics \
    Sources/*.swift -o "$BUILD/KillDialog.$arch"
done
lipo -create "${PARTS[@]}" -output "$BIN"
ARCHS="$(lipo -archs "$BIN")"
[[ " $ARCHS " == *" arm64 "* && " $ARCHS " == *" x86_64 "* ]]

echo "▸ 组装 bundle"
cp Info.plist "$APP/Contents/Info.plist"
cp Resources/ui/* "$APP/Contents/Resources/ui/"
cp ../shared/policy.json "$APP/Contents/Resources/policy.json"
printf 'APPL????' > "$APP/Contents/PkgInfo"

echo "▸ 打包 Safari 网页扩展"
./build-safari.sh
echo "▸ 签名"
chmod -R a+rX "$APP"
python3 sign.py --identifier dev.killdialog.app "$APP"
codesign --verify --deep --strict "$APP"
echo "  签名校验通过"

echo "▸ 完成: $APP"
du -sh "$APP"
