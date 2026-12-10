import Foundation

/// One line of the visible tree.
struct Row {
    var node: Int32
    var depth: Int16
    var open: Bool      // folder shows its children
    var matched: Bool   // name contains the query
}

/// Filters on the values of an item. Zero or false means no filter.
struct Limits: Equatable {
    var minSize: Int64 = 0       // bytes
    var minFiles = 0             // files in a folder, at all levels
    var maxSize = Int64.max      // bytes, `max`: no maximum
    var maxFiles = Int.max       // `max`: no maximum
    var emptyFolders = false     // folders with no file at all
    var isActive: Bool { self != Limits() }
}

/// Order of the items inside each folder. Folders always come before files.
enum Order { case name, nameReversed, mostFiles, fewestFiles, largest, smallest }

/// Set from the main thread to stop a scan. The scan thread reads it between two folders.
final class CancelFlag { var isSet = false }

/// In-memory file tree. Arrays of numbers, not objects: this makes scan and search fast.
/// A parent always has a smaller number than its children.
final class Index {
    let rootPath: String
    private(set) var parent: [Int32] = []
    private(set) var firstChild: [Int32] = []
    private(set) var nextSibling: [Int32] = []
    private(set) var isDir: [Bool] = []
    private(set) var denied: [Bool] = []      // macOS refused to open this folder
    private(set) var macBlocked: [Bool] = []   // denied by macOS privacy (EPERM), not by file rights (EACCES)
    private(set) var deniedCount = 0
    private(set) var macBlockedCount = 0       // part of `deniedCount`
    private(set) var unexplored: [Bool] = []   // not read yet: the user did not ask for it
    private(set) var rootError: Int32 = 0      // EPERM or EACCES when the scanned folder itself is refused
    private(set) var nameOff: [UInt32] = []   // start of each name in `names`
    private(set) var lowOff: [UInt32] = []    // start of each name in `lower`
    private(set) var names: [UInt8] = []      // names, original case, no separator
    private(set) var lower: [UInt8] = []      // names, lowercase, each ends with a 0 byte

    private(set) var fileCount: [Int32] = []   // files below each folder, at all levels

    private(set) var size: [Int64] = []        // bytes used on disk; for a folder: all its content

    private(set) var homeNode: Int32 = 0           // the home folder, in a tree that starts higher
    private(set) var aboveHome = Set<Int32>()      // folders that contain home: their totals are not known

    private(set) var partial: [Bool] = []   // a folder below is not read or blocked: totals are minimums

    var count: Int { parent.count }

    init(rootPath: String) { self.rootPath = rootPath }

    // Names we do not index. Change these two lists to change the scope.
    // `skipAnywhere` is not shown and not searched, but its bytes count in the folder sizes.
    private static let skipAnywhere: Set<String> = ["node_modules", ".git", ".DS_Store"]

    // Top folders for which macOS asks the user. A pop-up stops the thread that opens the folder.
    private static let askAtTop = ["Desktop", "Documents", "Downloads", "Music", "Pictures"]
    // Folders of home that the scan reads only when the user opens them (paths from home).
    // `Movies/TV` is the TV library: macOS asks for "Apple Music and media library" to read it.
    static let onRequest: Set<String> = ["Desktop", "Documents", "Downloads", "Music", "Pictures", "Movies/TV",
                                         "Library", ".Trash"]

    // MARK: Scan

