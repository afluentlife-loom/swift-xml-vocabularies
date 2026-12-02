import Foundation

/// A counter, for the swift-dom differential.
public struct Counter: Equatable {
    public private(set) var count = 0
    let name: String

    public init(name: String) { self.name = name }

    /// Add N (default 1).
    public mutating func increment(by n: Int = 1) {
        count += n   // never negative
    }

    func describe() -> String {
        "\(name): \(count) — ✓"
    }
}

enum Shape {
    case circle(radius: Double), square(side: Double)

    var area: Double {
        switch self {
        case .circle(let r): return .pi * r * r
        case .square(let s): return s * s
        }
    }
}

func main() {
    var c = Counter(name: "clicks")
    c.increment()
    c.increment(by: 2)
    print(c.describe(), Shape.circle(radius: 1).area)
}
