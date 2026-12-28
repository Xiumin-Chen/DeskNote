import AppKit

class NoteContentView: NSView {
    let header = DragHandle()
    let scroll = NSScrollView()
    let resize = ResizeHandle()
    let findBar = FindBar(frame: .zero)
    weak var textView: NoteTextView?

    // 背景层相对窗口四周内缩，给右下角缩放角线留出"边框外"的透明带
    static let inset: CGFloat = 8
    // 标题栏高度；折叠窗口需额外容纳上下两处内缩，否则标题栏被背景裁剪
    static let headerHeight: CGFloat = 30
    static let collapsedHeight: CGFloat = headerHeight + 2 * inset
    private let bgView = NSView()

    var collapsed = false {
        didSet {
            scroll.isHidden = collapsed
            resize.isHidden = collapsed
            needsLayout = true
        }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        // 本层不做裁剪，角线画到背景之外仍可见；裁剪只发生在 bgView 内（标题栏/正文跟随圆角）
        bgView.wantsLayer = true
        bgView.layer?.cornerRadius = 10
        bgView.layer?.masksToBounds = true
        addSubview(bgView)

        scroll.drawsBackground = false
        scroll.hasVerticalScroller = false
        scroll.hasHorizontalScroller = false
        scroll.autohidesScrollers = true
        bgView.addSubview(scroll)

        header.wantsLayer = true
        bgView.addSubview(header)
        addSubview(resize)   // 独立于 bgView 裁剪，角线可落在背景圆角之外

        // 查找栏浮在正文右上角（bgView 内，跟随圆角裁剪），不占正文布局
        findBar.isHidden = true
        bgView.addSubview(findBar)
    }
    required init?(coder: NSCoder) { fatalError() }

    // 主题背景色（含透明度）设置到背景层
    var noteBackgroundColor: NSColor? {
        get { guard let c = bgView.layer?.backgroundColor else { return nil }; return NSColor(cgColor: c) }
        set { bgView.layer?.backgroundColor = newValue?.cgColor }
    }

    override func layout() {
        super.layout()
        let w = bounds.width, h = bounds.height
        let p = NoteContentView.inset
        bgView.frame = NSRect(x: p, y: p, width: w - 2 * p, height: h - 2 * p)

        let bw = bgView.bounds.width, bh = bgView.bounds.height
        let hh = NoteContentView.headerHeight
        header.frame = NSMakeRect(0, bh - hh, bw, hh)
        scroll.frame = NSMakeRect(4, 4, bw - 8, max(0, bh - hh - 4))
        resize.frame = NSMakeRect(w - 28, 0, 28, 28)   // 热区仍覆盖窗口右下角
        // 查找栏：紧贴标题栏下方，宽度随便签宽度缩放（不设上限），输入框跟着变长
        let fbw = max(60, bw - 8)
        findBar.frame = NSMakeRect(bw - fbw - 4, bh - hh - FindBar.barHeight - 4, fbw, FindBar.barHeight)
        if let tv = textView {
            let tw = max(40, bw - 26)
            // 仅宽度变化时更新文本容器，避免高度变化触发无谓的文本重排
            if tv.textContainer?.containerSize.width != tw {
                tv.textContainer?.containerSize = NSSize(width: tw, height: CGFloat.greatestFiniteMagnitude)
            }
            tv.frame = NSRect(x: 0, y: 0, width: tw, height: max(bh - hh - 4, tv.frame.height))
        }
    }
}
