#!/bin/zsh
set -e

DIR="${0:A:h}"
APP="$DIR/build/DeskNote.app"
MACOS="$APP/Contents/MacOS"
RES="$APP/Contents/Resources"

echo "==> 清理旧构建"
rm -rf "$APP"
mkdir -p "$MACOS" "$RES"

echo "==> 编译 Swift (arm64, 多文件)"
swiftc -O -target arm64-apple-macosx13.0 \
  "$DIR/Models.swift" \
  "$DIR/Find.swift" \
  "$DIR/Store.swift" \
  "$DIR/Views/NoteWindow.swift" \
  "$DIR/Views/DragHandle.swift" \
  "$DIR/Views/ResizeHandle.swift" \
  "$DIR/Views/NoteContentView.swift" \
  "$DIR/Views/FindBar.swift" \
  "$DIR/NoteController.swift" \
  "$DIR/AppDelegate.swift" \
  "$DIR/main.swift" \
  -o "$MACOS/DeskNote"

echo "==> 写入 Info.plist"
cp "$DIR/Info.plist" "$APP/Contents/Info.plist"

echo "==> 写入图标"
if [ -f "$DIR/AppIcon.icns" ]; then
  cp "$DIR/AppIcon.icns" "$RES/AppIcon.icns"
  echo "    已嵌入 AppIcon.icns"
else
  echo "    未找到 AppIcon.icns（跳过）"
fi

echo "==> ad-hoc 签名（本机运行无需开发者账号）"
codesign --force --deep --sign - "$APP" 2>/dev/null || echo "签名跳过（首次打开需右键→打开）"

echo "==> 完成: $APP"
