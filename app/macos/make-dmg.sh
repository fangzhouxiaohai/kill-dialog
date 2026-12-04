#!/bin/bash
# 打包成 macOS 标准"拖入 Applications"的 DMG
# 版式：KillDialog.app 在左（180,250），Applications 在右（560,250），中间箭头背景
set -euo pipefail
cd "$(dirname "$0")"

VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" Info.plist)
NAME="Kill-Dialog $VERSION"
OUT="$(pwd)/../../dist"
RW="$(pwd)/build/rw.dmg"
FINAL="$OUT/Kill-Dialog-$VERSION-macos-universal.dmg"
MOUNT="/Volumes/$NAME"

mkdir -p "$OUT" build
rm -f "$RW" "$FINAL"
if [ -d "$MOUNT" ]; then hdiutil detach "$MOUNT" -force -quiet || true; fi

echo "▸ 生成窗口背景"
if [ ! -f build/bg/bg.png ]; then mkdir -p build/bg; swift ../../tools/make-dmg-bg.swift build/bg >/dev/null; fi

echo "▸ 建空白可写镜像（64MB）"
hdiutil create -size 64m -fs HFS+ -volname "$NAME" -type UDIF -ov "$RW" >/dev/null 2>&1

echo "▸ 挂载"
hdiutil attach "$RW" -nobrowse -noautoopen >/dev/null 2>&1
trap 'hdiutil detach "$MOUNT" -force -quiet 2>/dev/null || true' EXIT

echo "▸ 放入 App 与 Applications 链接（不加任何多余文件）"
cp -R build/KillDialog.app "$MOUNT/"
ln -s /Applications "$MOUNT/Applications"
mkdir -p "$MOUNT/.background"
cp build/bg/bg.png build/bg/bg@2x.png "$MOUNT/.background/" 2>/dev/null || cp build/bg/bg.png "$MOUNT/.background/"
SetFile -a V "$MOUNT/.background" 2>/dev/null || true

echo "▸ 用 Finder 写入版式（App 左 / Applications 右）"
if ! osascript <<OSA
tell application "Finder"
  tell disk "$NAME"
    open
    set current view of container window to icon view
    set toolbar visible of container window to false
    set statusbar visible of container window to false
    set the bounds of container window to {400, 180, 1060, 600}
    set vopts to the icon view options of container window
    set arrangement of vopts to not arranged
    set icon size of vopts to 120
    set position of item "KillDialog.app" of container window to {175, 245}
    set position of item "Applications" of container window to {485, 225}
    try
      set background picture of vopts to file ".background:bg.png"
    end try
    update without registering applications
    delay 2
    close
  end tell
end tell
OSA
then
  echo "  Finder 版式写入失败，镜像保留标准拖入安装布局。" >&2
fi

echo "▸ 卸载并转只读"
sync
hdiutil detach "$MOUNT" -quiet || hdiutil detach "$MOUNT" -force -quiet
trap - EXIT
hdiutil convert "$RW" -format UDZO -imagekey zlib-level=9 -o "$FINAL" >/dev/null 2>&1
rm -f "$RW"

echo "▸ 生成 zip（备用分发）"
rm -f "$OUT/Kill-Dialog-$VERSION-macos-universal.zip"
ditto -c -k --keepParent build/KillDialog.app "$OUT/Kill-Dialog-$VERSION-macos-universal.zip"

echo "▸ 完成"
ls -lh "$OUT" | sed 's/^/  /'
shasum -a 256 "$FINAL" | awk '{print "  sha256: "$1}'
