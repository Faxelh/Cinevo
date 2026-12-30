import Foundation

/// Alerte flashs : repère les passages où l'image clignote vite (trois éclairs par seconde ou plus, sur un quart de l'image).
/// Seuils inspirés de la règle d'accessibilité WCAG 2.3.1 ; ce n'est pas une garantie médicale.
/// Même calcul que flashes.py et FlashFinder.kt (essais communs : tests/fixtures/flashes.txt).
struct FlashFinder {
    struct Span: Codable, Equatable {
        var start: Double
        var end: Double
    }

    static let change = 0.10, dark = 0.80, area = 0.25, turnsNeeded = 7
    static let margin = 0.5, join = 1.0
    private static let curve: [Double] = (0..<256).map { pow(Double($0) / 255, 2.2) }

    private var low: [Double], high: [Double], way: [Int]
    private var started = false
    private var turns: [Double] = []
    private var last = 0
    private(set) var spans: [Span] = []

    init(cells: Int) {
        low = Array(repeating: 1, count: cells)
        high = Array(repeating: 0, count: cells)
        way = Array(repeating: 0, count: cells)
    }

    /// Luminances de 0 à 255 d'une petite grille, image après image.
    mutating func feed(_ time: Double, _ luma: [UInt8]) {
        var up = 0, down = 0
        for i in luma.indices {
            let value = Self.curve[Int(luma[i])]
            guard started else {
                low[i] = value
                high[i] = value
                continue
            }
            if way[i] >= 0 {
                high[i] = max(high[i], value)
                if high[i] - value >= Self.change, value < Self.dark {
                    way[i] = -1
                    low[i] = value
                    down += 1
                    continue
                }
            }
            if way[i] <= 0 {
                low[i] = min(low[i], value)
                if value - low[i] >= Self.change, low[i] < Self.dark {
                    way[i] = 1
                    high[i] = value
                    up += 1
                }
            }
        }
        started = true
        let need = Double(luma.count) * Self.area
        let turn = Double(up) >= need && up >= down ? 1 : Double(down) >= need ? -1 : 0
        guard turn != 0, turn != last else { return }
        last = turn
        turns = turns.filter { time - $0 <= 1 } + [time]
        guard turns.count >= Self.turnsNeeded else { return }
        let start = max(0, turns[0] - Self.margin), end = time + Self.margin
        if let known = spans.last, start <= known.end + Self.join {
            spans[spans.count - 1] = Span(start: min(start, known.start), end: max(end, known.end))
        } else {
            spans.append(Span(start: start, end: end))
        }
    }

    /// Passages triés, réunis s'ils se touchent presque.
    static func merge(_ list: [Span]) -> [Span] {
        var out: [Span] = []
        for span in list.sorted(by: { ($0.start, $0.end) < ($1.start, $1.end) }) {
            if let known = out.last, span.start <= known.end + join {
                out[out.count - 1].end = max(known.end, span.end)
            } else {
                out.append(span)
            }
        }
        return out
    }
}
