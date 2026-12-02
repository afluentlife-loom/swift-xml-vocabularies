import Foundation
import XDM
import XPath
import XQueryParser

// cl plan-0491 (decisions 790, 795, 796): the Selvedge slice of the XQuery
// Update Facility 3.0 — `replace value of node L with E' (XQUF 3.0 §5.3.2),
// evaluated to a pending update list (XQUF 3.0 §2.1) and applied to a live
// PieceDocument after the evaluation (XQUF 3.0 §2.5), all or nothing. cl
// plan-0516 (decision 846) adds copy modify and transform with (XQUF 3.0
// §5.6, §5.7): fresh copies, each modify clause's own list applied to them
// alone (below). Every other updating form is refused by its name before
// evaluation (the reader's `xquf-eval: FORM').
//
// THE DEVICE (decision 796) is UNTYPED ONLY: a document this port edits
// carries no type annotations, so upd:removeType (XQUF 3.0 §8.2.5) and
// upd:setToUntyped (XQUF 3.0 §8.2.6), which XQUF 3.0 §8.1.9 and §8.1.10 ask
// after each edit, change nothing — every element is already xs:untyped and
// every attribute xs:untypedAtomic; and an attribute is an ID by its NAME
// alone (xml:id, XDM 3.1's `always true for attributes named xml:id'),
// never by a schema or a DTD, before an edit and after it.
//
// REVALIDATION (cl plan-0520, decision 861; Rust's apply_in_mode, cl
// plan-0500 decision 813): a list is made in its module's revalidation mode
// (XQUF 3.0 §3.1; XQueryStaticContext.revalidation, skip unless the host
// states another). A strict or lax list is accepted when the host hands its
// mode and applied as a skip list is; the port does NOT revalidate. Its apply
// hands back the roots holding a node upd:removeType was applied to — `The
// topmost ancestor of $N is marked for revalidation' (XQUF 3.0 §8.2.5) — owed
// upd:revalidate in that mode (XQUF 3.0 §8.2.4) by the host, which has CL do
// it (cl plan-0522). The export carries no schemas.
//
// THE DEVICE has no channel to CL (cl plan-0529, decision 865; Rust's
// device doors alike): `apply(handed:)' holds a strict or lax list NOT
// RECEIVED, refused by name before any edit (UpdateOwedNotReceived), until
// the scene runtime's sync carries the handover and CL's answer. A copy
// modify's list is the evaluation's own, not received: it applies through
// `applyNotRevalidated(handed:)', refused by name when it owes revalidation.

/// One update primitive of the slice (XQUF 3.0 §8.1).
public struct UpdatePrimitive {
    public enum Kind: String, Sendable {
        /// upd:replaceValue (XQUF 3.0 §8.1.9): an attribute's, text's,
        /// comment's or processing instruction's value.
        case replaceValue
        /// upd:replaceElementContent (XQUF 3.0 §8.1.10): an element's
        /// children replaced by one text node, or by none.
        case replaceElementContent
    }

    public let kind: Kind
    public let target: any XDMNode
    /// replaceValue: the new string value. replaceElementContent: the text
    /// node's content, nil for no text node.
    public let string: String?
    /// The primitive's place in evaluation order.
    public let order: Int
}

/// What a replace value of node expression refuses at apply because the
/// port cannot honour it: the target is in no live document (a node the
/// query constructed, or a read-only tree the host passed).
public struct UpdateTargetNotLive: Error, CustomStringConvertible {
    public let kind: UpdatePrimitive.Kind
    public var description: String {
        "xquf-target-not-live: the target of \(kind.rawValue) is in no PieceDocument "
            + "(make the document live with PieceDocument.editable before the query reads it)"
    }
}

/// What `apply(handed:)` refuses before any edit: a list whose own
/// revalidation mode is not the one the host handed, or is none of XQUF 3.0
/// §3.1's three (Rust's PulError::Revalidation).
public struct UpdateRevalidationMode: Error, CustomStringConvertible {
    public let mode: String
    public let handed: String
    public var description: String { "xquf-revalidation: \(mode), handed \(handed)" }
}

