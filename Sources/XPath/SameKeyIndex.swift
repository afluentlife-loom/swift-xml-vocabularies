import Foundation
import XDM

/// A set of atomic values under fn:distinct-values's relation
/// (`FunctionLibrary.distinctValuesEqual`), in expected constant time
/// per insert.
///
/// THE HASH IS ONLY A BUCKET, NEVER THE EQUALITY. Each value is filed
/// under keys that every value equal to it must share, and a match
/// within a bucket is still decided by `distinctValuesEqual` itself, so
/// the relation stays the one owner's and this cannot drift from it.
/// What a key must guarantee is only: equal ⇒ a common key.
///
///   - Numbers: `XSDNumber.compare` compares two exact numbers (integer,
///     decimal) as decimals and any pair with a float or double as
///     doubles. So an exact number is filed under its canonical decimal
///     AND its double, an inexact one under its double, and each probes
///     the keys its comparisons could match. NaN is its own key.
///   - The string family (string, anyURI, untypedAtomic, which compare
///     with each other) under the collation key — Swift's String hash
///     agrees with the `==` the relation uses.
///   - Booleans and QNames under themselves.
///   - Durations share one bucket (their equality crosses the two
///     subtypes; linear among durations only, as before).
///   - The date/time family under its kind and its instant on the
///     timeline (implicit timezone zero, as `itemsEqual` reads it), so
///     equal dates share a bucket; they were equal to nothing under the
///     relation until 2026-10-26 (plan-0014 S4).
///   - Anything else is equal to nothing under the relation, so it is
///     kept without being filed.
///
/// One seam for the choice: a relation that changes changes here and in
/// `distinctValuesEqual`, and the pins in DistinctValuesScaleTests hold
/// the two to the old pairwise answer.
public struct SameKeyIndex {
    private enum Key: Hashable {
        case exact(String), double(Double), float(Float), nan, boolean(Bool), qName(QName), string(String), duration
        case temporal(String, Decimal)
    }

    public let collation: Collation
    private var buckets: [Key: [AtomicValue]] = [:]

    public init(collation: Collation) { self.collation = collation }

    /// Insert ATOM unless an equal value is already present. True when
    /// it was inserted — the first of its kind.
    public mutating func insert(_ atom: AtomicValue) -> Bool {
        guard let (probe, file) = keys(of: atom) else { return true }
        for key in probe {
            if buckets[key]?.contains(where: {
                FunctionLibrary.distinctValuesEqual($0, atom, collation)
            }) == true { return false }
        }
        for key in file { buckets[key, default: []].append(atom) }
        return true
    }

    /// The keys ATOM's equals may be filed under, and the keys to file
    /// it under; nil when nothing is equal to it.
    private func keys(of atom: AtomicValue) -> (probe: [Key], file: [Key])? {
        if case .number(let n) = atom, n.isNaN { return ([.nan], [.nan]) }
        if case .duration = atom { return ([.duration], [.duration]) }
        switch atom.primitive {
        case .number(let n):
            if n.isNaN { return nil }   // a derived NaN: equal to nothing
            let double = Key.double(n.asDoublePublic)
            // A float equals a decimal or integer that rounds to it (the
            // comparison promotes to float, XPath 3.1 §B.1; plan-0019
            // S2), so both are filed and probed under the float too.
            let float = Key.float(Float(n.asDoublePublic))
            if n.isExact {
                let all = [Key.exact(n.asDecimalPublic.description), double, float]
                return (all, all)
            }
            if case .float = n { return ([double, float], [double, float]) }
            return ([double], [double])
        case .boolean(let b):
            return ([.boolean(b)], [.boolean(b)])
        case .qName(let q):
            return ([.qName(q)], [.qName(q)])
        case .string(let s), .anyURI(let s), .untypedAtomic(let s):
            let key = Key.string(collation.key(s))
            return ([key], [key])
        case .dateTime(let d):
            guard let t = try? d.timelineSeconds(implicitTimezone: 0) else { return nil }
            return ([.temporal("dateTime", t)], [.temporal("dateTime", t)])
        case .date(let d):
            guard let t = try? d.timelineSeconds(implicitTimezone: 0) else { return nil }
            return ([.temporal("date", t)], [.temporal("date", t)])
        case .time(let d):
            guard let t = try? d.timelineSeconds(implicitTimezone: 0) else { return nil }
            return ([.temporal("time", t)], [.temporal("time", t)])
        case .gregorian(let g):
            // Its starting instant on a reference date (F&O 3.1 §9.4.13).
            guard let t = try? XSDDateTime(year: g.year ?? 1972,
                                           month: g.month ?? (g.kind == .gDay ? 12 : 1),
                                           day: g.day ?? 1, timezone: g.timezone)
                .timelineSeconds(implicitTimezone: 0) else { return nil }
            let key = Key.temporal(g.kind.rawValue, t)
            return ([key], [key])
        default:
            return nil
        }
    }
}
