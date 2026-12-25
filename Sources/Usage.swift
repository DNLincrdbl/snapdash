import Foundation

/// Megjegyzi, mit szoktál megnyitni, és azt hozza előre. Csak a gépeden tárolja.
final class Usage {
    private struct Entry: Codable { var weight: Double; var time: Double }
    private struct File: Codable { var items: [String: Entry]; var picks: [String: String] }
    private var data = File(items: [:], picks: [:])
    private let url: URL
    private let lock = NSLock()
    private static let halfLife = 14.0 * 86400

    init(url: URL) {
        self.url = url
        if let d = try? Data(contentsOf: url), let f = try? JSONDecoder().decode(File.self, from: d) { data = f }
    }

    private static func decayed(_ e: Entry, _ now: Double) -> Double {
        e.weight * pow(0.5, max(0, now - e.time) / halfLife)
    }

    func record(_ key: String, query: String, now: Double = Date().timeIntervalSince1970) {
        lock.lock(); defer { lock.unlock() }
        let old = data.items[key].map { Self.decayed($0, now) } ?? 0
        data.items[key] = Entry(weight: old + 1, time: now)
        let q = String(decoding: foldBytes(query), as: UTF8.self).trimmingCharacters(in: .whitespaces)
        if !q.isEmpty { data.picks[q] = key }
        if data.items.count > 2000 {
            let keep = data.items.sorted { Self.decayed($0.value, now) > Self.decayed($1.value, now) }.prefix(1000)
            data.items = Dictionary(uniqueKeysWithValues: keep.map { ($0.key, $0.value) })
        }
        if data.picks.count > 3000 { data.picks.removeAll() }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let d = try? JSONEncoder().encode(data) { try? d.write(to: url, options: .atomic) }
    }

    func boost(_ key: String, query: String, now: Double = Date().timeIntervalSince1970) -> Int32 {
        lock.lock(); defer { lock.unlock() }
        var b = 0.0
        if let e = data.items[key] { b = min(24, 9 * log2(1 + Self.decayed(e, now))) }
        if data.picks[query] == key { b += 40 }
        return Int32(b)
    }

    func clear() {
        lock.lock(); defer { lock.unlock() }
        data = File(items: [:], picks: [:])
        try? FileManager.default.removeItem(at: url)
    }

    func recent(_ n: Int, now: Double = Date().timeIntervalSince1970) -> [String] {
        lock.lock(); defer { lock.unlock() }
        return data.items.sorted { Self.decayed($0.value, now) > Self.decayed($1.value, now) }.prefix(n).map { $0.key }
    }
}
