import AppKit

/// Size of the text in the tree. Icons, indentation and line height follow it.
enum TextSize {
    static let normal: CGFloat = 13
    static let range: ClosedRange<CGFloat> = 11...19
    static var points: CGFloat = {
        let saved = CGFloat(UserDefaults.standard.double(forKey: "textSize"))
        return range.contains(saved) ? saved : normal
    }()
    static var scale: CGFloat { points / normal }
}

extension Int {
    /// Number with a full space between digit groups. The system uses a narrow one in some languages (French).
    var grouped: String { formatted().replacingOccurrences(of: "\u{202F}", with: "\u{00A0}") }
}

private var indentStep: CGFloat { (16 * TextSize.scale).rounded() }

/// A letter "A" as a button image.
private func letterImage(_ points: CGFloat) -> NSImage {
    let text = NSAttributedString(string: "A", attributes: [.font: NSFont.systemFont(ofSize: points)])
    let size = text.size()
    let image = NSImage(size: NSSize(width: ceil(size.width), height: ceil(size.height)), flipped: false) { _ in
        text.draw(at: .zero)
        return true
    }
    image.isTemplate = true
    return image
}

enum Symbols {
    static func make(_ name: String, size: CGFloat, weight: NSFont.Weight = .regular) -> NSImage? {
        NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: size, weight: weight))
    }
    static let chevronRight = make("chevron.right", size: 9, weight: .bold)
    static let chevronDown = make("chevron.down", size: 9, weight: .bold)
    static let folder = make("folder.fill", size: 13)
    static let hiddenFolder = make("folder", size: 13)
    static let file = make("document.fill", size: 13)
    static let hiddenFile = make("document", size: 13)
    static let deniedFolder = make("hand.raised.fill", size: 13)
    static let unexploredFolder = make("questionmark.folder.fill", size: 13)
    static let collapse = make("rectangle.compress.vertical", size: 12, weight: .medium)
    static let removeFilter = make("xmark.circle.fill", size: 12)
    static let noMatch = make("magnifyingglass", size: 40, weight: .light)
    // Orange badge on a blue folder
    static let partialDisk = badged("externaldrive.fill.badge.questionmark")   // no internal drive has this badge
    static let partialFolder = badged("folder.fill.badge.questionmark")
    static let partialHiddenFolder = badged("folder.badge.questionmark")
    static func badged(_ name: String) -> NSImage? {
        make(name, size: 13)?.withSymbolConfiguration(.init(paletteColors: [.systemOrange, .systemBlue]))
    }
    static let lock = make("lock.fill", size: 12)
    static let deniedSmall = make("hand.raised.fill", size: 9, weight: .semibold)
    static let scanAll = make("arrow.down.circle", size: 12, weight: .medium)
    static let stop = make("stop.circle", size: 12, weight: .medium)
    static let refresh = make("arrow.clockwise", size: 12, weight: .medium)
    static let disk = make("internaldrive.fill", size: 13)
}

final class Cell: NSTableCellView {
    let chevron = NSImageView()
    let icon = NSImageView()
    let spinner = NSProgressIndicator()   // takes the place of the icon while the folder is read
    let label = NSTextField(labelWithString: "")
    var depth = 0 { didSet { needsLayout = true } }

    override init(frame: NSRect) {
        super.init(frame: frame)
        chevron.contentTintColor = .secondaryLabelColor
        label.font = .systemFont(ofSize: 13)
        label.lineBreakMode = .byTruncatingMiddle
        addSubview(chevron)
        addSubview(icon)
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        addSubview(spinner)
        addSubview(label)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        let k = TextSize.scale
        let x = 6 + CGFloat(depth) * indentStep
        let line = ceil(label.intrinsicContentSize.height)
        chevron.frame = NSRect(x: x, y: (bounds.height - 12 * k) / 2, width: 12 * k, height: 12 * k)
        icon.frame = NSRect(x: x + 16 * k, y: (bounds.height - 16 * k) / 2, width: 16 * k, height: 16 * k)
        spinner.frame = icon.frame
        label.frame = NSRect(x: x + 38 * k, y: (bounds.height - line) / 2, width: max(0, bounds.width - x - 38 * k), height: line)
    }
}

/// Cell of the "Number of files" and "Size" columns.
final class CountCell: NSTableCellView {
    let chevron = NSImageView()
    let total = NSTextField(labelWithString: "")
    var depth = 0 { didSet { needsLayout = true } }

    override init(frame: NSRect) {
        super.init(frame: frame)
        total.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        total.textColor = .secondaryLabelColor
        chevron.contentTintColor = .secondaryLabelColor
        addSubview(chevron)
        addSubview(total)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        // Same indentation as the name. In a narrow column, deep numbers stop at the right edge.
        let width = ceil(total.intrinsicContentSize.width)
        let k = TextSize.scale
        let line = ceil(total.intrinsicContentSize.height)
        let x = max(0, min(6 + CGFloat(depth) * indentStep, bounds.width - width - 20 * k))
        chevron.frame = NSRect(x: x, y: (bounds.height - 12 * k) / 2, width: 12 * k, height: 12 * k)
        total.frame = NSRect(x: x + 16 * k, y: (bounds.height - line) / 2, width: max(0, bounds.width - x - 16 * k), height: line)
    }
}

/// The selected line takes the color of its folder status. Without keyboard focus it stays gray.
final class StatusRowView: NSTableRowView {
    var accent = NSColor.selectedContentBackgroundColor

    override func drawSelection(in dirtyRect: NSRect) {
        guard isEmphasized else { return super.drawSelection(in: dirtyRect) }
        accent.setFill()
        bounds.fill()
    }
}

final class TreeTable: NSTableView {
    var onArrow: ((Int) -> Bool)?
    var onReturn: (() -> Void)?
    var onMove: ((Int) -> Bool)?
    var onReload: (() -> Void)?
    var onEscape: (() -> Void)?
    var onScrollToRow: ((Int) -> Void)?

    override func reloadData() {
        super.reloadData()
        onReload?()
    }

    override func scrollRowToVisible(_ row: Int) {
        super.scrollRowToVisible(row)
        onScrollToRow?(row)
    }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 125: if onMove?(1) == true { return }     // down
        case 126: if onMove?(-1) == true { return }    // up
        case 123: if onArrow?(-1) == true { return }   // left
        case 124: if onArrow?(1) == true { return }    // right
        case 36: onReturn?(); return                   // return
        case 53: onEscape?(); return                   // escape
        default: break
        }
        super.keyDown(with: event)
    }
}

/// The filter field. The match count is at its right end: the typed text stops before it.
final class FilterField: NSSearchField {
    static let countWidth: CGFloat = 150

    override var searchTextBounds: NSRect {
        var rect = super.searchTextBounds
        rect.size.width -= Self.countWidth
        return rect
    }
}

/// A small rounded label. It is a button so that the blocked-folder pills can be clicked.
final class PillButton: NSButton {
    var fill: NSColor = .quaternaryLabelColor { didSet { needsDisplay = true } }
    var passthrough = false   // true: mouse clicks go to the view below (used inside table rows)
    // Read-only status: plain text, no capsule. A capsule always means "you can click this".
    enum Status { case dot, detail, plain }   // dot: colored dot before the text. detail: "·" before the text. plain: text only.
    var status: Status?

    override var intrinsicContentSize: NSSize {
        NSSize(width: super.intrinsicContentSize.width + (status == nil ? 16 : 0), height: 20)
    }

    override func hitTest(_ point: NSPoint) -> NSView? { passthrough ? nil : super.hitTest(point) }

    /// `text` nil hides the pill. `color` nil gives the quiet gray style.
    func set(_ text: String?, _ color: NSColor?, symbol: NSImage? = nil, tint: NSColor = .white) {
        isHidden = text == nil
        image = symbol
        imagePosition = symbol == nil ? .noImage : .imageLeading
        imageHugsTitle = true
        contentTintColor = tint
        fill = color?.withAlphaComponent(0.9) ?? NSColor.quaternaryLabelColor
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        style.lineBreakMode = .byTruncatingMiddle
        let font = NSFont.systemFont(ofSize: 11, weight: .medium)
        let title = NSMutableAttributedString(string: text ?? "", attributes: [
            .font: font,
            .foregroundColor: color == nil || status != nil ? NSColor.secondaryLabelColor : NSColor.white,
            .paragraphStyle: style,
        ])
        if let status, status != .plain {
            let mark = status == .dot ? (text == "" ? "●" : "● ") : "· "
            let markColor = status == .dot ? color ?? .secondaryLabelColor : .tertiaryLabelColor
            title.insert(NSAttributedString(string: mark, attributes: [
                .font: font, .foregroundColor: markColor, .paragraphStyle: style,
            ]), at: 0)
        }
        attributedTitle = title
        setAccessibilityLabel(status == .dot && text == "" ? "Ready" : nil)   // the green dot has no word
        invalidateIntrinsicContentSize()
    }

    override func draw(_ dirtyRect: NSRect) {
        if status == nil {
            fill.setFill()
            NSBezierPath(roundedRect: bounds, xRadius: bounds.height / 2, yRadius: bounds.height / 2).fill()
        }
        super.draw(dirtyRect)
    }
}

/// Tinted strip behind the path of the focused folder: it shows that the tree is a part of the disk.
final class CrumbsBar: NSStackView {
    override func draw(_ dirtyRect: NSRect) {
        NSColor.systemPurple.withAlphaComponent(0.16).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 7, yRadius: 7).fill()
    }
}

/// One part of the path line. The background under the pointer shows that it can be clicked.
final class CrumbButton: NSButton {
    var current = false   // the focused folder: always filled, no click
    private var hover = false { didSet { needsDisplay = true } }

    override var intrinsicContentSize: NSSize {
        NSSize(width: super.intrinsicContentSize.width + 14, height: 20)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInActiveApp], owner: self))
    }

    override func mouseEntered(with event: NSEvent) { hover = true }
    override func mouseExited(with event: NSEvent) { hover = false }

    override func draw(_ dirtyRect: NSRect) {
        if current || hover {
            (current ? NSColor.systemPurple.withAlphaComponent(0.35) : NSColor.labelColor.withAlphaComponent(0.1)).setFill()
            NSBezierPath(roundedRect: bounds, xRadius: 5, yRadius: 5).fill()
        }
        super.draw(dirtyRect)
    }
}

final class Controller: NSObject, NSMenuItemValidation, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate, NSWindowDelegate, NSMenuDelegate, NSToolbarDelegate {
    let window: NSWindow
    let field = FilterField()
    var caseSensitive = false
    var wholeWord = false
    /// true: only folders in the results. false: only files. nil: both.
    var onlyFolders: Bool?
    let filterButton = NSButton(title: "Filters", target: nil, action: nil)
    let chipsBar = NSStackView()   // one chip for each active filter
    let updateButton = NSButton(title: "Update available", target: nil, action: nil)
    var chipState = ""
    let resultsBar = NSView()      // line above the tree: the location in the tree
    let wholeLabel = NSTextField(labelWithString: "Whole disk")   // location when no folder is focused
    var limits = Limits()          // size and number of files filters
    let filterPopover = NSPopover()
    var filtering: Bool { limits.isActive || onlyFolders != nil }
    var showHidden = UserDefaults.standard.object(forKey: "showHidden") as? Bool ?? true
    var activeLimits = Limits()   // limits of the results on screen (for the highlight)
    var activeWord = false   // word mode of the results on screen (for the highlight)
    var activeCase = false   // case mode of the results on screen (for the highlight)
    let table = TreeTable()
    let sizeControl = NSSegmentedControl(images: [letterImage(11), letterImage(16)], trackingMode: .momentary,
                                         target: nil, action: nil)
    let scroll = NSScrollView()
    let emptyView = NSView()                                    // replaces the tree when nothing matches
    let emptyTitle = NSTextField(labelWithString: "")
    let emptyNote = NSTextField(wrappingLabelWithString: "")    // what the search did not look at
    let emptyActions = NSStackView()                            // ways to get results
    let scanView = NSView()                       // shown over the tree while scanning
    private var choicePage: ScanChoiceView?       // shown over both, before a scan
    let spinner = NSProgressIndicator()
    let titleLabel = NSTextField(labelWithString: "Scanning your home folder")   // the rest of the disk is read on demand
    let counterLabel = NSTextField(labelWithString: "0")       // items found so far
    let folderLabel = NSTextField(labelWithString: " ")        // folder being read
    let hintLabel = NSTextField(labelWithString: "If macOS asks for access to a folder, answer it.")

