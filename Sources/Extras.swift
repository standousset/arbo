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

/// A clip view that keeps its content at the top.
private final class TopClipView: NSClipView {
    override var isFlipped: Bool { true }
}

/// The scroll view of the legend. Each time the legend opens, it starts at the top and shows its scroller.
private final class LegendScrollView: NSScrollView {
    override func viewDidUnhide() {
        super.viewDidUnhide()
        scrollerStyle = .overlay   // the system can reset it; a classic scroller would take width from the text
        DispatchQueue.main.async {   // after the layout, which gives the height
            self.contentView.scroll(to: .zero)
            self.reflectScrolledClipView(self.contentView)
            self.flashScrollers()   // shows that a low window hides some rows
        }
    }
}

/// Opacity of the icon of a hidden item, in the tree and in the legend.
let hiddenIconAlpha: CGFloat = 0.7

/// The meaning of the icons and signs of the tree. One column, which scrolls in a low window.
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
    /// A name, and below it a longer explanation in small grey text.
    func entry(_ name: String, _ subtitle: String?) -> NSView {
        let title = NSTextField(labelWithString: name)
        guard let subtitle else { return title }
        let detail = NSTextField(wrappingLabelWithString: subtitle)
        detail.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        detail.textColor = .secondaryLabelColor
        detail.isSelectable = false
        detail.preferredMaxLayoutWidth = 260
        let stack = NSStackView(views: [title, detail])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 2
        return stack
    }
    // Icons: hidden items, then the reading status from partial to blocked. The disk, folder and file icons
    // need no words.
    let sections: [(title: String, groups: [[(NSView, String, String?)]])] = [
        ("Icons",
         [[(icon(Symbols.hiddenFolder, .systemBlue, alpha: hiddenIconAlpha), "Hidden folder (name starts with “.”)", nil),
           (icon(Symbols.hiddenFile, .secondaryLabelColor, alpha: hiddenIconAlpha), "Hidden file", nil)],
          [(icon(Symbols.partialFolder, .systemBlue), "Partly read", nil),
           (icon(Symbols.unexploredFolder, .systemOrange), "Not read yet", nil),
           (icon(Symbols.deniedFolder, .systemRed), "Blocked by macOS",
            "Privacy protection. Full Disk Access, in System Settings, opens most of these folders. Some system folders stay closed."),
           (icon(Symbols.deniedFolder, .systemGray), "No permission",
            "File permissions, often only “root” can read. Full Disk Access or an administrator account do not change this.")]]),
        ("Signs",
         [[(sign("≥"), "Minimum value, partial count", nil), (sign("?"), "Unknown value", nil)]]),
        ("Keys",
         [[(sign("↑↓"), "Move", nil), (sign("←→"), "Close, open", nil), (sign("2×click"), "Focus on a folder", nil),
           (sign("esc"), "Exit focus, clear the search", nil), (sign("⏎"), "Read the folder, or show in Finder", nil),
           (sign("⌘C"), "Copy the path", nil)]]),
    ]
    let grid = NSGridView()
    for section in sections {
        let title = NSTextField(labelWithString: section.title)
        title.font = .boldSystemFont(ofSize: NSFont.smallSystemFontSize)
        title.textColor = .secondaryLabelColor
        let header = grid.addRow(with: [title, NSGridCell.emptyContentView])
        header.mergeCells(in: NSRange(location: 0, length: 2))
        header.cell(at: 0).xPlacement = .leading
        if grid.numberOfRows > 1 { header.topPadding = 8 }
        for (n, group) in section.groups.enumerated() {
            for (i, item) in group.enumerated() {
                let row = grid.addRow(with: [item.0, entry(item.1, item.2)])
                if item.2 != nil { row.yPlacement = .top }   // the icon stays next to the name
                if n > 0 && i == 0 { row.topPadding = 6 }
            }
        }
    }
    grid.columnSpacing = 10
    grid.rowSpacing = 8
    grid.rowAlignment = .none
    grid.yPlacement = .center
    grid.column(at: 0).xPlacement = .center
    let size = grid.fittingSize
    grid.frame = NSRect(origin: .zero, size: size)
    let scroll = LegendScrollView()
    scroll.contentView = TopClipView()   // a low window shows the start of the list
    scroll.drawsBackground = false
    scroll.hasVerticalScroller = true
    scroll.autohidesScrollers = true
    scroll.documentView = grid
    scroll.translatesAutoresizingMaskIntoConstraints = false
    let view = NSBox()
    view.boxType = .custom
    view.titlePosition = .noTitle
    view.fillColor = .windowBackgroundColor
    view.borderColor = .separatorColor
    view.cornerRadius = 8
    view.contentViewMargins = .zero
    let inner = view.contentView!
    inner.addSubview(scroll)
    // The full height where the window allows it: the constraints of the caller can reduce it.
    let height = scroll.heightAnchor.constraint(equalToConstant: size.height)
    height.priority = .defaultLow
    NSLayoutConstraint.activate([
        scroll.leadingAnchor.constraint(equalTo: inner.leadingAnchor, constant: 14),
        scroll.trailingAnchor.constraint(equalTo: inner.trailingAnchor, constant: -14),
        scroll.topAnchor.constraint(equalTo: inner.topAnchor, constant: 12),
        scroll.bottomAnchor.constraint(equalTo: inner.bottomAnchor, constant: -12),
        scroll.widthAnchor.constraint(equalToConstant: size.width),
        height,
    ])
    return view
}