    /// `progress` is called now and then, from the scanning thread, with the number of items
    /// found so far and the folder being read (shown as `~/...`).
    static func scan(rootPath: String, rootName: String = "~", isHome: Bool = true, explored: Set<String> = [], shallow: Bool = false,
                     cancel: CancelFlag? = nil, progress: ((Int, String) -> Void)? = nil) -> Index {
        let ix = Index(rootPath: rootPath)
        ix.names.reserveCapacity(1 << 24)
        ix.lower.reserveCapacity(1 << 24)
        ix.add(rootName, parent: -1, dir: true)

        var queue: [(Int32, String)] = [(0, rootPath)]
        var qi = 0
        var reported = 0
        var later: [(Int32, String)] = []

        // A second thread shows the pop-ups now. The scan reads these folders last,
        // so it continues while the user reads.
        let asked = isHome ? askAtTop.filter { !onRequest.contains($0) || explored.contains($0) } : []
        DispatchQueue.global(qos: .userInitiated).async {
            for name in asked {
                if let d = opendir(rootPath + "/" + name) { closedir(d) }
            }
        }

        while qi < queue.count || !later.isEmpty {
            if qi == queue.count {
                queue += later
                later = []
            }
            if cancel?.isSet == true { break }   // the caller drops the result: it is not complete
            let (node, path) = queue[qi]
            qi += 1
            if let progress, ix.count - reported >= 2_000 {
                reported = ix.count
                progress(reported, "~" + String(path.dropFirst(rootPath.count)))
            }
            var (entries, unlisted, deniedErrno) = readDir(path)
            for name in unlisted { ix.size[Int(node)] += bytesBelow(join(path, name)) }
            if node == 0 { ix.rootError = deniedErrno }
            if deniedErrno != 0 && node != 0 {
                ix.denied[Int(node)] = true
                ix.macBlocked[Int(node)] = deniedErrno == EPERM
                ix.deniedCount += 1
                if deniedErrno == EPERM { ix.macBlockedCount += 1 }
            }
            entries.sort { a, b in
                if a.dir != b.dir { return a.dir }
                return a.lower.utf8.lexicographicallyPrecedes(b.lower.utf8)
            }
            var last: Int32 = -1
            for e in entries {
                let id = ix.add(e.name, parent: node, dir: e.dir, bytes: e.bytes)
                if last < 0 { ix.firstChild[Int(node)] = id } else { ix.nextSibling[Int(last)] = id }
                last = id
                guard e.dir else { continue }
                let atHome = isHome && node == 0
                let child = join(path, e.name)
                // /System/Volumes holds the whole data disk a second time.
                if shallow || child == "/System/Volumes" || (isHome && isWaiting(child, home: rootPath, explored: explored)) {
                    ix.unexplored[Int(id)] = true
                } else if atHome && askAtTop.contains(e.name) {
                    later.append((id, child))
                } else {
                    queue.append((id, child))
                }
            }
        }
        ix.addTotals()
        ix.markPartial()
        return ix
    }

    /// A parent has a smaller number than its children: one backward pass adds each total to its parent.
    private func addTotals() {
        fileCount = [Int32](repeating: 0, count: count)
        for i in stride(from: count - 1, to: 0, by: -1) {   // empty when there is only the root
            fileCount[Int(parent[i])] += isDir[i] ? fileCount[i] : 1
            size[Int(parent[i])] += size[i]
        }
    }

    /// Bytes of all the files below `path`. Nothing is skipped and nothing is added to the index.
    private static func bytesBelow(_ path: String) -> Int64 {
        var total: Int64 = 0
        var stack = [path]
        while let folder = stack.popLast() {
            _ = list(folder) { name, isDirectory, bytes in
                total += bytes
                if isDirectory { stack.append(join(folder, name)) }
            }
        }
        return total
    }

    /// Returns the entries, the unlisted folders (their size is still needed), and `denied` = EPERM or EACCES when the folder cannot be opened (0 otherwise).
    private static func readDir(_ path: String)
        -> (entries: [(name: String, lower: String, dir: Bool, bytes: Int64)], unlisted: [String], denied: Int32) {
        var out: [(name: String, lower: String, dir: Bool, bytes: Int64)] = []
        var unlisted: [String] = []
        let denied = list(path) { name, isDirectory, bytes in
            if skipAnywhere.contains(name) {
                // A skipped file (.DS_Store) is very small: it is not counted.
                if isDirectory { unlisted.append(name) }
                return
            }
            out.append((name, name.lowercased(), isDirectory, bytes))
        }
        return (out, unlisted, denied)
    }

