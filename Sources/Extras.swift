import AppKit

/// The parent folders of the top line, kept in view below the column titles.
final class StickyView: NSView {
    var lines: [Int] = []               // row numbers in the table
    var onClick: ((Int) -> Void)?
    override var isFlipped: Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }

    override func mouseDown(with event: NSEvent) {
        guard !lines.isEmpty else { return }
        let i = Int(convert(event.locationInWindow, from: nil).y / (bounds.height / CGFloat(lines.count)))
        if i >= 0, i < lines.count { onClick?(lines[i]) }
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.controlBackgroundColor.setFill()
        bounds.fill()
        NSColor.separatorColor.setFill()
        NSRect(x: 0, y: bounds.height - 1, width: bounds.width, height: 1).fill()
    }
}

/// The meaning of the icons and signs of the tree.
func legendPanel() -> NSView {
    func icon(_ image: NSImage?, _ color: NSColor, alpha: CGFloat = 1) -> NSView {
        let view = NSImageView(image: image ?? NSImage())
        view.contentTintColor = color
        view.alphaValue = alpha
        return view
    }
    func sign(_ text: String) -> NSView {
        let label = NSTextField(labelWithString: text)
        label.textColor = .secondaryLabelColor
        return label
    }
    // Groups: kinds of items, reading status from complete to blocked, signs in the columns.
    let groups: [[(NSView, String)]] = [
        [(icon(Symbols.disk, .systemBlue), "The disk"),
         (icon(Symbols.folder, .systemBlue), "Folder, fully read"),
         (icon(Symbols.file, .secondaryLabelColor), "File"),
         (icon(Symbols.hiddenFolder, .systemBlue, alpha: 0.5), "Hidden item (name starts with a dot)")],
        [(icon(Symbols.partialFolder, .systemBlue), "Some content below is not read or is blocked"),
         (icon(Symbols.unexploredFolder, .systemOrange), "Not read yet: press ⏎ to read it"),
         (icon(Symbols.deniedFolder, .systemRed), "Blocked by macOS"),
         (icon(Symbols.deniedFolder, .systemGray), "Needs administrator")],
        [(sign("≥"), "Minimum value: some content is not counted"),
         (sign("?"), "Unknown value")],
        [(sign("↑↓"), "Move"), (sign("←→"), "Close, open"), (sign("2×click"), "Focus on a folder"),
         (sign("esc"), "Exit focus, clear the search"), (sign("⏎"), "Show in Finder"), (sign("⌘C"), "Copy the path")],
    ]
    let grid = NSGridView(views: groups.joined().map { [$0.0, NSTextField(labelWithString: $0.1)] })
    var first = 0
    for group in groups.dropLast() {
        first += group.count
        grid.row(at: first).topPadding = 10
    }
    grid.columnSpacing = 10
    grid.rowSpacing = 8
    grid.rowAlignment = .none
    grid.yPlacement = .center
    grid.column(at: 0).xPlacement = .center
    grid.translatesAutoresizingMaskIntoConstraints = false
    let view = NSBox()
    view.boxType = .custom
    view.titlePosition = .noTitle
    view.fillColor = .windowBackgroundColor
    view.borderColor = .separatorColor
    view.cornerRadius = 8
    view.contentViewMargins = .zero
    let inner = view.contentView!
    inner.addSubview(grid)
    NSLayoutConstraint.activate([
        grid.leadingAnchor.constraint(equalTo: inner.leadingAnchor, constant: 14),
        grid.trailingAnchor.constraint(equalTo: inner.trailingAnchor, constant: -14),
        grid.topAnchor.constraint(equalTo: inner.topAnchor, constant: 12),
        grid.bottomAnchor.constraint(equalTo: inner.bottomAnchor, constant: -12),
    ])
    let size = grid.fittingSize
    view.setFrameSize(NSSize(width: size.width + 30, height: size.height + 26))
    return view
}

