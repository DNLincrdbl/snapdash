import Foundation

/// A teljes mappaszerkezet a memóriában, tömör tömbökben. Nincs lemezolvasás keresés közben.
final class FileIndex {
    struct Hit { let id: Int32; var score: Int32 }

    private var fold: [UInt8] = []
    private var orig: [UInt8] = []
    private var foldOff: [UInt32] = [0]
    private var origOff: [UInt32] = [0]
    private var masks: [UInt64] = []
    private var parents: [Int32] = []
    private var flags: [UInt8] = [] // 1: mappa, 2: törölt
    private var dirIDs: [String: Int32] = [:]
    private var dead = 0
    private var lock = pthread_rwlock_t()

    static let skipped: Set<String> = [
        "node_modules", "__pycache__", "venv", "Pods", "DerivedData", "site-packages", "bower_components",
    ]
    /// Ezek mappák, de egy fájlként viselkednek: nem megyünk beléjük.
    static let packages: Set<String> = [
        "app", "photoslibrary", "musiclibrary", "tvlibrary", "framework", "xcodeproj", "xcworkspace", "bundle",
        "fcpbundle", "logicx", "band", "pages", "numbers", "key", "rtfd", "plugin", "playground", "sketch",
    ]

    let root: String
    private let skipAtRoot: Set<String>

    init(root: String, skipAtRoot: Set<String> = ["Library", "Applications"]) {
        self.root = root
        self.skipAtRoot = skipAtRoot
        pthread_rwlock_init(&lock, nil)
    }

    deinit { pthread_rwlock_destroy(&lock) }

    var count: Int {
        pthread_rwlock_rdlock(&lock); defer { pthread_rwlock_unlock(&lock) }
        return parents.count - dead
    }

    var needsRebuild: Bool {
        pthread_rwlock_rdlock(&lock); defer { pthread_rwlock_unlock(&lock) }
        return dead > 5000 && dead * 4 > parents.count
    }

    // MARK: Bejárás

    private struct Entry { let name: String; let dir: Bool }

    private static func list(_ path: String) -> [Entry]? {
        guard let d = opendir(path) else { return nil }
        defer { closedir(d) }
        let nameOffset = MemoryLayout<dirent>.offset(of: \dirent.d_name)!
        var out: [Entry] = []
        while let e = readdir(d) {
            let p = UnsafeRawPointer(e).advanced(by: nameOffset).assumingMemoryBound(to: CChar.self)
            if p[0] == 46 { continue } // rejtett
            let type = Int32(e.pointee.d_type)
            out.append(Entry(name: String(cString: p), dir: type == Int32(DT_DIR)))
        }
        // Képkocka-sorozatok (render_0001.png ...) ne árasszák el a találatokat.
        if out.count > 400 { out.removeAll { !$0.dir && isFrame($0.name) } }
        return out
    }

    static func isFrame(_ name: String) -> Bool {
        let stem = name.utf8.prefix { $0 != 46 }
        return stem.count >= 3 && stem.suffix(3).allSatisfy { $0 >= 48 && $0 <= 57 }
    }

    private static func descends(_ name: String) -> Bool {
        if skipped.contains(name) { return false }
        if let dot = name.lastIndex(of: "."), packages.contains(name[name.index(after: dot)...].lowercased()) { return false }
        return true
    }

    private func append(_ name: String, parent: Int32, dir: Bool) -> Int32 {
        let id = Int32(parents.count)
        let f = foldBytes(name)
        fold.append(contentsOf: f); foldOff.append(UInt32(fold.count))
        orig.append(contentsOf: name.utf8); origOff.append(UInt32(orig.count))
        masks.append(charMask(f)); parents.append(parent); flags.append(dir ? 1 : 0)
        return id
    }

    /// Első felépítés, háttérszálon, még mielőtt a kereső megkapja.
    func build() {
        let r = append(root, parent: -1, dir: true)
        flags[0] = 3 // a gyökér maga ne legyen találat
        dead = 1
        dirIDs[root] = r
        walk(root, r)
    }

    private func walk(_ path: String, _ id: Int32) {
        var stack: [(String, Int32)] = [(path, id)]
        while let (p, pid) = stack.popLast() {
            guard let entries = Self.list(p) else { continue }
            for e in entries {
                if pid == 0 && e.dir && skipAtRoot.contains(e.name) { continue }
                if e.dir && Self.skipped.contains(e.name) { continue }
                let cid = append(e.name, parent: pid, dir: e.dir)
                if e.dir && Self.descends(e.name) {
                    let cp = p + "/" + e.name
                    dirIDs[cp] = cid
                    stack.append((cp, cid))
                }
            }
        }
    }