    // Status pills (title bar)
    let statePill = Controller.makePill()
    let crumbs = CrumbsBar()   // path of the focused folder, above the column headers
    var crumbNodes: [Int32] = []   // folders shown in the path line, empty when it is hidden
    var crumbState = ""
    let itemsPill = Controller.makePill()
    let matchesPill = Controller.makePill()
    let macPill = Controller.makePill()     // folders blocked by macOS
    let adminPill = Controller.makePill()   // folders blocked by file permissions
    var deniedFilter: Bool?                 // not nil: show only blocked folders (true: macOS, false: permissions)

    static func makePill() -> PillButton {
        let b = PillButton(title: "", target: nil, action: nil)
        b.isBordered = false
        b.setContentHuggingPriority(.required, for: .horizontal)
        return b
    }

    func setPill(_ pill: NSButton, _ text: String?, _ color: NSColor? = nil, symbol: NSImage? = nil) {
        (pill as? PillButton)?.set(text, color, symbol: symbol)
    }

    // Search results: total, and the end of the pill text. nil when no search is active.
    var matchInfo: (total: Int, label: String)?
    var matchRows: [Int] = []    // row numbers of the matching lines, sorted
    let pathButton = NSButton(title: "", target: nil, action: nil)

    /// The items of the Scan button, according to what can be done now.
    func updateScanAll() {
        let items = scanAllButton.itemArray   // title, Refresh, line, rest of home, rest of disk
        stopButton.isHidden = batchCancel == nil && !updating
        scanAllButton.isHidden = !stopButton.isHidden
        stopButton.toolTip = updating ? "Stop the update. The saved list stays."
            : "Stop the scan. The folders already read stay."
        guard let ix = index, batchCancel == nil, !stopping, items.count == 5 else { scanAllButton.isEnabled = false; return }
        items[1].isEnabled = exploring.isEmpty && !updating   // a refresh now would read a folder a second time
        items[3].isEnabled = !ix.unread(below: ix.homeNode).isEmpty
        items[4].isEnabled = !ix.unread(below: 0).isEmpty
        scanAllButton.isEnabled = items[1].isEnabled || items[3].isEnabled || items[4].isEnabled
    }

    func updatePills() {
        updateScanAll()
        updateCrumbs()
        updateChips()
        guard let ix = index else {
            // The first page: no scan runs yet.
            setPill(statePill, choicePage == nil ? "Scanning…" : nil, .systemOrange)
            setPill(itemsPill, nil); setPill(matchesPill, nil); setPill(macPill, nil); setPill(adminPill, nil)
            return
        }
        if updating {
            setPill(statePill, "Updating…", .systemOrange)
        } else if stale && exploring.isEmpty {
            setPill(statePill, "Not updated", .systemGray)
        } else if exploring.isEmpty {
            setPill(statePill, "", .systemGreen)   // the green dot alone: nothing to report
        } else {
            setPill(statePill, "Scanning…", .systemOrange)
        }
        // No "·" after the dot alone.
        itemsPill.status = !updating && !stale && exploring.isEmpty ? .plain : .detail
        setPill(itemsPill, "\(ix.count.grouped) items")
        itemsPill.isHidden = narrow
        setPill(matchesPill, matchPillText(), .systemBlue)
        (filterPopover.contentViewController as? FilterPanel)?.showCount(matchInfo?.total)
        updateDeniedPills()
    }

    private var narrow: Bool { window.frame.width < Controller.narrowWidth }

    private func updateDeniedPills() {
        guard let ix = index else { return }
        setDeniedPill(macPill, mac: true, count: ix.macBlockedCount)
        setDeniedPill(adminPill, mac: false, count: ix.deniedCount - ix.macBlockedCount)
    }

    /// Same hand and color as the rows. Filled when its filter is on.
    private func setDeniedPill(_ pill: PillButton, mac: Bool, count: Int) {
        let on = deniedFilter == mac
        let color: NSColor = mac ? .systemRed : .systemGray
        let label = mac ? "blocked by macOS" : "no permission"
        // In a narrow window the icon and the number stay, and the words go to the help text.
        let full = "\(count.grouped) \(label)"
        pill.set(count == 0 && !on ? nil : (narrow ? count.grouped : full) + (on ? " ✕" : ""), on ? color : nil,
                 symbol: Symbols.deniedSmall, tint: on ? .white : color)
        pill.toolTip = full
        pill.setAccessibilityLabel(full)
    }

    /// "12 / 3,598 matches": position of the selected match and total.
    func matchPillText() -> String? {
        guard deniedFilter == nil, let m = matchInfo else { return nil }   // the filter pill has the count
        let i = lowerBound(table.selectedRow)
        if i < matchRows.count, matchRows[i] == table.selectedRow {
            return "\((i + 1).grouped) / \(matchRows.count.grouped) \(m.label)"
        }
        return "\(m.total.grouped) \(m.label)"
    }

    func lowerBoundIndex(_ row: Int) -> Int { lowerBound(row) }