/// What `apply(handed:)` refuses on the device before any edit, whatever it
/// is handed: a strict or lax list, whose revalidation (XQUF 3.0 §8.2.4)
/// only CL can do, and the device has no channel to CL (cl plan-0529,
/// decision 865; Rust's PulError::NotReceived, `xquf-owed-unreceived').
public struct UpdateOwedNotReceived: Error, CustomStringConvertible {
    public let mode: String
    public var description: String {
        "xquf-owed-unreceived: a \(mode) list owes revalidation (XQUF 3.0 §8.2.4), and the device has no channel to CL"
    }
}

/// What `apply(handed:)` hands back once a list has applied.
public struct AppliedUpdates {
    /// The mode the list was applied in.
    public let mode: String
    /// The roots, in the order the list's primitives meet them, holding a
    /// node upd:removeType was applied to (XQUF 3.0 §8.2.5): owed
    /// upd:revalidate in MODE (XQUF 3.0 §8.2.4), which this port does not
    /// do. Empty under skip, which `performs no action' — and so always
    /// empty from the device's `apply(handed:)', which receives no other
    /// mode (cl plan-0529).
    public let owed: [any XDMNode]
}

/// A pending update list (XQUF 3.0 §2.1): the primitives an evaluation
/// built, in evaluation order. Nothing is edited until `apply()`. Unchecked
/// Sendable: it is built by the one evaluation that holds it (a task-local
/// for that extent), then handed to the host, never shared while built.
public final class PendingUpdateList: @unchecked Sendable {
    /// XQUF 3.0 §3.1's revalidation modes.
    public static let modes = ["skip", "strict", "lax"]

    public private(set) var primitives: [UpdatePrimitive] = []
    public private(set) var isApplied = false
    /// The revalidation mode the list was made in (cl plan-0520).
    public let revalidation: String

    public init(revalidation: String = "skip") {
        self.revalidation = revalidation
    }

    public var isEmpty: Bool { primitives.isEmpty }

    /// The roots upd:removeType marks for revalidation, in the order the
    /// primitives meet them: XQUF 3.0 §8.1.9, `If $target is an attribute
    /// node … upd:removeType($target) is invoked … If $target is a text node
    /// that has a parent, upd:removeType(parent($target)) is invoked'; XQUF
    /// 3.0 §8.1.10, `upd:removeType($target) is invoked' — a comment's or a
    /// processing instruction's new value marks nothing.
    var marked: [any XDMNode] {
        var roots: [any XDMNode] = []
        for p in primitives {
            let marks = p.kind == .replaceElementContent || p.target.nodeKind == .attribute
                || (p.target.nodeKind == .text && p.target.parent != nil)
            let root = p.target.root
            if marks, !roots.contains(where: { $0.isSameNode(as: root) }) { roots.append(root) }
        }
        return roots
    }

    func add(_ kind: UpdatePrimitive.Kind, _ target: any XDMNode, _ string: String?) {
        primitives.append(UpdatePrimitive(kind: kind, target: target, string: string, order: primitives.count))
    }

    /// The primitives after the first COUNT are dropped: a try clause's,
    /// when its catch clause is taken (XQUF 3.0 §7.5).
    func truncate(to count: Int) {
        if primitives.count > count { primitives.removeLast(primitives.count - count) }
    }

    /// A node's identity, for upd:compatibilityCheck.
    static func identity(_ node: any XDMNode) -> String {
        if let piece = node as? PieceNode { return "\(ObjectIdentifier(piece.document)):\(piece.index)" }
        return "\(ObjectIdentifier(node as AnyObject))"
    }

    /// XQUF 3.0 §8.2.1 upd:compatibilityCheck, as it applies to the slice's
    /// two kinds: `Two or more upd:replaceValue primitives in $pul have the
    /// same target node [err:XUDY0017]. Two or more upd:replaceElementContent
    /// primitives in $pul have the same target node [err:XUDY0017].'
    public func compatibilityCheck() throws {
        try compatibilityCheck(from: 0)
    }

