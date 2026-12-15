import AppKit

class NoteContentView: NSView {
    let header = DragHandle()
    let scroll = NSScrollView()
    let resize = ResizeHandle()
    weak var textView: NoteTextView?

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
        layer?.cornerRadius = 10
        layer?.masksToBounds = true

        scroll.drawsBackground = false
        scroll.hasVerticalScroller = false
        scroll.hasHorizontalScroller = false
        scroll.autohidesScrollers = true
        addSubview(scroll)

        header.wantsLayer = true
        addSubview(header)
        addSubview(resize)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        let w = bounds.width, h = bounds.height
        header.frame = NSMakeRect(0, h - 30, w, 30)
        scroll.frame = NSMakeRect(4, 4, w - 8, h - 34)
        resize.frame = NSMakeRect(w - 28, 0, 28, 28)
        if let tv = textView {
            let tw = max(40, w - 26)
            tv.textContainer?.containerSize = NSSize(width: tw, height: CGFloat.greatestFiniteMagnitude)
            tv.frame = NSRect(x: 0, y: 0, width: tw, height: max(h - 34, tv.frame.height))
        }
    }
}
