import Foundation

enum Kind { case app, folder, file, command, calc, web }

struct Result {
    let kind: Kind
    let key: String      // egyedi azonosító, a tanuláshoz is ez kell
    let title: String
    let subtitle: String
    var path: String? = nil
    var url: URL? = nil
    var copy: String? = nil
    var symbol: String? = nil
    var score: Int32 = 0
    var section = ""

    var type: String {
        switch kind {
        case .app: return "App"
        case .folder: return "Folder"
        case .file: return "File"
        case .command: return "Command"
        case .calc: return "Calculator"
        case .web: return "Web"
        }
    }
}

struct AppEntry { let path: String; let title: String; let names: [Name]; var category = "Other" }
struct Command { let id: String; let title: String; let symbol: String; let names: [Name] }

final class Engine {
    let usage: Usage
    var searchFiles = true, webResults = true
    let commands: [Command]
    private let home: String
    private let lock = NSLock()
    private var _apps: [AppEntry] = []
    private var _index: FileIndex?

    var apps: [AppEntry] {
        get { lock.lock(); defer { lock.unlock() }; return _apps }
        set { lock.lock(); _apps = newValue; lock.unlock() }
    }
    var index: FileIndex? {
        get { lock.lock(); defer { lock.unlock() }; return _index }
        set { lock.lock(); _index = newValue; lock.unlock() }
    }

    init(usage: Usage, commands: [Command], home: String) {
        self.usage = usage; self.commands = commands; self.home = home
    }

    static let maxResults = 24
    static let appsCommand = "apps"
    static let termCommand = "term"

    /// "term" vagy "term npm run dev": a mögé írt parancs, különben nil.
    static func terminalQuery(_ text: String) -> String? {
        let w = text.trimmingCharacters(in: .whitespaces).split(separator: " ", maxSplits: 1)
        guard let f = w.first?.lowercased(), f == "term" || f == "terminal" else { return nil }
        return w.count > 1 ? w[1].trimmingCharacters(in: .whitespaces) : ""
    }

    private func pretty(_ path: String) -> String {
        let dir = (path as NSString).deletingLastPathComponent
        let short = dir.hasPrefix(home) ? "~" + dir.dropFirst(home.count) : dir
        return short.replacingOccurrences(of: "/", with: " › ").replacingOccurrences(of: "~ › ", with: "")
            .replacingOccurrences(of: "~", with: "Home")
    }

    private func appResult(_ a: AppEntry) -> Result {
        Result(kind: .app, key: a.path, title: a.title, subtitle: "", path: a.path)
    }

    private func commandResult(_ c: Command) -> Result {
        Result(kind: .command, key: "cmd:" + c.id, title: c.title, subtitle: "Snapdash", symbol: c.symbol)
    }

    /// Üres keresőnél: amiket a legtöbbet használsz, amíg kevés ilyen van, a futó appok, aztán a parancsok.
    func suggestions(running: [String]) -> [Result] {
        let apps = self.apps
        var seen = Set<String>()
        var out: [Result] = []
        for key in usage.recent(20) + running where out.count < 7 && !key.hasPrefix("cmd:") && seen.insert(key).inserted {
            if let a = apps.first(where: { $0.path == key }) { out.append(appResult(a)); continue }
            var dir: ObjCBool = false
            guard !key.hasSuffix(".app"), FileManager.default.fileExists(atPath: key, isDirectory: &dir) else { continue }
            out.append(Result(kind: dir.boolValue ? .folder : .file, key: key, title: (key as NSString).lastPathComponent,
                              subtitle: pretty(key), path: key))
        }
        return Self.tag(out, "Suggestions") + Self.tag(commands.map(commandResult), "Commands")
    }

    // MARK: Kedvencek

    static let maxFavorites = 7

    /// A saját választásod, vagy automatikusan a legtöbbet használt appok. Az eltűnt appok kimaradnak.
    func favorites(auto: Bool, picks: [String], running: [String]) -> [Result] {
        let apps = self.apps
        var seen = Set<String>()
        return (auto ? usage.recent(300) + running : picks).filter { seen.insert($0).inserted }
            .compactMap { k in apps.first { $0.path == k } }.prefix(Self.maxFavorites).map(appResult)
    }