/// Content of the popover of a range filter: "At least" and "At most". An empty field is no limit.
final class RangeEditor: NSViewController {
    enum Kind { case size, files }
    private static let units: [(String, Int64)] = [("kB", 1_000), ("MB", 1_000_000), ("GB", 1_000_000_000)]
    private let kind: Kind
    private let onApply: (Int64?, Int64?) -> Void
    private let fields = [NSTextField(), NSTextField()]
    private let unitMenus = [NSPopUpButton(), NSPopUpButton()]
    private let error = NSTextField(labelWithString: " ")
    private let start: [Int64?]

    init(_ kind: Kind, min: Int64?, max: Int64?, onApply: @escaping (Int64?, Int64?) -> Void) {
        self.kind = kind
        self.onApply = onApply
        start = [min, max]
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError() }

    /// The number and the unit that show a size: the largest unit that is not above it.
    private static func split(_ bytes: Int64) -> (String, Int) {
        let i = units.lastIndex { bytes >= $0.1 } ?? 0
        return ((Double(bytes) / Double(units[i].1)).formatted(.number.grouping(.never)), i)
    }

    /// Text of the chip. nil: no limit.
    static func title(_ kind: Kind, min: Int64?, max: Int64?) -> String? {
        func text(_ v: Int64) -> String {
            if kind == .files { return v.formatted() }
            let (number, unit) = split(v)
            return number + " " + units[unit].0
        }
        let name = kind == .size ? "Size" : "Files"
        switch (min, max) {
        case let (low?, high?): return "\(name) \(text(low)) – \(text(high))"
        case let (low?, nil): return "\(name) ≥ \(text(low))"
        case let (nil, high?): return "\(name) ≤ \(text(high))"
        default: return nil
        }
    }

    override func loadView() {
        var rows: [[NSView]] = []
        for (i, name) in ["At least", "At most"].enumerated() {
            let field = fields[i]
            field.placeholderString = "No limit"
            field.alignment = .right
            field.widthAnchor.constraint(equalToConstant: 90).isActive = true
            field.setAccessibilityLabel(name)
            var row: [NSView] = [NSTextField(labelWithString: name), field]
            if kind == .size {
                unitMenus[i].addItems(withTitles: RangeEditor.units.map { $0.0 })
                unitMenus[i].selectItem(at: 1)
                if let v = start[i] {
                    let (number, unit) = RangeEditor.split(v)
                    field.stringValue = number
                    unitMenus[i].selectItem(at: unit)
                }
                row.append(unitMenus[i])
            } else {
                if let v = start[i] { field.stringValue = String(v) }
                row.append(NSTextField(labelWithString: "files"))
            }
            rows.append(row)
        }
        let grid = NSGridView(views: rows)
        grid.rowAlignment = .firstBaseline
        grid.column(at: 0).xPlacement = .trailing
        error.font = .systemFont(ofSize: 11)
        error.textColor = .systemRed
        let button = NSButton(title: "Apply", target: self, action: #selector(apply))
        button.keyEquivalent = "\r"
        let stack = NSStackView(views: [grid, error, button])
        stack.orientation = .vertical
        stack.alignment = .trailing
        stack.edgeInsets = NSEdgeInsets(top: 14, left: 14, bottom: 14, right: 14)
        view = stack
        preferredContentSize = stack.fittingSize   // else the popover is much too tall
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        view.window?.makeFirstResponder(fields[0])
    }

    /// nil: not a number. `.some(nil)`: empty, so no limit.
    private func value(_ i: Int) -> Int64?? {
        var text = fields[i].stringValue.filter { !$0.isWhitespace }
        if text.isEmpty { return .some(nil) }
        if kind == .files {
            text.removeAll { ",.'".contains($0) }   // digit grouping
            guard let n = Int64(text), n >= 0 else { return nil }
            return n
        }
        guard let n = Double(text.replacingOccurrences(of: ",", with: ".")), n >= 0, n < 1e9 else { return nil }
        return Int64((n * Double(RangeEditor.units[unitMenus[i].indexOfSelectedItem].1)).rounded())
    }

    @objc private func apply() {
        guard let low = value(0), let high = value(1) else {
            error.stringValue = "Enter a number."
            return
        }
        if let low, let high, low > high {
            error.stringValue = "“At least” is larger than “At most”."
            return
        }
        onApply(low, high)
    }
}
