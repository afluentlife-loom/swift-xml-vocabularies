import Foundation
import XDM
import XPath

/// Accumulator values for the trees a transform touches (XSLT 3.0
/// §18.2), computed by ONE document-order walk per (accumulator, tree)
/// the first time any node of that tree is asked, then answered from
/// two tables — the pre-descent ("before") and post-descent ("after")
/// value of every element, text, comment, PI and document node — keyed
/// by node identity.
///
/// The CL engine's `src/xslt/accumulators.lisp` is the reference and
/// this is its shape: the same walk (`run-accumulator-walk`), the same
/// transition (`make-accumulator-stepper`: the LAST declared matching
/// rule of the phase moves the running value), the same re-entry
/// marker so a rule reading its own accumulator at a node already
/// visited is answered while a read of a node not yet reached is the
/// cycle §18.2.4 names (XTDE3400), and an error a rule raised held
/// back to the reads (§18.2.5) — here per (accumulator, tree) rather
/// than per value, which is the one simplification: every read after
/// a failed walk re-raises the walk's error.
///
/// Per RUN, like `KeyIndex`; shared by every focus of the run through
/// the environment's `accumulatorLookup`.
final class AccumulatorStore {

    /// §18.2.2 for the initial match selection: which accumulators may
    /// be asked about the initial tree.
    enum Applicable {
        case all
        case named(Set<String>)
    }

    /// The tables of one walk, filled as it goes — a class so that a
    /// rule's re-entrant read during the walk sees what is already there.
    final class Walk {
        var before: [ObjectIdentifier: XDMSequence] = [:]
        var after: [ObjectIdentifier: XDMSequence] = [:]
    }

    private enum Entry {
        case running(Walk)
        case done(Walk)
        case failed(Error)
    }

    private let lock = NSRecursiveLock()
    /// accumulator name → tree root identity → its entry.
    private var entries: [String: [ObjectIdentifier: Entry]] = [:]
    /// Trees whose applicable set is restricted (the initial match
    /// selection's), holding the root strongly so the identity stays
    /// meaningful for the run.
    private var restricted: [ObjectIdentifier: (root: any XDMNode, applicable: Applicable)] = [:]

    /// Record the initial tree's applicable set (XSLT 3.0 §18.2.2:
    /// "For a document containing nodes supplied in the initial match
    /// selection, the accumulators that are applicable are those
    /// determined by the xsl:mode declaration of the initial mode").
    /// Every other tree — doc(), a temporary tree — has every
    /// accumulator applicable and needs no entry.
    func noteInitialTree(_ root: any XDMNode, applicable: Applicable) {
        lock.lock(); defer { lock.unlock() }
        restricted[ObjectIdentifier(root)] = (root, applicable)
    }

    /// The value of accumulator NAME (expanded) at NODE, before or
    /// after its descendants. ENGINE runs the walk when the tree has
    /// not been walked for this accumulator yet.
    func value(of name: String, after: Bool, at node: any XDMNode,
               engine: Transformer) throws -> XDMSequence {
        let function = "fn:accumulator-\(after ? "after" : "before")"
        guard let declaration = engine.stylesheet.accumulators[name] else {
            throw XDMError(.XTDE3340, "\(function): no accumulator named \(name) is declared")
        }
        let root = node.root
        let rootID = ObjectIdentifier(root)
        lock.lock(); defer { lock.unlock() }
        if let entry = restricted[rootID], case .named(let names) = entry.applicable,
           !names.contains(name) {
            throw XDMError(ErrorCode("XTDE3362"),
                           "\(function): accumulator \(name) is not applicable to the tree "
                           + "containing the context item — the initial mode's xsl:mode "
                           + "declaration does not name it in use-accumulators")
        }
        let nodeID = ObjectIdentifier(node)
        func lookup(_ walk: Walk) throws -> XDMSequence {
            guard let value = (after ? walk.after : walk.before)[nodeID] else {
                // §18.2.3: attribute and namespace nodes are not visited.
                throw XDMError(.XTDE3350, "\(function): accumulator \(name) has no value at this node")
            }
            return value
        }
        switch entries[name]?[rootID] {
        case .done(let walk)?:
            return try lookup(walk)
        case .failed(let error)?:
            throw error
        case .running(let walk)?:
            // A rule of this accumulator reading the accumulator at a
            // node ALREADY labelled is answered; one not yet reached is
            // the cycle.
            guard let value = (after ? walk.after : walk.before)[nodeID] else {
                throw XDMError(.XTDE3400,
                               "\(function): accumulator \(name) depends on its own value")
            }
            return value
        case nil:
            let walk = Walk()
            entries[name, default: [:]][rootID] = .running(walk)
            do {
                try engine.runAccumulatorWalk(declaration, over: root, into: walk)
                entries[name, default: [:]][rootID] = .done(walk)
            } catch {
                entries[name, default: [:]][rootID] = .failed(error)
                throw error
            }
            return try lookup(walk)
        }
    }
}