/// Content of the filter popover: all the filters together. Each change applies at once.
final class FilterPanel: NSViewController, NSTextFieldDelegate {
    /// A typed unit is "MB" or "M", in any case. No unit means megabytes.
    private static let units: [(String, Int64)] = [("B", 1), ("kB", 1_000), ("MB", 1_000_000),
                                                   ("GB", 1_000_000_000), ("TB", 1_000_000_000_000)]
    private var limits: Limits
    private var onlyFolders: Bool?
    private var caseSensitive: Bool
    private var wholeWord: Bool
    private let onChange: (Limits, Bool?, Bool, Bool) -> Void
    private let caseBox = NSButton(checkboxWithTitle: "Match case", target: nil, action: nil)
    private let wordBox = NSButton(checkboxWithTitle: "Whole word", target: nil, action: nil)
    private let kind = NSSegmentedControl(labels: ["All", "Folders", "Files"], trackingMode: .selectOne, target: nil, action: nil)
    private let sizeFields = [NSTextField(), NSTextField()]
    private let filesFields = [NSTextField(), NSTextField()]
    private let emptyFolders = NSButton(checkboxWithTitle: "Empty folders only", target: nil, action: nil)
    private let error = NSTextField(labelWithString: "")
    private let hiddenBox = NSButton(checkboxWithTitle: "Hidden files", target: nil, action: nil)
    /// Not part of `onChange`: the choice is saved, and it also applies without a search.
    var onShowHidden: ((Bool) -> Void)?
    private let count = NSTextField(labelWithString: " ")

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

    /// The size in the largest unit that is not above it.
    static func sizeText(_ bytes: Int64) -> String {
        let (unit, factor) = units.last { bytes >= $0.1 } ?? units[2]
        return (Double(bytes) / Double(factor)).formatted(.number.grouping(.never)) + " " + unit
    }

    /// Digits in groups of three, such as "1,000,000". `marks`: the characters between the groups.
    private static func isGrouped(_ text: Substring, _ marks: String) -> Bool {
        let groups = text.split(omittingEmptySubsequences: false) { marks.contains($0) }
        return groups.count > 1 && (1...3).contains(groups[0].count) && groups[0].first != "0"
            && groups.dropFirst().allSatisfy { $0.count == 3 } && groups.allSatisfy { $0.allSatisfy(\.isNumber) }
    }

    /// A number of files: "1000" or "1,000". nil: not a whole number ("1.5").
    static func wholeNumber(_ text: String) -> Int? {
        let text = text.filter { !$0.isWhitespace }
        if !text.isEmpty && text.allSatisfy(\.isNumber) { return Int(text) }
        return isGrouped(text[...], ",.'’") ? Int(text.filter(\.isNumber)) : nil
    }

