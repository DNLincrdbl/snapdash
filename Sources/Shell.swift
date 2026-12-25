import Foundation

/// A git-állapot a fejlécbe: ág, változott fájlok, eltérés a távoli ágtól.
struct GitInfo: Equatable {
    var branch = ""
    var changed = 0
    var ahead = 0
    var behind = 0

    /// `git status --porcelain=v2 --branch` kimenetéből.
    static func parse(_ text: String) -> GitInfo? {
        var g = GitInfo()
        var oid = ""
        for line in text.split(separator: "\n") {
            if line.hasPrefix("# branch.oid ") { oid = String(line.dropFirst(13).prefix(7)) }
            else if line.hasPrefix("# branch.head ") { g.branch = String(line.dropFirst(14)) }
            else if line.hasPrefix("# branch.ab ") {
                let p = line.split(separator: " ")
                if p.count == 4 { g.ahead = abs(Int(p[2]) ?? 0); g.behind = abs(Int(p[3]) ?? 0) }
            } else if !line.hasPrefix("#") { g.changed += 1 }
        }
        if g.branch == "(detached)" { g.branch = oid }
        return g.branch.isEmpty ? nil : g
    }

    var text: String {
        branch + (changed > 0 ? "  ±\(changed)" : "") + (ahead > 0 ? "  ↑\(ahead)" : "") + (behind > 0 ? "  ↓\(behind)" : "")
    }

    /// Csak olvas: nem zárol, és nem indít a repóból származó programot.
    static func read(_ dir: String) -> GitInfo? {
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        p.arguments = ["-c", "core.fsmonitor=false", "-C", dir, "status", "--porcelain=v2", "--branch"]
        p.environment = ["GIT_OPTIONAL_LOCKS": "0", "HOME": NSHomeDirectory(), "PATH": "/usr/bin:/bin"]
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        p.standardInput = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return nil }
        let d = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return p.terminationStatus == 0 ? parse(String(decoding: d, as: UTF8.self)) : nil
    }
}

/// Kiszedi a kimenetből a helyi fejlesztői szerver címét (színkódok között is), hogy a fejlécből megnyitható legyen.
struct ServerFinder {
    private var tail = ""
    private var budget = 0

    mutating func reset() { tail = ""; budget = 262_144 }

    mutating func scan(_ bytes: ArraySlice<UInt8>) -> URL? {
        guard budget > 0 else { return nil }
        budget -= bytes.count
        let text = tail + String(decoding: bytes, as: UTF8.self)
        tail = String(text.suffix(120))
        guard text.contains("://") else { return nil }
        let plain = text.replacingOccurrences(of: "\u{1b}\\[[0-9;]*m", with: "", options: .regularExpression)
        guard let r = plain.range(of: "https?://(localhost|127\\.0\\.0\\.1|0\\.0\\.0\\.0):[0-9]{2,5}(?=[^0-9])", options: .regularExpression)
        else { return nil }
        budget = 0
        return URL(string: plain[r].replacingOccurrences(of: "0.0.0.0", with: "localhost"))
    }
}

func shortDuration(_ s: Double) -> String {
    if s < 0.95 { return "\(max(1, Int(s * 1000))) ms" }
    if s < 10 { return String(format: "%.1f s", s) }
    let t = Int(s)
    if t < 3600 { return t < 60 ? "\(t) s" : String(format: "%d:%02d", t / 60, t % 60) }
    return String(format: "%d:%02d:%02d", t / 3600, t / 60 % 60, t % 60)
}

func shellQuote(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }

/// Kis kiegészítés a zsh-hoz: a saját beállításaid futnak le, utána csak annyi, hogy a fejléc tudja, hol vagy és mi fut.
enum ZshIntegration {
    static let code = 7777

    private static let env = """
    # Snapdash: ideiglenes ZDOTDIR, a saját fájljaidat olvassa be változtatás nélkül.
    _snapdash_dir=$ZDOTDIR
    if [[ -n $SNAPDASH_ZDOTDIR ]]; then ZDOTDIR=$SNAPDASH_ZDOTDIR; else unset ZDOTDIR; fi
    [[ -r ${ZDOTDIR:-$HOME}/.zshenv ]] && source ${ZDOTDIR:-$HOME}/.zshenv
    _snapdash_user=${ZDOTDIR:-$HOME}
    unset SNAPDASH_ZDOTDIR
    export ZDOTDIR=$_snapdash_dir

    """