    /// Egy megváltozott mappa frissítése (FSEvents szól).
    func refresh(_ path: String) {
        pthread_rwlock_rdlock(&lock)
        let known = dirIDs[path]
        pthread_rwlock_unlock(&lock)
        guard let id = known else { return } // a szülője is kap eseményt, az felveszi
        let entries = Self.list(path) ?? []
        pthread_rwlock_wrlock(&lock); defer { pthread_rwlock_unlock(&lock) }
        var fresh: [String: Bool] = [:]
        for e in entries where !(id == 0 && e.dir && skipAtRoot.contains(e.name)) && !(e.dir && Self.skipped.contains(e.name)) {
            fresh[e.name] = e.dir
        }
        for i in 0..<parents.count where parents[i] == id && flags[i] & 2 == 0 {
            let n = nameLocked(Int32(i))
            if fresh[n] == (flags[i] & 1 == 1) { fresh[n] = nil } else {
                flags[i] |= 2; dead += 1
                if flags[i] & 1 == 1 { dirIDs[path + "/" + n] = nil }
            }
        }
        for (n, isDir) in fresh {
            let cid = append(n, parent: id, dir: isDir)
            if isDir && Self.descends(n) {
                let cp = path + "/" + n
                dirIDs[cp] = cid
                walk(cp, cid)
            }
        }
    }

    // MARK: Lekérdezés

    private func nameLocked(_ id: Int32) -> String {
        String(decoding: orig[Int(origOff[Int(id)])..<Int(origOff[Int(id) + 1])], as: UTF8.self)
    }

    private func aliveLocked(_ id: Int32) -> Bool {
        var i = id
        while i > 0 { if flags[Int(i)] & 2 != 0 { return false }; i = parents[Int(i)] }
        return true
    }

    struct Item { let name: String; let path: String; let isDir: Bool }

    func item(_ id: Int32) -> Item? {
        pthread_rwlock_rdlock(&lock); defer { pthread_rwlock_unlock(&lock) }
        guard Int(id) < parents.count, aliveLocked(id) else { return nil }
        var parts: [String] = []
        var i = id
        while i >= 0 { parts.append(nameLocked(i)); i = parents[Int(i)] }
        return Item(name: parts[0], path: parts.reversed().joined(separator: "/"), isDir: flags[Int(id)] & 1 == 1)
    }

    /// A legjobb `limit` találat. `cancelled` megszakítja, ha közben továbbgépeltél.
    func search(_ tokens: [Token], limit: Int, cancelled: () -> Bool) -> [Hit] {
        pthread_rwlock_rdlock(&lock); defer { pthread_rwlock_unlock(&lock) }
        guard !tokens.isEmpty else { return [] }
        let need = tokens.reduce(UInt64(0)) { $0 | $1.mask }
        let n = parents.count
        var flat: [UInt8] = [], spans: [(Int, Int)] = []
        for t in tokens { spans.append((flat.count, t.bytes.count)); flat += t.bytes }
        var top: [Hit] = []
        top.reserveCapacity(limit + 1)
        var floor: Int32 = 0
        fold.withUnsafeBufferPointer { fb in
        foldOff.withUnsafeBufferPointer { off in
        masks.withUnsafeBufferPointer { ms in
        flags.withUnsafeBufferPointer { fl in
        flat.withUnsafeBufferPointer { q in
            let f = fb.baseAddress!, qb = q.baseAddress!
            var i = 0
            while i < n {
                if i & 16383 == 0 && cancelled() { top.removeAll(); return }
                if need & ~ms[i] == 0 && fl[i] & 2 == 0 {
                    let a = Int(off[i]), len = Int(off[i + 1]) - a
                    var sum: Int32 = 0
                    for s in spans {
                        let v = scoreToken(f + a, len, qb + s.0, s.1)
                        if v == 0 { sum = 0; break }
                        sum += v
                    }
                    if sum > 0 {
                        let sc = sum / Int32(spans.count) + (fl[i] & 1 == 1 ? 4 : 0)
                        if sc > floor || top.count < limit {
                            var k = top.count
                            while k > 0 && top[k - 1].score < sc { k -= 1 }
                            top.insert(Hit(id: Int32(i), score: sc), at: k)
                            if top.count > limit { top.removeLast() }
                            if top.count == limit { floor = top[limit - 1].score }
                        }
                    }
                }
                i += 1
            }
        }}}}}
        return top
    }
}
