import Cocoa

/// Tells the user that GitHub has a newer release. The download is by hand.
enum Update {
    private static let latest = URL(string: "https://api.github.com/repos/standousset/arbo/releases/latest")!
    static let page = URL(string: "https://github.com/standousset/arbo/releases/latest")!

    /// Compares dotted numbers: "v0.10" is newer than "0.9". False when `tag` is not a version.
    static func isNewer(_ tag: String, than current: String) -> Bool {
        func parts(_ text: String) -> [Int]? {
            let numbers = (text.hasPrefix("v") ? text.dropFirst() : Substring(text))
                .split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
            return numbers.contains(nil) ? nil : numbers.compactMap { $0 }
        }
        guard var new = parts(tag), var old = parts(current) else { return false }
        let count = max(new.count, old.count)
        new += Array(repeating: 0, count: count - new.count)
        old += Array(repeating: 0, count: count - old.count)
        return old.lexicographicallyPrecedes(new)
    }

    /// Calls `found` on the main thread when a newer version exists. Asks GitHub at most one time each day.
    /// Without a network or a release, nothing happens.
    static func check(found: @escaping (String) -> Void) {
        let defaults = UserDefaults.standard
        let current = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        func report() {
            if let tag = defaults.string(forKey: "latestVersion"), isNewer(tag, than: current) { found(tag) }
        }
        if let last = defaults.object(forKey: "updateCheck") as? Date, abs(last.timeIntervalSinceNow) < 86_400 {
            return report()
        }
        URLSession(configuration: .ephemeral).dataTask(with: latest) { data, response, _ in
            guard response != nil else { return report() }   // no network: ask again at the next start
            let json = data.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]
            DispatchQueue.main.async {
                defaults.set(Date(), forKey: "updateCheck")
                if let tag = json?["tag_name"] as? String { defaults.set(tag, forKey: "latestVersion") }
                report()
            }
        }.resume()
    }
}