    /// The check over the primitives from the START'th on: a try clause's
    /// own (XQUF 3.0 §7.5, cl plan-0516).
    func compatibilityCheck(from start: Int) throws {
        var seen: Set<String> = []
        for p in primitives.dropFirst(start) {
            let key = p.kind.rawValue + "|" + Self.identity(p.target)
            if !seen.insert(key).inserted {
                throw XDMError(.XUDY0017, "a node is the target of more than one \(p.kind == .replaceValue ? "replace value of" : "replace value of (element content)") expression")
            }
        }
    }

    /// Apply the list (XQUF 3.0 §8.2.3 upd:applyUpdates), ALL OR NOTHING.
    /// Before any edit: XUDY0017 (compatibilityCheck), and every target in
    /// a live PieceDocument (UpdateTargetNotLive). Then each affected
    /// document is copied by a PieceBuilder, the replaceValue primitives
    /// applied in order (setContent: an empty text node deleted), then the
    /// replaceElementContent ones (replaceChildren: XQUF 3.0 §8.2.3's later
    /// group, so an element's own replacement decides its children), adjacent
    /// text merged by the edits themselves. If any edit is refused — a live
    /// read borrow (an evaluation in progress), a handle a rebuild retired —
    /// every document already edited is restored from its copy and the
    /// refusal rethrown. A list is applied once. The list is applied handed
    /// skip: a strict or lax list is refused (`apply(handed:)').
    public func apply() throws {
        try apply(handed: "skip")
    }

    /// `apply()' HANDED MODE, the host's statement of the mode the list was
    /// made in (cl plan-0520, decision 861). On the device (cl plan-0529,
    /// decision 865) a strict or lax list is NOT RECEIVED, whatever is
    /// handed (UpdateOwedNotReceived); a skip list handed another mode, or a
    /// mode none of the three, is refused (UpdateRevalidationMode). Each
    /// before any edit.
    @discardableResult
    public func apply(handed mode: String) throws -> AppliedUpdates {
        if revalidation != "skip", Self.modes.contains(revalidation) {
            throw UpdateOwedNotReceived(mode: revalidation)
        }
        return try applyNotRevalidated(handed: mode)
    }

    /// The edit itself, HANDED MODE: a list whose own mode is not MODE, or
    /// is none of the three, is refused before any edit
    /// (UpdateRevalidationMode). A strict or lax list applies as a skip list
    /// does, NOT revalidated: AppliedUpdates.owed names what is owed. A copy
    /// modify's door (its list is the evaluation's own, not received).
    @discardableResult
    func applyNotRevalidated(handed mode: String) throws -> AppliedUpdates {
        guard !isApplied else { throw XQueryNotSupported("a pending update list applied twice") }
        guard Self.modes.contains(revalidation), revalidation == mode else {
            throw UpdateRevalidationMode(mode: revalidation, handed: mode)
        }
        let owed = mode == "skip" ? [] : marked
        try compatibilityCheck()
        var targets: [(UpdatePrimitive, PieceNode)] = []
        for p in primitives {
            guard let piece = p.target as? PieceNode else { throw UpdateTargetNotLive(kind: p.kind) }
            targets.append((p, piece))
        }
        // the rollback: each affected document copied before the first edit
        var copies: [(PieceDocument, PieceBuilder)] = []
        for (_, piece) in targets where !copies.contains(where: { $0.0 === piece.document }) {
            let copy = PieceBuilder()
            for child in piece.document.root.children { copy.appendCopy(of: child) }
            copies.append((piece.document, copy))
        }
        var touched: [PieceDocument] = []
        do {
            for (p, piece) in targets where p.kind == .replaceValue {
                _ = try piece.setContent(p.string ?? "")
                touched.append(piece.document)
            }
            for (p, piece) in targets where p.kind == .replaceElementContent {
                let text: [any XDMNode] = p.string.map { [TreeNode(kind: .text, content: $0)] } ?? []
                try piece.replaceChildren(with: text)
                touched.append(piece.document)
            }
        } catch {
            // an edit is refused before it moves anything (the borrow and
            // stale-handle checks come first), so the documents to restore
            // are those an earlier edit changed
            for (document, copy) in copies where touched.contains(where: { $0 === document }) {
                _ = try? document.root.replaceChildren(with: copy.rootNode.children)
            }
            throw error
        }
        isApplied = true
        return AppliedUpdates(mode: mode, owed: owed)
    }
}

