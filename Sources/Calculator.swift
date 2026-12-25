import Foundation

/// Kis számológép: + - * / ^ zárójel, százalék, gyök. Vessző és pont is jó tizedesnek.
struct Calculator {
    private var c: [Character]
    private var i = 0
    private var usedOperator = false
    private struct Value { var v: Double; var percent = false }

    static func evaluate(_ text: String) -> Double? {
        var s = text.trimmingCharacters(in: .whitespaces).lowercased()
        if s.hasPrefix("=") { s.removeFirst() }
        guard s.contains(where: { $0.isNumber }), s.count < 200 else { return nil }
        s = s.replacingOccurrences(of: "×", with: "*").replacingOccurrences(of: "÷", with: "/")
            .replacingOccurrences(of: "−", with: "-").replacingOccurrences(of: "**", with: "^")
            .replacingOccurrences(of: "gyök", with: "sqrt").replacingOccurrences(of: "√", with: "sqrt")
        var p = Calculator(c: s.filter { !$0.isWhitespace })
        guard let r = p.sum(), p.i == p.c.count, p.usedOperator, r.v.isFinite else { return nil }
        return r.v
    }

    private init(c: [Character]) { self.c = c }
    private var peek: Character? { i < c.count ? c[i] : nil }

    private mutating func sum() -> Value? {
        guard var a = product() else { return nil }
        while let op = peek, op == "+" || op == "-" {
            i += 1; usedOperator = true
            guard let b = product() else { return nil }
            let d = b.percent ? a.v * b.v : b.v // 1000 + 27% = 1270
            a = Value(v: op == "+" ? a.v + d : a.v - d)
        }
        return a
    }

    private mutating func product() -> Value? {
        guard var a = power() else { return nil }
        while let op = peek, op == "*" || op == "/" || op == "x" {
            i += 1; usedOperator = true
            guard let b = power() else { return nil }
            a = Value(v: op == "/" ? a.v / b.v : a.v * b.v)
        }
        return a
    }

    private mutating func power() -> Value? {
        if peek == "-" { i += 1; guard let v = power() else { return nil }; return Value(v: -v.v, percent: v.percent) }
        guard let a = atom() else { return nil }
        if peek == "^" {
            i += 1; usedOperator = true
            guard let b = power() else { return nil }
            return Value(v: pow(a.v, b.v))
        }
        return a
    }

    private mutating func atom() -> Value? {
        var r: Double
        if peek == "(" {
            i += 1
            guard let v = sum(), peek == ")" else { return nil }
            i += 1; r = v.v
        } else if c[i...].starts(with: "sqrt") {
            i += 4; usedOperator = true
            guard let v = atom() else { return nil }
            r = v.v.squareRoot()
        } else {
            let from = i
            while let ch = peek, ch.isASCII, ch.isNumber || ch == "." || ch == "," { i += 1 }
            guard i > from, let v = Double(String(c[from..<i]).replacingOccurrences(of: ",", with: ".")) else { return nil }
            r = v
        }
        if peek == "%" { i += 1; usedOperator = true; r /= 100; return Value(v: r, percent: true) }
        return Value(v: r)
    }

    static func format(_ v: Double, grouping: Bool) -> String {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.locale = Locale(identifier: "en_US")
        f.usesGroupingSeparator = grouping
        f.maximumFractionDigits = 8
        return f.string(from: NSNumber(value: v == 0 ? 0 : v)) ?? "\(v)"
    }
}
