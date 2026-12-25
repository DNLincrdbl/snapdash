import AppKit

enum Apps {
    private static let aliases: [(String, String)] = [
        ("photoshop", "ps"), ("illustrator", "ai"), ("premiere", "pr"), ("visual studio code", "code"),
        ("system settings", "beállítások"), ("finder", "fájlok"),
    ]

    /// Az Apple saját appindítói: ezek a Spotlightot nyitnák meg, helyettük a beépített rács van.
    private static let hidden: Set<String> = ["Snapdash", "Apps", "Launchpad", "Spotlight"]

    private static func category(_ app: String) -> String {
        let info = NSDictionary(contentsOfFile: app + "/Contents/Info.plist")
        return Engine.category(info?["LSApplicationCategoryType"] as? String)
    }

    static func scan(home: String, known: [AppEntry]) -> [AppEntry] {
        let old = Dictionary(known.map { ($0.path, $0.category) }, uniquingKeysWith: { a, _ in a })
        let fm = FileManager.default
        var paths: [String] = []
        func look(_ dir: String, _ depth: Int) {
            for n in (try? fm.contentsOfDirectory(atPath: dir)) ?? [] where !n.hasPrefix(".") {
                let p = dir + "/" + n
                if n.hasSuffix(".app") { paths.append(p); continue }
                var isDir: ObjCBool = false
                if depth > 0, fm.fileExists(atPath: p, isDirectory: &isDir), isDir.boolValue { look(p, depth - 1) }
            }
        }
        look("/Applications", 2)
        look(home + "/Applications", 2)
        look("/System/Applications", 1)
        for p in ["/System/Library/CoreServices/Finder.app", "/Applications/Safari.app",
                  "/System/Cryptexes/App/System/Applications/Safari.app"] where fm.fileExists(atPath: p) { paths.append(p) }

        var seen = Set<String>()
        return paths.compactMap { p in
            let file = String((p as NSString).lastPathComponent.dropLast(4))
            guard !hidden.contains(file), seen.insert(file).inserted else { return nil }
            var shown = fm.displayName(atPath: p)
            if shown.hasSuffix(".app") { shown = String(shown.dropLast(4)) }
            var names = [Name(shown)]
            if shown != file { names.append(Name(file)) }
            let low = file.lowercased()
            names += aliases.filter { low.contains($0.0) }.map { Name($0.1) }
            return AppEntry(path: p, title: shown, names: names, category: old[p] ?? category(p))
        }
    }
}

/// Szól, ha valami változott a mappáidban, így az index mindig friss.
final class Watcher {
    private var stream: FSEventStreamRef?
    private let onChange: ([String], Bool) -> Void

    init(root: String, exclude: [String], queue: DispatchQueue, onChange: @escaping ([String], Bool) -> Void) {
        self.onChange = onChange
        var ctx = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
                                       retain: nil, release: nil, copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, count, paths, flags, _ in
            guard let info = info else { return }
            let me = Unmanaged<Watcher>.fromOpaque(info).takeUnretainedValue()
            let list = (unsafeBitCast(paths, to: NSArray.self) as? [String]) ?? []
            var deep = false
            for i in 0..<count where flags[i] & UInt32(kFSEventStreamEventFlagMustScanSubDirs) != 0 { deep = true }
            me.onChange(list, deep)
        }
        guard let s = FSEventStreamCreate(nil, callback, &ctx, [root] as CFArray,
                                          FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 4.0, // ritkább ébresztés, kisebb fogyasztás
                                          UInt32(kFSEventStreamCreateFlagUseCFTypes)) else { return }
        FSEventStreamSetExclusionPaths(s, exclude as CFArray)
        FSEventStreamSetDispatchQueue(s, queue)
        FSEventStreamStart(s)
        stream = s
    }
}

/// Felépíti és frissen tartja az indexet. Minden munka a saját háttérsorán fut.
final class Indexer {
    private let engine: Engine
    private let home: String
    private let work = DispatchQueue(label: "hu.noctra.snapdash.index", qos: .utility)
    private var watcher: Watcher?

    init(engine: Engine, home: String) {
        self.engine = engine
        self.home = home
        // A figyelő előbb indul, mint a beolvasás: ami közben változik, az a sorban utána frissül.
        watcher = Watcher(root: home, exclude: [home + "/Library"], queue: work) { [weak self] paths, deep in
            self?.changed(paths, deep)
        }
        rebuild()
    }

    func rebuild() {
        let engine = self.engine, home = self.home
        work.async {
            let fresh = FileIndex(root: home)
            fresh.build()
            engine.index = fresh
        }
    }

    private func changed(_ paths: [String], _ deep: Bool) {
        guard let index = engine.index else { return }
        if deep || index.needsRebuild { rebuild(); return }
        var dirs = Set<String>()
        for p in paths where !p.contains("/.") && !p.contains("/node_modules") {
            dirs.insert(p.count > 1 && p.hasSuffix("/") ? String(p.dropLast()) : p)
        }
        if dirs.count > 400 { rebuild(); return }
        for d in dirs.sorted() { index.refresh(d) }
    }
}
