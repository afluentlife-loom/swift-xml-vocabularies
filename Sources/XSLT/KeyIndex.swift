import Foundation
import XDM
import XPath

/// The `xsl:key` indexes, built on first use and kept for the run.
///
/// A CLASS, deliberately, in a package that is otherwise values: the
/// cache must be shared by every focus in a transform, and a struct
/// would be copied at the first `var scope = focus` and rebuilt at
/// every lookup. Building it per lookup is not merely slow — it is
/// the thing a key exists to avoid.
///
/// Indexes are per (key name, document). Two documents in one
/// transform have separate indexes because `fn:key` searches one
/// document, and a node from the other must not be found.
///
/// The technique: spec:doc-swift-template-rules#key-index (implements) “A key is a table made at its first use”.
final class KeyIndex {
    private let keys: [Stylesheet.Key]
    /// Indexes and flattenings, each holding its document by STRONG
    /// REFERENCE — see `Pattern.PatternMemo` for why an address alone
    /// is not an identity.
    private var built: [(name: String, root: any XDMNode, table: [String: [any XDMNode]])] = []
    private var documentOrder: [(root: any XDMNode, nodes: [any XDMNode])] = []

    /// The run's pattern memo, so a key's `match` pattern is memoised
    /// on the same table (and the same lifetime) as everything else in
    /// the transform. Held, not created here, because there is one per
    /// RUN and this class is one of its users, not its owner.
    private let patternMemo: Pattern.PatternMemo

    /// Runs a key's sequence constructor at a node (a key with content,
    /// not `use`): instructions need the transformer, which installs this.
    var evaluateBody: (([Instruction], any XDMNode) throws -> XDMSequence)?

    init(keys: [Stylesheet.Key], patternMemo: Pattern.PatternMemo) {
        self.keys = keys
        self.patternMemo = patternMemo
    }

    /// A document flattened into document order, once per document.
    ///
    /// `xsl:number level="any"` counts every preceding match, so it
    /// needs the whole document — and rebuilding that list per node
    /// made the instruction quadratic. Measured on the W3C corpus:
    /// the suite went from 8 seconds to 72 and back.
    ///
    /// Lives here because this is already the run's shared cache; a
    /// second one would be a second lifetime to reason about.
    func flattened(_ root: any XDMNode) -> [any XDMNode] {
        if let existing = documentOrder.first(where: { $0.root.isSameNode(as: root) }) {
            return existing.nodes
        }
        var out: [any XDMNode] = []
        func walk(_ node: any XDMNode) {
            out.append(node)
            for child in node.children { walk(child) }
        }
        walk(root)
        documentOrder.append((root, out))
        return out
    }

    /// Nodes in NODE's document whose key NAME has any of VALUES.
    func lookup(_ name: String, _ values: [AtomicValue],
                from node: any XDMNode, _ env: XPathEnvironment) throws -> [any XDMNode] {
        guard keys.contains(where: { $0.name == name }) else {
            throw XDMError(.XTDE1260, "no xsl:key named \(name)")
        }
        var root: any XDMNode = node
        while let parent = root.parent { root = parent }
        let index = try index(name, root: root, env)

        var found: [any XDMNode] = []
        for value in values {
            // Bucketed by STRING and then compared properly: the string
            // is a hash, not the equality. Two keys with the same
            // string form but different types land in one bucket and
            // are separated by the comparison, which is the same
            // "same key" relation grouping uses.
            let collation = collation(of: name)
            for candidate in index[Self.bucket(value, collation)] ?? [] {
                let candidateKeys = try keyValues(of: candidate, name: name, env)
                let matches = candidateKeys.contains {
                    FunctionLibrary.itemsEqual($0, value, collation)
                }
                if matches, !found.contains(where: { $0.isSameNode(as: candidate) }) {
                    found.append(candidate)
                }
            }
        }
        return found
    }

    private func index(_ name: String, root: any XDMNode,
                       _ env: XPathEnvironment) throws -> [String: [any XDMNode]] {
        if let existing = built.first(where: {
            $0.name == name && $0.root.isSameNode(as: root)
        }) { return existing.table }

        var table: [String: [any XDMNode]] = [:]
        let collation = collation(of: name)
        for node in Self.everyNode(from: root) {
            for key in keys where key.name == name {
                guard key.match.matches(node, env, memo: patternMemo) else { continue }
                for value in try keyValues(of: node, name: name, env) {
                    table[Self.bucket(value, collation), default: []].append(node)
                }
            }
        }
        built.append((name, root, table))
        return table
    }