    /// Calls `body` for each entry of a folder. Returns EPERM or EACCES when it cannot be opened (0 otherwise).
    /// `getattrlistbulk` gives names, types and sizes of many entries in one call.
    /// One `stat` per file makes the scan more than two times slower.
    private static func list(_ path: String, _ body: (String, Bool, Int64) -> Void) -> Int32 {
        let fd = open(path, O_RDONLY | O_DIRECTORY)
        guard fd >= 0 else {
            let e = errno
            return (e == EACCES || e == EPERM) ? e : 0
        }
        defer { close(fd) }

        var wanted = attrlist()
        wanted.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
        wanted.commonattr = attrgroup_t(ATTR_CMN_RETURNED_ATTRS) | attrgroup_t(ATTR_CMN_NAME) | attrgroup_t(ATTR_CMN_OBJTYPE)
        wanted.fileattr = attrgroup_t(ATTR_FILE_ALLOCSIZE)

        let capacity = 128 * 1024
        let buffer = UnsafeMutableRawPointer.allocate(byteCount: capacity, alignment: 8)
        defer { buffer.deallocate() }

        while true {
            let n = getattrlistbulk(fd, &wanted, buffer, capacity, 0)
            guard n > 0 else { break }
            var entry = buffer
            for _ in 0..<n {
                // Layout: length (4), returned attributes (5 x 4), name reference (8), type (4), size (8, files only).
                let fileAttributes = entry.loadUnaligned(fromByteOffset: 16, as: UInt32.self)
                let nameAt = 24 + Int(entry.loadUnaligned(fromByteOffset: 24, as: Int32.self))
                let name = String(cString: (entry + nameAt).assumingMemoryBound(to: CChar.self))
                let isDirectory = entry.loadUnaligned(fromByteOffset: 32, as: UInt32.self) == 2   // VDIR
                // Size on disk, like `du`: a file that is only in the cloud uses almost nothing.
                // Symbolic links are not followed.
                let bytes = fileAttributes & UInt32(ATTR_FILE_ALLOCSIZE) != 0
                    ? entry.loadUnaligned(fromByteOffset: 36, as: Int64.self) : 0
                entry += Int(entry.loadUnaligned(as: UInt32.self))

                body(name, isDirectory, bytes)
            }
        }
        return 0
    }

    @discardableResult
    private func add(_ name: String, parent p: Int32, dir: Bool, bytes: Int64 = 0) -> Int32 {
        let id = Int32(parent.count)
        parent.append(p)
        firstChild.append(-1)
        nextSibling.append(-1)
        isDir.append(dir)
        size.append(bytes)
        denied.append(false)
        unexplored.append(false)
        macBlocked.append(false)
        nameOff.append(UInt32(names.count))
        names.append(contentsOf: name.utf8)
        lowOff.append(UInt32(lower.count))
        lower.append(contentsOf: name.lowercased().utf8)
        lower.append(0)
        return id
    }

    private static func isWaiting(_ path: String, home: String, explored: Set<String>) -> Bool {
        let relative = String(path.dropFirst(home.count + 1))
        return onRequest.contains(relative) && !explored.contains(relative)
    }

    // MARK: Whole disk

    private static func join(_ folder: String, _ name: String) -> String {
        folder == "/" ? "/" + name : folder + "/" + name
    }

    /// The tree from `top`: home is read completely, the folders on the way to home show one level,
    /// all other folders wait until the user opens them. `explored`: paths that the user opened before.
    static func scanDisk(top: String = "/", home: String, explored: Set<String> = [], cancel: CancelFlag? = nil,
                         progress: ((Int, String) -> Void)? = nil) -> Index {
        let inHome = Set(explored.filter { $0.hasPrefix(home + "/") }.map { String($0.dropFirst(home.count + 1)) })
        let content = scan(rootPath: home, explored: inHome, cancel: cancel, progress: progress)

        var ix = scan(rootPath: top, rootName: top, isHome: false, shallow: true, cancel: cancel)
        var node: Int32 = 0
        var path = top
        var above: Set<Int32> = []
        let steps = home.dropFirst(top.count).split(separator: "/").map(String.init)
        for (i, step) in steps.enumerated() {
            above.insert(node)
            path = join(path, step)
            guard let next = ix.child(of: node, named: step) else { return content }   // not expected
            node = next
            let part = i == steps.count - 1 ? content : scan(rootPath: path, isHome: false, shallow: true, cancel: cancel)
            ix = ix.adding(part, at: node)
        }
        ix.homeNode = node
        ix.aboveHome = above

        return ix.reading(explored, cancel: cancel)
    }

    /// The paths among `paths` that are in the tree and not read yet, parents first.
    func unread(among paths: Set<String>) -> [String] {
        paths.sorted { $0.count < $1.count }.filter { path in node(at: path).map { unexplored[Int($0)] } ?? false }
    }

    /// A copy of this index with these folders read.
    func reading(_ paths: Set<String>, cancel: CancelFlag? = nil) -> Index {
        var ix = self
        for p in paths.sorted(by: { $0.count < $1.count }) {   // a parent first, then the folders inside it
            if cancel?.isSet == true { break }
            if let n = ix.node(at: p), ix.unexplored[Int(n)] {
                ix = ix.adding(Index.scan(rootPath: p, isHome: false, cancel: cancel), at: n)
            }
        }
        return ix
    }

