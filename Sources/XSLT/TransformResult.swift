import Foundation
import XDM

/// Everything one transform produced: the principal result, and any
/// secondary result documents `xsl:result-document` built (XSLT 3.0 §25).
///
/// A struct returned by `resultDocuments(from:)` rather than a change
/// to `run(on:)`, because most transforms have exactly one result and
/// should not have to unwrap a collection to reach it. `run` still
/// returns the principal tree and DISCARDS the secondaries — which is
/// honest only because asking for them is one call away and named.
public struct TransformResult {
    /// The result tree, as `run(on:)` would return it.
    public let principal: TreeNode

    /// The principal result's serialization parameters: the unnamed
    /// output definition's, or — when an xsl:result-document wrote the
    /// principal result (no href) — that instruction's (XSLT 3.0 §25.1).
    public let serialization: SerializationParameters

    /// Secondary documents in the order they were STARTED, each with
    /// the href its `xsl:result-document` named.
    ///
    /// An array, not a dictionary: two result-documents may legally
    /// name the same href (an error the spec catches elsewhere), and a
    /// dictionary would silently keep one of them. The order is the
    /// order they began, which is what a caller writing them out
    /// wants.
    public let secondary: [Secondary]

    public struct Secondary {
        public let href: String
        /// `any XDMNode` since piece mode: a secondary document is
        /// whatever the run's sink builds.
        public let document: any XDMNode
        /// `method` as written on the instruction, when it was.
        public let method: String?
        /// Its serialization parameters: its `format`'s output definition
        /// overridden by the instruction's own attributes (§25.1).
        public let serialization: SerializationParameters
        /// Whether this is the principal result: its URI is the base
        /// output URI (no href, or href="").
        let isPrincipal: Bool
    }

    /// The first secondary document with this href.
    public subscript(href: String) -> (any XDMNode)? {
        secondary.first { $0.href == href }?.document
    }
}

/// Where secondary results accumulate during a run.
///
/// A class because the transformer is a struct copied at every
/// `var scope = focus`, and a value would collect its documents into a
/// copy that the caller never sees — which is precisely what happened
/// to the first draft.
final class ResultCollector {
    private(set) var documents: [TransformResult.Secondary] = []

    /// Every output URI written this run, for XTDE1490.
    private var written: Set<String> = []

    /// Forget the previous run's documents: a Transformer value may run
    /// more than once, and its collector is shared by every copy.
    func reset() {
        documents = []
        written = []
    }

    /// Reserve a slot NOW and fill it later: the order is the order
    /// documents were STARTED, and a nested result-document would
    /// otherwise finish first and appear first.
    ///
    /// XSLT 3.0 §25.1: "[ERR XTDE1490] It is a dynamic error for a
    /// transformation to generate two or more final result trees with the
    /// same URI." URI is the output URI, resolved against the base output
    /// URI where there is one, else as written.
    func reserve(href: String, uri: String, isPrincipal: Bool, method: String?,
                 serialization: SerializationParameters) throws -> Int {
        guard written.insert(uri).inserted else {
            throw XDMError(ErrorCode("XTDE1490"), isPrincipal
                ? "two xsl:result-document instructions write the principal result (no href)"
                : "two final result trees have the URI \(uri)")
        }
        documents.append(.init(href: href,
                               document: TreeNode(kind: .document),
                               method: method, serialization: serialization,
                               isPrincipal: isPrincipal))
        return documents.count - 1
    }

    func complete(_ slot: Int, with document: any XDMNode) {
        let existing = documents[slot]
        documents[slot] = .init(href: existing.href, document: document,
                                method: existing.method,
                                serialization: existing.serialization,
                                isPrincipal: existing.isPrincipal)
    }

    /// The result-document that wrote the principal result, if one did.
    var principal: TransformResult.Secondary? { documents.first { $0.isPrincipal } }

    /// The secondary results proper.
    var secondaries: [TransformResult.Secondary] { documents.filter { !$0.isPrincipal } }
}
