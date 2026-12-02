import XDM
import XPath

/// Conditional content construction, XSLT 3.0 §8.4 — THE ONE OWNER of
/// its two item judgments and of how a sequence constructor holding
/// xsl:on-empty / xsl:on-non-empty is read and run.
///
/// The judgments are two, and they differ on purpose:
/// - `isVacuous` (§8.4.2, the definition of "vacuous") decides whether
///   xsl:on-empty / xsl:on-non-empty trigger. An EMPTY ELEMENT is not
///   vacuous: `<a/>` is content.
/// - `isDeemedEmpty` (§8.4.1, `deemed-empty`) is what xsl:where-populated
///   drops. An empty element IS deemed empty, as are a zero-length
///   attribute and an empty map.
///
/// The evaluation is §8.4.4's in effect, not in mechanism: each ordinary
/// sibling is evaluated to a SEQUENCE of its own (a `ResultBuilder.sequence`),
/// and the constructor's result is appended to the destination once the
/// siblings are known — through `Transformer.append`, the door every item
/// takes into content (§5.7.1). Only a constructor that contains one of the
/// two instructions pays for the buffering.
enum ConditionalContent {

    // MARK: - The judgments

    /// §8.4.2: "An item is vacuous if it is one of the following: a
    /// zero-length text node; a document node with no children; an atomic
    /// value which, on casting to xs:string, produces a zero-length string;
    /// or (when XPath 3.1 is supported) an array which on flattening using
    /// the array:flatten function produces either an empty sequence or a
    /// sequence consisting entirely of vacuous items."
    static func isVacuous(_ item: Item) -> Bool {
        switch item {
        case .node(let node):
            switch node.nodeKind {
            case .text: return node.stringValue.isEmpty
            case .document: return node.children.isEmpty
            case .element, .attribute, .namespace, .comment, .processingInstruction:
                return false
            }
        case .atomic: return item.stringValue.isEmpty
        case .array(let array): return array.flattened().allSatisfy(isVacuous)
        // a JNode is none of §8.4.2's kinds (XSLT 3.0 holds none, plan-0053)
        case .map, .function, .jnode: return false
        }
    }

    /// §8.4.1, `deemed-empty($item)`: "A document or element node that has
    /// no children ... A node, other than a document or element node, whose
    /// string value is zero-length ... An atomic value such that the result
    /// of casting the atomic value to a string is zero-length ... A map
    /// whose size (number of key/value pairs) is zero ... An array where
    /// the result of flattening the array using the array:flatten function
    /// is either an empty sequence, or a sequence in which every item is
    /// deemed empty (applying these rules recursively)." A function item is
    /// none of these.
    static func isDeemedEmpty(_ item: Item) -> Bool {
        switch item {
        case .node(let node):
            switch node.nodeKind {
            case .document, .element: return node.children.isEmpty
            case .text, .attribute, .namespace, .comment, .processingInstruction:
                return node.stringValue.isEmpty
            }
        case .atomic: return item.stringValue.isEmpty
        case .map(let map): return map.count == 0
        case .array(let array): return array.flattened().allSatisfy(isDeemedEmpty)
        // a JNode is none of §8.4.1's kinds (XSLT 3.0 holds none, plan-0053)
        case .function, .jnode: return false
        }
    }

    // MARK: - Compiling

    /// A compiled sequence constructor BODY, as its container receives
    /// it: unchanged unless it holds xsl:on-empty or xsl:on-non-empty, and
    /// then the one `.conditionalContent` instruction. The two door rules
    /// of §8.4.2 are checked here: "It must be the only xsl:on-empty
    /// instruction in the sequence constructor, and It must not be followed
    /// in the sequence constructor by any other instruction, other than
    /// xsl:fallback, or by a significant text node ..., or by a literal
    /// result element" — XTSE0010, the code a content-model violation
    /// takes. xsl:fallback, xsl:catch and the like are read by the parent
    /// and never reach BODY, so they may follow.
    static func wrap(_ body: [Instruction]) throws -> [Instruction] {
        var conditional = false
        var sawOnEmpty = false
        for instruction in body {
            if sawOnEmpty {
                throw XSLTError.staticError(.XTSE0010,
                    "xsl:on-empty must be the last instruction of its sequence constructor")
            }
            switch instruction {
            case .onEmpty: sawOnEmpty = true; conditional = true
            case .onNonEmpty: conditional = true
            default: continue
            }
        }
        return conditional ? [.conditionalContent(body: body)] : body
    }
}

