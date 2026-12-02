/// A function's identity, interned.
///
/// A row index into ONE `FunctionSpace` (in the XPath target) and
/// meaningful only against that space or a space that extends it. It
/// lives down here in the kernel so that `XDMFunction` — a VALUE the
/// data model carries — can hold one without the kernel depending on
/// the XPath layer that gives it meaning.
///
/// **Ids are not stable across engine versions and nothing may persist
/// one.** They are not written to disk, not serialised into IR JSON
/// (the QT3 bundle carries names), and not compared across processes.
/// The only coupling is between the generated files of a single
/// commit, and `check-drift` is what guards that.
///
/// `Comparable` because the id space is ordered — tier 0's rows are
/// sorted by (namespace, local name, arity), tier 1 follows tier 0 and
/// tier 2 follows tier 1 — so a range of ids is a meaningful thing to
/// take, and `tierRange(_:)` returns one.
public struct FunctionID: Hashable, Sendable, Comparable {
    public let raw: Int32

    public init(raw: Int32) {
        self.raw = raw
    }

    public static func < (left: FunctionID, right: FunctionID) -> Bool {
        left.raw < right.raw
    }
}