    /// "500 MB", "2g", "1,5 GB". nil: not a size.
    /// A comma and a dot are both decimal marks, but the one that is not `decimal` (the mark of the
    /// user's region) separates thousands when three digits follow it: "1,000 MB" in English.
    static func bytes(_ text: String, decimal: String = Locale.current.decimalSeparator ?? ".") -> Int64? {
        let text = text.filter { !$0.isWhitespace }.lowercased()
        var digits = String(text.prefix { $0.isNumber || ".,'’".contains($0) })
        let suffix = String(text.dropFirst(digits.count))
        let unit = suffix.isEmpty ? units[2] : units.first { [$0.0.lowercased(), String($0.0.lowercased().prefix(1))].contains(suffix) }
        let thousands = decimal == "," ? "." : ","
        let whole = digits.prefix { String($0) != decimal }
        // "1.500" in French, "1,500" in English: 1.5 or 1500? Refused. "1,000" is a plain thousand.
        if whole == digits[...], whole.filter({ String($0) == thousands }).count == 1,
           isGrouped(whole, thousands), !whole.hasSuffix("000") { return nil }
        if isGrouped(whole, thousands + "'’") {
            digits = whole.filter(\.isNumber) + digits.dropFirst(whole.count)
        }
        digits = digits.replacingOccurrences(of: ",", with: ".")
        guard let unit, let n = Double(digits), n * Double(unit.1) < 1e18 else { return nil }
        return Int64((n * Double(unit.1)).rounded())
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
            : range("Files", l.minFiles > 0 ? l.minFiles.grouped : nil, l.maxFiles < .max ? l.maxFiles.grouped : nil)
    }

    // MARK: Layout

    override func loadView() {
        func caption(_ text: String) -> NSTextField {
            let label = NSTextField(labelWithString: text)
            label.textColor = .secondaryLabelColor
            return label
        }
        func line(_ views: [NSView]) -> NSStackView {
            let row = NSStackView(views: views)
            row.spacing = 6
            row.alignment = .firstBaseline
            return row
        }
        func range(_ fields: [NSTextField], _ name: String) -> NSStackView {
            for (i, f) in fields.enumerated() {
                f.placeholderString = ["min", "max"][i]
                f.alignment = .right
                f.delegate = self
                f.widthAnchor.constraint(equalToConstant: 84).isActive = true
                f.setAccessibilityLabel(name + [" minimum", " maximum"][i])
            }
            return line([fields[0], caption("–"), fields[1]])
        }

        kind.target = self
        kind.action = #selector(kindChanged)
        kind.setAccessibilityLabel("Type")
        sizeFields.forEach { $0.toolTip = "For example 500 MB or 2 GB. A number alone is in MB." }
        caseBox.toolTip = "Off: capital and small letters are the same"
        wordBox.toolTip = "A word ends at a space, dot, dash or underscore"
        for box in [caseBox, wordBox] {
            box.target = self
            box.action = #selector(nameChanged)
        }
        hiddenBox.toolTip = "Files and folders whose name starts with a dot (⇧⌘.)"
        hiddenBox.target = self
        hiddenBox.action = #selector(hiddenChanged)
        emptyFolders.target = self
        emptyFolders.action = #selector(emptyChanged)
        error.font = .systemFont(ofSize: 11)
        error.textColor = .systemRed
        error.isHidden = true
        count.textColor = .secondaryLabelColor
        let clear = NSButton(title: "Clear all", target: self, action: #selector(clearAll))
        clear.isBordered = false
        clear.contentTintColor = .controlAccentColor

        let grid = NSGridView(views: [
            [caption("Name"), line([caseBox, wordBox])],
            [caption("Type"), kind],
            [caption("Show"), hiddenBox],
            [caption("Size"), range(sizeFields, "Size")],
            [caption("Files"), range(filesFields, "Number of files")],
            [NSGridCell.emptyContentView, emptyFolders],
        ])
        grid.rowAlignment = .firstBaseline
        grid.rowSpacing = 10
        grid.columnSpacing = 10
        grid.setContentHuggingPriority(.required, for: .horizontal)

        let separator = NSBox()
        separator.boxType = .separator
        let footer = NSStackView()
        footer.addView(count, in: .leading)
        footer.addView(clear, in: .trailing)

        let stack = NSStackView(views: [grid, error, separator, footer])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        // Margins as constraints: the insets of a stack view do not hold the widest line off the edge.
        stack.translatesAutoresizingMaskIntoConstraints = false
        let content = NSView()
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -16),
            stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 14),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -12),
            stack.widthAnchor.constraint(equalTo: grid.widthAnchor),
            separator.widthAnchor.constraint(equalTo: grid.widthAnchor),
            footer.widthAnchor.constraint(equalTo: grid.widthAnchor),
        ])
        view = content
        show()
        preferredContentSize = content.fittingSize   // else the popover is much too tall
    }

    /// The number of results of the current search. nil: no search.
    func showCount(_ total: Int?) {
        count.stringValue = total.map { "\($0.grouped) " + ($0 == 1 ? "match" : "matches") } ?? " "
    }

    func setShowHidden(_ on: Bool) { hiddenBox.state = on ? .on : .off }

    @objc private func hiddenChanged() { onShowHidden?(hiddenBox.state == .on) }

    private func showError(_ text: String?) {
        error.stringValue = text ?? ""
        guard error.isHidden != (text == nil) else { return }
        error.isHidden = text == nil
        preferredContentSize = view.fittingSize
    }

    /// Put the current filters in the controls.
    private func show() {
        caseBox.state = caseSensitive ? .on : .off
        wordBox.state = wholeWord ? .on : .off
        kind.selectedSegment = onlyFolders == nil ? 0 : onlyFolders == true ? 1 : 2
        sizeFields[0].stringValue = limits.minSize > 0 ? FilterPanel.sizeText(limits.minSize) : ""
        sizeFields[1].stringValue = limits.maxSize < .max ? FilterPanel.sizeText(limits.maxSize) : ""
        filesFields[0].stringValue = limits.minFiles > 0 ? String(limits.minFiles) : ""
        filesFields[1].stringValue = limits.maxFiles < .max ? String(limits.maxFiles) : ""
        emptyFolders.state = limits.emptyFolders ? .on : .off
        filesFields.forEach { $0.isEnabled = !limits.emptyFolders }
        showError(nil)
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

    @objc private func clearAll() {
        limits = Limits()
        onlyFolders = nil
        caseSensitive = false
        wholeWord = false
        show()
        changed()
        setShowHidden(true)
        hiddenChanged()
    }

    func controlTextDidChange(_ obj: Notification) { typed() }

    /// Read the fields. While a value is wrong, the filters stay as they were.
    @objc private func typed() {
        func read<T>(_ field: NSTextField, _ parse: (String) -> T?) -> T?? {
            let text = field.stringValue.filter { !$0.isWhitespace }
            if text.isEmpty { return .some(nil) }
            return parse(text).map { .some($0) }
        }
        guard let minSize = read(sizeFields[0], { FilterPanel.bytes($0) }), let maxSize = read(sizeFields[1], { FilterPanel.bytes($0) }) else {
            return showError("Size: enter a value such as 500 MB.")
        }
        guard let minFiles = read(filesFields[0], FilterPanel.wholeNumber), let maxFiles = read(filesFields[1], FilterPanel.wholeNumber) else {
            return showError("Files: enter a number.")
        }
        if let a = minSize, let b = maxSize, a > b { return showError("Size: min is larger than max.") }
        if let a = minFiles, let b = maxFiles, a > b { return showError("Files: min is larger than max.") }
        showError(nil)
        var new = limits
        new.minSize = minSize ?? 0
        new.maxSize = maxSize ?? .max
        new.minFiles = minFiles ?? 0
        new.maxFiles = maxFiles ?? .max
        guard new != limits else { return }
        limits = new
        changed()
    }
}

