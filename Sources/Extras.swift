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

/// Content of the filter popover: all the filters together. Each change applies at once.
final class FilterPanel: NSViewController, NSTextFieldDelegate {
    private static let units: [(String, Int64)] = [("kB", 1_000), ("MB", 1_000_000), ("GB", 1_000_000_000)]
    private static let sizeShortcuts: [Int64] = [10_000_000, 100_000_000, 1_000_000_000]
    private static let filesShortcuts = [100, 1000]
    private var limits: Limits
    private var onlyFolders: Bool?
    private var caseSensitive: Bool
    private var wholeWord: Bool
    private let onChange: (Limits, Bool?, Bool, Bool) -> Void
    private let caseBox = NSButton(checkboxWithTitle: "Match case", target: nil, action: nil)
    private let wordBox = NSButton(checkboxWithTitle: "Whole word", target: nil, action: nil)
    private let kind = NSSegmentedControl(labels: ["All", "Folders", "Files"], trackingMode: .selectOne, target: nil, action: nil)
    private let sizeFields = [NSTextField(), NSTextField()]
    private let unitMenus = [NSPopUpButton(), NSPopUpButton()]
    private let filesFields = [NSTextField(), NSTextField()]
    private let emptyFolders = NSButton(checkboxWithTitle: "Empty folders only", target: nil, action: nil)
    private let error = NSTextField(labelWithString: " ")

    init(_ limits: Limits, onlyFolders: Bool?, caseSensitive: Bool, wholeWord: Bool,
         onChange: @escaping (Limits, Bool?, Bool, Bool) -> Void) {
        self.limits = limits
        self.onlyFolders = onlyFolders
        self.caseSensitive = caseSensitive
        self.wholeWord = wholeWord
        self.onChange = onChange
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError() }

    // MARK: Texts

    /// The number and the unit that show a size: the largest unit that is not above it.
    private static func split(_ bytes: Int64) -> (String, Int) {
        let i = units.lastIndex { bytes >= $0.1 } ?? 0
        return ((Double(bytes) / Double(units[i].1)).formatted(.number.grouping(.never)), i)
    }

    private static func sizeText(_ bytes: Int64) -> String {
        let (number, unit) = split(bytes)
        return number + " " + units[unit].0
    }

    private static func range(_ name: String, _ low: String?, _ high: String?) -> String? {
        switch (low, high) {
        case let (low?, high?): return "\(name) \(low) – \(high)"
        case let (low?, nil): return "\(name) ≥ \(low)"
        case let (nil, high?): return "\(name) ≤ \(high)"
        default: return nil
        }
    }

    /// Text of the chip. nil: no limit.
    static func sizeTitle(_ l: Limits) -> String? {
        range("Size", l.minSize > 0 ? sizeText(l.minSize) : nil, l.maxSize < .max ? sizeText(l.maxSize) : nil)
    }

    static func filesTitle(_ l: Limits) -> String? {
        l.emptyFolders ? "Empty folders"
            : range("Files", l.minFiles > 0 ? l.minFiles.formatted() : nil, l.maxFiles < .max ? l.maxFiles.formatted() : nil)
    }

    // MARK: Layout

    override func loadView() {
        func title(_ text: String) -> NSTextField {
            let label = NSTextField(labelWithString: text)
            label.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .semibold)
            return label
        }
        func field(_ f: NSTextField, _ name: String) {
            f.placeholderString = "No limit"
            f.alignment = .right
            f.delegate = self
            f.widthAnchor.constraint(equalToConstant: 84).isActive = true
            f.setAccessibilityLabel(name)
        }
        func shortcuts(_ titles: [String], _ action: Selector) -> NSStackView {
            let buttons = titles.enumerated().map { i, text in
                let b = NSButton(title: text, target: self, action: action)
                b.controlSize = .small
                b.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
                b.tag = i
                return b
            }
            let row = NSStackView(views: buttons)
            row.spacing = 6
            return row
        }
        func line(_ views: [NSView]) -> NSStackView {
            let row = NSStackView(views: views)
            row.spacing = 6
            row.alignment = .firstBaseline
            return row
        }