/// The list an updating evaluation is building, for the extent of that
/// evaluation (a task-local, as ReadExtent's borrows are).
enum PendingUpdates {
    @TaskLocal static var current: PendingUpdateList?
}

/// XQUF 3.0 §5.3.2 Replacing the Value of a Node: `The expression following
/// the keyword with is evaluated as though it were the content expression
/// of a text node constructor' — then the target, as the CL engine's
/// EVAL-XQUF-REPLACE-VALUE orders them.
final class ReplaceValueExpression: XPathExtensionExpression {
    let target: XPathIR
    let replacement: XPathIR

    init(target: XPathIR, replacement: XPathIR) {
        self.target = target
        self.replacement = replacement
    }

    var name: String { "xquf-replace-value" }
    var children: [XPathIR] { [target, replacement] }
    var freeVariables: Set<String> { target.freeVariables.union(replacement.freeVariables) }

    func evaluate(_ env: XPathEnvironment) throws -> XDMSequence {
        guard let list = PendingUpdates.current else {
            throw XQueryNotSupported("an updating expression evaluated outside an updating evaluation (XQueryModule.evaluateUpdating)")
        }
        let text = try TextConstructor(kind: .text, content: replacement).evaluate(env).first?.stringValue
        let value = try XPathEvaluator.eval(target, env)
        if value.isEmpty {
            throw XDMError(.XUDY0027, "the target of a replace expression is the empty sequence")
        }
        guard value.count == 1, case .node(let node) = value[0],
              [.element, .attribute, .text, .comment, .processingInstruction].contains(node.nodeKind) else {
            throw XDMError(.XUTY0008, "the target of a replace expression is not a single element, attribute, text, comment or processing-instruction node")
        }
        if node.nodeKind == .element {
            list.add(.replaceElementContent, node, text)
            return []
        }
        let string = text ?? ""
        // `If $target is a comment node, and $string contains two adjacent
        // hyphens or ends with a hyphen, a dynamic error is raised
        // [err:XQDY0072]. If $target is a processing instruction node, and
        // $string contains the substring "?>", a dynamic error is raised
        // [err:XQDY0026].'
        if node.nodeKind == .comment, string.contains("--") || string.hasSuffix("-") {
            throw XDMError(.XQDY0072, "a comment's new value holds `--' or ends with `-'")
        }
        if node.nodeKind == .processingInstruction, string.contains("?>") {
            throw XDMError(.XQDY0026, "a processing instruction's new value holds `?>'")
        }
        list.add(.replaceValue, node, string)
        return []
    }
}

/// THE TWO-CALL API (decision 795): an updating query compiled once, its
/// values bound as EXTERNAL VARIABLES — never interpolated into its text —
/// evaluated to a PendingUpdateList (no node touched), then applied.
///
///     let update = try XQueryUpdate.replacingValue(at: "item/@price")
///     try update.replaceValue(in: liveDocument, with: userText).apply()
///
/// The document is the host's live PieceDocument (PieceDocument.editable);
/// the evaluation reads it inside a read extent, so no edit can move it
/// while the query runs, and `apply()' edits it after, all or nothing.
/// Untyped only (decision 796): see the file's header.
public final class XQueryUpdate {
    public let module: XQueryModule
    /// The external variables the host binds, by name (no `$').
    public let externalVariables: Set<String>

    /// TEXT compiled with EXTERNAL VARIABLES declared by the host (a
    /// variable the text reads and neither declares nor finds here is
    /// XPST0008). Its syntax and static errors are thrown here.
    public init(_ text: String, externalVariables: Set<String> = [],
                context: XQueryStaticContext = XQueryStaticContext()) throws {
        var context = context
        context.variables.formUnion(externalVariables)
        let compiled: Result<XQueryModule, Error> = XQueryReader.onParserStack {
            Result { try XQueryModule.compile(text, context) }
        }
        module = try compiled.get()
        self.externalVariables = externalVariables
    }