/// True in the App Store test build (`./build.sh --sandbox`).
let isSandboxed = ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"] != nil

/// The real home folder. In the sandbox, `NSHomeDirectory()` is the private folder of the app.
let userHome: String = {
    guard isSandboxed, let user = getpwuid(getuid()) else { return NSHomeDirectory() }
    return String(cString: user.pointee.pw_dir)
}()

/// The scan reads the real home folder: the access must include it.
private func includesHome(_ url: URL) -> Bool {
    let path = url.resolvingSymlinksInPath().path   // "/Volumes/Macintosh HD" is a link to "/"
    return path == "/" || (userHome + "/").hasPrefix(path + "/")
}

/// In the sandbox the user must select what the app can read. The choice is kept as a bookmark.
/// Returns false when the user cancels.
func grantAccess() -> Bool {
    guard isSandboxed else { return true }
    let key = "access"
    var stale = false
    if let data = UserDefaults.standard.data(forKey: key),
       let url = try? URL(resolvingBookmarkData: data, options: .withSecurityScope, bookmarkDataIsStale: &stale),
       !stale, includesHome(url), url.startAccessingSecurityScopedResource() {
        return true
    }
    let panel = NSOpenPanel()
    panel.canChooseFiles = false
    panel.canChooseDirectories = true
    panel.directoryURL = URL(fileURLWithPath: "/")
    panel.message = "Arbo reads file names and sizes only. Click “Give Access” to let it explore the whole disk."
    panel.prompt = "Give Access"
    NSApp.activate(ignoringOtherApps: true)
    while true {
        guard panel.runModal() == .OK, let url = panel.url else { return false }
        if includesHome(url) {
            // The panel already gives access for this launch. The bookmark gives it for the next ones.
            do {
                let data = try url.bookmarkData(options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess])
                UserDefaults.standard.set(data, forKey: key)
            } catch { NSLog("ls: access not saved: %@", "\(error)") }
            return true
        }
        panel.message = "This folder is too small: Arbo must also read your home folder. Select the disk, then click “Give Access”."
        panel.directoryURL = URL(fileURLWithPath: "/")
    }
}