    /// A copy without the content of these folders: they are "not read yet" again.
    func forgetting(_ paths: Set<String>) -> Index {
        let roots = paths.compactMap { node(at: $0) }.map { Int($0) }.filter { $0 > 0 && !unexplored[$0] && !denied[$0] }
        if roots.isEmpty { return self }
        var isRoot = [Bool](repeating: false, count: count)
        for r in roots { isRoot[r] = true }
        var gone = [Bool](repeating: false, count: count)
        for i in 1..<count { let p = Int(parent[i]); gone[i] = gone[p] || isRoot[p] }
        var number = [Int32](repeating: -1, count: count)   // new number of each node that stays
        var kept: Int32 = 0
        for i in 0..<count where !gone[i] { number[i] = kept; kept += 1 }

        let out = Index(rootPath: rootPath)
        let moved: (Int32) -> Int32 = { $0 < 0 ? -1 : number[Int($0)] }
        for i in 0..<count where !gone[i] {
            out.parent.append(moved(parent[i]))
            out.firstChild.append(isRoot[i] ? -1 : moved(firstChild[i]))
            out.nextSibling.append(moved(nextSibling[i]))
            out.isDir.append(isDir[i]); out.denied.append(denied[i]); out.macBlocked.append(macBlocked[i])
            out.unexplored.append(unexplored[i] || isRoot[i])
            out.size.append(size[i]); out.fileCount.append(fileCount[i])
            out.nameOff.append(UInt32(out.names.count))
            out.names += names[Int(nameOff[i])..<(i + 1 < count ? Int(nameOff[i + 1]) : names.count)]
            out.lowOff.append(UInt32(out.lower.count))
            out.lower += lower[Int(lowOff[i])..<(i + 1 < count ? Int(lowOff[i + 1]) : lower.count)]
        }
        for r in roots where !gone[r] {   // take their content out of the totals
            out.size[Int(number[r])] = 0
            out.fileCount[Int(number[r])] = 0
            var p = Int(parent[r])
            while p >= 0 {
                out.size[Int(number[p])] -= size[r]
                out.fileCount[Int(number[p])] -= fileCount[r]
                p = Int(parent[p])
            }
        }
        for i in 0..<out.count where out.denied[i] {
            out.deniedCount += 1
            if out.macBlocked[i] { out.macBlockedCount += 1 }
        }
        out.rootError = rootError
        out.homeNode = moved(homeNode)
        out.aboveHome = Set(aboveHome.map(moved))
        out.markPartial()
        return out
    }

    /// The node of `other` with the same path as node `n` here. Node numbers differ between two scans.
    func node(_ n: Int32, in other: Index) -> Int32? { other.node(at: path(of: n)) }

    private func child(of n: Int32, named name: String) -> Int32? {
        var c = firstChild[Int(n)]
        while c >= 0 {
            if self.name(of: c) == name { return c }
            c = nextSibling[Int(c)]
        }
        return nil
    }

    func node(at path: String) -> Int32? {
        guard path.hasPrefix(rootPath) else { return nil }
        var n: Int32 = 0
        for step in path.dropFirst(rootPath.count).split(separator: "/") {
            guard let next = child(of: n, named: String(step)) else { return nil }
            n = next
        }
        return n
    }

    // MARK: Disk copy

    private static let magic: UInt64 = 0x3158_4449_534C   // "LSIDX1": change it when the format changes