extension Transformer {

    /// `.conditionalContent`: §8.4.2 and §8.4.3 over BODY.
    ///
    /// "An xsl:on-empty instruction is triggered only if every preceding
    /// sibling instruction, text node, and literal result element in the
    /// same sequence constructor returns either an empty sequence, or a
    /// sequence consisting entirely of vacuous items. If an xsl:on-empty
    /// instruction is triggered, then the result of the containing sequence
    /// constructor is the result of the xsl:on-empty instruction." And "An
    /// xsl:on-non-empty instruction is evaluated only if there is at least
    /// one sibling node ..., excluding xsl:on-empty and xsl:on-non-empty
    /// instructions, whose evaluation yields a sequence containing an item
    /// that is not vacuous. If this condition applies, then all
    /// xsl:on-non-empty instructions in the containing sequence constructor
    /// are evaluated, and their results are included ... in their proper
    /// positions."
    ///
    /// The conditional instructions run AFTER every ordinary one, in the
    /// scope they were written in; neither reads output, so only an
    /// xsl:message's order could tell.
    func runConditionalContent(_ body: [Instruction], _ focus: Focus,
                               _ output: inout ResultBuilder) throws {
        enum Slot {
            case items(XDMSequence)
            case onNonEmpty([Instruction], Focus)
        }
        var slots: [Slot] = []
        var onEmpty: ([Instruction], Focus)?
        var populated = false
        var scope = focus
        for instruction in body {
            switch instruction {
            case .variable(let name, let select, let variableBody, let yieldsSequence, let type):
                // As run(_:_:_:) binds it: for the following siblings.
                scope.variables[name] = try DeclaredType.variable(
                    try value(of: select, body: variableBody, scope, &output,
                              asSequence: yieldsSequence),
                    type, name: name, functions: stylesheet.functionSpace)
            case .onEmpty(let conditional):
                onEmpty = (conditional, scope)
            case .onNonEmpty(let conditional):
                slots.append(.onNonEmpty(conditional, scope))
            default:
                var items = ResultBuilder.sequence()
                do {
                    try run(instruction, scope, &items)
                } catch let signal as IterationSignal {
                    // xsl:break / xsl:next-iteration leave the constructor
                    // here: what it has produced so far is its result.
                    for case .items(let earlier) in slots {
                        try append(earlier, "sequence constructor", &output)
                    }
                    try append(items.finishSequence(), "sequence constructor", &output)
                    throw signal
                }
                let produced = items.finishSequence()
                if !populated, produced.contains(where: { !ConditionalContent.isVacuous($0) }) {
                    populated = true
                }
                slots.append(.items(produced))
            }
        }
        if !populated, let (conditional, at) = onEmpty {
            try run(conditional, at, &output)
            return
        }
        for slot in slots {
            switch slot {
            case .items(let items):
                try append(items, "sequence constructor", &output)
            case .onNonEmpty(let conditional, let at):
                if populated { try run(conditional, at, &output) }
            }
        }
    }

    /// `.wherePopulated`: §8.4.1, "The result of the instruction is the
    /// value of the expression $R[not(deemed-empty(.))]".
    func runWherePopulated(_ body: [Instruction], _ focus: Focus,
                           _ output: inout ResultBuilder) throws {
        var items = ResultBuilder.sequence()
        try run(body, focus, &items)
        try append(items.finishSequence().filter { !ConditionalContent.isDeemedEmpty($0) },
                   "xsl:where-populated", &output)
    }
}
