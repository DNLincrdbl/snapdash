import Foundation

/// Kisbetűs, ékezet nélküli bájtok: "Fénykép.JPG" -> "fenykep.jpg".
/// A Mac fájlnevei bontott ékezetesek (NFD), ezért mindent ugyanide hozunk.
func foldBytes(_ s: String) -> [UInt8] {
    var ascii = true
    var out: [UInt8] = []
    out.reserveCapacity(s.utf8.count)
    for b in s.utf8 {
        if b >= 0x80 { ascii = false; break }
        out.append(b >= 65 && b <= 90 ? b + 32 : b)
    }
    if ascii { return out }
    return Array(s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).lowercased().utf8)
}

@inline(__always) func isWordByte(_ b: UInt8) -> Bool {
    (b >= 97 && b <= 122) || (b >= 48 && b <= 57) || b >= 0x80
}

/// Mely karakterek vannak a szóban: egy AND művelettel kiesik a nevek nagy része.
@inline(__always) func charBit(_ b: UInt8) -> UInt64 {
    if b >= 97 && b <= 122 { return 1 << UInt64(b - 97) }
    if b >= 48 && b <= 57 { return 1 << UInt64(26 + b - 48) }
    if b == 46 { return 1 << 36 }
    if b == 45 { return 1 << 37 }
    if b == 95 { return 1 << 38 }
    return 1 << 39
}

func charMask(_ bytes: [UInt8]) -> UInt64 { bytes.reduce(0) { $0 | charBit($1) } }

struct Token {
    let bytes: [UInt8]
    let mask: UInt64
}

func tokenize(_ query: String) -> [Token] {
    foldBytes(query).split(whereSeparator: { $0 == 32 || $0 == 9 || $0 == 10 }).map {
        Token(bytes: Array($0), mask: charMask(Array($0)))
    }
}

/// Egy szó pontszáma egy névben. 0 = nincs találat.
@inline(__always)
func scoreToken(_ n: UnsafePointer<UInt8>, _ len: Int, _ t: UnsafePointer<UInt8>, _ tl: Int) -> Int32 {
    if tl > len || tl == 0 { return 0 }
    let first = t[0]
    var best: Int32 = 0
    var i = 0
    let last = len - tl
    while i <= last {
        if n[i] == first {
            var j = 1
            while j < tl && n[i + j] == t[j] { j += 1 }
            if j == tl {
                if i == 0 {
                    let end = tl == len || !isWordByte(n[tl])
                    best = end ? 100 : 90
                    break
                }
                let s: Int32 = isWordByte(n[i - 1]) ? 50 : 76
                if s > best { best = s }
            }
        }
        i += 1
    }
    if best == 0 { return 0 }
    return max(1, best - Int32(min(15, (len - tl) / 3)))
}

/// Laza egyezés a rövid listákhoz (appok): "ps" -> PhotoShop, "vsc" -> Visual Studio Code.
struct Name {
    let bytes: [UInt8]
    let starts: [Bool]
    let mask: UInt64

    init(_ s: String) {
        var b: [UInt8] = [], st: [Bool] = []
        var prevWord = false, prevLower = false
        for ch in s {
            let f = foldBytes(String(ch))
            let word = f.first.map(isWordByte) ?? false
            let upper = ch.isUppercase
            for (i, x) in f.enumerated() {
                b.append(x)
                st.append(i == 0 && word && (!prevWord || (upper && prevLower)))
            }
            prevWord = word
            prevLower = ch.isLowercase
        }
        bytes = b; starts = st; mask = charMask(b)
    }

    func score(_ t: Token) -> Int32 {
        if t.mask & ~mask != 0 { return 0 }
        let direct = bytes.withUnsafeBufferPointer { n in
            t.bytes.withUnsafeBufferPointer { q in
                n.isEmpty ? 0 : scoreToken(n.baseAddress!, n.count, q.baseAddress!, q.count)
            }
        }
        if direct >= 60 { return direct }
        return max(direct, camel(t.bytes), initials(t.bytes))
    }

    private func camel(_ q: [UInt8]) -> Int32 {
        guard q.count <= bytes.count else { return 0 }
        for i in 0...(bytes.count - q.count) where starts[i] && bytes[i] == q[0] {
            if bytes[i..<(i + q.count)].elementsEqual(q) { return 74 }
        }
        return 0
    }

    /// Minden betű vagy egy szó elején áll, vagy közvetlenül az előző találat után.
    private func initials(_ q: [UInt8]) -> Int32 {
        guard q.count >= 2 else { return 0 }
        func go(_ qi: Int, _ from: Int, _ adjacent: Bool) -> Bool {
            if qi == q.count { return true }
            if adjacent, from < bytes.count, bytes[from] == q[qi], go(qi + 1, from + 1, true) { return true }
            var i = from
            while i < bytes.count {
                if starts[i], bytes[i] == q[qi], go(qi + 1, i + 1, true) { return true }
                i += 1
            }
            return false
        }
        return go(0, 0, false) ? 72 : 0
    }

    func score(_ tokens: [Token]) -> Int32 {
        var sum: Int32 = 0
        for t in tokens {
            let s = score(t)
            if s == 0 { return 0 }
            sum += s
        }
        return tokens.isEmpty ? 0 : sum / Int32(tokens.count)
    }
}