    // MARK: Apprács

    static let categories = ["Developer", "Creativity", "Productivity", "Social", "Entertainment", "Reading", "Utilities", "Other"]

    /// Az Apple kategóriakódját egyszerűbb csoportokba vonjuk.
    static func category(_ id: String?) -> String {
        let c = (id ?? "").replacingOccurrences(of: "public.app-category.", with: "")
        if c.hasSuffix("games") { return "Entertainment" }
        switch c {
        case "developer-tools": return "Developer"
        case "graphics-design", "photography", "video": return "Creativity"
        case "productivity", "business", "finance": return "Productivity"
        case "social-networking": return "Social"
        case "entertainment", "music", "sports": return "Entertainment"
        case "books", "news", "reference", "education", "weather", "travel", "navigation": return "Reading"
        case "utilities": return "Utilities"
        default: return "Other"
        }
    }

    /// "apps" az egész rácsot adja, "apps ble" szűri. Más szövegre nil.
    static func gridFilter(_ text: String) -> String? {
        let words = String(decoding: foldBytes(text), as: UTF8.self).split(separator: " ", maxSplits: 1, omittingEmptySubsequences: true)
        guard let w = words.first, ["apps", "applications", "alkalmazasok", "launchpad"].contains(String(w)) else { return nil }
        return words.count > 1 ? words[1].trimmingCharacters(in: .whitespaces) : ""
    }

    func usedCategories() -> [String] {
        let used = Set(apps.map { $0.category })
        return ["All"] + Self.categories.filter { used.contains($0) }
    }