    /// First index in `matchRows` whose row number is >= `row`.
    private func lowerBound(_ row: Int) -> Int {
        var lo = 0, hi = matchRows.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if matchRows[mid] < row { lo = mid + 1 } else { hi = mid }
        }
        return lo
    }

    func setPath(_ text: String?) {
        let style = NSMutableParagraphStyle()
        style.alignment = .left
        style.lineBreakMode = .byTruncatingMiddle
        pathButton.attributedTitle = NSAttributedString(string: text ?? "", attributes: [
            .font: NSFont.systemFont(ofSize: 11),
            .foregroundColor: NSColor.secondaryLabelColor,
            .paragraphStyle: style,
        ])
    }

    /// Full path of the selected line, in the bottom bar.
    func refreshPathBar() {
        guard let ix = index else { setPath(nil); return }
        let row = table.selectedRow
        guard row >= 0, row < rows.count else { setPath(nil); return }
        setPath((ix.path(of: rows[row].node) as NSString).abbreviatingWithTildeInPath)
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        refreshPathBar()
        if matchInfo != nil { setPill(matchesPill, matchPillText(), .systemBlue) }
    }

    @objc func toggleDenied(_ sender: NSButton) {
        let mac = sender === macPill
        focus = 0   // the pill counts the whole disk, so its list shows the whole disk
        deniedFilter = deniedFilter == mac ? nil : mac
        resetFilters()
        refresh()
    }

    var index: Index?
    var focus: Int32 = 0           // folder shown as the top of the tree, 0: the full tree
    var focusPath: String?         // kept while a new scan changes the node numbers
    var explored = Set<String>()   // paths of the on-request folders that the user opened
    var exploring = Set<Int32>()
    var generation = 0             // a new scan makes older results useless
    var updating = false           // the saved index is shown while a new scan runs
    var updateCancel: CancelFlag?
    var stale = false              // the update was stopped: the tree is the saved one
    var byHand = Set<String>()     // folders opened one by one: only these are remembered after quit
    static let savedIndex = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("io.github.standousset.arbo/index.bin")
    var batch: [String] = []       // folders still to read, by "Scan All" or after a "Rescan"
    var batchTotal = 0
    var batchCancel: CancelFlag?   // not nil while the batch runs
    var batchNode: Int32?          // folder that the batch reads now
    var stopping = false           // a stopped folder is still being read
    let stopButton = NSButton(title: "Stop Scan", target: nil, action: nil)   // replaces "Scan All" during a scan
    let scanAllButton = NSPopUpButton(frame: .zero, pullsDown: true)
    var rows: [Row] = []
    let sticky = StickyView()
    var browsing = false           // ↑↓ were used after the last typing: ←→ act on the tree, not on the text
    var parentRows: [Int]?         // row of the parent folder of each row, nil after a change of the rows
    let legendButton = NSButton(title: "", target: nil, action: nil)
    let legend = legendPanel()
    var legendMonitor: Any?
    private var mutedToolTips: [(NSView, String)] = []   // while the legend is open
    var expanded = Set<Int32>()
    var activeVis: [UInt8]?        // marks of the current results, nil in the plain tree
    var toggled = Set<Int32>()     // folders opened or closed by hand in the results
    var order = Order.name
    var activeQuery = ""
    var pending: DispatchWorkItem?
    let queue = DispatchQueue(label: "arbo.search", qos: .userInteractive)
    private let saveQueue = DispatchQueue(label: "arbo.save", qos: .utility)
    let minQueryLength = 2

    override init() {
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 640),
                          styleMask: [.titled, .closable, .resizable, .miniaturizable],
                          backing: .buffered, defer: false)
        super.init()
        window.title = "Arbo"
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
        let toolbar = NSToolbar(identifier: "arbo.toolbar")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        toolbar.allowsUserCustomization = false
        window.toolbar = toolbar
        window.toolbarStyle = .unified   // taller than the compact style
        window.setFrameAutosaveName("arbo.main")

        let content = window.contentView!
        let w = content.bounds.width, h = content.bounds.height

        // Top of the content: the query line, the filter chips, then the results line.
        // View and scan controls are in the toolbar.
        let filterWidth: CGFloat = 90
        scanAllButton.autoenablesItems = false
        scanAllButton.addItem(withTitle: "Scan")   // title of a pull-down button
        scanAllButton.item(at: 0)?.image = Symbols.refresh
        func scanItem(_ title: String, _ action: Selector, _ key: String = "") {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
            item.target = self
            scanAllButton.menu?.addItem(item)
        }
        scanItem("Refresh", #selector(rescan), "r")
        scanAllButton.menu?.addItem(.separator())
        scanItem("Read the Rest of ~", #selector(scanAllHome))
        scanItem("Read the Rest of the Disk", #selector(scanAllDisk))
        scanAllButton.toolTip = "Refresh: read again all that is read (⌘R). Read the rest: the folders with an orange icon."
        scanAllButton.isEnabled = false
        stopButton.bezelStyle = .rounded
        stopButton.image = Symbols.stop
        stopButton.imagePosition = .imageLeading
        stopButton.toolTip = "Stop the scan. The folders already read stay."
        stopButton.target = self
        stopButton.action = #selector(stopScanAll)
        stopButton.isHidden = true
        scanAllButton.widthAnchor.constraint(equalToConstant: 90).isActive = true
        sizeControl.frame = NSRect(x: 0, y: 0, width: 76, height: 24)
        sizeControl.setToolTip("Smaller text (⌘-)", forSegment: 0)
        sizeControl.setToolTip("Larger text (⌘+)", forSegment: 1)
        // Segments show images only: the spoken name is the description of a private copy of the image.
        for (i, name) in ["Smaller text", "Larger text"].enumerated() {
            let image = sizeControl.image(forSegment: i)?.copy() as? NSImage
            image?.accessibilityDescription = name
            sizeControl.setImage(image, forSegment: i)
        }
        sizeControl.target = self
        sizeControl.action = #selector(sizeClicked)
        field.frame = NSRect(x: 12, y: h - 38, width: w - 24 - filterWidth - 6, height: 32)
        field.autoresizingMask = [.width, .minYMargin]
        field.placeholderString = "Filter by name"
        field.setAccessibilityLabel("Filter by name")
        field.font = .systemFont(ofSize: 15)
        field.focusRingType = .none
        field.delegate = self
        field.target = self
        field.action = #selector(queryChanged)
        field.sendsSearchStringImmediately = true
        content.addSubview(field)
        matchesPill.translatesAutoresizingMaskIntoConstraints = false
        field.addSubview(matchesPill)
        NSLayoutConstraint.activate([
            matchesPill.trailingAnchor.constraint(equalTo: field.trailingAnchor, constant: -30),   // before the clear button
            matchesPill.centerYAnchor.constraint(equalTo: field.centerYAnchor),
            matchesPill.widthAnchor.constraint(lessThanOrEqualToConstant: FilterField.countWidth),
        ])
        filterButton.bezelStyle = .rounded
        filterButton.image = Symbols.chevronDown
        filterButton.imagePosition = .imageTrailing
        filterButton.toolTip = "Match case, whole word, type, hidden files, size and number of files"
        filterButton.target = self
        filterButton.action = #selector(showFilters)
        filterButton.frame = NSRect(x: w - 12 - filterWidth, y: h - 34, width: filterWidth, height: 24)
        filterButton.autoresizingMask = [.minXMargin, .minYMargin]
        content.addSubview(filterButton)
        filterPopover.behavior = .transient
        chipsBar.orientation = .horizontal
        chipsBar.spacing = 12
        chipsBar.alignment = .centerY
        chipsBar.autoresizingMask = [.width, .minYMargin]
        chipsBar.isHidden = true
        content.addSubview(chipsBar)

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("name"))
        column.title = "Name"
        column.minWidth = 220
        column.sortDescriptorPrototype = NSSortDescriptor(key: "name", ascending: true)
        let files = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("files"))
        files.title = "Number of files"
        files.width = 160
        files.minWidth = 60
        files.maxWidth = 400
        files.sortDescriptorPrototype = NSSortDescriptor(key: "files", ascending: false)   // first click: most files
        table.addTableColumn(column)
        table.addTableColumn(files)
        let sizes = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("size"))
        sizes.title = "Size"
        sizes.width = 160
        sizes.minWidth = 70
        sizes.maxWidth = 400
        sizes.headerToolTip = "Space used on disk. A folder also includes its node_modules and .git."
        sizes.sortDescriptorPrototype = NSSortDescriptor(key: "size", ascending: false)   // first click: largest
        table.addTableColumn(sizes)
        files.headerToolTip = "Files in this folder, at all levels"
        table.allowsColumnReordering = false
        table.usesAlternatingRowBackgroundColors = true
        table.rowHeight = (TextSize.points * 1.55).rounded()
        table.intercellSpacing = NSSize(width: 0, height: 0)
        table.style = .plain
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.action = #selector(clicked)
        table.doubleAction = #selector(doubleClicked)
        let rowMenu = NSMenu()
        rowMenu.delegate = self   // filled on each right-click
        table.menu = rowMenu

        column.width = w - 320
        table.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        DispatchQueue.main.async { [weak self] in   // the name column takes the room left by the visible width, also at the narrowest window
            guard let self, let clip = self.table.enclosingScrollView?.contentView else { return }
            let others = files.width + sizes.width
            column.width = max(column.minWidth, clip.bounds.width - others)
        }
        table.autosaveName = "tree3"          // remember the column widths and the sort order
        table.autosaveTableColumns = true
        order = Controller.order(for: table.sortDescriptors.first)

        // Same side margins as the header. The right margin holds the scroll bar, next to the columns.
        scroll.frame = NSRect(x: 12, y: 28, width: w - 12, height: h - 28)   // the height comes from layoutTop()
        scroll.automaticallyAdjustsContentInsets = false
        scroll.contentInsets = NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 12)
        scroll.scrollerInsets = NSEdgeInsets(top: 0, left: 0, bottom: 0, right: -12)
        scroll.autoresizingMask = [.width, .height]
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        content.addSubview(scroll)

        table.onArrow = { [weak self] in self?.arrow($0) ?? false }
        table.onReturn = { [weak self] in self?.reveal() }
        table.onEscape = { [weak self] in self?.escape() }
        table.onMove = { [weak self] d in
            guard let self, self.matchInfo != nil else { return false }   // plain tree: normal row by row
            self.move(d)
            return true
        }

        content.addSubview(sticky, positioned: .above, relativeTo: scroll)
        sticky.isHidden = true
        sticky.onClick = { [weak self] in self?.showParent($0) }
        table.onReload = { [weak self] in
            self?.parentRows = nil
            self?.sticky.lines = []
            DispatchQueue.main.async { self?.updateSticky(force: true) }
        }
        table.onScrollToRow = { [weak self] in self?.uncover($0) }
        scroll.contentView.postsBoundsChangedNotifications = true
        scroll.contentView.postsFrameChangedNotifications = true
        for (name, object) in [(NSView.boundsDidChangeNotification, scroll.contentView as NSView),
                               (NSView.frameDidChangeNotification, scroll.contentView),
                               (NSTableView.columnDidResizeNotification, table)] {
            NotificationCenter.default.addObserver(forName: name, object: object, queue: .main) { [weak self] note in
                self?.updateSticky(force: note.name != NSView.boundsDidChangeNotification)
            }
        }

        emptyView.frame = scroll.frame
        emptyView.autoresizingMask = [.width, .height]
        emptyView.isHidden = true
        let glass = NSImageView(image: Symbols.noMatch ?? NSImage())
        glass.contentTintColor = .tertiaryLabelColor
        emptyTitle.font = .systemFont(ofSize: 17, weight: .semibold)
        emptyTitle.lineBreakMode = .byTruncatingMiddle
        emptyTitle.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        emptyNote.font = .systemFont(ofSize: 12)
        emptyNote.textColor = .secondaryLabelColor
        emptyNote.alignment = .center
        emptyActions.orientation = .vertical
        emptyActions.spacing = 8
        let message = NSStackView(views: [glass, emptyTitle, emptyNote, emptyActions])
        message.orientation = .vertical
        message.alignment = .centerX
        message.spacing = 8
        message.setCustomSpacing(16, after: glass)
        message.setCustomSpacing(20, after: emptyNote)
        message.translatesAutoresizingMaskIntoConstraints = false
        emptyView.addSubview(message)
        NSLayoutConstraint.activate([
            message.centerXAnchor.constraint(equalTo: emptyView.centerXAnchor),
            message.centerYAnchor.constraint(equalTo: emptyView.centerYAnchor, constant: -40),
            message.widthAnchor.constraint(lessThanOrEqualTo: emptyView.widthAnchor, constant: -40),
            emptyNote.widthAnchor.constraint(lessThanOrEqualToConstant: 360),
        ])
        content.addSubview(emptyView, positioned: .above, relativeTo: scroll)

        scanView.frame = scroll.frame
        scanView.autoresizingMask = [.width, .height]
        spinner.style = .spinning
        spinner.isIndeterminate = true
        titleLabel.font = .systemFont(ofSize: 17, weight: .semibold)
        counterLabel.font = .monospacedDigitSystemFont(ofSize: 40, weight: .semibold)
        folderLabel.font = .systemFont(ofSize: 12)
        folderLabel.textColor = .secondaryLabelColor
        hintLabel.font = .systemFont(ofSize: 11)
        hintLabel.textColor = .secondaryLabelColor
        for l in [titleLabel, counterLabel, folderLabel, hintLabel] {
            l.alignment = .center
            l.lineBreakMode = .byTruncatingMiddle
        }
        folderLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        // One block, centered in the window.
        let block = NSStackView(views: [spinner, titleLabel, counterLabel, folderLabel, hintLabel])
        block.orientation = .vertical
        block.alignment = .centerX
        block.spacing = 6
        block.setCustomSpacing(16, after: spinner)
        block.setCustomSpacing(16, after: counterLabel)
        block.setCustomSpacing(20, after: folderLabel)
        block.translatesAutoresizingMaskIntoConstraints = false
        scanView.addSubview(block)
        NSLayoutConstraint.activate([
            block.centerXAnchor.constraint(equalTo: scanView.centerXAnchor),
            block.centerYAnchor.constraint(equalTo: scanView.centerYAnchor, constant: -20),
            block.widthAnchor.constraint(lessThanOrEqualTo: scanView.widthAnchor, constant: -40),
            folderLabel.widthAnchor.constraint(lessThanOrEqualToConstant: 420),
            spinner.widthAnchor.constraint(equalToConstant: 32),
            spinner.heightAnchor.constraint(equalToConstant: 32),
        ])
        content.addSubview(scanView, positioned: .above, relativeTo: scroll)

        for pill in [macPill, adminPill] {
            pill.target = self
            pill.action = #selector(toggleDenied(_:))
        }
        // Results line: where the list comes from, and how many matches it has.
        let separator = NSBox(frame: NSRect(x: 0, y: Controller.resultsHeight - 1, width: w, height: 1))
        separator.boxType = .separator
        separator.autoresizingMask = [.width, .minYMargin]
        resultsBar.frame = NSRect(x: 0, y: h - Controller.queryHeight - Controller.resultsHeight, width: w, height: Controller.resultsHeight)
        resultsBar.autoresizingMask = [.width, .minYMargin]
        resultsBar.addSubview(separator)
        crumbs.orientation = .horizontal
        crumbs.spacing = 2
        crumbs.edgeInsets = NSEdgeInsets(top: 0, left: 4, bottom: 0, right: 4)
        crumbs.alignment = .centerY
        crumbs.setClippingResistancePriority(NSLayoutConstraint.Priority(495), for: .horizontal)   // above the parents (480) and the focused folder (490): they shrink, nothing is cut; below the window size: never makes the window wider
        crumbs.isHidden = true
        wholeLabel.font = .systemFont(ofSize: 12, weight: .medium)
        wholeLabel.textColor = .secondaryLabelColor
        matchesPill.status = .plain
        matchesPill.passthrough = true
        for view in [crumbs, wholeLabel] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            resultsBar.addSubview(view)
            view.centerYAnchor.constraint(equalTo: resultsBar.centerYAnchor).isActive = true
        }
        content.addSubview(resultsBar)
        NSLayoutConstraint.activate([
            crumbs.leadingAnchor.constraint(equalTo: resultsBar.leadingAnchor, constant: 12),
            crumbs.trailingAnchor.constraint(equalTo: resultsBar.trailingAnchor, constant: -14),
            crumbs.heightAnchor.constraint(equalToConstant: 24),
            wholeLabel.leadingAnchor.constraint(equalTo: resultsBar.leadingAnchor, constant: 16),
        ])

        // Status of the disk. The toolbar shows it, next to the scan controls.
        statePill.status = .dot
        itemsPill.status = .detail
        for pill in [statePill, itemsPill] { pill.passthrough = true }
        statePill.widthAnchor.constraint(lessThanOrEqualToConstant: 260).isActive = true   // a long folder name is cut
        // Bottom bar: path of the selected line, on the left (click to copy).
        pathButton.isBordered = false
        pathButton.alignment = .left
        pathButton.lineBreakMode = .byTruncatingMiddle
        pathButton.toolTip = "Click to copy the full path"
        pathButton.target = self
        pathButton.action = #selector(copyPath)
        pathButton.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        pathButton.setContentHuggingPriority(.defaultLow, for: .horizontal)
        pathButton.translatesAutoresizingMaskIntoConstraints = false
        updateButton.bezelStyle = .rounded
        updateButton.controlSize = .small
        updateButton.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        updateButton.image = NSImage(systemSymbolName: "arrow.down.circle", accessibilityDescription: nil)
        updateButton.imagePosition = .imageLeading
        updateButton.target = self
        updateButton.action = #selector(openUpdate)
        updateButton.isHidden = true
        let bottomBar = NSStackView(views: [pathButton, updateButton])   // the path takes the room that is left
        bottomBar.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(bottomBar)
        NSLayoutConstraint.activate([
            bottomBar.centerYAnchor.constraint(equalTo: content.bottomAnchor, constant: -13.5),
            bottomBar.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 12),
            bottomBar.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -36),
        ])
        window.minSize = NSSize(width: 760, height: 320)
        let bottomLine = NSBox(frame: NSRect(x: 0, y: 27, width: w, height: 1))
        bottomLine.boxType = .separator
        bottomLine.autoresizingMask = [.width, .maxYMargin]
        content.addSubview(bottomLine)
        legendButton.image = NSImage(systemSymbolName: "questionmark.circle", accessibilityDescription: "Legend")
        legendButton.imagePosition = .imageOnly
        legendButton.isBordered = false
        legendButton.contentTintColor = .secondaryLabelColor
        legendButton.toolTip = "What the icons mean, and the keys"
        legendButton.target = self
        legendButton.action = #selector(toggleLegend)
        legendButton.frame = NSRect(x: w - 30, y: 5, width: 18, height: 18)
        legendButton.autoresizingMask = [.minXMargin, .maxYMargin]
        content.addSubview(legendButton)
        legend.isHidden = true
        legend.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(legend)   // last view: above all the others
        NSLayoutConstraint.activate([
            legend.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -12),
            legend.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -32),
            legend.topAnchor.constraint(greaterThanOrEqualTo: content.topAnchor, constant: 8),
        ])
        layoutTop()
        updatePills()
    }

    // MARK: Update

    func showUpdate(_ version: String) {
        updateButton.toolTip = "Version \(version.hasPrefix("v") ? String(version.dropFirst()) : version) is on GitHub. Click to open the download page."
        updateButton.isHidden = false
    }

    @objc func openUpdate() { NSWorkspace.shared.open(Update.page) }

    // MARK: Toolbar

    private static let narrowWidth: CGFloat = 900   // below it, the toolbar has no room for all the words of the status

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        // The disk on the left, view settings on the right. A space between two items gives each one its own shape.
        [.init("scan"), .flexibleSpace, .init("textSize"), .space, .init("collapse")]
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar)
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier,
                 willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        let item = NSToolbarItem(itemIdentifier: id)
        switch id.rawValue {
        case "textSize": item.view = sizeControl; item.label = "Text size"
        case "collapse":
            let button = NSButton(image: Symbols.collapse ?? NSImage(), target: self, action: #selector(collapseAll))
            button.bezelStyle = .texturedRounded
            button.setAccessibilityLabel("Collapse all folders")
            item.view = button
            item.label = "Collapse all"
            item.toolTip = "Collapse all folders (⌥⌘←)"
            button.toolTip = item.toolTip
            let menuItem = NSMenuItem(title: "Collapse All", action: #selector(collapseAll), keyEquivalent: "")
            menuItem.target = self
            item.menuFormRepresentation = menuItem   // used when the item is in the overflow menu
        case "scan":   // what was read, and the action that reads it again
            let line = NSBox()
            line.boxType = .separator
            line.heightAnchor.constraint(equalToConstant: 16).isActive = true
            let stack = NSStackView(views: [statePill, itemsPill, macPill, adminPill, line,
                                            scanAllButton, stopButton])   // one of the last two is hidden
            stack.spacing = 6
            stack.edgeInsets = NSEdgeInsets(top: 0, left: 12, bottom: 0, right: 4)
            item.view = stack
            item.label = "Disk"
            item.visibilityPriority = .high   // without room, the view settings go to the overflow menu first
        default: return nil
        }
        hideOnChoicePage(item)   // the items can be made after the page is up
        return item
    }

    func windowDidResize(_ notification: Notification) {
        itemsPill.isHidden = index == nil || narrow
        updateDeniedPills()
    }

    // MARK: Filter chips

    static let queryHeight: CGFloat = 44, chipsHeight: CGFloat = 30, resultsHeight: CGFloat = 32

    /// The popover stays on the button: the chips are built again at each change.
    @objc func showFilters() {
        let panel = FilterPanel(limits, onlyFolders: onlyFolders, caseSensitive: caseSensitive,
                                wholeWord: wholeWord) { [weak self] limits, only, cs, ww in
            self?.caseSensitive = cs
            self?.wholeWord = ww
            self?.limits = limits
            self?.onlyFolders = only
            self?.filtersChanged()
        }
        panel.setShowHidden(showHidden)
        panel.onShowHidden = { [weak self] on in self?.setShowHidden(on) }
        panel.showCount(matchInfo?.total)
        filterPopover.contentViewController = panel
        filterPopover.show(relativeTo: filterButton.bounds, of: filterButton, preferredEdge: .maxY)
    }

    /// The ✕ of a chip. Tag 0: size, 1: number of files, 2: type, 3: the blocked folders, 4: case, 5: word, 6: hidden files.
    @objc func removeFilter(_ sender: NSButton) {
        switch sender.tag {
        case 0: limits.minSize = 0; limits.maxSize = .max
        case 1: limits.minFiles = 0; limits.maxFiles = .max; limits.emptyFolders = false
        case 2: onlyFolders = nil
        case 4: caseSensitive = false
        case 5: wholeWord = false
        case 6: return setShowHidden(true)
        default: break
        }
        filtersChanged()
    }

    func filtersChanged() {
        deniedFilter = nil
        refresh()
        updateChips()
    }

    private func resetFilters() {
        limits = Limits()
        onlyFolders = nil
    }

    func updateChips() {
        let state = "\(showHidden) \(caseSensitive) \(wholeWord) \(limits) \(String(describing: onlyFolders)) \(String(describing: deniedFilter))"
        guard state != chipState else { return }
        chipState = state
        chipsBar.views.forEach { $0.removeFromSuperview() }
        func chip(_ title: String, tag: Int, opens: Bool = true) {
            let value: NSControl
            if opens {
                let button = NSButton(title: title, target: self, action: #selector(showFilters))
                button.isBordered = false
                value = button
            } else {
                value = NSTextField(labelWithString: title)
            }
            value.setAccessibilityLabel("Filter: \(title)")
            let close = NSButton(image: Symbols.removeFilter ?? NSImage(), target: self, action: #selector(removeFilter(_:)))
            close.isBordered = false
            close.contentTintColor = .secondaryLabelColor
            close.tag = tag
            close.toolTip = "Remove this filter"
            close.setAccessibilityLabel("Remove filter \(title)")
            let pair = NSStackView(views: [value, close])
            pair.spacing = 6
            pair.edgeInsets = NSEdgeInsets(top: 0, left: 10, bottom: 0, right: 5)
            pair.setHuggingPriority(.required, for: .horizontal)   // else the first chip stretches
            // One rounded shape holds the text and its ✕. A box follows light and dark mode.
            let shape = NSBox()
            shape.boxType = .custom
            shape.borderWidth = 0
            shape.cornerRadius = 7
            shape.fillColor = .quaternaryLabelColor
            shape.contentViewMargins = .zero
            pair.translatesAutoresizingMaskIntoConstraints = false
            shape.addSubview(pair)
            NSLayoutConstraint.activate([
                pair.leadingAnchor.constraint(equalTo: shape.leadingAnchor),
                pair.trailingAnchor.constraint(equalTo: shape.trailingAnchor),
                pair.centerYAnchor.constraint(equalTo: shape.centerYAnchor),
                shape.heightAnchor.constraint(equalToConstant: 24),
            ])
            chipsBar.addView(shape, in: .leading)
        }
        if !showHidden { chip("No hidden files", tag: 6) }
        if caseSensitive { chip("Match case", tag: 4) }
        if wholeWord { chip("Whole word", tag: 5) }
        if let text = FilterPanel.sizeTitle(limits) { chip(text, tag: 0) }
        if let text = FilterPanel.filesTitle(limits) { chip(text, tag: 1) }
        if let only = onlyFolders { chip(only ? "Folders only" : "Files only", tag: 2) }
        if let mac = deniedFilter { chip(mac ? "Blocked by macOS" : "No permission", tag: 3, opens: false) }
        layoutTop()
    }

    /// Place the chips and results lines, and give the rest of the height to the tree.
    func layoutTop() {
        guard let content = window.contentView else { return }
        let w = content.bounds.width, h = content.bounds.height
        chipsBar.isHidden = chipsBar.views.isEmpty
        let chips = chipsBar.isHidden ? 0 : Controller.chipsHeight
        chipsBar.frame = NSRect(x: 12, y: h - Controller.queryHeight - chips + 4, width: w - 24, height: 24)
        let top = h - Controller.queryHeight - chips - Controller.resultsHeight
        resultsBar.frame = NSRect(x: 0, y: top, width: w, height: Controller.resultsHeight)
        for view in [scroll, emptyView, scanView] {
            view.frame.size.height = top - view.frame.minY
        }
        updateSticky(force: true)
    }

    /// No row tooltips while the legend is open.
    private func rowToolTip(_ text: String?) -> String? { legend.isHidden ? text : nil }

    /// Takes away the tooltips of `view` and its subviews, and keeps them for later.
    /// The rows are not here: `rowToolTip` does the same for them.
    private func muteToolTips(in view: NSView) {
        if view === legend || view === table || view === sticky || view === legendButton { return }
        if let text = view.toolTip {
            mutedToolTips.append((view, text))
            view.toolTip = nil
        }
        view.subviews.forEach(muteToolTips)
    }

    /// Show or hide the legend. A click elsewhere or the Escape key closes it.
    @objc func toggleLegend() {
        if let monitor = legendMonitor { NSEvent.removeMonitor(monitor); legendMonitor = nil }
        legend.isHidden.toggle()
        // The rows under the legend would still show their tooltips on top of it.
        var kept = IndexSet()   // also the rows that the table prepared outside the visible area
        table.enumerateAvailableRowViews { _, row in kept.insert(row) }
        table.reloadData(forRowIndexes: kept, columnIndexes: IndexSet(integersIn: 0..<table.numberOfColumns))
        updateSticky(force: true)
        // The path line, the filter chips and the other controls under the legend.
        if legend.isHidden {
            for (view, text) in mutedToolTips where view.toolTip == nil { view.toolTip = text }
            mutedToolTips = []
        } else if let content = window.contentView {
            muteToolTips(in: content)
        }
        guard !legend.isHidden else { return }
        legendMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .keyDown]) { [weak self] event in
            guard let self else { return event }
            if event.type == .keyDown {
                guard event.keyCode == 53 else { return event }   // Escape
                self.toggleLegend()
                return nil
            }
            let inside: (NSView) -> Bool = { $0.bounds.contains($0.convert(event.locationInWindow, from: nil)) }
            if !inside(self.legend) && !inside(self.legendButton) { self.toggleLegend() }
            return event
        }
    }

    // MARK: Sticky parent folders

    /// Rows of the parent folders of a row, the top one first.
    private func parents(of row: Int) -> [Int] {
        if parentRows == nil {
            var result = [Int](repeating: -1, count: rows.count)
            var open: [Int] = []   // folders above the current line, one for each level
            for (i, r) in rows.enumerated() {
                open.removeLast(max(0, open.count - Int(r.depth)))
                result[i] = open.last ?? -1
                open.append(i)
            }
            parentRows = result
        }
        var chain: [Int] = []
        var p = parentRows![row]
        while p >= 0 { chain.append(p); p = parentRows![p] }
        return chain.reversed()
    }

    /// All the parents of a row. In a very deep folder they take at most half of the tree: the top ones go.
    private func stickyLines(_ row: Int) -> [Int] {
        parents(of: row).suffix(max(1, Int(scroll.contentView.bounds.height / table.rowHeight / 2)))
    }

    /// Y position, in the table, of the first point below the column titles.
    private var treeTop: CGFloat? {
        guard let header = table.headerView, let content = window.contentView else { return nil }
        let y = header.convert(header.bounds, to: content).minY
        return table.convert(NSPoint(x: 0, y: y), from: content).y
    }

    func updateSticky(force: Bool = false) {
        var lines: [Int] = []
        if !scroll.isHidden, !rows.isEmpty, let top = treeTop {
            // The parents of the line that ends one line below the sticky rows. So a folder is fixed as
            // soon as it starts to go under them.
            var under = 0
            while true {
                let row = table.row(at: NSPoint(x: 1, y: top + CGFloat(under + 1) * table.rowHeight - 0.5))
                guard row >= 0 else { break }
                lines = stickyLines(row)
                if lines.count <= under { break }
                under += 1
            }
        }
        guard force || lines != sticky.lines else { return }
        sticky.lines = lines
        sticky.isHidden = lines.isEmpty
        guard !lines.isEmpty, let content = window.contentView, let header = table.headerView else { return }
        let height = table.rowHeight
        let below = header.convert(header.bounds, to: content).minY
        let left = table.convert(NSPoint.zero, to: content).x
        let total = height * CGFloat(lines.count)
        sticky.frame = NSRect(x: left, y: below - total, width: table.bounds.width, height: total)
        sticky.subviews.forEach { $0.removeFromSuperview() }
        for (i, row) in lines.enumerated() {
            let y = CGFloat(i) * height
            for (c, column) in table.tableColumns.enumerated() {
                guard let cell = tableView(table, viewFor: column, row: row) else { continue }
                let x = table.rect(ofColumn: c)
                cell.frame = NSRect(x: x.minX, y: y, width: x.width, height: height)
                sticky.addSubview(cell)
                cell.needsLayout = true
            }
        }
        sticky.needsDisplay = true
    }

    /// Scroll so that a row is just below its own parents.
    private func scrollBelowParents(_ row: Int, onlyIfCovered: Bool) {
        guard row >= 0, row < rows.count, let top = treeTop else { return }
        let covered = CGFloat(stickyLines(row).count) * table.rowHeight
        let wanted = table.rect(ofRow: row).minY - covered
        if onlyIfCovered && top <= wanted { return }
        var origin = scroll.contentView.bounds.origin
        origin.y += wanted - top
        scroll.contentView.scroll(to: origin)
        scroll.reflectScrolledClipView(scroll.contentView)
    }

    private func uncover(_ row: Int) { scrollBelowParents(row, onlyIfCovered: true) }

    /// Click on a sticky line: select this folder and show it.
    private func showParent(_ row: Int) {
        table.selectRowIndexes([row], byExtendingSelection: false)
        scrollBelowParents(row, onlyIfCovered: false)
        window.makeFirstResponder(table)
    }

    // MARK: Scan

    func showScanProgress(_ found: Int, _ folder: String) {
        guard index == nil else { return }   // late message: the scan is already done
        counterLabel.stringValue = found.grouped
        folderLabel.stringValue = folder
        setPill(statePill, found == 0 ? "Scanning…" : "Scanning · \(found.grouped)", .systemOrange)
    }

    @objc func rescan() {
        guard choicePage == nil, index != nil, exploring.isEmpty, !updating else { return }   // a scan is already running
        startScan(root: userHome)
    }

    /// The page where the user chooses what to scan. `canCancel`: a tree is behind it.
    private func showChoicePage(canCancel: Bool) {
        let home = userHome + "/"
        let selected = Set(byHand.filter { $0.hasPrefix(home) }.map { String($0.dropFirst(home.count)) })
        let page = ScanChoiceView(selected: selected, onStart: { [weak self] folders, wholeDisk in
            self?.startChosenScan(folders, wholeDisk: wholeDisk)
        }, onCancel: canCancel ? { [weak self] in self?.closeChoicePage() } : nil)
        // The page takes the whole window: none of the controls around the tree acts on it.
        window.makeFirstResponder(nil)   // no typing in the query line behind the page
        page.frame = window.contentView!.bounds
        page.autoresizingMask = [.width, .height]
        window.contentView?.addSubview(page)
        choicePage = page
        window.toolbar?.items.forEach(hideOnChoicePage)
        updatePills()
    }

    private func closeChoicePage() {
        choicePage?.removeFromSuperview()   // else its buttons keep Return and Escape
        choicePage = nil
        window.toolbar?.items.forEach(hideOnChoicePage)
    }

    /// The toolbar stays: hidden and then shown again as a whole, its items came back faded.
    private func hideOnChoicePage(_ item: NSToolbarItem) {
        if #available(macOS 15, *) { item.isHidden = choicePage != nil }
        else { item.view?.isHidden = choicePage != nil }
    }

    private func startChosenScan(_ folders: Set<String>, wholeDisk: Bool) {
        closeChoicePage()
        let paths = { (names: Set<String>) in Set(names.map { userHome + "/" + $0 }) }
        let off = paths(ScanChoiceView.folders.subtracting(folders))
        byHand = byHand.subtracting(off).union(paths(folders))
        explored = explored.subtracting(off).union(paths(folders))
        UserDefaults.standard.set(true, forKey: "chosen")
        startScan(root: userHome, wholeDisk: wholeDisk)
    }

    @objc func chooseScan() {
        guard choicePage == nil, index != nil, exploring.isEmpty, !updating else { return }
        showChoicePage(canCancel: true)
    }

    func startScan(root: String, wholeDisk: Bool = false) {
        if let ix = index, focus != 0 { focusPath = ix.path(of: focus) }
        focus = 0
        index = nil
        generation += 1
        updating = false
        stale = false
        updateCancel?.isSet = true
        exploring = []
        batch = []
        batchCancel?.isSet = true
        batchCancel = nil
        stopping = false
        rows = []
        showEmpty(nil)
        matchInfo = nil
        matchRows = []
        activeVis = nil
        toggled = []
        table.reloadData()
        updatePills()
        setPath(nil)
        showScanProgress(0, " ")
        scanView.isHidden = false
        spinner.startAnimation(nil)
        // Home first, so that the tree comes quickly. The other folders follow, one at a time.
        let wanted = explored.filter { $0.hasPrefix(root + "/") }
        let outside = explored.subtracting(wanted).sorted { $0.count < $1.count }   // parents first
        let current = generation
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let ix = Index.scanDisk(home: root, explored: wanted) { found, folder in
                DispatchQueue.main.async { self?.showScanProgress(found, folder) }
            }
            DispatchQueue.main.async {
                guard let self, self.generation == current else { return }
                self.spinner.stopAnimation(nil)
                self.scanView.isHidden = true
                self.showFirst(ix)
                if wholeDisk { self.scanAll(below: 0) }   // the folders of `outside` are part of it
                else if !outside.isEmpty { self.startBatch(outside) }
                self.saveIndex()
            }
        }
    }

    private func showFirst(_ ix: Index) {
        index = ix
        expanded.formUnion(ix.aboveHome.subtracting([0]))   // show home, open
        expanded.insert(ix.homeNode)
        focus = focusPath.flatMap { ix.node(at: $0) } ?? 0
        focusPath = nil
        refresh()
        if let i = rows.firstIndex(where: { $0.node == ix.homeNode }) { select(i) }
    }

    /// At launch: the saved index shows at once, and a new scan replaces it. Without one, a first scan.
    func launch() {
        // Not `terminate`: the quit handler would save the list of opened folders before it is loaded.
        guard grantAccess() else { exit(0) }
        let home = userHome
        byHand = Set(UserDefaults.standard.stringArray(forKey: "explored") ?? [])
        explored = byHand
        guard let saved = Index.load(from: Controller.savedIndex), saved.path(of: saved.homeNode) == home else {
            scanView.isHidden = true
            if UserDefaults.standard.bool(forKey: "chosen") { startScan(root: home) }
            else { showChoicePage(canCancel: false) }
            return
        }
        scanView.isHidden = true
        updating = true
        showFirst(saved)
        update(home: home)
    }

    /// Scan again behind the tree that is shown, with the folders opened before.
    private func update(home: String) {
        let current = generation, opened = explored, cancel = CancelFlag()
        updateCancel = cancel
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let ix = Index.scanDisk(home: home, explored: opened, cancel: cancel) { found, _ in
                DispatchQueue.main.async {
                    guard let self, self.updating, !cancel.isSet, self.exploring.isEmpty else { return }
                    self.setPill(self.statePill, "Updating · \(found.grouped)", .systemOrange)
                }
            }
            DispatchQueue.main.async { self?.finishUpdate(ix, current, cancel) }
        }
    }

    /// Folders opened while the scan ran are read before the swap, so that they do not close.
    private func finishUpdate(_ ix: Index, _ current: Int, _ cancel: CancelFlag) {
        guard generation == current, !cancel.isSet else { return }
        let missing = ix.unread(among: explored)
        if missing.isEmpty { replaceIndex(ix); return }
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let more = ix.reading(Set(missing), cancel: cancel)
            DispatchQueue.main.async { self?.finishUpdate(more, current, cancel) }
        }
    }

    /// Node numbers change with a new scan: what is open, focused, selected and at the top
    /// of the list is found again by path.
    private func replaceIndex(_ ix: Index) {
        guard let old = index else { return }
        table.menu?.cancelTracking()   // its commands are for a line of the old tree
        let find: (Int32) -> Int32? = { old.node($0, in: ix) }
        let row = table.selectedRow
        let selected = row >= 0 && row < rows.count ? find(rows[row].node) : nil
        let topRow = table.rows(in: table.visibleRect).location
        let top = topRow >= 0 && topRow < rows.count ? find(rows[topRow].node) : nil
        let offset = top == nil ? 0 : table.visibleRect.minY - table.rect(ofRow: topRow).minY
        let flipped = Set(toggled.compactMap(find))
        generation += 1   // drops the folders being read on the old index
        updating = false
        exploring = []
        stopping = false
        expanded = Set(expanded.compactMap(find))
        focus = focus == 0 ? 0 : find(focus) ?? 0
        index = ix
        rows = []   // they hold old node numbers, and a search fills them later
        matchRows = []
        matchInfo = nil
        activeVis = nil
        toggled = []
        sticky.isHidden = true
        sticky.lines = []
        table.reloadData()
        refresh(keeping: selected, toggled: flipped) { [weak self] in
            guard let self, let i = self.rows.firstIndex(where: { $0.node == top }) else { return }
            self.table.scroll(NSPoint(x: 0, y: self.table.rect(ofRow: i).minY + offset))
        }
        saveIndex()
    }

    /// `wait`: at quit, the file must be complete before the process ends.
    func saveIndex(wait: Bool = false) {
        UserDefaults.standard.set(Array(byHand), forKey: "explored")   // also during a scan
        guard let ix = index else { return }
        let notKept = explored.subtracting(byHand)   // read by "Read the Rest": not saved
        let write = DispatchWorkItem {
            do { try ix.forgetting(notKept).save(to: Controller.savedIndex) } catch { NSLog("arbo: index not saved: %@", "\(error)") }
        }
        saveQueue.async(execute: write)
        if wait { write.wait() }
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        !updating || ![#selector(rescan), #selector(chooseScan), #selector(scanAllHome), #selector(scanAllDisk)].contains(item.action)
    }

    @objc func scanAllHome() { if let ix = index { scanAll(below: ix.homeNode) } }
    @objc func scanAllDisk() { scanAll(below: 0) }

    private func scanAll(below top: Int32) {
        guard let ix = index, batchCancel == nil, !stopping, !updating else { return }
        startBatch(ix.unread(below: top).map { ix.path(of: $0) })
    }

    private func startBatch(_ paths: [String]) {
        batchCancel = CancelFlag()
        batch = paths
        batchTotal = paths.count
        updateScanAll()
        scanNext()
    }

    /// One folder at a time: the tree fills while the scan continues.
    private func scanNext() {
        while let ix = index, !batch.isEmpty {
            let path = batch.removeFirst()
            guard let node = ix.node(at: path), ix.unexplored[Int(node)], !exploring.contains(node) else { continue }
            batchNode = node
            explore(node, inBatch: true)
            return
        }
        batchCancel = nil
        updateScanAll()
    }

    /// The folder being read stays unread. The folders read before it stay.
    @objc func stopScanAll() {
        if updating {   // the saved tree stays
            updateCancel?.isSet = true
            updating = false
            stale = true
            updatePills()
            return
        }
        if batchCancel != nil, let n = batchNode, exploring.contains(n) { stopping = true }
        batchCancel?.isSet = true
        batchCancel = nil
        batch = []
        updateScanAll()
    }

    /// Read a folder that the first scan skipped. macOS can ask the user for access now.
    func explore(_ node: Int32, inBatch: Bool = false) {
        guard let ix = index, exploring.insert(node).inserted else { return }
        let path = ix.path(of: node), name = ix.name(of: node), current = generation
        let newPath = explored.insert(path).inserted
        if !inBatch { byHand.insert(path) }
        let cancel = inBatch ? batchCancel : nil
        updateScanAll()
        if let row = rows.firstIndex(where: { $0.node == node }) {
            table.reloadData(forRowIndexes: [row], columnIndexes: [0])
        }
        let shown = (path as NSString).abbreviatingWithTildeInPath
        let step = inBatch ? " (\(batchTotal - batch.count) of \(batchTotal))" : ""
        setPill(statePill, "Scanning \(shown)…" + step, .systemOrange)
        itemsPill.status = .detail   // the state has words again: "·" before the number of items
        setPill(itemsPill, "\(ix.count.grouped) items")
        itemsPill.isHidden = narrow
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let folder = Index.scan(rootPath: path, rootName: name, isHome: false, cancel: cancel) { found, _ in
                DispatchQueue.main.async {
                    guard let self, self.exploring.contains(node), cancel?.isSet != true else { return }
                    self.setPill(self.statePill, "Scanning \(shown) · \(found.grouped)" + step, .systemOrange)
                }
            }
            DispatchQueue.main.async {
                guard let self, self.generation == current, let ix = self.index else { return }
                self.exploring.remove(node)
                self.updateScanAll()
                if cancel?.isSet == true {   // stopped: the result is not complete
                    self.stopping = false
                    if newPath { self.explored.remove(path) }
                    self.table.reloadData()   // remove the spinner
                    self.updatePills()
                    return
                }
                // In a "Scan All", the selection stays where the user put it.
                let row = self.table.selectedRow
                let keep = !inBatch ? node : row >= 0 && row < self.rows.count ? self.rows[row].node : node
                self.index = ix.adding(folder, at: node)
                self.refresh()
                if self.activeVis == nil || !inBatch, let i = self.rows.firstIndex(where: { $0.node == keep }) {
                    self.table.selectRowIndexes([i], byExtendingSelection: false)
                    if !inBatch { self.table.scrollRowToVisible(i) }
                }
                if inBatch { self.scanNext() }
            }
        }
    }

    func show() {
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(field)
        field.selectText(nil)
    }

    // MARK: Query

    @objc func searchParts() { wholeWord = false; filtersChanged() }

    @objc func sizeClicked() { setTextSize(TextSize.points + (sizeControl.selectedSegment == 0 ? -1 : 1)) }
    @objc func smallerText() { setTextSize(TextSize.points - 1) }
    @objc func largerText() { setTextSize(TextSize.points + 1) }
    @objc func normalText() { setTextSize(TextSize.normal) }

    func setTextSize(_ points: CGFloat) {
        TextSize.points = min(max(points, TextSize.range.lowerBound), TextSize.range.upperBound)
        UserDefaults.standard.set(Double(TextSize.points), forKey: "textSize")
        let row = table.selectedRow
        table.rowHeight = (TextSize.points * 1.55).rounded()
        table.reloadData()
        if row >= 0 && row < rows.count { select(row) }
    }

    /// The "Hidden files" box of the popover, its chip and the menu command. The choice is saved.
    func setShowHidden(_ on: Bool) {
        guard on != showHidden else { return }
        showHidden = on
        UserDefaults.standard.set(on, forKey: "showHidden")
        (filterPopover.contentViewController as? FilterPanel)?.setShowHidden(on)
        if activeVis == nil {
            let row = table.selectedRow
            let node = row >= 0 && row < rows.count ? rows[row].node : nil
            table.deselectAll(nil)   // the selected line can disappear
            rebuild(selecting: node)
        } else {
            refresh()
        }
        updateChips()
    }

    @objc func clearLimits() {
        limits = Limits()
        filtersChanged()
    }

    @objc func includeAllKinds() { onlyFolders = nil; filtersChanged() }

    @objc func hiddenCommand() { setShowHidden(!showHidden) }
    @objc func includeHidden() { setShowHidden(true) }

    @objc func ignoreCase() { caseSensitive = false; filtersChanged() }

    @objc func queryChanged() { deniedFilter = nil; refresh() }

    func controlTextDidChange(_ obj: Notification) { browsing = false; deniedFilter = nil; refresh() }

    /// `keeping`: a folder to select again in the new rows, if they show it.
    /// `toggled`: folders opened or closed by hand, to keep. `done`: called when the new rows are in place.
    func refresh(keeping: Int32? = nil, toggled kept: Set<Int32> = [], done: (() -> Void)? = nil) {
        guard let ix = index else { return }
        pending?.cancel()
        let q = field.stringValue
        if let mac = deniedFilter {
            showEmpty(nil)
            let (vis, hits) = ix.matchDenied(mac: mac, showHidden: showHidden)
            activeQuery = ""
            activeLimits = Limits()
            activeVis = vis
            toggled = kept
            rows = ix.rows(matches: vis, expanded: [], toggled: kept, order: order, showHidden: showHidden)
            table.reloadData()
            matchInfo = (hits, "denied folders")
            matchRows = rows.indices.filter { rows[$0].matched }
            if !rows.isEmpty { table.selectRowIndexes([0], byExtendingSelection: false) }
            updatePills()
            refreshPathBar()
            done?()
            return
        }
        let lim = limits
        let name = q.count < minQueryLength ? "" : q
        if name.isEmpty && !filtering {
            showEmpty(nil)
            activeQuery = ""
            activeLimits = Limits()
            activeVis = nil
            rows = ix.rows(matches: nil, expanded: expanded, order: order, showHidden: showHidden, root: focus)
            table.reloadData()
            matchInfo = nil
            matchRows = []
            updatePills()
            if table.selectedRow < 0 && !rows.isEmpty { table.selectRowIndexes([0], byExtendingSelection: false) }
            if let i = rows.firstIndex(where: { $0.node == keeping }) { select(i) }
            refreshPathBar()
            done?()
            return
        }
        let cs = caseSensitive
        let ww = wholeWord
        let only = onlyFolders
        let ord = order
        let sh = showHidden
        let top = focus
        var item: DispatchWorkItem!
        item = DispatchWorkItem { [weak self] in
            let (vis, hits) = ix.match(name, caseSensitive: cs, wholeWord: ww, showHidden: sh, folders: only, limits: lim, under: top)
            let r = ix.rows(matches: vis, expanded: [], toggled: kept, order: ord, showHidden: sh, root: top)
            DispatchQueue.main.async {
                guard let self, !item.isCancelled else { return }
                self.activeQuery = name
                self.activeLimits = lim
                self.activeCase = cs
                self.activeWord = ww
                self.activeVis = vis
                self.toggled = kept
                self.rows = hits > 0 ? r : []
                self.table.reloadData()
                self.matchInfo = (hits, "matches")
                self.matchRows = r.indices.filter { r[$0].matched }
                self.showEmpty(hits > 0 ? nil : name)
                let first = self.rows.firstIndex { $0.node == keeping } ?? self.matchRows.first ?? 0
                if hits > 0 {
                    self.table.selectRowIndexes([first], byExtendingSelection: false)
                    self.table.scrollRowToVisible(first)
                }
                self.updatePills()
                self.refreshPathBar()
                done?()
            }
        }
        pending = item
        queue.async(execute: item)
    }

    /// The "no match" screen for `query`, or the tree again when `query` is nil.
    func showEmpty(_ query: String?) {
        emptyView.isHidden = query == nil
        scroll.isHidden = query != nil
        if query != nil { sticky.isHidden = true; sticky.lines = [] }
        guard let query, let ix = index else { return }
        emptyTitle.stringValue = query.isEmpty ? "Nothing passes these filters" : "No match for “\(query)”"
        let unread = ix.unexplored.lazy.filter { $0 }.count
        emptyNote.stringValue = unread == 0 ? "Only names are searched, not the content of files."
            : "Only names are searched. \(unread.grouped) folders are not read yet (orange icon): "
              + "their content is not in the search."

        // One button for each option that can hide a result.
        var buttons: [NSButton] = []
        if !showHidden { buttons.append(NSButton(title: "Include hidden files", target: self, action: #selector(includeHidden))) }
        if caseSensitive { buttons.append(NSButton(title: "Ignore case", target: self, action: #selector(ignoreCase))) }
        if wholeWord { buttons.append(NSButton(title: "Search parts of words", target: self, action: #selector(searchParts))) }
        if onlyFolders != nil {
            buttons.append(NSButton(title: "Include files and folders", target: self, action: #selector(includeAllKinds)))
        }
        if limits.isActive {
            buttons.append(NSButton(title: "Any size, any files", target: self, action: #selector(clearLimits)))
        }
        if focus != 0 {
            buttons.append(NSButton(title: "Exit focus  esc", target: self, action: #selector(exitFocus)))
        }
        buttons.append(NSButton(title: focus != 0 ? "Clear search" : "Clear search  esc", target: self, action: #selector(clearSearch)))
        emptyActions.arrangedSubviews.forEach { $0.removeFromSuperview() }
        buttons.forEach { emptyActions.addArrangedSubview($0) }
    }

    /// Escape: leave the focus first. The next one clears the search and the filters.
    func escape() {
        if focus != 0 {
            exitFocus()
        } else if !field.stringValue.isEmpty || filtering || deniedFilter != nil {
            clearSearch()
        }
    }

    /// A result that the user chose (list or arrow keys) stays selected, with its folders open.
    @objc func clearSearch() {
        let inList = window.firstResponder === table
        let row = table.selectedRow
        var kept: Int32?
        if let ix = index, matchInfo != nil, inList || browsing, row >= 0, row < rows.count {
            kept = rows[row].node
            var p = ix.parent[Int(rows[row].node)]
            while p > 0 { expanded.insert(p); p = ix.parent[Int(p)] }
            expanded.remove(0)   // for the root, the set means "closed"
        }
        field.stringValue = ""
        deniedFilter = nil
        resetFilters()
        refresh(keeping: kept)
        if !inList { window.makeFirstResponder(field) }
    }

    // MARK: Table

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        let view = StatusRowView()
        guard let ix = index, row < rows.count else { return view }
        let n = Int(rows[row].node)
        // Darker colors, so that the white text stays easy to read.
        if ix.denied[n] {
            view.accent = (ix.macBlocked[n] ? NSColor.systemRed : .systemGray).blended(withFraction: 0.15, of: .black) ?? .systemRed
        } else if ix.unexplored[n] {
            view.accent = NSColor.systemOrange.blended(withFraction: 0.2, of: .black) ?? .systemOrange
        }
        return view
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let ix = index else { return nil }
        let r = rows[row]
        if let key = tableColumn?.identifier.rawValue, key != "name" {
            let id = NSUserInterfaceItemIdentifier("count")
            let cell = (tableView.makeView(withIdentifier: id, owner: nil) as? CountCell) ?? {
                let c = CountCell(frame: .zero)
                c.identifier = id
                return c
            }()
            let n = Int(r.node)
            cell.total.font = .monospacedDigitSystemFont(ofSize: TextSize.points - 1, weight: .regular)
            cell.chevron.symbolConfiguration = .init(pointSize: 9 * TextSize.scale, weight: .bold)
            let isPartial = ix.partial[n] && !ix.denied[n] && !ix.unexplored[n]
            let atLeast = isPartial ? "≥ " : ""
            cell.toolTip = isPartial ? rowToolTip(missingText(r.node)) : nil
            if ix.denied[n] || ix.unexplored[n] {
                cell.toolTip = rowToolTip(ix.denied[n] ? "Unknown: " + deniedReason(r.node, in: ix, capital: false)
                    : "Unknown: not read yet. Press ⏎ to read this folder.")
                cell.total.stringValue = "?"   // blocked or not read: the value is not known
            } else if key == "size" {
                cell.total.stringValue = atLeast + ix.size[n].formatted(.byteCount(style: .file, spellsOutZero: false))
            } else {
                cell.total.stringValue = ix.isDir[n] ? atLeast + Int(ix.fileCount[n]).grouped : "1"
            }
            // Yellow mark on the value that passed a limit. Pale: a parent of a result that also passes.
            let passes = r.matched || isPassingParent(r.node)
            if passes, key == "size" ? activeLimits.minSize > 0 || activeLimits.maxSize < .max
                : activeLimits.minFiles > 0 || activeLimits.maxFiles < .max {
                cell.total.attributedStringValue = NSAttributedString(string: cell.total.stringValue, attributes: [
                    .font: cell.total.font!,
                    .backgroundColor: NSColor.systemYellow.withAlphaComponent(r.matched ? 1 : 0.3),
                    .foregroundColor: r.matched ? NSColor.black : NSColor.labelColor,
                ])
            }
            cell.depth = Int(r.depth)
            cell.chevron.image = (ix.isDir[n] && !ix.denied[n] && !isFocusRoot(r.node)) ? (r.open ? Symbols.chevronDown : Symbols.chevronRight) : nil
            cell.needsLayout = true
            return cell
        }
        let id = NSUserInterfaceItemIdentifier("cell")
        let cell = (tableView.makeView(withIdentifier: id, owner: nil) as? Cell) ?? {
            let c = Cell(frame: .zero)
            c.identifier = id
            return c
        }()
        cell.depth = Int(r.depth)
        cell.chevron.symbolConfiguration = .init(pointSize: 9 * TextSize.scale, weight: .bold)
        cell.icon.symbolConfiguration = .init(pointSize: TextSize.points, weight: .regular)
        let isDir = ix.isDir[Int(r.node)]
        let isDenied = ix.denied[Int(r.node)]
        cell.chevron.image = (isDir && !isDenied && !isFocusRoot(r.node)) ? (r.open ? Symbols.chevronDown : Symbols.chevronRight) : nil
        let name = r.node == ix.homeNode ? "~" : ix.name(of: r.node)
        let hidden = name.hasPrefix(".")
        (cell.icon.image, cell.icon.contentTintColor) = icon(of: r.node, in: ix, hidden: hidden)
        cell.icon.alphaValue = (hidden && !isDenied) ? hiddenIconAlpha : 1   // hidden items are dimmed, blocked ones are not
        cell.toolTip = rowToolTip(isDenied ? deniedReason(r.node, in: ix)
            : ix.unexplored[Int(r.node)] ? "Not read yet. Press ⏎ to read this folder."
            : ix.partial[Int(r.node)] ? missingText(r.node) : nil)
        let scanning = exploring.contains(r.node)
        cell.icon.isHidden = scanning
        if scanning { cell.spinner.startAnimation(nil) } else { cell.spinner.stopAnimation(nil) }
        cell.needsLayout = true

        let text = NSMutableAttributedString(string: name, attributes: [
            .font: NSFont.systemFont(ofSize: TextSize.points, weight: isDir ? .medium : .regular),
            .foregroundColor: (hidden && !isDenied) ? NSColor.secondaryLabelColor : NSColor.labelColor,
        ])
        // Empty folders have no value to mark: mark the whole name.
        if r.matched, let range = activeLimits.emptyFolders ? name.startIndex..<name.endIndex
            : activeQuery.isEmpty ? nil : highlightRange(in: name) {
            text.addAttributes([
                .backgroundColor: NSColor.systemYellow,
                .foregroundColor: NSColor.black,
            ], range: NSRange(range, in: name))
        }
        cell.label.attributedStringValue = text
        return cell
    }

    /// A parent in the results that reaches the minimums (and the name, if one is searched), but is not
    /// a result because something below it is one.
    private func isPassingParent(_ node: Int32) -> Bool {
        guard let ix = index, node != 0, activeLimits.minSize > 0 || activeLimits.minFiles > 0,
              onlyFolders != false, let vis = activeVis, vis[Int(node)] & 1 != 0,
              ix.inRange(node, activeLimits) else { return false }
        return activeQuery.isEmpty || highlightRange(in: ix.name(of: node)) != nil
    }

    /// Help text of a partial folder.
    private func missingText(_ node: Int32) -> String? {
        guard let ix = index else { return nil }
        let (names, total) = ix.missing(below: node)
        let more = total > names.count ? " and \((total - names.count).grouped) more" : ""
        return "Not included: " + names.joined(separator: ", ") + more
    }

    /// Part of `name` to highlight. In whole word mode, the first hit that is a whole word.
    private func highlightRange(in name: String) -> Range<String.Index>? {
        let options: String.CompareOptions = activeCase ? [] : [.caseInsensitive, .diacriticInsensitive]
        let isBreak: (Character) -> Bool = { " .-_".contains($0) }
        var from = name.startIndex
        while let r = name.range(of: activeQuery, options: options, range: from..<name.endIndex) {
            if !activeWord { return r }
            let startsWord = r.lowerBound == name.startIndex || isBreak(name[name.index(before: r.lowerBound)])
            if startsWord && (r.upperBound == name.endIndex || isBreak(name[r.upperBound])) { return r }
            from = name.index(after: r.lowerBound)
        }
        return nil
    }

    @objc func clicked() {
        guard let ix = index, let event = NSApp.currentEvent else { return }
        let row = table.clickedRow
        guard row >= 0, row < rows.count else { return }
        let r = rows[row]
        guard ix.isDir[Int(r.node)], !ix.denied[Int(r.node)] else { return }
        // The chevron is in both columns: test the one in the clicked cell.
        let column = table.clickedColumn
        guard column >= 0, let cell = table.view(atColumn: column, row: row, makeIfNecessary: false),
              let chevron = (cell as? Cell)?.chevron ?? (cell as? CountCell)?.chevron,
              chevron.frame.insetBy(dx: -3, dy: -4).contains(cell.convert(event.locationInWindow, from: nil)) else { return }
        toggle(r.node)
    }

    private func canFocus(_ node: Int32) -> Bool {
        guard let ix = index else { return false }
        let n = Int(node)
        return ix.isDir[n] && !ix.denied[n] && !ix.unexplored[n] && node != 0 && node != focus
    }

    /// Double-click: focus a folder. Other lines act like Enter.
    @objc func doubleClicked() {
        let row = table.clickedRow
        guard row >= 0, row < rows.count else { return }
        // Two quick clicks on a chevron only open and close the folder.
        let column = table.clickedColumn
        if let event = NSApp.currentEvent, column >= 0,
           let cell = table.view(atColumn: column, row: row, makeIfNecessary: false),
           let chevron = (cell as? Cell)?.chevron ?? (cell as? CountCell)?.chevron, chevron.image != nil,
           chevron.frame.insetBy(dx: -3, dy: -4).contains(cell.convert(event.locationInWindow, from: nil)) { return }
        select(row)
        if canFocus(rows[row].node) { focusSelected() } else { reveal() }
    }

    // MARK: Right-click menu

    /// Same commands as the key hints of the bottom bar, for the line under the pointer.
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let row = table.clickedRow
        guard let ix = index, row >= 0, row < rows.count else { return }
        select(row)
        let r = rows[row], n = Int(r.node)
        // The hints are part of the titles, not key equivalents: a mouse gesture cannot be one,
        // and all the hints must be in one column.
        func add(_ title: String, _ action: Selector, _ hint: String) {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            let style = NSMutableParagraphStyle()
            style.tabStops = [NSTextTab(textAlignment: .right, location: 190)]
            let text = NSMutableAttributedString(string: title + "\t" + hint, attributes: [
                .font: NSFont.menuFont(ofSize: 0), .paragraphStyle: style,
            ])
            text.addAttribute(.foregroundColor, value: NSColor.tertiaryLabelColor,
                              range: NSRange(location: text.length - (hint as NSString).length, length: (hint as NSString).length))
            item.attributedTitle = text
            menu.addItem(item)
        }
        if ix.unexplored[n] {
            add("Read Folder", #selector(reveal), "⏎")
        } else {
            if ix.isDir[n] && !ix.denied[n] && !isFocusRoot(r.node) {
                add(r.open ? "Close Folder" : "Open Folder", #selector(toggleSelected),
                    r.open ? "←" : "→")
            }
            if ix.macBlocked[n] && !isProtected(r.node, in: ix) {
                add("Open Privacy Settings…", #selector(reveal), "⏎")
            } else {
                add("Show in Finder", #selector(reveal), "⏎")
            }
        }
        add("Copy Path", #selector(copyPath), "⌘C")
        if canFocus(r.node) {
            add("Focus on Folder", #selector(focusSelected), "2×click")
        }
        if focus != 0 { add("Exit Focus", #selector(exitFocus), "esc") }
        if ix.denied[n] {   // why the folder is closed
            let why = NSMenuItem(title: deniedReason(r.node, in: ix),
                                 action: nil, keyEquivalent: "")   // no action: shown dimmed
            menu.insertItem(why, at: 0)
            menu.insertItem(.separator(), at: 1)
        }
    }

    // MARK: Focus

    /// Same icon and color in the tree and in the path line.
    private func icon(of node: Int32, in ix: Index, hidden: Bool) -> (NSImage?, NSColor) {
        let n = Int(node)
        let isDir = ix.isDir[n]
        let image: NSImage?
        if node == 0 {
            image = ix.partial[0] ? Symbols.partialDisk : Symbols.disk
        } else if ix.denied[n] {
            image = Symbols.deniedFolder
        } else if ix.unexplored[n] {
            image = Symbols.unexploredFolder
        } else if isDir && ix.partial[n] {
            image = hidden ? Symbols.partialHiddenFolder : Symbols.partialFolder
        } else if isDir {
            image = hidden ? Symbols.hiddenFolder : Symbols.folder
        } else {
            image = hidden ? Symbols.hiddenFile : Symbols.file
        }
        let color: NSColor = ix.denied[n] ? (ix.macBlocked[n] ? .systemRed : .systemGray)
            : ix.unexplored[n] ? .systemOrange
            : (isDir ? .systemBlue : .secondaryLabelColor)
        return (image, color)
    }

    /// "/ › Users › ~ › folder        Exit focus  esc": each parent is a button that moves the focus up to it.
    func updateCrumbs() {
        var nodes: [Int32] = []
        if let ix = index, focus != 0 {
            var p = focus
            while p > 0 { nodes.append(p); p = ix.parent[Int(p)] }
            nodes.append(0)
            nodes.reverse()
        }
        let path = nodes.isEmpty ? "" : index!.path(of: focus)
        let state = path + nodes.map { index!.partial[Int($0)] ? "?" : "." }.joined()   // the icons can change too
        guard nodes != crumbNodes || state != crumbState else { return }
        crumbNodes = nodes
        crumbState = state
        crumbs.isHidden = nodes.isEmpty
        wholeLabel.isHidden = !nodes.isEmpty
        crumbs.views.forEach { $0.removeFromSuperview() }
        guard let ix = index, !nodes.isEmpty else { return }
        for (i, node) in nodes.enumerated() {
            let last = i == nodes.count - 1
            let title = node == 0 ? "" : node == ix.homeNode ? "~" : (ix.path(of: node) as NSString).lastPathComponent
            if i > 0 {
                let chevron = NSImage(systemSymbolName: "chevron.right", accessibilityDescription: nil)?
                    .withSymbolConfiguration(.init(pointSize: 8, weight: .semibold))
                let separator = NSImageView(image: chevron ?? NSImage())
                separator.setAccessibilityElement(false)
                separator.contentTintColor = .tertiaryLabelColor
                crumbs.addView(separator, in: .leading)
            }
            let button = CrumbButton(title: title, target: self, action: #selector(crumbClicked(_:)))
            button.current = last
            (button.image, button.contentTintColor) = icon(of: node, in: ix, hidden: title.hasPrefix("."))
            button.imagePosition = node == 0 ? .imageOnly : .imageLeading
            button.imageHugsTitle = true
            button.isBordered = false
            button.tag = Int(node)
            button.refusesFirstResponder = true
            button.attributedTitle = NSAttributedString(string: node == 0 ? "" : " " + title, attributes: [
                .font: NSFont.systemFont(ofSize: 12, weight: last ? .semibold : .medium),
                .foregroundColor: NSColor.labelColor,
            ])
            button.setAccessibilityLabel(node == 0 ? "Whole tree" : last ? "Focused folder \(title)" : "Focus on \(title)")
            button.toolTip = last ? path : "Focus on \((ix.path(of: node) as NSString).abbreviatingWithTildeInPath)"
            button.cell?.lineBreakMode = .byTruncatingMiddle
            // Long path: the parents shorten first, the focused folder last.
            button.setContentCompressionResistancePriority(NSLayoutConstraint.Priority(last ? 490 : 480), for: .horizontal)
            button.widthAnchor.constraint(greaterThanOrEqualToConstant: 22).isActive = true
            crumbs.addView(button, in: .leading)
        }
        let close = CrumbButton(title: "", target: self, action: #selector(exitFocus))
        close.isBordered = false
        close.refusesFirstResponder = true
        let text = NSMutableAttributedString(string: "Exit focus  ", attributes: [
            .font: NSFont.systemFont(ofSize: 11, weight: .medium), .foregroundColor: NSColor.labelColor,
        ])
        text.append(NSAttributedString(string: "esc", attributes: [
            .font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.secondaryLabelColor,
        ]))
        close.attributedTitle = text
        close.setAccessibilityLabel("Exit focus")
        crumbs.addView(close, in: .trailing)
    }

    /// A parent in the path line: focus it, with the folder that was focused selected. "/" is the full tree.
    @objc func crumbClicked(_ sender: NSButton) {
        let node = Int32(sender.tag), old = focus
        guard let ix = index, node != old else { return }
        if node == 0 { exitFocus(); return }
        var p = ix.parent[Int(old)]
        while p > 0 && p != node { expanded.insert(p); p = ix.parent[Int(p)] }
        expanded.insert(old)
        focus = node
        toggled = []
        table.deselectAll(nil)
        window.makeFirstResponder(table)
        refreshFocused(keeping: old)
    }

    /// Show the rows of a new focus. With no result the list is hidden, so the keys (Escape) go to the field.
    private func refreshFocused(keeping: Int32? = nil, noResult: (() -> Void)? = nil) {
        refresh(keeping: keeping) { [weak self] in
            guard let self, self.rows.isEmpty else { return }
            self.window.makeFirstResponder(self.field)
            noResult?()
        }
    }

    private func isFocusRoot(_ node: Int32) -> Bool { focus != 0 && node == focus }

    @objc func focusSelected() {
        let row = table.selectedRow
        guard row >= 0, row < rows.count else { return }
        let foundByName = activeVis != nil && rows[row].matched && !field.stringValue.isEmpty
        focus = rows[row].node
        deniedFilter = nil       // the search and the filters stay, inside the folder
        toggled = []
        table.deselectAll(nil)
        table.scroll(NSPoint(x: 0, y: -(table.headerView?.frame.height ?? 0)))   // the first row, below the header
        window.makeFirstResponder(table)
        // The folder itself was the result, and nothing inside it is: show its content.
        refreshFocused(noResult: !foundByName ? nil : { [weak self] in
            guard let self else { return }
            self.field.stringValue = ""
            self.window.makeFirstResponder(self.table)
            self.refreshFocused()
        })
    }

    /// Full tree again, with the folder that was focused selected.
    @objc func exitFocus() {
        guard let ix = index, focus != 0 else { return }
        let node = focus
        focus = 0
        expanded.remove(0)   // for the root, the set means "closed"
        var p = ix.parent[Int(node)]
        while p > 0 { expanded.insert(p); p = ix.parent[Int(p)] }
        expanded.insert(node)
        table.deselectAll(nil)
        refresh(keeping: node)
    }

    @objc func toggleSelected() {
        let row = table.selectedRow
        guard row >= 0, row < rows.count else { return }
        toggle(rows[row].node)
    }

    /// A system folder that System Integrity Protection closes: no setting and no account opens it.
    /// The flag alone is not enough: some restricted folders outside /System/Library open with Full Disk Access.
    private func isProtected(_ node: Int32, in ix: Index) -> Bool {
        guard ix.macBlocked[Int(node)] else { return false }
        let path = ix.path(of: node)
        var info = stat()
        return path.hasPrefix("/System/Library/") && lstat(path, &info) == 0 && info.st_flags & UInt32(SF_RESTRICTED) != 0
    }

    private func deniedReason(_ node: Int32, in ix: Index, capital: Bool = true) -> String {
        let reason = isProtected(node, in: ix) ? "blocked by macOS (system protection)"
            : ix.macBlocked[Int(node)] ? "blocked by macOS" : "no permission"
        return capital ? reason.prefix(1).uppercased() + reason.dropFirst() : reason
    }

    func openPrivacySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
            NSWorkspace.shared.open(url)
        }
    }

    /// Enter, or double-click on a file: show the item in Finder.
    /// For a folder blocked by macOS, open the privacy settings to give access.
    /// A folder protected by macOS has no such setting: it is shown in Finder like any other item.
    @objc func reveal() {
        guard let ix = index else { return }
        let row = table.selectedRow
        guard row >= 0, row < rows.count else { return }
        if ix.unexplored[Int(rows[row].node)] {
            explore(rows[row].node)
            return
        }
        if ix.macBlocked[Int(rows[row].node)] && !isProtected(rows[row].node, in: ix) {
            openPrivacySettings()
            return
        }
        let url = URL(fileURLWithPath: ix.path(of: rows[row].node))
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    // MARK: Keyboard in the search field

    func control(_ control: NSControl, textView: NSTextView, doCommandBy sel: Selector) -> Bool {
        switch sel {
        case #selector(NSResponder.moveDown(_:)): browsing = true; move(1); return true
        case #selector(NSResponder.moveUp(_:)): browsing = true; move(-1); return true
        case #selector(NSResponder.insertNewline(_:)): reveal(); return true
        case #selector(NSResponder.moveLeft(_:)): return (browsing || field.stringValue.isEmpty) && arrow(-1)
        case #selector(NSResponder.moveRight(_:)): return (browsing || field.stringValue.isEmpty) && arrow(1)
        case #selector(NSResponder.cancelOperation(_:)):
            escape()
            return true
        default: return false
        }
    }

    /// Left / right arrow, like Finder: right opens a folder (or goes to its first child),
    /// left closes it (or goes to its parent). Works in the tree and in search results.
    func arrow(_ dir: Int) -> Bool {
        guard let ix = index else { return false }
        let row = table.selectedRow
        guard row >= 0, row < rows.count else { return false }
        let r = rows[row]
        let isOpenable = ix.isDir[Int(r.node)] && !ix.denied[Int(r.node)]
        if dir > 0 {
            guard isOpenable else { return true }
            if !r.open {
                toggle(r.node)
            } else if row + 1 < rows.count, rows[row + 1].depth > r.depth {
                select(row + 1)
            }
        } else {
            if isOpenable && r.open {
                toggle(r.node)
            } else if let p = rows[..<row].lastIndex(where: { $0.depth < r.depth }) {
                select(p)
            }
        }
        return true
    }

    /// Open or close a folder, and keep it selected.
    private func toggle(_ node: Int32) {
        if isFocusRoot(node) { return }
        if index?.unexplored[Int(node)] == true {
            explore(node)
            return
        }
        if activeVis != nil {
            toggled.formSymmetricDifference([node])
        } else {
            expanded.formSymmetricDifference([node])
        }
        rebuild(selecting: node)
    }

    /// Close all folders. The tree goes back to its view at launch: home open, the rest closed.
    /// In search results, only the first level stays.
    @objc func collapseAll() {
        guard let ix = index else { return }
        if let vis = activeVis {
            toggled = Set((1..<max(ix.count, 1)).filter { ix.isDir[$0] && vis[$0] & 1 != 0 }.map { Int32($0) })
        } else if focus != 0 {
            expanded = expanded.filter { !ix.isBelow($0, focus) }
        } else {
            expanded = ix.aboveHome.subtracting([0]).union([ix.homeNode])
        }
        table.deselectAll(nil)
        rebuild(selecting: focus != 0 ? focus : activeVis == nil ? ix.homeNode : 0)
    }

    /// Build the lines again from the current results or tree, without a new search.
    private func rebuild(selecting node: Int32?) {
        guard let ix = index else { return }
        if let vis = activeVis {
            rows = ix.rows(matches: vis, expanded: [], toggled: toggled, order: order, showHidden: showHidden, root: focus)
            matchRows = rows.indices.filter { rows[$0].matched }
        } else {
            rows = ix.rows(matches: nil, expanded: expanded, order: order, showHidden: showHidden, root: focus)
        }
        table.reloadData()
        if let node, let i = rows.firstIndex(where: { $0.node == node }) { select(i) }
        updatePills()
        refreshPathBar()
    }

    static func order(for sort: NSSortDescriptor?) -> Order {
        guard let sort else { return .name }
        if sort.key == "size" { return sort.ascending ? .smallest : .largest }
        if sort.key == "files" { return sort.ascending ? .fewestFiles : .mostFiles }
        return sort.ascending ? .name : .nameReversed
    }

    func tableView(_ tableView: NSTableView, sortDescriptorsDidChange old: [NSSortDescriptor]) {
        let row = table.selectedRow
        let node = row >= 0 && row < rows.count ? rows[row].node : nil
        order = Controller.order(for: table.sortDescriptors.first)
        rebuild(selecting: node)
    }

    private func select(_ row: Int) {
        table.selectRowIndexes([row], byExtendingSelection: false)
        table.scrollRowToVisible(row)
    }

    /// ⌘C: copy the selected text if there is some, else the full path of the selected line.
    @objc func copyCommand() {
        if let tv = window.firstResponder as? NSTextView, tv.selectedRange().length > 0 {
            tv.copy(nil)
            return
        }
        copyPath()
    }

    /// Copy the full path of the selected line, and say so in the bottom bar for one second.
    @objc func copyPath() {
        guard let ix = index else { return }
        let row = table.selectedRow
        guard row >= 0, row < rows.count else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(ix.path(of: rows[row].node), forType: .string)
        setPath("Copied ✓")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.refreshPathBar() }
    }

    @objc func focusField() {
        window.makeFirstResponder(field)
        field.selectText(nil)
    }

    /// ↑ / ↓. In search results: jump to the previous / next match (parent lines are skipped).
    /// In the plain tree: go to the previous / next line.
    func move(_ delta: Int) {
        guard !rows.isEmpty else { return }
        // Inside a folder opened by hand there are no matches: move line by line.
        let cur = table.selectedRow
        let next = min(max(cur + delta, 0), rows.count - 1)
        let browsing = [cur, next].contains { (row: Int) -> Bool in
            guard let v = activeVis, row >= 0, row < rows.count else { return false }
            return v[Int(rows[row].node)] & 1 == 0
        }
        if matchInfo != nil && !browsing {
            guard !matchRows.isEmpty else { return }
            let i = delta > 0 ? lowerBoundIndex(cur + 1) : lowerBoundIndex(cur) - 1
            if i >= 0 && i < matchRows.count { select(matchRows[i]) }
            return
        }
        select(min(max(table.selectedRow + delta, 0), rows.count - 1))
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    var controller: Controller!

    func applicationDidFinishLaunching(_ notification: Notification) {
        controller = Controller()
        buildMenu()
        controller.launch()
        controller.show()
        Update.check { [weak controller] version in controller?.showUpdate(version) }
    }

    func applicationWillTerminate(_ notification: Notification) { controller.saveIndex(wait: true) }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    private func buildMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem()
        main.addItem(appItem)
        let appMenu = NSMenu()
        let rescan = NSMenuItem(title: "Refresh", action: #selector(Controller.rescan), keyEquivalent: "r")
        rescan.target = controller
        appMenu.addItem(rescan)
        for (title, action) in [("Choose What to Scan…", #selector(Controller.chooseScan)),
                                ("Read the Rest of ~", #selector(Controller.scanAllHome)),
                                ("Read the Rest of the Disk", #selector(Controller.scanAllDisk))] {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = controller
            appMenu.addItem(item)
        }
        let stop = NSMenuItem(title: "Stop Scan", action: #selector(Controller.stopScanAll), keyEquivalent: "")
        stop.target = controller
        appMenu.addItem(stop)
        appMenu.addItem(withTitle: "Quit Arbo", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu

        let editItem = NSMenuItem()
        main.addItem(editItem)
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        let copy = NSMenuItem(title: "Copy (path if no text selected)", action: #selector(Controller.copyCommand), keyEquivalent: "c")
        copy.target = controller
        edit.addItem(copy)
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        let find = NSMenuItem(title: "Find", action: #selector(Controller.focusField), keyEquivalent: "f")
        find.target = controller
        edit.addItem(find)
        let hidden = NSMenuItem(title: "Show or Hide Hidden Items", action: #selector(Controller.hiddenCommand), keyEquivalent: ".")
        hidden.keyEquivalentModifierMask = [.command, .shift]   // as in Finder
        hidden.target = controller
        edit.addItem(hidden)
        let collapse = NSMenuItem(title: "Collapse All", action: #selector(Controller.collapseAll),
                                  keyEquivalent: String(UnicodeScalar(NSLeftArrowFunctionKey)!))
        collapse.keyEquivalentModifierMask = [.command, .option]
        collapse.target = controller
        edit.addItem(collapse)
        for (title, action, key) in [("Larger Text", #selector(Controller.largerText), "+"),
                                     ("Smaller Text", #selector(Controller.smallerText), "-"),
                                     ("Normal Text Size", #selector(Controller.normalText), "0")] {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
            item.target = controller
            edit.addItem(item)
        }
        editItem.submenu = edit
        NSApp.mainMenu = main
    }
}
