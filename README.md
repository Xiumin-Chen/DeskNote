# DeskNote · 桌面便签

一个贴在 macOS 桌面上的轻量级便签小工具。便签像原生小组件一样贴在桌面、不遮挡应用窗口；点击时临时浮到最上层方便编辑，失焦后自动落回桌面层。文字可编辑、可复制粘贴，支持拖拽、拉伸、折叠、锁定、配色、透明度、字号和字体颜色调节。

用纯 Swift + AppKit 编写，**无第三方依赖、无 Xcode 工程**，`swiftc` 一条命令即可编译。

---

## 功能

- **贴在桌面**：便签位于桌面图标层之上、普通窗口之下，不挡应用窗口
- **点击置顶**：点击便签临时浮到普通窗口之上，失焦约 0.35 秒后落回桌面层
- **文字编辑**：支持键盘输入与鼠标选中，⌘C/⌘X/⌘V/⌘A 复制粘贴全选（含右键菜单），选中文本后按 Esc 取消选择
- **拖拽移动**：拖动标题栏空白处，按鼠标绝对位移跟随
- **右下角拉伸**：仅右下角可缩放，解锁时显示圆润 L 形角线、悬停变 ↖↘ 双箭头；锁定后角线消失且禁止缩放
- **折叠 / 锁定**：标题栏按钮控制，双击标题可就地改名
- **外观设置**：调色板菜单提供 5 种背景主题、12 种字体颜色、字号（9–64pt）与透明度（5–100%）无级拉杆
- **快捷键**：⌘C/⌘X/⌘V/⌘A 编辑，⌘Z 撤销 / ⇧⌘Z 重做（可多步），⌘F 在便签内查找，⌘S 将当前便签导出为 txt
- **便签内查找**：⌘F 或点击标题栏锁定按钮右侧的放大镜按钮（折叠态置灰不可用）在正文右上角弹出查找栏，宽度随便签宽度缩放，输入框支持 ⌘A/⌘X/⌘C/⌘V、最多 15 个字；输入即高亮全部匹配（当前项加下划线且配色更深、显示「第几项/共几项」），支持上一个/下一个（回车/⇧回车/Tab/⇧Tab）、Esc 或关闭按钮退出；高亮与文字颜色随主题自动搭配并保证可读，关闭后不留痕迹；折叠状态下不响应 ⌘F
- **状态栏菜单**：新建便签、清除所有便签（二次确认）、开机自启动开关、检查更新、退出
- **数据持久化**：自动保存到本地 JSON，兼容旧版字段；读取损坏时保留原文件并尽量逐张恢复，保存失败会弹窗提示
- **可靠性**：单实例运行避免多个进程同时写 `notes.json`；换显示器布局后自动把屏幕外的便签挪回主屏；更新安装包校验 SHA-256

---

## 项目结构

| 文件 | 职责 |
|------|------|
| `Models.swift` | 数据模型：`Note`（便签）、`Theme`（主题）、主题/字体色候选表、颜色与色块工具函数 |
| `Find.swift` | 查找逻辑（不重叠、大小写不敏感、不切断组合字符）与主题到高亮配色的推导 |
| `Store.swift` | 持久化：`notes.json` 的读写与旧版数据兼容迁移 |
| `main.swift` | 程序入口：配置 accessory 模式并启动 `NSApplication` |
| `AppDelegate.swift` | 应用生命周期、状态栏菜单、便签控制器集合管理、保存调度、窗口层级 |
| `NoteController.swift` | 单张便签控制器：窗口/视图装配、样式应用、标题栏动作、弹出菜单、事件代理 |
| `Views/NoteWindow.swift` | `NoteWindow`（桌面层窗口 + 临时置顶逻辑）、`NoteTextView`（可靠复制粘贴） |
| `Views/DragHandle.swift` | 标题栏视图：折叠/锁定/查找/配色/更多按钮、拖拽移动、标题就地编辑 |
| `Views/ResizeHandle.swift` | 右下角缩放手柄：角线绘制、双箭头光标、缩放逻辑 |
| `Views/NoteContentView.swift` | 便签内容容器：布局标题栏、滚动区、查找栏与缩放手柄 |
| `Views/FindBar.swift` | 便签内查找栏：输入框、计数、上一个/下一个/关闭按钮，配色跟随主题 |
| `build.sh` | 构建脚本：编译全部 Swift 文件、打包 `.app`、嵌入图标、ad-hoc 签名 |
| `test.sh` / `Tests/main.swift` | 纯逻辑测试：旧字段解码、折叠坐标换算、版本比较、文件名清理、屏幕外几何、SHA-256、存储损坏与备份、查找匹配与高亮配色 |
| `make_icon.swift` | 独立脚本：代码绘制 1024×1024 图标（不参与 App 编译） |
| `Info.plist` | Bundle 配置；`LSUIElement=true` 表示菜单栏应用、无 Dock 图标 |

依赖关系：`main → AppDelegate → NoteController → Views/* → Models/Store`。

---

## 构建与安装

环境：macOS 13+、Apple Silicon（脚本目标 `arm64-apple-macosx13.0`），需安装 Xcode command line tools（提供 `swiftc`）。

```bash
cd DeskNote
./build.sh          # 产物：build/DeskNote.app
open build/DeskNote.app
./test.sh           # 运行纯逻辑测试
```

打包 DMG（供分发）：