    /// Szűrés nélkül elöl a leggyakrabban használt appok egy sora áll, utána minden ábécében.
    func appGrid(filter: String, category: String, running: [String], columns: Int) -> (frequent: Int, items: [Result]) {
        let all = apps.filter { category == "All" || $0.category == category }
        let tokens = tokenize(filter)
        if !tokens.isEmpty {
            let hits = all.map { a in (a, a.names.map { $0.score(tokens) }.max() ?? 0) }.filter { $0.1 > 0 }
            return (0, hits.sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0.title.caseInsensitiveCompare($1.0.title) == .orderedAscending }.map { appResult($0.0) })
        }
        let sorted = all.sorted { $0.title.caseInsensitiveCompare($1.title) == .orderedAscending }.map(appResult)
        guard category == "All" else { return (0, sorted) }
        var seen = Set<String>()
        let top = (usage.recent(200) + running).filter { seen.insert($0).inserted }
            .compactMap { k in all.first { $0.path == k } }.prefix(columns).map(appResult)
        return (top.count, top + sorted)
    }

    private static func tag(_ r: [Result], _ section: String) -> [Result] {
        r.map { var x = $0; x.section = section; return x }
    }

    func search(_ text: String, cancelled: () -> Bool) -> [Result] {
        let query = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let tokens = tokenize(query)
        guard !tokens.isEmpty else { return [] }
        let folded = String(decoding: foldBytes(query), as: UTF8.self)
        var found: [Result] = []

        for a in apps {
            let s = a.names.map { $0.score(tokens) }.max() ?? 0
            if s > 0 { var r = appResult(a); r.score = s + 22 + usage.boost(r.key, query: folded); found.append(r) }
        }
        for c in commands where folded.utf8.count >= 2 {
            let s = c.names.map { $0.score(tokens) }.max() ?? 0
            if s >= 60 { var r = commandResult(c); r.score = s + 8 + usage.boost(r.key, query: folded); found.append(r) }
        }
        if searchFiles, folded.utf8.count >= 2, let index = index {
            let now = Date().timeIntervalSince1970
            for h in index.search(tokens, limit: 48, cancelled: cancelled) {
                guard let it = index.item(h.id) else { continue }
                var st = stat()
                guard lstat(it.path, &st) == 0 else { continue }
                #if canImport(Darwin)
                let m = Double(st.st_mtimespec.tv_sec)
                #else
                let m = Double(st.st_mtim.tv_sec)
                #endif
                let days = max(0, now - m) / 86400
                let fresh: Int32 = days < 1 ? 12 : days < 7 ? 8 : days < 30 ? 4 : 0
                found.append(Result(kind: it.isDir ? .folder : .file, key: it.path, title: it.name, subtitle: pretty(it.path),
                                    path: it.path, score: h.score + fresh + usage.boost(it.path, query: folded)))
            }
        }
        if cancelled() { return [] }
        found.sort { $0.score != $1.score ? $0.score > $1.score : $0.title.count < $1.title.count }

        var out: [Result] = []
        if let c = Self.terminalQuery(query) {
            found.removeAll { $0.key == "cmd:" + Self.termCommand }
            out += Self.tag([Result(kind: .command, key: "cmd:" + Self.termCommand, title: c.isEmpty ? "Open Terminal" : "Run “\(c)”",
                                    subtitle: "press Tab or Enter", symbol: "terminal.fill")], "Terminal")
        }
        if let v = Calculator.evaluate(query) {
            out += Self.tag([Result(kind: .calc, key: "calc", title: Calculator.format(v, grouping: true), subtitle: query,
                                    copy: Calculator.format(v, grouping: false), symbol: "equal")], "Calculator")
        }
        if let u = Self.address(query) {
            out += Self.tag([Result(kind: .web, key: "url", title: u.absoluteString, subtitle: "", url: u, symbol: "globe")], "Website")
        }
        // Kikapcsolva is marad egy keresés, ha különben üres lenne a lista, vagy ha "yt "-vel kéred.
        let wants = webResults || (found.isEmpty && out.isEmpty) || query.lowercased().hasPrefix("yt ")
        let web = Self.tag(Self.webSearch(query), "Search for “\(query)”")
        if wants, web[0].key == "yt" { out += web }
        // Fájl csak akkor kerül az appok közé, ha a legjobbjuknál is jobb (például mindig azt nyitod meg).
        let isFile = { (r: Result) in r.kind == .file || r.kind == .folder }
        let best = found.first { !isFile($0) }?.score ?? Int32.max
        out += Self.tag(Array(found.filter { !isFile($0) || $0.score > best }.prefix(6)), "Results")
        out += Self.tag(Array(found.filter { isFile($0) && $0.score <= best }.prefix(12)), "Files")
        if wants, web[0].key != "yt" { out += web }
        return Array(out.prefix(Self.maxResults))
    }

    static func webSearch(_ q: String) -> [Result] {
        let yt = q.lowercased().hasPrefix("yt ") && q.count > 3
        let term = yt ? String(q.dropFirst(3)) : q
        func link(_ base: String, _ name: String) -> URL? {
            var c = URLComponents(string: base)!
            c.queryItems = [URLQueryItem(name: name, value: term)]
            // A "+" jel a queryItems-ben szóköznek számítana.
            c.percentEncodedQuery = c.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
            return c.url
        }
        let google = Result(kind: .web, key: "google", title: "Search Google", subtitle: yt ? term : "",
                            url: link("https://www.google.com/search", "q"), symbol: "magnifyingglass")
        let tube = Result(kind: .web, key: "yt", title: "Search YouTube", subtitle: yt ? term : "",
                          url: link("https://www.youtube.com/results", "search_query"), symbol: "play.rectangle")
        return yt ? [tube, google] : [google, tube]
    }

    static let endings: Set<String> = ["hu", "com", "net", "org", "io", "dev", "app", "ai", "eu", "co", "me", "tv", "shop", "de", "uk"]

    static func address(_ q: String) -> URL? {
        if q.contains(" ") { return nil }
        if q.hasPrefix("https://") || q.hasPrefix("http://") { return URL(string: q) }
        guard let host = q.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false).first?.lowercased() else { return nil }
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count >= 2, parts.allSatisfy({ !$0.isEmpty }), endings.contains(String(parts.last!)) else { return nil }
        return URL(string: "https://" + q)
    }
}