    /// Writes the index to `file`. Only this user can read it: it holds file names.
    func save(to file: URL) throws {
        var data = Data()
        func put<T>(_ array: [T]) {
            var bytes = UInt64(array.count * MemoryLayout<T>.stride)
            withUnsafeBytes(of: &bytes) { data.append(contentsOf: $0) }
            array.withUnsafeBytes { data.append(contentsOf: $0) }
        }
        put([Index.magic]); put(Array(rootPath.utf8))
        put([rootError, homeNode]); put(Array(aboveHome))
        put([deniedCount, macBlockedCount])
        put(parent); put(firstChild); put(nextSibling)
        put(isDir); put(denied); put(macBlocked); put(unexplored)
        put(nameOff); put(lowOff); put(names); put(lower)
        put(fileCount); put(size)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try data.write(to: file, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }

    /// The index saved in `file`. nil when there is none, or when it is damaged or from another format.
    static func load(from file: URL) -> Index? {
        guard let data = try? Data(contentsOf: file, options: .mappedIfSafe) else { return nil }
        var at = 0
        var damaged = false
        func get<T>(_: T.Type) -> [T] {
            guard !damaged, data.count - at >= 8 else { damaged = true; return [] }
            let bytes = data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: at, as: UInt64.self) }
            at += 8
            guard bytes <= UInt64(data.count - at), Int(bytes) % MemoryLayout<T>.stride == 0 else { damaged = true; return [] }
            let n = Int(bytes) / MemoryLayout<T>.stride
            let array = [T](unsafeUninitializedCapacity: n) { buffer, count in
                data.copyBytes(to: UnsafeMutableRawBufferPointer(buffer), from: at..<at + Int(bytes))
                count = n
            }
            at += Int(bytes)
            return array
        }
        guard get(UInt64.self) == [magic] else { return nil }
        let ix = Index(rootPath: String(decoding: get(UInt8.self), as: UTF8.self))
        let marks = get(Int32.self)
        ix.aboveHome = Set(get(Int32.self))
        let blocked = get(Int.self)
        ix.parent = get(Int32.self); ix.firstChild = get(Int32.self); ix.nextSibling = get(Int32.self)
        // Read as bytes: a Bool with a value other than 0 or 1 is not safe.
        func flags() -> [Bool] { get(UInt8.self).map { $0 != 0 } }
        ix.isDir = flags(); ix.denied = flags(); ix.macBlocked = flags(); ix.unexplored = flags()
        ix.nameOff = get(UInt32.self); ix.lowOff = get(UInt32.self); ix.names = get(UInt8.self); ix.lower = get(UInt8.self)
        ix.fileCount = get(Int32.self); ix.size = get(Int64.self)
        let n = ix.count
        guard !damaged, at == data.count, n > 0, marks.count == 2, blocked.count == 2, marks[1] >= 0, marks[1] < n,
              [ix.firstChild.count, ix.nextSibling.count, ix.isDir.count, ix.denied.count, ix.macBlocked.count,
               ix.unexplored.count, ix.nameOff.count, ix.lowOff.count, ix.fileCount.count, ix.size.count].allSatisfy({ $0 == n })
        else { return nil }
        guard ix.isConsistent(), ix.aboveHome.allSatisfy({ $0 >= 0 && $0 < n }) else { return nil }
        ix.rootError = marks[0]; ix.homeNode = marks[1]
        ix.deniedCount = blocked[0]; ix.macBlockedCount = blocked[1]
        ix.markPartial()
        return ix
    }

    /// True when each link and name position stays inside the arrays: damaged values must not stop the app.
    private func isConsistent() -> Bool {
        guard parent[0] == -1, nameOff[0] == 0, lowOff[0] == 0 else { return false }
        for i in 0..<count {
            if i > 0 && (parent[i] < 0 || parent[i] >= i) { return false }
            // A child or a next sibling has a larger number: no link can make a loop.
            let child = Int(firstChild[i]), sibling = Int(nextSibling[i])
            if child != -1 && (child <= i || child >= count) { return false }
            if sibling != -1 && (sibling <= i || sibling >= count) { return false }
            let nextName = i + 1 < count ? Int(nameOff[i + 1]) : names.count
            let nextLow = i + 1 < count ? Int(lowOff[i + 1]) : lower.count
            if Int(nameOff[i]) > nextName || Int(lowOff[i]) >= nextLow { return false }
        }
        return true
    }

    // MARK: Explore

    /// A copy of this index with the content of `folder` (scanned on its own) under `node`.
    /// A copy, because a search can read the old index at the same time. Node numbers do not change.
    func adding(_ folder: Index, at node: Int32) -> Index {
        let out = Index(rootPath: rootPath)
        out.parent = parent; out.firstChild = firstChild; out.nextSibling = nextSibling
        out.isDir = isDir; out.denied = denied; out.macBlocked = macBlocked; out.unexplored = unexplored
        out.nameOff = nameOff; out.lowOff = lowOff; out.names = names; out.lower = lower
        out.size = size; out.fileCount = fileCount; out.deniedCount = deniedCount + folder.deniedCount
        out.macBlockedCount = macBlockedCount + folder.macBlockedCount
        out.homeNode = homeNode; out.aboveHome = aboveHome

        let n = Int(node)
        out.unexplored[n] = false
        if folder.rootError != 0 {
            out.denied[n] = true
            out.macBlocked[n] = folder.rootError == EPERM
            out.deniedCount += 1
            if folder.rootError == EPERM { out.macBlockedCount += 1 }
        }
        if folder.count > 1 {
            // Node 0 of `folder` becomes `node`; node i becomes count + i - 1.
            let shift = Int32(count - 1)
            let moved: (Int32) -> Int32 = { $0 < 0 ? -1 : $0 == 0 ? node : $0 + shift }
            let nameStart = Int(folder.nameOff[1]), lowStart = Int(folder.lowOff[1])
            out.parent += folder.parent[1...].map(moved)
            out.firstChild += folder.firstChild[1...].map(moved)
            out.nextSibling += folder.nextSibling[1...].map(moved)
            out.firstChild[n] = moved(folder.firstChild[0])
            out.isDir += folder.isDir[1...]
            out.denied += folder.denied[1...]
            out.macBlocked += folder.macBlocked[1...]
            out.unexplored += folder.unexplored[1...]
            out.size += folder.size[1...]
            out.fileCount += folder.fileCount[1...]
            out.nameOff += folder.nameOff[1...].map { $0 - UInt32(nameStart) + UInt32(names.count) }
            out.lowOff += folder.lowOff[1...].map { $0 - UInt32(lowStart) + UInt32(lower.count) }
            out.names += folder.names[nameStart...]
            out.lower += folder.lower[lowStart...]
        }
        var p = node
        while p >= 0 {
            out.size[Int(p)] += folder.size.first ?? 0
            out.fileCount[Int(p)] += folder.fileCount.first ?? 0
            p = parent[Int(p)]
        }
        out.markPartial()
        return out
    }

    /// Backward pass, like the totals: a parent always has a smaller number than its children.
    private func markPartial() {
        partial = [Bool](repeating: false, count: count)
        for i in stride(from: count - 1, to: 0, by: -1) where partial[i] || denied[i] || unexplored[i] {
            partial[Int(parent[i])] = true
        }
    }

    /// The folders below `n` that are not in its totals: the first names, and how many there are.
    func missing(below n: Int32, limit: Int = 3) -> (names: [String], total: Int) {
        var names: [String] = []
        var total = 0
        var queue = [n]
        var next = 0
        while next < queue.count {   // level by level: the nearest folders come first
            var c = firstChild[Int(queue[next])]
            next += 1
            while c >= 0 {
                if denied[Int(c)] || unexplored[Int(c)] {
                    total += 1
                    if names.count < limit { names.append(name(of: c)) }
                } else if partial[Int(c)] {
                    queue.append(c)
                }
                c = nextSibling[Int(c)]
            }
        }
        return (names, total)
    }

    /// The folders at or below `top` that are not read yet, for "Scan All".
    /// `skipping`: other disks, and the second view of this disk.
    func unread(below top: Int32, skipping: Set<String> = ["/System/Volumes", "/Volumes"]) -> [Int32] {
        (0..<count).compactMap { i -> Int32? in
            guard unexplored[i] else { return nil }
            var p = Int32(i)
            while p >= 0 && p != top { p = parent[Int(p)] }
            return p == top && !skipping.contains(path(of: Int32(i))) ? Int32(i) : nil
        }
    }

    // MARK: Read

    func name(of n: Int32) -> String {
        let i = Int(n)
        let start = Int(nameOff[i])
        let end = i + 1 < count ? Int(nameOff[i + 1]) : names.count
        return String(decoding: names[start..<end], as: UTF8.self)
    }

    func path(of n: Int32) -> String {
        var parts: [String] = []
        var p = n
        while p > 0 { parts.append(name(of: p)); p = parent[Int(p)] }
        return parts.isEmpty ? rootPath : Index.join(rootPath, parts.reversed().joined(separator: "/"))
    }

    // MARK: Search

    static func isWordBreak(_ b: UInt8) -> Bool {
        b == UInt8(ascii: " ") || b == UInt8(ascii: ".") || b == UInt8(ascii: "-") || b == UInt8(ascii: "_")
    }

    /// Marks every node whose name contains `query` (bit 2) and all its parents (bit 1).
    /// One memmem pass over all names, then a walk up from each hit.
    /// Case-insensitive: search the lowercase copy (each name ends with a 0 byte, so no hit can cross two names).
    /// Case-sensitive: search the original names, which have no separator, so a hit that crosses two names is dropped.
    /// Whole word: the hit must start and end at a name limit or at a space, dot, dash or underscore.
    func match(_ query: String, caseSensitive: Bool = false, wholeWord: Bool = false,
               showHidden: Bool = true, folders: Bool? = nil, limits: Limits = Limits(),
               under: Int32 = 0) -> (vis: [UInt8], hits: Int) {
        let needle = Array((caseSensitive ? query : query.lowercased()).utf8)
        // With a filter and no query, every item is a candidate.
        guard count > 0, !needle.isEmpty || limits.isActive || folders != nil else { return ([UInt8](repeating: 0, count: count), 0) }

        let buffer = caseSensitive ? names : lower
        let offsets = caseSensitive ? nameOff : lowOff
        let separator = caseSensitive ? 0 : 1   // bytes between two names
        var hitNodes: [Int32] = needle.isEmpty ? (1..<count).map { Int32($0) } : []
        if !needle.isEmpty { buffer.withUnsafeBufferPointer { buf in
            needle.withUnsafeBufferPointer { nb in
                guard let base = buf.baseAddress, let nbase = nb.baseAddress else { return }
                let total = buf.count
                var pos = 0
                var lo = 0
                while pos < total {
                    guard let hit = memmem(base + pos, total - pos, nbase, nb.count) else { break }
                    let off = base.distance(to: hit.assumingMemoryBound(to: UInt8.self))
                    // Find the name that holds this offset: the last name that starts at or before it.
                    var a = lo, b = count - 1
                    while a < b {
                        let mid = (a + b + 1) / 2
                        if Int(offsets[mid]) <= off { a = mid } else { b = mid - 1 }
                    }
                    lo = a
                    let nextStart = a + 1 < count ? Int(offsets[a + 1]) : total
                    let nameEnd = nextStart - separator
                    let end = off + nb.count
                    if end > nameEnd {
                        pos = nextStart   // crosses two names
                    } else if wholeWord && !((off == Int(offsets[a]) || Index.isWordBreak(buf[off - 1]))
                                             && (end == nameEnd || Index.isWordBreak(buf[end]))) {
                        pos = off + 1     // part of a longer word: a later hit in this name can still count
                    } else {
                        hitNodes.append(Int32(a))
                        pos = nextStart   // go to the next name
                    }
                }
            }
        } }

        // `folders` true: only folders are results. false: only files. nil: both.
        if let folders { hitNodes = hitNodes.filter { isDir[Int($0)] == folders } }
        if under != 0 { hitNodes = hitNodes.filter { isBelow($0, under) } }
        if !showHidden { hitNodes = hitNodes.filter { !isInHidden($0, under: under) } }
        if limits.isActive { hitNodes = passing(hitNodes, limits) }
        return mark(hitNodes)
    }

    /// The items that pass the limits. For a minimum, a folder is not a result when something below it is one:
    /// the results show where the space or the files are, not all the folders above.
    private func passing(_ nodes: [Int32], _ limits: Limits) -> [Int32] {
        let found = nodes.filter {
            let n = Int($0)
            if n == 0 || size[n] < limits.minSize { return false }
            if limits.emptyFolders {
                return isDir[n] && fileCount[n] == 0 && !partial[n] && !denied[n] && !unexplored[n]
            }
            return inRange($0, limits)
        }
        if limits.minSize == 0 && limits.minFiles == 0 { return found }   // empty folders: keep all
        var above = [Bool](repeating: false, count: count)   // a result is somewhere below
        for node in found {
            var p = parent[Int(node)]
            while p >= 0 && !above[Int(p)] {
                above[Int(p)] = true
                p = parent[Int(p)]
            }
        }
        return found.filter { !above[Int($0)] }
    }

    func inRange(_ node: Int32, _ limits: Limits) -> Bool {
        let n = Int(node)
        if limits.maxSize != .max || limits.maxFiles != .max {
            // A partial or unread value is only a lower bound: it cannot be under a maximum for sure.
            if partial[n] || denied[n] || unexplored[n] || size[n] > limits.maxSize { return false }
        }
        if limits.minFiles > 0 || limits.maxFiles != .max {   // a number of files is a filter on folders
            if !isDir[n] || Int(fileCount[n]) < limits.minFiles || Int(fileCount[n]) > limits.maxFiles { return false }
        }
        return size[n] >= limits.minSize
    }

    /// Same marks as `match`, for the folders that could not be opened.
    /// `mac` true: blocked by macOS. false: blocked by file permissions. nil: both.
    func matchDenied(mac: Bool? = nil, showHidden: Bool = true) -> (vis: [UInt8], hits: Int) {
        mark((1..<max(count, 1)).filter {
            denied[$0] && (mac == nil || macBlocked[$0] == mac) && (showHidden || !isInHidden(Int32($0)))
        }.map { Int32($0) })
    }

    /// Hidden item: the name starts with a dot.
    private func isHidden(_ n: Int32) -> Bool { n > 0 && names[Int(nameOff[Int(n)])] == UInt8(ascii: ".") }

    /// `n` is inside `folder`, at any level. A parent has a smaller number than its children.
    func isBelow(_ n: Int32, _ folder: Int32) -> Bool {
        var p = n
        while p > folder { p = parent[Int(p)] }
        return p == folder && n != folder
    }

    /// The item is hidden, or is inside a hidden folder below `under`.
    private func isInHidden(_ n: Int32, under: Int32 = 0) -> Bool {
        var p = n
        while p > 0 && p != under {
            if isHidden(p) { return true }
            p = parent[Int(p)]
        }
        return false
    }

    private func mark(_ hitNodes: [Int32]) -> (vis: [UInt8], hits: Int) {
        var vis = [UInt8](repeating: 0, count: count)
        for h in hitNodes { vis[Int(h)] = 2 }
        // Bit 4 means: this node and all its parents are already marked.
        for h in hitNodes {
            vis[Int(h)] |= 1
            var p = parent[Int(h)]
            while p >= 0 && (vis[Int(p)] & 4) == 0 {
                vis[Int(p)] |= 1 | 4
                p = parent[Int(p)]
            }
        }
        vis[0] = (vis[0] & ~2) | 1   // the root is never a match
        let hits = hitNodes.filter { $0 != 0 }.count
        return (vis, hits)
    }

    // MARK: Rows

    /// `children` arrive folders first, then by name (the scan order).
    private func sorted(_ children: [Int32], by order: Order) -> [Int32] {
        if order == .name { return children }
        let folders = children.prefix { isDir[Int($0)] }
        let files = children.dropFirst(folders.count)
        switch order {
        case .name: return children
        case .nameReversed: return folders.reversed() + files.reversed()
        case .mostFiles, .fewestFiles:
            let most = order == .mostFiles
            return folders.sorted { a, b in
                let x = fileCount[Int(a)], y = fileCount[Int(b)]
                return x == y ? a < b : (x > y) == most   // same count: keep the name order
            } + files
        case .largest, .smallest:
            let big = order == .largest
            let bySize: (Int32, Int32) -> Bool = { a, b in
                let x = self.size[Int(a)], y = self.size[Int(b)]
                return x == y ? a < b : (x > y) == big
            }
            return folders.sorted(by: bySize) + files.sorted(by: bySize)
        }
    }

    /// Flat list of the lines to show.
    /// With `matches`: only marked nodes. A folder that holds matches is open, the others are closed;
    /// `toggled` inverts this. A folder without matches, once opened, shows all its content.
    /// Without `matches`: the whole tree, open where `expanded` says.
    /// `root`: first line of the list. A focused folder (not 0) is always open.
    func rows(matches: [UInt8]?, expanded: Set<Int32>, toggled: Set<Int32> = [], order: Order = .name,
              showHidden: Bool = true, root: Int32 = 0) -> [Row] {
        guard count > 0 else { return [] }
        var out: [Row] = []
        out.reserveCapacity(matches == nil ? 4096 : 65536)

        func walk(_ n: Int32, _ depth: Int16) {
            let idx = out.count
            let isMatch = matches.map { $0[Int(n)] & 2 != 0 } ?? false
            out.append(Row(node: n, depth: depth, open: false, matched: isMatch))
            guard isDir[Int(n)] else { return }
            let pinned = n == root && root != 0
            var onlyMarked = false
            if let m = matches {
                var c = firstChild[Int(n)]
                while c >= 0 && m[Int(c)] & 1 == 0 { c = nextSibling[Int(c)] }
                onlyMarked = c >= 0
                // The root stays closed when nothing matches.
                if !pinned && (n == 0 ? (!onlyMarked || toggled.contains(n)) : (onlyMarked == toggled.contains(n))) { return }
            } else if !pinned && (n == 0) == expanded.contains(n) {   // the root is open by default: for it, the set means "closed"
                return
            }
            var children: [Int32] = []
            var c = firstChild[Int(n)]
            while c >= 0 {
                if (!onlyMarked || matches![Int(c)] & 1 != 0) && (showHidden || !isHidden(c)) { children.append(c) }
                c = nextSibling[Int(c)]
            }
            for child in sorted(children, by: order) { walk(child, depth + 1) }
            out[idx].open = true
        }
        walk(root, 0)
        return out
    }
}