    /// The key NAME's collation (its declarations share one, §20.2.1).
    private func collation(of name: String) -> Collation {
        keys.first { $0.name == name }?.collation ?? .codepoint
    }

    /// The bucket a key value hashes to: its lexical form, or — a string
    /// under a collation other than codepoint — its collation key, so
    /// values the collation calls equal share a bucket (collations-0105:
    /// "thou", "thOU" and "Thou" under html-ascii-case-insensitive).
    static func bucket(_ value: AtomicValue, _ collation: Collation) -> String {
        guard collation != .codepoint else { return value.lexicalForm }
        switch value {
        case .string(let s), .untypedAtomic(let s), .anyURI(let s): return collation.key(s)
        default: return value.lexicalForm
        }
    }

    /// A node's key values: `use` evaluated with that node as the
    /// context item, atomized. Recomputed rather than stored beside
    /// the index because the bucket comparison needs the ATOMS and the
    /// index needs a string — storing both would be two things to keep
    /// in step.
    private func keyValues(of node: any XDMNode, name: String,
                           _ env: XPathEnvironment) throws -> [AtomicValue] {
        var values: [AtomicValue] = []
        for key in keys where key.name == name {
            guard key.match.matches(node, env, memo: patternMemo) else { continue }
            var nodeEnv = env
            nodeEnv.contextItem = .node(node)
            nodeEnv.contextPosition = 1
            nodeEnv.contextSize = 1
            if let use = key.use {
                values.append(contentsOf: try XPathEvaluator.eval(use, nodeEnv).atomized())
            } else if let evaluateBody {
                values.append(contentsOf: try evaluateBody(key.body, node).atomized())
            }
        }
        return values
    }

    /// Every node of a tree, ATTRIBUTES INCLUDED — `xsl:key match="@id"`
    /// is ordinary, and a walk over children alone would index nothing
    /// and report an empty key rather than a missing one.
    private static func everyNode(from root: any XDMNode) -> [any XDMNode] {
        var out: [any XDMNode] = [root]
        out.append(contentsOf: root.attributes)
        for child in root.children {
            out.append(contentsOf: everyNode(from: child))
        }
        return out
    }
}

/// Documents `fn:doc` has already loaded in this run.
///
/// F&O 3.1 §14.6.1: two calls with the same URI must return the SAME node. A
/// second parse returns an equal document that `is` and `generate-id`
/// both say is a different one, so the cache is not an optimisation —
/// it is the semantics.
final class LoadedDocuments {
    private var byURI: [String: any XDMNode] = [:]

    /// The absolute URIs this run's xsl:result-document wrote. XSLT 3.0
    /// §25.1: "[ERR XTDE1500] It is a dynamic error for a stylesheet to
    /// write to an external resource and read from the same resource
    /// during a single transformation, if the same absolute URI is used to
    /// access the resource in both cases." Both orders meet here: a read
    /// of a written URI below, a write of a read one in `noteWritten`.
    private var written: Set<String> = []

    func resetWritten() { written = [] }

    /// The run's own source under its document URI, so fn:doc of that URI
    /// is the source itself (F&O 3.1 §14.6.1: "two calls on this function
    /// return the same document node if the same URI Reference ... is
    /// supplied"; accessor-008: doc(document-uri(/)) is /).
    func seed(_ uri: String, _ document: any XDMNode) {
        if byURI[uri] == nil { byURI[uri] = document }
    }

    func noteWritten(_ uri: String) throws {
        guard URIReference.hasScheme(uri) else { return }
        guard byURI[uri] == nil else {
            throw XDMError(ErrorCode("XTDE1500"),
                           "xsl:result-document writes \(uri), which this transformation read")
        }
        written.insert(uri)
    }

    /// PREPARE is the preprocessing XSLT 3.0 §4.4 applies to "any document
    /// containing a node that is returned by the functions document, doc, or
    /// collection" — whitespace stripping — done once, before the document
    /// is cached, so every call with the URI sees the same stripped tree.
    func document(at uri: String,
                  load: (String) throws -> String,
                  prepare: (TreeNode) -> any XDMNode = { $0 }) throws -> (any XDMNode)? {
        guard !written.contains(uri) else {
            throw XDMError(ErrorCode("XTDE1500"),
                           "\(uri) is read after this transformation wrote it")
        }
        if let existing = byURI[uri] { return existing }
        let loaded = try XMLLoader.load(string: try load(uri))
        loaded.documentURI = uri
        let document = prepare(loaded)
        byURI[uri] = document
        return document
    }
}
