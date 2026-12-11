import AppKit

// Command line modes, for tests and speed checks. No window.
//   Arbo --selftest        check the search on a small temporary tree
//   Arbo --bench [folder]    time the scan and some searches (default: home folder)

func selftest() -> Bool {
    let fm = FileManager.default
    let tmp = ProcessInfo.processInfo.environment["TMPDIR"] ?? NSTemporaryDirectory()
    let root = (tmp as NSString).appendingPathComponent("arbo-selftest-\(getpid())")
    try? fm.removeItem(atPath: root)
    func touch(_ p: String) {
        let full = root + "/" + p
        try! fm.createDirectory(atPath: (full as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        let fd = open(full, O_CREAT | O_WRONLY, 0o644)
        precondition(fd >= 0, "cannot create \(full)")
        close(fd)
    }
    touch("a/b/foo.txt"); touch("a/c/bar.txt"); touch("d/FOO.md")
    touch("node_modules/x/foo.js"); touch(".git/foo")
    touch("a/node_modules/y/z.js")
    touch("s/ab"); touch("s/cd")   // "ab" and "cd" sit side by side: "bc" must not match across them
    touch("locked/secret.txt")
    chmod(root + "/locked", 0)    // the scan cannot open this folder: it must be marked denied
    defer { chmod(root + "/locked", 0o755); try? fm.removeItem(atPath: root) }

    let ix = Index.scan(rootPath: root, rootName: "root")
    func matchRowsNode(_ name: String) -> Int32 { (0..<Int32(ix.count)).first { ix.name(of: $0) == name }! }
    let (vis, hits) = ix.match("foo")
    let got = ix.rows(matches: vis, expanded: []).map { "\($0.depth):\(ix.name(of: $0.node))\($0.matched ? "*" : "")" }
    let want = ["0:root", "1:a", "2:b", "3:foo.txt*", "1:d", "2:FOO.md*"]
    var ok = true
    if ix.deniedCount != 1 { print("FAIL deniedCount: \(ix.deniedCount), want 1"); ok = false }
    let deniedRows = ix.rows(matches: ix.matchDenied().vis, expanded: []).map { ix.name(of: $0.node) }
    if deniedRows != ["root", "locked"] { print("FAIL denied rows: \(deniedRows)"); ok = false }
    let lockedNode = ix.rows(matches: ix.matchDenied().vis, expanded: []).last!.node
    if ix.macBlocked[Int(lockedNode)] { print("FAIL: chmod 000 folder must be 'no permission', not 'blocked by macOS'"); ok = false }
    if ix.macBlockedCount != 0 { print("FAIL macBlockedCount: \(ix.macBlockedCount), want 0"); ok = false }
    if ix.matchDenied(mac: false).hits != 1 || ix.matchDenied(mac: true).hits != 0 { print("FAIL denied filter by cause"); ok = false }
    if got != want { print("FAIL rows\n  got:  \(got)\n  want: \(want)"); ok = false }
    if hits != 2 { print("FAIL hits: \(hits), want 2"); ok = false }
    if ix.match("foo", folders: true).hits != 0 || ix.match("foo", folders: false).hits != 2 { print("FAIL file / folder filter"); ok = false }
    // Limits: only the deepest items that pass are results.
    let large = ix.match("", limits: Limits(minSize: 1))
    let bigNames = ix.rows(matches: large.vis, expanded: []).filter { $0.matched }.map { ix.name(of: $0.node) }
    if bigNames.contains("a") || large.hits != bigNames.count { print("FAIL size limit: \(bigNames)"); ok = false }
    let many = ix.match("", limits: Limits(minFiles: 1))
    let manyNames = ix.rows(matches: many.vis, expanded: []).filter { $0.matched }.map { ix.name(of: $0.node) }
    if manyNames.contains("a") || !manyNames.contains("b") { print("FAIL files limit: \(manyNames)"); ok = false }
    func dirs(_ l: Limits) -> Set<String> {
        let m = ix.match("", limits: l).vis
        return Set((1..<ix.count).filter { m[$0] & 2 != 0 }.map { ix.name(of: Int32($0)) })
    }
    let two = dirs(Limits(minFiles: 2, maxFiles: 2)), small = dirs(Limits(maxFiles: 1))
    if two != ["a", "s"] || !small.isSuperset(of: ["b", "c", "d"]) || small.contains("locked") || small.contains("a") || small.contains("foo.txt") {
        print("FAIL file range: \(two) \(small)"); ok = false
    }
    if ix.match("", limits: Limits(maxSize: -1)).hits != 0 { print("FAIL size maximum"); ok = false }
    if ix.match("foo", limits: Limits(minSize: 1 << 40)).hits != 0 { print("FAIL name with size limit"); ok = false }
    // Sizes as typed in the filter fields. A number alone is in MB.
    for (text, want) in [("500 MB", 500_000_000), ("2g", 2_000_000_000), ("1,5 GB", 1_500_000_000), ("10", 10_000_000),
                         ("300kb", 300_000), ("0 B", 0)] as [(String, Int64)] where FilterPanel.bytes(text) != want {
        print("FAIL size text: \(text)"); ok = false
    }
    // Thousands separators depend on the region. Without them a large value would silently become small.
    for (text, mark, want) in [("1,000 MB", ".", 1_000_000_000), ("1,000 MB", ",", 1_000_000), ("1.000 MB", ",", 1_000_000_000),
                               ("1.234 MB", ".", 1_234_000), ("1,234.5 kB", ".", 1_234_500), ("0,500 GB", ".", 500_000_000)]
        as [(String, String, Int64)] where FilterPanel.bytes(text, decimal: mark) != want {
        print("FAIL size separators: \(text) \(mark)"); ok = false
    }
    for (text, mark) in [("1.500 GB", ","), ("1,500 GB", ".")] where FilterPanel.bytes(text, decimal: mark) != nil {
        print("FAIL ambiguous size: \(text) \(mark)"); ok = false
    }
    if ["1000", "1 000", "1,000", "1.000.000"].map(FilterPanel.wholeNumber) != [1000, 1000, 1000, 1_000_000] { print("FAIL file counts"); ok = false }
    for text in ["1.5", "2,5", "-1", "1,00", ""] where FilterPanel.wholeNumber(text) != nil { print("FAIL bad file count: \(text)"); ok = false }
    for text in ["", "MB", "2 XB", "-1", "1.2.3", "2 GBB"] where FilterPanel.bytes(text) != nil { print("FAIL bad size text: \(text)"); ok = false }
    let none = ix.match("zzz")
    if ix.rows(matches: none.vis, expanded: []).count != 1 { print("FAIL empty result"); ok = false }
    let full = ix.rows(matches: nil, expanded: []).map { ix.name(of: $0.node) }
    // Open and close folders in the results
    let names: ([Row]) -> [String] = { $0.map { ix.name(of: $0.node) } }
    let a = matchRowsNode("a"), s = matchRowsNode("s")
    let closed = names(ix.rows(matches: vis, expanded: [], toggled: [a]))
    if closed != ["root", "a", "d", "FOO.md"] { print("FAIL close in results: \(closed)"); ok = false }
    let sOnly = ix.match("s")   // folder "s" matches, its files do not
    let peek = names(ix.rows(matches: sOnly.vis, expanded: [], toggled: [s]))
    if !peek.contains("ab") || !peek.contains("cd") { print("FAIL open a matched folder: \(peek)"); ok = false }
    // Case-sensitive search
    let upper = ix.rows(matches: ix.match("FOO", caseSensitive: true).vis, expanded: []).filter { $0.matched }.map { ix.name(of: $0.node) }
    if upper != ["FOO.md"] { print("FAIL case-sensitive FOO: \(upper)"); ok = false }
    let lowerOnly = ix.rows(matches: ix.match("foo", caseSensitive: true).vis, expanded: []).filter { $0.matched }.map { ix.name(of: $0.node) }
    if lowerOnly != ["foo.txt"] { print("FAIL case-sensitive foo: \(lowerOnly)"); ok = false }
    if ix.match("bc", caseSensitive: true).hits != 0 || ix.match("BC").hits != 0 || ix.match("bc").hits != 0 {
        print("FAIL: \"bc\" matched across two names"); ok = false
    }
    if ix.match("Ab", caseSensitive: true).hits != 0 || ix.match("AB").hits != 1 { print("FAIL case-sensitive ab"); ok = false }
    // Whole word
    func found(_ q: String) -> [String] {
        ix.rows(matches: ix.match(q, wholeWord: true).vis, expanded: []).filter { $0.matched }.map { ix.name(of: $0.node) }
    }
    if found("foo") != ["foo.txt", "FOO.md"] { print("FAIL word foo: \(found("foo"))"); ok = false }
    if found("fo") != [] || found("oo") != [] || found("a") != ["a"] { print("FAIL word part: \(found("fo")) \(found("oo")) \(found("a"))"); ok = false }
    if found("txt") != ["foo.txt", "bar.txt"] { print("FAIL word txt: \(found("txt"))"); ok = false }
    // Files below each folder (node_modules, .git and the locked folder are not read)
    let totals = ["root", "a", "d", "s", "locked"].map { name in ix.fileCount[Int(matchRowsNode(name))] }
    if totals != [5, 2, 1, 2, 0] { print("FAIL file counts: \(totals)"); ok = false }
    // Sort order: folders first, then files
    func tree(_ o: Order) -> [String] { names(ix.rows(matches: nil, expanded: [], order: o)) }
    if tree(.nameReversed) != ["root", "s", "locked", "d", "a"] { print("FAIL reversed: \(tree(.nameReversed))"); ok = false }
    if tree(.mostFiles) != ["root", "a", "s", "d", "locked"] { print("FAIL most files: \(tree(.mostFiles))"); ok = false }
    if tree(.fewestFiles) != ["root", "locked", "d", "a", "s"] { print("FAIL fewest files: \(tree(.fewestFiles))"); ok = false }
    // Sizes on disk: a folder holds the sum of its content
    try! Data(count: 100_000).write(to: URL(fileURLWithPath: root + "/s/cd"))
    let sized = Index.scan(rootPath: root, rootName: "root")
    func node(_ name: String) -> Int32 { (0..<Int32(sized.count)).first { sized.name(of: $0) == name }! }
    let big = sized.size[Int(node("cd"))]
    if big < 100_000 || sized.size[Int(node("s"))] < big || sized.size[0] < sized.size[Int(node("s"))] { print("FAIL sizes: \(big)"); ok = false }
    let bySize = sized.rows(matches: nil, expanded: [node("s")], order: .largest).map { sized.name(of: $0.node) }
    if bySize.firstIndex(of: "s") != 1 || bySize.firstIndex(of: "cd")! > bySize.firstIndex(of: "ab")! { print("FAIL largest first: \(bySize)"); ok = false }
    // node_modules is not listed, but its bytes count in the parent folders
    try! Data(count: 200_000).write(to: URL(fileURLWithPath: root + "/a/node_modules/y/z.js"))
    let hidden = Index.scan(rootPath: root, rootName: "root")
    let aNode = (0..<Int32(hidden.count)).first { hidden.name(of: $0) == "a" }!
    if hidden.size[Int(aNode)] < 200_000 || hidden.size[0] < 300_000 { print("FAIL skipped sizes: \(hidden.size[Int(aNode)])"); ok = false }
    if hidden.match("z.js").hits != 0 || hidden.fileCount[Int(aNode)] != 2 { print("FAIL: node_modules is listed"); ok = false }
    // On-request folders are skipped, then added on demand
    let home = root + "/home"
    touch("home/Documents/sub/note.txt"); touch("home/z/other.txt")
    try! Data(count: 100_000).write(to: URL(fileURLWithPath: home + "/Documents/sub/note.txt"))
    let first = Index.scan(rootPath: home, rootName: "home")
    func at(_ x: Index, _ name: String) -> Int32 { (0..<Int32(x.count)).first { x.name(of: $0) == name }! }
    let docs = at(first, "Documents")
    if !first.unexplored[Int(docs)] || first.match("note").hits != 0 { print("FAIL: Documents was read"); ok = false }
    let grown = first.adding(Index.scan(rootPath: home + "/Documents", rootName: "Documents", isHome: false), at: docs)
    if grown.unexplored[Int(docs)] || grown.match("note").hits != 1 || grown.match("other").hits != 1
        || grown.path(of: at(grown, "note.txt")) != home + "/Documents/sub/note.txt"
        || grown.fileCount[0] != 2 || grown.size[0] < 100_000 || grown.size[Int(docs)] < 100_000 { print("FAIL explore"); ok = false }
    touch("home/Movies/TV/show.mov"); touch("home/Movies/clip.mov")
    let films = Index.scan(rootPath: home, rootName: "home")
    if !films.unexplored[Int(at(films, "TV"))] || films.match("show").hits != 0 || films.match("clip").hits != 1 { print("FAIL: Movies/TV was read"); ok = false }
    if Index.scan(rootPath: home, rootName: "home", explored: ["Movies/TV"]).match("show").hits != 1 { print("FAIL explored Movies/TV"); ok = false }
    try! fm.removeItem(atPath: home + "/Movies")
    let kept = Index.scan(rootPath: home, rootName: "home", explored: ["Documents"])
    if kept.match("note").hits != 1 { print("FAIL rescan of explored folder"); ok = false }
    // Tree from a higher folder: home is read, its neighbours wait
    touch("home/Users/me/deep/mine.txt"); touch("home/Users/other/theirs.txt"); touch("home/Apps/x/app.txt")
    let disk = Index.scanDisk(top: home, home: home + "/Users/me")
    if disk.path(of: disk.homeNode) != home + "/Users/me" || disk.match("mine").hits != 1
        || disk.match("theirs").hits != 0 || disk.match("app.txt").hits != 0
        || !disk.unexplored[Int(at(disk, "other"))] || !disk.unexplored[Int(at(disk, "Apps"))]
        || disk.aboveHome != [0, at(disk, "Users")] || disk.fileCount[Int(disk.homeNode)] != 1 { print("FAIL disk tree"); ok = false }
    if !disk.partial[0] || !disk.partial[Int(at(disk, "Users"))] || disk.partial[Int(disk.homeNode)] { print("FAIL partial marks"); ok = false }
    touch("home/Users/me/Library/x.txt"); touch("home/Users/me/p/Documents/y.txt")
    let lib = Index.scanDisk(top: home, home: home + "/Users/me")
    if !lib.unexplored[Int(at(lib, "Library"))] || !lib.partial[Int(lib.homeNode)] || lib.partial[Int(at(lib, "p"))]
        || lib.missing(below: lib.homeNode).names != ["Library"] { print("FAIL partial home"); ok = false }
    let opened = lib.adding(Index.scan(rootPath: home + "/Users/me/Library", isHome: false), at: at(lib, "Library"))
    if opened.partial[Int(opened.homeNode)] || !opened.partial[0] { print("FAIL partial after reading"); ok = false }
    try! fm.removeItem(atPath: home + "/Users/me/Library"); try! fm.removeItem(atPath: home + "/Users/me/p")
    for o: Order in [.name, .largest] {   // the lines at launch: home is visible and open
        let start = disk.rows(matches: nil, expanded: disk.aboveHome.subtracting([0]).union([disk.homeNode]), order: o)
        if !start.contains(where: { $0.node == disk.homeNode && $0.open }) { print("FAIL home is not open at launch"); ok = false }
    }
    let again = Index.scanDisk(top: home, home: home + "/Users/me", explored: [home + "/Apps"])
    if again.match("app.txt").hits != 1 { print("FAIL rescan keeps an opened folder"); ok = false }
    try! fm.removeItem(atPath: home)
    // Hidden items can be left out, in the tree and in the search
    touch(".dot/inside.txt"); touch("s/.secret")
    let dots = Index.scan(rootPath: root, rootName: "root")
    let sNode = (0..<Int32(dots.count)).first { dots.name(of: $0) == "s" }!
    let visible = dots.rows(matches: nil, expanded: [sNode], showHidden: false).map { dots.name(of: $0.node) }
    if visible.contains(".dot") || visible.contains(".secret") || !visible.contains("ab") { print("FAIL hide in tree: \(visible)"); ok = false }
    if dots.match("inside").hits != 1 || dots.match("inside", showHidden: false).hits != 0
        || dots.match("secret", showHidden: false).hits != 0 { print("FAIL hide in search"); ok = false }
    try! fm.removeItem(atPath: root + "/.dot"); try! fm.removeItem(atPath: root + "/s/.secret")
    // A type filter alone, without a search, gives results
    if ix.match("", folders: true).hits == 0 || ix.match("", folders: false).hits == 0 || ix.match("").hits != 0 { print("FAIL type filter alone"); ok = false }
    // The root can be closed, in the tree and in the results
    if names(ix.rows(matches: nil, expanded: [0])) != ["root"] { print("FAIL close root in tree"); ok = false }
    if names(ix.rows(matches: vis, expanded: [], toggled: [0])) != ["root"] { print("FAIL close root in results"); ok = false }
    if full != ["root", "a", "d", "locked", "s"] { print("FAIL collapsed tree: \(full)"); ok = false }
    let matchRows = ix.rows(matches: vis, expanded: [])
    if matchRows.count < 4 || ix.path(of: matchRows[3].node) != root + "/a/b/foo.txt" { print("FAIL path"); ok = false }
    // Focus: a folder is the top of the tree, and the search stays inside it
    let focused = names(ix.rows(matches: nil, expanded: [], root: a))
    if focused != ["a", "b", "c"] { print("FAIL focus tree: \(focused)"); ok = false }
    let inside = ix.match("foo", under: a)
    let insideRows = names(ix.rows(matches: inside.vis, expanded: [], root: a))
    if inside.hits != 1 || insideRows != ["a", "b", "foo.txt"] { print("FAIL focus search: \(insideRows)"); ok = false }
    // A stopped scan reads nothing more
    let stopped = CancelFlag(); stopped.isSet = true
    if Index.scan(rootPath: root, rootName: "root", cancel: stopped).count != 1 { print("FAIL: scan does not stop"); ok = false }
    // "Scan All": lists the unread folders of a branch, and reads them all.
    touch("home/Users/me/Library/x.txt"); touch("home/Users/other/theirs.txt"); touch("home/Apps/app.txt")
    var all = Index.scanDisk(top: home, home: home + "/Users/me")
    if all.unread(below: 0).count <= all.unread(below: all.homeNode).count
        || all.unread(below: 0, skipping: [home + "/Apps"]).count != all.unread(below: 0).count - 1 {
        print("FAIL: list of unread folders"); ok = false
    }
    for n in all.unread(below: 0) { all = all.adding(Index.scan(rootPath: all.path(of: n), isHome: false), at: n) }
    if !all.unread(below: 0).isEmpty || all.partial[0] { print("FAIL: scan all leaves unread folders"); ok = false }
    // The saved index comes back the same, and a damaged file is refused.
    let file = URL(fileURLWithPath: root + "/saved/index.bin")
    let before = Index.scanDisk(top: home, home: home + "/Users/me")
    try! before.save(to: file)
    if let back = Index.load(from: file) {
        if back.rootPath != before.rootPath || back.homeNode != before.homeNode || back.aboveHome != before.aboveHome
            || back.parent != before.parent || back.names != before.names || back.size != before.size
            || back.fileCount != before.fileCount || back.unexplored != before.unexplored || back.partial != before.partial
            || back.match("mine").hits != before.match("mine").hits { print("FAIL: saved index differs"); ok = false }
    } else { print("FAIL: saved index does not load"); ok = false }
    try! Data(contentsOf: file).dropLast(3).write(to: file)
    if Index.load(from: file) != nil { print("FAIL: damaged index loads"); ok = false }
    // A damaged value inside an array of the right size is refused too.
    try! before.save(to: file)
    var bytes = try! Data(contentsOf: file)
    let at = bytes.range(of: before.parent.withUnsafeBytes { Data($0) })!.lowerBound + 4
    bytes.replaceSubrange(at..<at + 4, with: [0xFF, 0xFF, 0xFF, 0x7F])
    try! bytes.write(to: file)
    if Index.load(from: file) != nil { print("FAIL: index with a damaged parent loads"); ok = false }
    // The swap after an update: folders opened meanwhile are read, and nodes are found by path.
    let library = home + "/Users/me/Library"
    let after = Index.scanDisk(top: home, home: home + "/Users/me")
    if after.unread(among: [library, home + "/gone"]) != [library] { print("FAIL: folders to read before the swap"); ok = false }
    let filled = after.reading([library])
    if !filled.unread(among: [library]).isEmpty || filled.match("x.txt").hits != 1 { print("FAIL: reading before the swap"); ok = false }
    // Content that is not saved: the tree is as before the folder was read.
    let forgot = filled.forgetting([library])
    if forgot.parent != after.parent || forgot.firstChild != after.firstChild || forgot.nextSibling != after.nextSibling
        || forgot.names != after.names || forgot.lower != after.lower || forgot.nameOff != after.nameOff
        || forgot.size != after.size || forgot.fileCount != after.fileCount || forgot.unexplored != after.unexplored
        || forgot.partial != after.partial || forgot.homeNode != after.homeNode { print("FAIL: forgetting a read folder"); ok = false }
    touch("home/Users/me/aaa/new.txt")   // shifts the node numbers
    let rescanned = Index.scanDisk(top: home, home: home + "/Users/me", explored: [home + "/Users/other"])
    let wider = filled.reading([home + "/Users/other"])
    let theirs = (0..<Int32(wider.count)).first { wider.name(of: $0) == "theirs.txt" }
    if let theirs, let moved = wider.node(theirs, in: rescanned) {
        if moved == theirs || rescanned.path(of: moved) != wider.path(of: theirs) { print("FAIL: node found at another path"); ok = false }
    } else { print("FAIL: node not found after the swap"); ok = false }
    try! fm.removeItem(atPath: home)

    for (tag, current, newer) in [("v0.2", "0.1", true), ("0.10", "0.9", true), ("1.0.1", "1.0", true), ("v1.0", "1.0.0", false),
                                  ("0.1", "0.2", false), ("nightly", "0.1", false), ("", "0.1", false)]
    where Update.isNewer(tag, than: current) != newer { print("FAIL: version \(tag) after \(current)"); ok = false }

    print(ok ? "PASS" : "FAILED")
    return ok
}

func bench(_ folder: String) {
    func ms(_ f: () -> Void) -> Double {
        let t = DispatchTime.now(); f()
        return Double(DispatchTime.now().uptimeNanoseconds - t.uptimeNanoseconds) / 1e6
    }
    var ix: Index!
    let scanMs = ms { ix = Index.scan(rootPath: folder) }
    print("scan \(folder): \(ix.count) items in \(String(format: "%.0f", scanMs)) ms, names \(ix.names.count / 1_000_000) MB")
    for q in ["re", "readme", "swift", "a", "zzzzqq"] {
        var hits = 0, lines = 0
        let t = ms {
            let (vis, h) = ix.match(q)
            hits = h
            lines = ix.rows(matches: vis, expanded: []).count
        }
        print("  \"\(q)\": \(hits) matches, \(lines) lines, \(String(format: "%.1f", t)) ms")
    }
}

setvbuf(stdout, nil, _IONBF, 0)
let args = CommandLine.arguments
if args.contains("--selftest") { exit(selftest() ? 0 : 1) }
if let i = args.firstIndex(of: "--bench") {
    bench(i + 1 < args.count ? args[i + 1] : NSHomeDirectory())
    exit(0)
}

let app = NSApplication.shared
app.setActivationPolicy(.regular)
let delegate = AppDelegate()
app.delegate = delegate
app.run()