/// The first page: the user chooses what the scan reads, in addition to home.
final class ScanChoiceView: NSView {
    /// Folders of home that wait by default. One line can stand for more than one folder.
    private static let choices: [(title: String, note: String, folders: [String])] = [
        ("Desktop", "macOS asks for permission", ["Desktop"]),
        ("Documents", "macOS asks for permission", ["Documents"]),
        ("Downloads", "macOS asks for permission", ["Downloads"]),
        ("Pictures, Music, TV", "macOS asks for permission", ["Pictures", "Music", "Movies/TV"]),
        ("Library", "Large, slower", ["Library"]),
    ]
    /// All the folders that a line of this page can add.
    static let folders = Set(choices.flatMap { $0.folders })

    private var boxes: [NSButton] = []
    private let disk = NSButton(checkboxWithTitle: "Whole disk", target: nil, action: nil)
    private let onStart: (Set<String>, Bool) -> Void
    private let onCancel: (() -> Void)?

    /// `selected`: folders (paths from home) checked at the start. `onCancel`: nil on the first page.
    init(selected: Set<String>, onStart: @escaping (Set<String>, Bool) -> Void, onCancel: (() -> Void)?) {
        self.onStart = onStart
        self.onCancel = onCancel
        super.init(frame: .zero)

        func note(_ text: String) -> NSTextField {
            let label = NSTextField(labelWithString: text)
            label.font = .systemFont(ofSize: 11)
            label.textColor = .secondaryLabelColor
            return label
        }
        /// A line of the tree: `level` folders deep.
        func line(_ box: NSButton, _ level: Int) -> NSView {
            let row = NSStackView(views: [box])
            row.edgeInsets.left = CGFloat(level) * 22
            return row
        }
        let home = NSButton(checkboxWithTitle: "Home folder", target: nil, action: nil)
        home.state = .on
        home.isEnabled = false
        // The disk contains home, and home contains the other folders.
        var rows: [[NSView]] = [[line(disk, 0), note("Slowest. This time only")],
                                [line(home, 1), note("Always read")]]
        for choice in ScanChoiceView.choices {
            let box = NSButton(checkboxWithTitle: choice.title, target: nil, action: nil)
            box.state = choice.folders.contains(where: selected.contains) ? .on : .off
            boxes.append(box)
            rows.append([line(box, 2), note(choice.note)])
        }
        let grid = NSGridView(views: rows)
        grid.rowSpacing = 10
        grid.columnSpacing = 16
        grid.yPlacement = .center

        let title = NSTextField(labelWithString: "What should Arbo read?")
        title.font = .systemFont(ofSize: 17, weight: .semibold)
        let start = NSButton(title: "Start Scan", target: self, action: #selector(startScan))
        start.keyEquivalent = "\r"
        var buttons: [NSView] = [start]
        if onCancel != nil {
            let cancel = NSButton(title: "Cancel", target: self, action: #selector(cancelChoice))
            cancel.keyEquivalent = "\u{1b}"
            buttons.insert(cancel, at: 0)
        }
        let block = NSStackView(views: [title, grid, NSStackView(views: buttons),
                                        note("You can read the other folders later, one at a time.")])
        block.orientation = .vertical
        block.alignment = .centerX
        block.spacing = 18
        block.translatesAutoresizingMaskIntoConstraints = false
        addSubview(block)
        NSLayoutConstraint.activate([
            block.centerXAnchor.constraint(equalTo: centerXAnchor),
            block.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }
    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {   // hides the tree below
        NSColor.windowBackgroundColor.setFill()
        dirtyRect.fill()
    }

    @objc private func startScan() {
        let folders = zip(ScanChoiceView.choices, boxes).filter { $0.1.state == .on }.flatMap { $0.0.folders }
        onStart(Set(folders), disk.state == .on)
    }

    @objc private func cancelChoice() { onCancel?() }
}
