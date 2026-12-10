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

/// True in the App Store test build (`./build.sh --sandbox`).
let isSandboxed = ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"] != nil

/// The real home folder. In the sandbox, `NSHomeDirectory()` is the private folder of the app.
let userHome: String = {
    guard isSandboxed, let user = getpwuid(getuid()) else { return NSHomeDirectory() }
    return String(cString: user.pointee.pw_dir)
}()

/// In the sandbox the user must select what the app can read. The choice is kept as a bookmark.
/// Returns false when the user cancels.
func grantAccess() -> Bool {
    guard isSandboxed else { return true }
    let key = "access"
    var stale = false
    if let data = UserDefaults.standard.data(forKey: key),
       let url = try? URL(resolvingBookmarkData: data, options: .withSecurityScope, bookmarkDataIsStale: &stale),
       !stale, url.startAccessingSecurityScopedResource() {
        NSLog("ls: access restored for %@", url.path)
        return true
    }
    let panel = NSOpenPanel()
    panel.canChooseFiles = false
    panel.canChooseDirectories = true
    panel.directoryURL = URL(fileURLWithPath: "/")
    panel.message = "ls reads file names and sizes only. Click “Give Access” to let it explore the whole disk."
    panel.prompt = "Give Access"
    NSApp.activate(ignoringOtherApps: true)
    guard panel.runModal() == .OK, let url = panel.url else { return false }
    // The panel already gives access for this launch. The bookmark gives it for the next ones.
    do {
        let data = try url.bookmarkData(options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess])
        UserDefaults.standard.set(data, forKey: key)
    } catch { NSLog("ls: access not saved: %@", "\(error)") }
    NSLog("ls: access given to %@", url.path)
    return true
}
