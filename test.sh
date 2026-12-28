#!/bin/zsh
set -e

DIR="${0:A:h}"
BIN="$DIR/build/DeskNoteTests"

echo "==> 编译逻辑测试"
mkdir -p "$DIR/build"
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
  "$DIR/Tests/main.swift" \
  -o "$BIN"

echo "==> 运行测试"
"$BIN"