    /// `replace value of node (LOCATION) with $value' compiled once:
    /// LOCATION is the host's own path expression (a binding's location,
    /// never data), and the value is ALWAYS the external variable $value
    /// (decision 795; cl plan-0477 F5's caution).
    public static func replacingValue(at location: String,
                                      context: XQueryStaticContext = XQueryStaticContext()) throws -> XQueryUpdate {
        try XQueryUpdate("replace value of node (\(location)) with $value",
                         externalVariables: ["value"], context: context)
    }

    /// The query evaluated with CONTEXT ITEM and the external VARIABLES
    /// (each one the host declared; another is refused): its pending
    /// update list, nothing edited.
    public func evaluate(contextItem: (any XDMNode)? = nil, variables: [String: XDMSequence] = [:],
                         environment: XPathEnvironment = XPathEnvironment()) throws -> PendingUpdateList {
        var env = environment
        for (name, value) in variables {
            guard externalVariables.contains(name) else {
                throw XQueryNotSupported("the variable $\(name) is not one of the query's external variables")
            }
            env.variables[name] = value
        }
        if let contextItem {
            env.contextItem = .node(contextItem)
            env.contextPosition = 1
            env.contextSize = 1
        }
        if env.nodeArena == nil { env.nodeArena = NodeArena() }
        let module = self.module
        let run: Result<PendingUpdateList, Error> = XQueryReader.onParserStack { [env] in
            Result { try module.evaluateUpdating(env).updates }
        }
        return try run.get()
    }

    /// For `replacingValue(at:)': the list that replaces the value at the
    /// location, read from DOCUMENT (the context item), with VALUE.
    public func replaceValue(in document: any XDMNode, with value: String) throws -> PendingUpdateList {
        try evaluate(contextItem: document, variables: ["value": [.atomic(.string(value))]])
    }
}

// MARK: - Copy modify and transform with (cl plan-0516, decision 846)

/// What a host or a harness may watch: each copy modify's list as its
/// modify clause built it, with the copies it is applied to, before the
/// apply; the closure returned is called after it, with the error the apply
/// raised (nil when none). The XQuery harness records these as the CL
/// export records a copy modify's list (cl plan-0443: its bases the copies,
/// their `source' none).
public enum CopyModifyObserver {
    @TaskLocal public static var willApply: (@Sendable (PendingUpdateList, [any XDMNode]) -> @Sendable (Error?) -> Void)?
}

/// XQUF 3.0 §5.6 Step 1, a copy clause's copy: `The result of evaluating
/// the source expression must be a single node [err:XUTY0013]. Let $node be
/// this single node. A new copy is made of $node and all nodes that have
/// $node as an ancestor' — a FRESH PieceDocument (PieceDocument.freshCopy),
/// so the modify clause's list can be applied to it, the copy parentless and
/// of new identity, its namespaces as the module's copy-namespaces mode
/// says (CL's COPY-FOR-MODIFY). A namespace node is copied as the namespace
/// constructor makes one.
final class CopyExpression: XPathExtensionExpression {
    let source: XPathIR
    let preservingNamespaces: Bool

    init(source: XPathIR, preservingNamespaces: Bool) {
        self.source = source
        self.preservingNamespaces = preservingNamespaces
    }

    var name: String { "xquf-copy" }
    var children: [XPathIR] { [source] }
    var freeVariables: Set<String> { source.freeVariables }

    func evaluate(_ env: XPathEnvironment) throws -> XDMSequence {
        let value = try XPathEvaluator.eval(source, env)
        guard value.count == 1, case .node(let node) = value[0] else {
            throw XDMError(.XUTY0013, "a copy clause's source is not a single node")
        }
        if node.nodeKind == .namespace {
            return [.node(NamespaceAxis.parentless(prefix: node.nodeName?.localName ?? "", uri: node.stringValue))]
        }
        guard let copy = PieceDocument.freshCopy(of: node, preservingNamespaces: preservingNamespaces) else {
            return [.node(TreeNode(kind: .text, content: node.stringValue))]
        }
        return [.node(copy)]
    }
}