        kind.target = self
        kind.action = #selector(kindChanged)
        kind.setAccessibilityLabel("Type")
        for i in 0..<2 {
            field(sizeFields[i], ["Size from", "Size to"][i])
            field(filesFields[i], ["Number of files from", "Number of files to"][i])
            unitMenus[i].addItems(withTitles: FilterPanel.units.map { $0.0 })
            unitMenus[i].target = self
            unitMenus[i].action = #selector(typed)
            unitMenus[i].setAccessibilityLabel(["Unit of size from", "Unit of size to"][i])
        }
        caseBox.toolTip = "Off: capital and small letters are the same"
        wordBox.toolTip = "A word ends at a space, dot, dash or underscore"
        for box in [caseBox, wordBox] {
            box.target = self
            box.action = #selector(nameChanged)
        }
        emptyFolders.target = self
        emptyFolders.action = #selector(emptyChanged)
        error.font = .systemFont(ofSize: 11)
        error.textColor = .systemRed
        let clear = NSButton(title: "Clear all", target: self, action: #selector(clearAll))

        let sizes = NSGridView(views: [[NSTextField(labelWithString: "from"), sizeFields[0], unitMenus[0]],
                                       [NSTextField(labelWithString: "to"), sizeFields[1], unitMenus[1]]])
        sizes.rowAlignment = .firstBaseline
        sizes.setContentHuggingPriority(.required, for: .horizontal)   // else the columns spread to the widest line
        sizes.column(at: 0).xPlacement = .trailing
        let files = line([NSTextField(labelWithString: "from"), filesFields[0], NSTextField(labelWithString: "to"), filesFields[1]])

        let stack = NSStackView(views: [
            title("Name"), line([caseBox, wordBox]),
            title("Type"), kind,
            title("Size"), sizes, shortcuts(FilterPanel.sizeShortcuts.map { "> " + FilterPanel.sizeText($0) }, #selector(sizeShortcut(_:))),
            title("Number of files"), files, shortcuts(FilterPanel.filesShortcuts.map { "> " + $0.formatted() }, #selector(filesShortcut(_:))),
            emptyFolders, error, clear,
        ])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        for v in [stack.views[1], kind, stack.views[6]] as [NSView] { stack.setCustomSpacing(18, after: v) }
        // Margins as constraints: the insets of a stack view do not hold the widest line off the edge.
        stack.translatesAutoresizingMaskIntoConstraints = false
        let content = NSView()
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -16),
            stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 14),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -14),
            stack.widthAnchor.constraint(greaterThanOrEqualTo: files.widthAnchor),
        ])
        view = content
        show()
        preferredContentSize = content.fittingSize   // else the popover is much too tall
    }

    /// Put the current filters in the controls.
    private func show() {
        caseBox.state = caseSensitive ? .on : .off
        wordBox.state = wholeWord ? .on : .off
        kind.selectedSegment = onlyFolders == nil ? 0 : onlyFolders == true ? 1 : 2
        for (i, bytes) in [limits.minSize > 0 ? limits.minSize : nil, limits.maxSize < .max ? limits.maxSize : nil].enumerated() {
            let (number, unit) = bytes.map(FilterPanel.split) ?? ("", 1)
            sizeFields[i].stringValue = number
            unitMenus[i].selectItem(at: unit)
        }
        filesFields[0].stringValue = limits.minFiles > 0 ? String(limits.minFiles) : ""
        filesFields[1].stringValue = limits.maxFiles < .max ? String(limits.maxFiles) : ""
        emptyFolders.state = limits.emptyFolders ? .on : .off
        filesFields.forEach { $0.isEnabled = !limits.emptyFolders }
        error.stringValue = " "
    }

    // MARK: Changes

    private func changed() { onChange(limits, onlyFolders, caseSensitive, wholeWord) }

    @objc private func nameChanged() {
        caseSensitive = caseBox.state == .on
        wholeWord = wordBox.state == .on
        changed()
    }

    @objc private func kindChanged() {
        onlyFolders = kind.selectedSegment == 0 ? nil : kind.selectedSegment == 1
        changed()
    }

    @objc private func emptyChanged() {
        limits.emptyFolders = emptyFolders.state == .on
        if limits.emptyFolders { limits.minFiles = 0; limits.maxFiles = .max }
        show()
        changed()
    }

    @objc private func sizeShortcut(_ sender: NSButton) {
        limits.minSize = FilterPanel.sizeShortcuts[sender.tag]
        limits.maxSize = .max
        show()
        changed()
    }

    @objc private func filesShortcut(_ sender: NSButton) {
        limits.minFiles = FilterPanel.filesShortcuts[sender.tag] + 1   // "> 100": 101 or more
        limits.maxFiles = .max
        limits.emptyFolders = false
        show()
        changed()
    }

    @objc private func clearAll() {
        limits = Limits()
        onlyFolders = nil
        caseSensitive = false
        wholeWord = false
        show()
        changed()
    }

    func controlTextDidChange(_ obj: Notification) { typed() }

    /// Read the fields. While a value is wrong, the filters stay as they were.
    @objc private func typed() {
        func number(_ field: NSTextField, unit: Int64?) -> Int64?? {
            var text = field.stringValue.filter { !$0.isWhitespace }
            if text.isEmpty { return .some(nil) }
            guard let unit else {
                text.removeAll { ",.'".contains($0) }   // digit grouping
                guard let n = Int64(text), n >= 0 else { return nil }
                return n
            }
            guard let n = Double(text.replacingOccurrences(of: ",", with: ".")), n >= 0, n < 1e9 else { return nil }
            return Int64((n * Double(unit)).rounded())
        }
        let size = unitMenus.map { FilterPanel.units[$0.indexOfSelectedItem].1 }
        guard let minSize = number(sizeFields[0], unit: size[0]), let maxSize = number(sizeFields[1], unit: size[1]),
              let minFiles = number(filesFields[0], unit: nil), let maxFiles = number(filesFields[1], unit: nil) else {
            error.stringValue = "Enter a number."
            return
        }
        if let a = minSize, let b = maxSize, a > b { error.stringValue = "Size: “from” is larger than “to”."; return }
        if let a = minFiles, let b = maxFiles, a > b { error.stringValue = "Files: “from” is larger than “to”."; return }
        error.stringValue = " "
        var new = limits
        new.minSize = minSize ?? 0
        new.maxSize = maxSize ?? .max
        new.minFiles = minFiles.map { Int($0) } ?? 0
        new.maxFiles = maxFiles.map { Int($0) } ?? .max
        guard new != limits else { return }
        limits = new
        changed()
    }
}