```bash
rm -rf /tmp/desknote_dmgroot && mkdir -p /tmp/desknote_dmgroot
cp -R build/DeskNote.app /tmp/desknote_dmgroot/
ln -s /Applications /tmp/desknote_dmgroot/Applications
hdiutil create -volname DeskNote -srcfolder /tmp/desknote_dmgroot -ov -format UDZO DeskNote.dmg
```

应用为 ad-hoc 签名，本机运行无需开发者账号；首次打开若被 Gatekeeper 拦截，右键 → 打开即可。

---

## 数据存储

- 路径：`~/Library/Application Support/DeskNote/notes.json`
- 结构：`[Note]`，每个 `Note` 含 id、text、title、位置尺寸、字号、透明度、主题、锁定/折叠状态等字段
- 兼容：新增字段用 `decodeIfPresent` 提供默认值；会从旧目录 `DesktopNote/notes.json` 自动迁移
- 保存：`AppDelegate` 变更时 0.6 秒防抖保存 + 窗口移动/缩放结束保存 + 退出时保存；删除便签立即保存。保存失败会弹窗提示（不静默吞错），退出时仍失败会询问是否放弃修改
- 备份与损坏恢复：每次成功保存会把上一份内容留作 `notes.json.bak`；读取失败时把原文件原样另存为 `notes.corrupt-<时间>.json`，逐张跳过坏数据，若一张都读不出则尝试从 `.bak` 恢复
- 单实例：数据目录下的 `instance.lock` 文件锁保证只有一个进程写 `notes.json`
- 更新：下载 GitHub Release 的 DMG 后在后台校验 SHA-256，一致才移到“下载”并打开

---

## 给 AI / 贡献者的实现约定

修改代码前请留意这些历史踩坑点，避免回归：

1. **窗口层级**：桌面层用 `CGWindowLevelForKey(.desktopIconWindow) + 1`（刚好在桌面图标之上）。层级设太低会被 Finder 吞掉事件，设太高会常驻挡住应用窗口。
2. **点击置顶**：`NoteWindow.raiseTemporarily()` / `restoreLevel()` 配合 `windowDidResignKey` 延时落回；菜单打开期间用 `menuOpen` 标志暂停落回，否则调色时窗口会掉下去。
3. **复制粘贴**：accessory 窗口里系统快捷键有时送不到第一响应者，`NoteTextView` 显式拦截 ⌘C/⌘X/⌘V/⌘A 直连粘贴板。
4. **拖拽方向**：用鼠标**绝对坐标差值**（当前位置 − 按下位置）定位，不要用 `deltaX/deltaY` 累加，否则方向会反。
5. **删除便签**（重要）：
   - 代码创建的 `NSWindow` 默认 `isReleasedWhenClosed = true`，必须设为 `false`，否则 `close()` 后再释放 controller 会二次释放导致 `EXC_BAD_ACCESS` 崩溃。
   - 删除动作要 `DispatchQueue.main.async` 延迟到菜单 popUp 调用栈结束后执行，关闭前先 `window.delegate = nil`，并立即 `saveNow()` 写盘。
6. **`DragHandle.endTitleEdit()` 与它的 `NSTextFieldDelegate` extension 必须在同一文件**（`private` 访问要求）。
7. **`make_icon.swift` 含顶层代码，不能参与 App 编译**，`build.sh` 必须显式列出源文件。
8. **右下角角线**：纯白、贴着便签圆角边缘绘制（圆心/半径与便签圆角一致），用 `resetCursorRects` 提供双箭头光标（比 tracking area 的 push/pop 灵敏）。
9. **查找高亮**：便签文本视图显式使用 TextKit 1（`NoteTextView(usingTextLayoutManager: false)`），高亮走 `NSLayoutManager` 的临时属性（不写 `textStorage`、不进撤销栈、不为每个匹配建视图）；TextKit 2 下临时属性设得上却不会绘制。几个要点：
   - 清理高亮按**当前文本长度整段清除**（`FindSearch.clearRange`），不要记旧范围逐个删，文本变短后会越界。
   - 只给当前项附近最近 500 项着色（`FindSearch.highlightWindow`），计数仍显示真实总数；滚动定位前只对当前匹配项做 `ensureLayout(forGlyphRange:)`，不要 `ensureLayout(for: textContainer)` 整篇排版，但也不能完全不排版（`boundingRect` 会返回无效矩形）。
   - 高亮配色是固定 sRGB 常量并按主题背景推导；高亮上的文字对比度不足 4.5 时强制换深/浅色字；当前项额外加下划线，不只靠颜色区分。
   - 文本视图是翻转坐标系（y 向下增大），算「查找栏下方可见区」时顶部是 `visible.minY` 一侧。
   - 查找框里的 ⌘A/⌘X/⌘C/⌘V 同样在窗口层拦截（和正文复制粘贴同因）；关键词限 15 字（`FindSearch.limited`），输入法组合中途不截断、等上屏后再截；查找栏宽度不设上限，随便签宽度缩放。
   - 隐藏查找栏会让字段编辑器退场，要在隐藏**之前**判断焦点是否在查找框，才能把焦点还给正文；折叠态忽略 ⌘F；删除便签路径先调 `prepareForClose()`（delegate 已摘，`windowWillClose` 不触发）。

---

## 许可

MIT License · 详见 [LICENSE](LICENSE)。