/// XQUF 3.0 §5.6 Steps 2 and 3, a copy modify's modify and return clauses
/// (CL's EVAL-XQUF-MODIFY): `The expression in the modify clause is
/// evaluated, resulting in a pending update list … If the target node of
/// any update primitive in $pul is a node that was not newly created in Step
/// 1, a dynamic error is raised [err:XUDY0014]' — then the list is applied
/// (plan-0491's apply: XUDY0017 before any edit, XQUF 3.0 §8.2.3's order) to
/// the copies, through the carve-out for documents born inside the read
/// extent (withEditsToFreshCopies), and `During evaluation of the return
/// clause, changes applied to copied nodes by the preceding step are
/// visible.' The modify clause's list is its own: none of its primitives
/// joins the enclosing evaluation's. XUDY0037 (a upd:put in the list) has
/// no door here: fn:put is refused by name (xquf-put-ungranted). cl
/// plan-0520: the list is made in the module's revalidation mode; a strict
/// or lax list owing revalidation is refused by name before its apply, as the
/// return clause would read the copies unrevalidated and no host stands
/// between to have them revalidated.
final class ModifyExpression: XPathExtensionExpression {
    let copies: [XPathIR]
    let modify: XPathIR
    let result: XPathIR
    let revalidation: String

    init(copies: [XPathIR], modify: XPathIR, result: XPathIR, revalidation: String = "skip") {
        self.copies = copies
        self.modify = modify
        self.result = result
        self.revalidation = revalidation
    }

    var name: String { "xquf-modify" }
    var children: [XPathIR] { copies + [modify, result] }
    var freeVariables: Set<String> {
        children.reduce(into: Set<String>()) { $0.formUnion($1.freeVariables) }
    }

    func evaluate(_ env: XPathEnvironment) throws -> XDMSequence {
        var roots: [any XDMNode] = []
        for c in copies {
            for item in try XPathEvaluator.eval(c, env) { if case .node(let n) = item { roots.append(n) } }
        }
        let list = PendingUpdateList(revalidation: revalidation)
        _ = try PendingUpdates.$current.withValue(list) { try XPathEvaluator.eval(modify, env) }
        for p in list.primitives where !roots.contains(where: { $0.isSameNode(as: p.target.root) }) {
            throw XDMError(.XUDY0014, "the modify clause updates a node the copy clause did not create")
        }
        if revalidation != "skip", !list.marked.isEmpty {
            throw XQueryNotSupported("xquf-revalidation: a copy modify's list in \(revalidation) mode owes its copies revalidation (XQUF 3.0 §5.6, §8.2.4), which this port does not do")
        }
        if !list.isEmpty {
            var documents: [PieceDocument] = []
            for case let piece as PieceNode in roots where !documents.contains(where: { $0 === piece.document }) {
                documents.append(piece.document)
            }
            let after = CopyModifyObserver.willApply?(list, roots)
            do {
                _ = try withEditsToFreshCopies(documents) { try list.applyNotRevalidated(handed: revalidation) }
            } catch {
                after?(error)
                throw error
            }
            after?(nil)
        }
        return try XPathEvaluator.eval(result, env)
    }
}

/// Transform with's `$v!(U)' (XQUF 3.0 §5.7, CL's EVAL-XQUF-FOCUS): U
/// evaluated with the copy $v as its focus — context item, position 1,
/// size 1.
final class FocusExpression: XPathExtensionExpression {
    let copy: XPathIR
    let modify: XPathIR

    init(copy: XPathIR, modify: XPathIR) {
        self.copy = copy
        self.modify = modify
    }

    var name: String { "xquf-focus" }
    var children: [XPathIR] { [copy, modify] }
    var freeVariables: Set<String> { copy.freeVariables.union(modify.freeVariables) }

    func evaluate(_ env: XPathEnvironment) throws -> XDMSequence {
        var scope = env
        scope.contextItem = try XPathEvaluator.eval(copy, env).first
        scope.contextPosition = 1
        scope.contextSize = 1
        return try XPathEvaluator.eval(modify, scope)
    }
}