    private static let profile = """
    ZDOTDIR=$_snapdash_user
    [[ -r $ZDOTDIR/.zprofile ]] && source $ZDOTDIR/.zprofile
    ZDOTDIR=$_snapdash_dir

    """

    private static let rc = """
    [[ $HISTFILE == $_snapdash_dir/* ]] && HISTFILE=$_snapdash_user/.zsh_history
    if [[ $_snapdash_user == $HOME ]]; then unset ZDOTDIR; else ZDOTDIR=$_snapdash_user; fi
    [[ -r $_snapdash_user/.zshrc ]] && source $_snapdash_user/.zshrc
    _snapdash_run() { print -rn -- $'\\e]7777;run;'${(V)1[1,300]}$'\\a' >/dev/tty }
    _snapdash_done() { local e=$?; _snapdash_blank=1; print -rn -- $'\\e]7777;done;'$e';'$PWD$'\\a' >/dev/tty; return $e }
    typeset -ga preexec_functions precmd_functions
    preexec_functions=(_snapdash_run $preexec_functions)
    precmd_functions=(_snapdash_done $precmd_functions)
    # Cmd-A, törlés és kijelölés vége a beírt sorra. Az app küldi ezeket a jeleket, billentyűn nem érhetők el.
    _snapdash_select() {
      (( $#BUFFER )) || return 0
      MARK=0; CURSOR=$#BUFFER; REGION_ACTIVE=1
      local b=${BUFFER//\\%/%25}; b=${b//$'\\n'/%0A}; b=${b//$'\\t'/%09}
      print -rn -- $'\\e]7777;line;'$b$'\\a' >/dev/tty
    }
    _snapdash_erase() { REGION_ACTIVE=0; BUFFER=''; POSTDISPLAY='' }
    _snapdash_right() { REGION_ACTIVE=0; CURSOR=$#BUFFER }
    _snapdash_left() { REGION_ACTIVE=0; CURSOR=0 }
    for _snapdash_w in select:71 erase:72 right:73 left:74; do
      zle -N _snapdash_${_snapdash_w%:*}
      for _snapdash_m in emacs viins; do bindkey -M $_snapdash_m $'\\e[77'${_snapdash_w#*:}'~' _snapdash_${_snapdash_w%:*}; done
    done
    [[ ${zle_highlight[(r)region:*]} ]] || zle_highlight+=(region:bg=${SNAPDASH_ACCENT:-#ff6b1a},fg=#ffffff)
    # Szól, amikor a beírt sor üres lesz vagy már nem üres (üres sornál a Backspace kilép a keresőbe).
    _snapdash_redraw() {
      local n=$(( $#BUFFER == 0 ))
      (( n == _snapdash_blank )) || { _snapdash_blank=$n; print -rn -- $'\\e]7777;blank;'$n$'\\a' >/dev/tty }
    }
    typeset -gi _snapdash_blank=1
    autoload -Uz add-zle-hook-widget && add-zle-hook-widget line-pre-redraw _snapdash_redraw 2>/dev/null
    unset _snapdash_dir _snapdash_user _snapdash_w _snapdash_m

    """

    static func install(in dir: String) -> Bool {
        do {
            try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            for (name, text) in [(".zshenv", env), (".zprofile", profile), (".zshrc", rc)] {
                try text.write(toFile: dir + "/" + name, atomically: true, encoding: .utf8)
            }
            return true
        } catch { return false }
    }

    enum Event: Equatable { case run(String), done(Int, String), line(String), blank(Bool) }

    /// A zsh-ba kötött saját jelek.
    static let select = "\u{1b}[7771~", erase = "\u{1b}[7772~", right = "\u{1b}[7773~", left = "\u{1b}[7774~"

    static func event(_ bytes: ArraySlice<UInt8>) -> Event? {
        let p = String(decoding: bytes, as: UTF8.self).split(separator: ";", maxSplits: 1, omittingEmptySubsequences: false)
        guard p.count == 2 else { return nil }
        if p[0] == "run" { return .run(String(p[1])) }
        if p[0] == "blank" { return .blank(p[1] == "1") }
        if p[0] == "line" {
            return .line(p[1].replacingOccurrences(of: "%0A", with: "\n").replacingOccurrences(of: "%09", with: "\t")
                .replacingOccurrences(of: "%25", with: "%"))
        }
        guard p[0] == "done" else { return nil }
        let q = p[1].split(separator: ";", maxSplits: 1, omittingEmptySubsequences: false)
        guard q.count == 2, let code = Int(q[0]) else { return nil }
        return .done(code, String(q[1]))
    }
}
