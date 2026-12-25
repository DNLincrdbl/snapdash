import Foundation

/// Elhelyezi az ablakokat a képernyőn: a lehető legnagyobbak, a saját arányukban, középre zárt sorokban.
struct SwitchLayout {
    static let title = 38.0, gap = 30.0
    private(set) var frames: [CGRect] = [] // felülről lefelé mért koordináták, a kép helye a felirat nélkül
    private(set) var rows: [[Int]] = []

    init(ratios: [Double], in size: CGSize, tallest: Double = 300, smallest: Double = 70) {
        guard !ratios.isEmpty else { return }
        let r = ratios.map { min(2.3, max(0.6, $0)) }
        var h = tallest
        while true {
            rows = Self.rows(r, h, Double(size.width))
            let all = Double(rows.count) * (h + Self.title) + Double(rows.count - 1) * Self.gap
            if all <= Double(size.height) || h <= smallest { break }
            h -= 4
        }
        frames = Array(repeating: .zero, count: r.count)
        let all = Double(rows.count) * (h + Self.title) + Double(rows.count - 1) * Self.gap
        var y = (Double(size.height) - all) / 2
        for row in rows {
            let w = row.reduce(0.0) { $0 + r[$1] * h } + Double(row.count - 1) * Self.gap
            var x = (Double(size.width) - w) / 2
            for i in row {
                frames[i] = CGRect(x: x, y: y, width: r[i] * h, height: h)
                x += r[i] * h + Self.gap
            }
            y += h + Self.title + Self.gap
        }
    }

    private static func rows(_ r: [Double], _ h: Double, _ width: Double) -> [[Int]] {
        func fill(_ limit: Double) -> [[Int]] {
            var out: [[Int]] = [[]], x = 0.0
            for i in r.indices {
                let w = r[i] * h
                if !out[out.count - 1].isEmpty, x + gap + w > limit { out.append([]); x = 0 }
                x += (out[out.count - 1].isEmpty ? 0 : gap) + w
                out[out.count - 1].append(i)
            }
            return out
        }
        // Ugyanannyi sorral a legkeskenyebb elrendezés: így nem marad egyetlen árva ablak az utolsó sorban.
        let best = fill(width)
        var limit = width
        while limit > width * 0.3 {
            let tighter = limit - width * 0.03, t = fill(tighter)
            if t.count > best.count || t.contains(where: { $0.count == 1 && r[$0[0]] * h > tighter }) { break }
            limit = tighter
        }
        return fill(limit)
    }

    func neighbour(of i: Int, dx: Int, dy: Int) -> Int {
        guard frames.indices.contains(i) else { return 0 }
        if dy == 0 { return (i + dx + frames.count) % frames.count }
        guard let k = rows.firstIndex(where: { $0.contains(i) }) else { return i }
        let row = rows[(k + dy + rows.count) % rows.count]
        return row.min { abs(frames[$0].midX - frames[i].midX) < abs(frames[$1].midX - frames[i].midX) } ?? i
    }
}
