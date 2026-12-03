import XCTest
import Foundation
@testable import XPath
@testable import XDM
import XQueryParser
@testable import XQuery

/// The Swift evaluator against the W3C QT3 corpus.
///
/// This side has no parser, so the CL engine is the FRONT END: each
/// case's expression is parsed there into IR and exported as JSON
/// (tools/emit-qt3-cases.lisp); here the IR is decoded, evaluated,
/// and checked. Which means this measures the EVALUATOR and the
/// function library — not parsing — and says so rather than letting a
/// number imply more than it covers.
///
/// It is also the IR-crossing thesis under test: the whole
/// generate-don't-port strategy rests on the claim that the IR moves
/// between languages cleanly, and a form that does not survive shows
/// up here as an unsupported case with a name attached.
final class QT3ConformanceTests: XCTestCase {

    /// The language the run is in (plan-0051): the qt4tests run's is XPath
    /// 4.0, so its text is read in the 4.0 mode, names resolve in its
    /// function space (`builtins40`, F&O 4.0's functions first) and the
    /// environment runs them, all from this one value.
    var language: XPathLanguage = .xpath31
    var language40: Bool { language == .xpath40 }
    /// The case bodies read by the product route, XPathExpression.compile
    /// in `language` (plan-0051 D3), not by this bridge's decoder.
    var productRoute = false

    /// Each corpus run may take up to 30 minutes where a run has test time
    /// limits (ios/test-on-ipad.sh, cl plan-0387: 10 minutes for any other
    /// test). The closure compiler's differential took 114 s on the iPad and
    /// 141 s on macOS; a slower device or a bigger corpus is not a hang.
    override func setUp() {
        super.setUp()
        executionTimeAllowance = 1800
    }

    // MARK: - Decoding CL IR

    /// IR heads this bridge understands. Anything else is reported as
    /// unsupported — never as a failure, and never quietly passed.
    ///
    /// Internal, with `satisfies`, `errorCodes` and `acceptsValue`,
    /// since plan-0004 S3: the closure compiler's differential decodes
    /// and judges the same cases (ClosureCompilerDifferentialTests).
    func decode(_ node: Any) throws -> XPathIR {
        guard let object = node as? [String: Any],
              let head = object["h"] as? String else {
            throw Unsupported.malformed
        }
        let rawArgs = object["a"] as? [Any] ?? []

                // Resolution, which the PARSER performs for hand-written
        // expressions and this bridge must perform for emitted IR.
        //
        // An unresolvable name throws `XDMError(.XPST0017)` rather
        // than `Unsupported`: the corpus is full of cases that EXPECT
        // XPST0017, and refusing them as unsupported would silently
        // skip every one of them — turning the arc's headline (the
        // code moves to a static phase) into a hole in the tally.
        func resolve(_ namespaceURI: String, _ localName: String,
                     _ arity: Int) throws -> FunctionID {
            // This bridge is an XPath host: its static context holds what
            // F&O 3.1 declares, not XSLT's functions or arities F&O does
            // not have (format-date#3), which the shared space carries for
            // the XSLT host (plan-0026 S4, DeclaredSignatures).
            let space = language.functions
            if language40, let id = space.resolve(namespace: namespaceURI, localName: localName, arity: arity),
               space.isLanguage40(id) {
                return id
            }
            guard DeclaredSignatures.inXPathStaticContext(namespaceURI, localName, arity: arity),
                  let id = space.resolve(namespace: namespaceURI,
                                         localName: localName,
                                         arity: arity) else {
                throw XDMError(.XPST0017,
                               "no function {\(namespaceURI)}\(localName)#\(arity)")
            }
            return id
        }

        switch head {
        case "literal":
            guard let s = rawArgs.first as? String else { throw Unsupported.head(head) }
            return .literal(s)
        case "integer":
            // An integer past 38 digits arrives tagged, its digits exact
            // (QT3Export.exactIntegers; plan-0026 S5).
            if let tagged = rawArgs.first as? String, tagged.hasPrefix(QT3Export.bigIntegerTag) {
                let digits = String(tagged.dropFirst(QT3Export.bigIntegerTag.count))
                guard BigInt(decimal: digits) != nil else { throw Unsupported.head(head) }
                return .functionCall(try resolve(Constructors.namespaceURI, "integer", 1), arguments: [.literal(digits)])
            }
            guard let n = rawArgs.first as? NSNumber else { throw Unsupported.head(head) }
            // XPathIR.integer is an Int64, and `int64Value` WRAPS what
            // does not fit: 9223372036854775808 decoded as Int64.min, and
            // cases passed on the wrapped value when the expected IR
            // wrapped the same way (38 cases, plan-0019 S2). Past Int64
            // the literal is the xs:integer of its exact digits —
            // JSONSerialization keeps them in the NSNumber's string.
            guard let exact = Int64(n.stringValue) else {
                guard BigInt(decimal: n.stringValue) != nil else { throw Unsupported.head(head) }
                return .functionCall(try resolve(Constructors.namespaceURI, "integer", 1),
                                     arguments: [.literal(n.stringValue)])
            }
            return .integer(exact)
        case "number":
            guard let n = rawArgs.first as? NSNumber else { throw Unsupported.head(head) }
            return .number(n.doubleValue)
        case "decimal":
            // Sent as a STRING so the exact value survives a JSON
            // round trip — a decimal literal that arrives as a Double
            // is no longer an xs:decimal.
            guard let text = rawArgs.first as? String else {
                throw Unsupported.head(head)
            }
            return .decimal(try XSDNumber.decimalLiteral(text))

        case "empty-sequence":
            return .emptySequence
        case "context-item":
            return .contextItem

        case "sequence":
            return .sequence(try rawArgs.map(decode))

        case "call":
            guard let name = object["name"] as? String else { throw Unsupported.head(head) }
            // Every prefix but "xs" used to become fn:, which did not
            // merely lose the namespace — `array:remove` dispatched to
            // fn:remove, a real function of the same name and arity,
            // and returned a plausible WRONG answer. A bridge that
            // guesses is worse than one that refuses, so an unknown
            // prefix is now unsupported (counted as skipped) rather
            // than quietly rewritten.
            let prefix = object["ns"] as? String ?? "fn"
            let namespaceURI: String
            if object["uri"] != nil || object["unbound"] != nil {
                // Version 2: resolved by the exporter in the case's
                // static context, so no prefix is guessed here.
                namespaceURI = try Self.resolvedURI(object)
            } else {
                switch prefix {
                case "fn", "":  namespaceURI = fnNamespace
                case "xs":      namespaceURI = Constructors.namespaceURI
                case "map":     namespaceURI = MapArrayLibrary.mapNamespace
                case "array":   namespaceURI = MapArrayLibrary.arrayNamespace
                case "math":    namespaceURI = "http://www.w3.org/2005/xpath-functions/math"
                default:        throw Unsupported.head("ns:" + prefix)
                }
            }
            // XPath 4.0's keyword arguments (plan-0046 S6), bound to the
            // function's parameters by FunctionSignatures40.bind
            var arguments: [XPathIR] = []
            var keywords: [(String, XPathIR)] = []
            for a in rawArgs {
                if let k = a as? [String: Any], (k["h"] as? String) == "keyword-argument",
                   let kv = k["a"] as? [Any], kv.count == 2, let keyword = Self.plainString(kv[0]) {
                    keywords.append((keyword, try decode(kv[1])))
                } else {
                    arguments.append(try decode(a))
                }
            }
            // spec:fn-40#constructor-functions-for-xsd-types “Constructor functions for XML Schema built-in atomic types”:
            // "xs:integer ( $value as xs:anyAtomicType? := . )"
            // and the like — the keyword `value', and no argument the
            // context value
            if language40, namespaceURI == Constructors.namespaceURI {
                if let k = keywords.first, keywords.count == 1, k.0 == "value", arguments.isEmpty {
                    arguments = [k.1]
                    keywords = []
                } else if !keywords.isEmpty {
                    throw XDMError(.XPST0017, "a constructor function's one parameter is $value")
                } else if arguments.isEmpty {
                    arguments = [.contextItem]
                }
            }
            if !keywords.isEmpty {
                guard language40, let bound = try FunctionSignatures40.bind(
                        namespace: namespaceURI, localName: name, positional: arguments, keywords: keywords,
                        resolve: { try resolve($0, $1, $2) }) else {
                    throw Unsupported.head("keyword-argument")
                }
                arguments = bound
            }
            return .functionCall(try resolve(namespaceURI, name, arguments.count),
                                 arguments: arguments)

        case "+", "-", "*", "div", "idiv", "mod", "neg",
             "=", "/=", "<", "<=", ">", ">=",
             "eq", "ne", "lt", "le", "gt", "ge",
             "and", "or", "to", "string-concat", "simple-map", "pos":
            let args = try rawArgs.map(decode)
            return try binary(head, args)

        case "if":
            let args = try rawArgs.map(decode)
            guard args.count == 3 else { throw Unsupported.head(head) }
            return .if(args[0], args[1], args[2])

        case "instance-of":
            // (:INSTANCE-OF expr (:SEQ-TYPE item-type occurrence?))
            guard rawArgs.count == 2,
                  let typeNode = rawArgs[1] as? [String: Any],
                  (typeNode["h"] as? String) == "seq-type" else {
                throw Unsupported.head(head)
            }
            let expression = try decode(rawArgs[0])
            return .instanceOf(expression, try wireSequenceType(typeNode))

        case "named-fn-ref":
            // (:NAMED-FN-REF name arity). The name is either a bare
            // literal or a (:QFUNC prefix local) pair.
            guard rawArgs.count == 2,
                  let arityNode = rawArgs[1] as? [String: Any],
                  let arityArgs = arityNode["a"] as? [Any] else {
                throw Unsupported.head(head)
            }
            if let tagged = arityArgs.first as? String, tagged.hasPrefix(QT3Export.bigIntegerTag) {
                throw XDMError(.FOAR0002, "the arity \(tagged.dropFirst(QT3Export.bigIntegerTag.count)) is past this implementation's integers")
            }
            guard let arityNumber = arityArgs.first as? NSNumber else {
                throw Unsupported.head(head)
            }
            // `intValue` wrapped an arity past Int (concat#2^128 became
            // concat#-6). An arity this implementation cannot hold is its
            // declared integer limit, FOAR0002, as the parser's would be.
            guard let arity = Int(arityNumber.stringValue) else {
                throw XDMError(.FOAR0002, "the arity \(arityNumber.stringValue) is past this implementation's integers")
            }
            if let local = object["name"] as? String,
               object["uri"] != nil || object["unbound"] != nil {
                return .namedFunctionRef(try resolve(try Self.resolvedURI(object), local, arity),
                                         arity: arity)
            }
            var prefix = "fn"
            var local: String
            if let qfunc = rawArgs[0] as? [String: Any],
               (qfunc["h"] as? String) == "qfunc",
               let parts = qfunc["a"] as? [Any], parts.count == 2 {
                prefix = Self.plainString(parts[0]) ?? "fn"
                local = Self.plainString(parts[1]) ?? ""
            } else if let bare = Self.plainString(rawArgs[0]) {
                local = bare
            } else {
                throw Unsupported.head(head)
            }
            let namespaceURI: String
            switch prefix {
            case "fn", "":  namespaceURI = fnNamespace
            case "xs":      namespaceURI = Constructors.namespaceURI
            case "map":     namespaceURI = MapArrayLibrary.mapNamespace
            case "array":   namespaceURI = MapArrayLibrary.arrayNamespace
            case "math":    namespaceURI = "http://www.w3.org/2005/xpath-functions/math"
            default:        throw Unsupported.head("ns:" + prefix)
            }
            return .namedFunctionRef(try resolve(namespaceURI, local, arity), arity: arity)

        case "square-array":
            // `[a, b]` — each argument is ONE member, whatever its
            // length. The evaluator has had this since the map/array
            // work; only the bridge was missing, which is why these
            // showed as "unsupported IR" rather than as failures.
            return .squareArray(try rawArgs.map(decode))

        case "curly-array":
            // `array { … }` — the operand's items are flattened into
            // members, so a single argument can yield any number.
            guard let operand = rawArgs.first else { return .curlyArray(.emptySequence) }
            return .curlyArray(try decode(operand))

        case "map-ctor":
            // Entries arrive as explicit map-entry nodes because a
            // (key . value) CONS is not an IR form and the generic
            // walker cannot read a head out of one.
            let entries = try rawArgs.map { entry -> (XPathIR?, XPathIR) in
                guard let node = entry as? [String: Any],
                      (node["h"] as? String) == "map-entry",
                      let pair = node["a"] as? [Any], pair.count == 2 else {
                    throw Unsupported.head("map-entry")
                }
                // XPath 4.0's keyless entry, `{ $m, … }' (plan-0051)
                if language40, ((pair[0] as? [String: Any])?["h"] as? String) == "entries" {
                    return (nil, try decode(pair[1]))
                }
                return (try decode(pair[0]), try decode(pair[1]))
            }
            if entries.contains(where: { $0.0 == nil }) {
                return .extensionExpression(MapConstructor40(entries.map { (key: $0.0, value: $0.1) }))
            }
            return .mapConstructor(entries.map { ($0.0!, $0.1) })

        case "filter":
            // (:FILTER primary pred...) — the evaluator has had this
            // since the node layer; it was the BRIDGE that could not
            // decode it. Worth separating those two kinds of gap:
            // 22 of the 45 "unsupported IR" cases were a missing
            // decoder arm, not a missing feature.
            // Version 2 also carries `?key` lookups and `(args)` calls
            // here, as postfixes among the predicates (decodeFilter).
            return try decodeFilter(rawArgs)

        default:
            if let ir = try decodeVersion2(head, object, rawArgs) { return ir }
            throw Unsupported.head(head)
        }
    }

    /// A string that may be bare or wrapped in a literal node.
    static func plainString(_ value: Any?) -> String? {
        if let text = value as? String { return text }
        if let node = value as? [String: Any],
           (node["h"] as? String) == "literal",
           let args = node["a"] as? [Any] {
            return args.first as? String
        }
        return nil
    }

    /// A wire `(:seq-type …)' read by the production reader (plan-0135:
    /// WireTypes, WireDecoder's own), in this run's language. Until plan-0135
    /// the harness read types with its own copy of the rule
    /// (decodeSequenceType, decodeItemType40), which plan-0130's first try
    /// changed on one side only (qt4 lost 13).
    func wireSequenceType(_ node: [String: Any]) throws -> SequenceType {
        try Self.bridged { try WireTypes.sequenceType(node, language: language) }
    }

    /// The production reader's "not supported" as this harness's own, so a
    /// form neither reads is still counted unsupported, not failed.
    static func bridged<T>(_ body: () throws -> T) throws -> T {
        do {
            return try body()
        } catch let e as XQueryNotSupported {
            throw Unsupported.head(e.what)
        }
    }

    private func binary(_ head: String, _ args: [XPathIR]) throws -> XPathIR {
        if head == "-" && args.count == 1 { return .negate(args[0]) }
        if head == "+" && args.count == 1 { return .positive(args[0]) }
        if head == "neg" {
            guard args.count == 1 else { throw Unsupported.head(head) }
            return .negate(args[0])
        }
        if head == "pos" {
            guard args.count == 1 else { throw Unsupported.head(head) }
            return .positive(args[0])
        }
        guard args.count == 2 else { throw Unsupported.head(head) }
        let (a, b) = (args[0], args[1])
        switch head {
        case "+": return .add(a, b)
        case "-": return .subtract(a, b)
        case "*": return .multiply(a, b)
        case "div": return .divide(a, b)
        case "idiv": return .integerDivide(a, b)
        case "mod": return .modulo(a, b)
        case "=": return .generalEqual(a, b)
        case "/=": return .generalNotEqual(a, b)
        case "<": return .generalLessThan(a, b)
        case "<=": return .generalLessOrEqual(a, b)
        case ">": return .generalGreaterThan(a, b)
        case ">=": return .generalGreaterOrEqual(a, b)
        case "eq": return .valueEqual(a, b)
        case "ne": return .valueNotEqual(a, b)
        case "lt": return .valueLessThan(a, b)
        case "le": return .valueLessOrEqual(a, b)
        case "gt": return .valueGreaterThan(a, b)
        case "ge": return .valueGreaterOrEqual(a, b)
        case "and": return .and(a, b)
        case "or": return .or(a, b)
        case "to": return .range(a, b)
        case "string-concat": return .stringConcat(a, b)
        case "simple-map": return .simpleMap(a, b)
        default: throw Unsupported.head(head)
        }
    }

    enum Unsupported: Error {
        case head(String)
        case malformed
    }

    // MARK: - Checking expectations

    func satisfies(_ result: XDMSequence, _ expect: [String: Any]) throws -> Bool {
        let kind = expect["kind"] as? String ?? ""
        // Read as text WHATEVER the JSON type — a value that arrives
        // as a number must not silently become a mismatch against "".
        let expected = (expect["value"] as? String)
            ?? (expect["value"] as? NSNumber).map { "\($0)" }

        switch kind {
        case "empty":
            return result.isEmpty
        case "true":
            return try result.effectiveBooleanValue()
        case "false":
            return try !result.effectiveBooleanValue()
        case "count":
            return String(result.count) == (expected ?? "")
        case "string-value":
            // assert-string-value joins a sequence with single spaces;
            // with normalize-space="true" (version 3) both sides are
            // normalized, as the CL driver compares them.
            let actual = result.map(\.stringValue).joined(separator: " ")
            if (expect["normalize-space"] as? Bool) == true {
                return Self.normalizedSpace(actual) == Self.normalizedSpace(expected ?? "")
            }
            return actual == (expected ?? "")
        case "eq":
            if matchesLiteral(result, expected ?? "") { return true }
            // Version 2: the operand's IR, compared with `eq` — what QT3
            // says assert-eq means (an instant at -05:00 is eq the same
            // instant in Z, whatever the two texts say). An error is a no.
            guard result.count == 1, case .atomic = result[0],
                  let value = try expectedValue(expect) else { return false }
            return (try? XPathEvaluator.eval(.valueEqual(.variable("result"), .variable("expected")),
                                             expectationEnvironment(["result": result,
                                                                     "expected": value]))
                .effectiveBooleanValue()) == true
        case "deep-equal":
            guard let value = try expectedValue(expect) else { return false }
            return (try? FunctionLibrary.deepEqual(result, value, .codepoint)) == true
        case "permutation":
            // Each item of the result claims one deep-equal expected item,
            // and none is left over.
            guard var pool = try expectedValue(expect), pool.count == result.count else { return false }
            for item in result {
                guard let hit = pool.firstIndex(where: {
                    (try? FunctionLibrary.deepEqual([item], [$0], .codepoint)) == true
                }) else { return false }
                pool.remove(at: hit)
            }
            return true
        case "assert":
            // $result, and the context item when the result is one item,
            // as the CL driver binds them. One that will not evaluate is a
            // no, never a pass.
            guard let node = expect["ir"], !(node is NSNull) else { return false }
            var env = expectationEnvironment(["result": result])
            if result.count == 1 {
                env.contextItem = result[0]; env.contextPosition = 1; env.contextSize = 1
            }
            return (try? XPathEvaluator.eval(try decode(node), env).effectiveBooleanValue()) == true
        case "not":
            guard let part = parts(expect).first else { return false }
            return try !satisfies(result, part)
        case "xml":
            return try matchesXML(result, expect)
        case "serialization-error", "serialization-matches":
            // A serialization error needs a serializer this harness does
            // not run; serialization-matches is the XQuery cases' only
            // (plan-0038 S1).
            throw Unsupported.head("assert: " + kind)
        case "type":
            // assert-type. The exporter parsed the type text with the
            // ENGINE's own parser and emitted the same (:SEQ-TYPE …)
            // node `instance of` already uses, so this costs no second
            // type reader — and cannot disagree with the first one.
            guard let typeNode = expect["seqType"] as? [String: Any] else { return false }
            return try wireSequenceType(typeNode).matches(result)
        case "all-of":
            return try parts(expect).allSatisfy { try satisfies(result, $0) }
        case "any-of":
            return try parts(expect).contains { try satisfies(result, $0) }
        case "error":
            // A value was produced where an error was asserted. Only
            // reachable inside a compound: the top-level error case is
            // decided before evaluation.
            return false
        default:
            return false
        }
    }

    /// assert-xml (QT3 catalog: the result, serialized, is the expected
    /// XML). Judged as trees rather than as text: the expected XML is
    /// parsed inside a wrapper element and its children compared with
    /// the result by fn:deep-equal — a document contributes its
    /// children, adjacent atomic values one text node joined by spaces,
    /// as serialization would write them. An expected text that does
    /// not parse is a no.
    func matchesXML(_ result: XDMSequence, _ expect: [String: Any]) throws -> Bool {
        // XML 1.0 §2.11: an XML processor reads CR LF and a lone CR as LF
        // (QT3 extvardeclwithtype-23's expectation has CR LF; plan-0038 S6)
        guard let raw = expect["value"] as? String,
              case let text = raw.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n"),
              let wrapper = try? XMLLoader.load(string: "<qt3-wrap>" + text + "</qt3-wrap>"),
              let root = wrapper.children.first else { return false }
        var actual: XDMSequence = []
        var pendingText: [String] = []
        func flush() {
            guard !pendingText.isEmpty else { return }
            actual.append(.node(TreeNode.text(pendingText.joined(separator: " "))))
            pendingText = []
        }
        for item in result {
            switch item {
            case .atomic:
                pendingText.append(item.stringValue)
            case .node(let node) where node.nodeKind == .document:
                flush()
                actual.append(contentsOf: node.children.map(Item.node))
            case .node:
                flush()
                actual.append(item)
            default:
                return false
            }
        }
        flush()
        // The CL judge's significant-top-level-children: when exactly one
        // top-level child is not whitespace-only text, only it compares —
        // an expectation written over several lines ends in a newline
        // (json-to-xml-039/043, d1e78807c; plan-0026 S4).
        var kids = root.children
        let significant = kids.filter {
            !($0.nodeKind == .text && $0.stringValue.unicodeScalars.allSatisfy { " \t\n\r".unicodeScalars.contains($0) })
        }
        if significant.count == 1 { kids = significant }
        let expected = kids.map(Item.node)
        // Text that is empty in the expectation is no node at all.
        return try FunctionLibrary.deepEqual(actual, expected.filter {
            if case .node(let n) = $0, n.nodeKind == .text { return !n.stringValue.isEmpty }
            return true
        }, .codepoint)
    }

    /// The value of an expectation's operand: its IR evaluated in a bare
    /// environment, as the CL driver evaluates it. Nil when the operand
    /// did not translate or raises.
    func expectedValue(_ expect: [String: Any]) throws -> XDMSequence? {
        guard let node = expect["ir"], !(node is NSNull) else { return nil }
        return try? XPathEvaluator.eval(try decode(node), expectationEnvironment([:]))
    }

    func expectationEnvironment(_ variables: [String: XDMSequence]) -> XPathEnvironment {
        var env = XPathEnvironment(variables: variables)
        env.staticNamespaces = Self.predeclaredNamespaces
        // the qt4tests run's assertions call F&O 4.0's functions too
        env.language = language
        return env
    }

    /// A compound expectation printed as itself. The default rendering
    /// of the decoded JSON gives `["parts": <__NSArrayI 0x…>(` — an
    /// address where the assertion should be, which made the largest
    /// failure families unreadable exactly when they mattered.
    private func describe(_ expect: [String: Any]) -> String {
        let kind = expect["kind"] as? String ?? "?"
        switch kind {
        case "all-of", "any-of":
            return kind + "(" + parts(expect).map(describe).joined(separator: ", ") + ")"
        case "type":
            return "type"
        default:
            if let value = expect["value"] { return "\(kind) \(value)" }
            return kind
        }
    }

    private func parts(_ expect: [String: Any]) -> [[String: Any]] {
        (expect["parts"] as? [Any])?.compactMap { $0 as? [String: Any] } ?? []
    }

    /// Every error code this expectation would accept, at any depth.
    ///
    /// Needed because `any-of` legitimately offers an error and a value
    /// as ALTERNATIVES ("raises FORG0001, or returns NaN"), so
    /// "expected an error" and "expected a value" stop being opposites
    /// and both have to be answerable.
    func errorCodes(_ expect: [String: Any]) -> [String] {
        switch expect["kind"] as? String ?? "" {
        case "error":  return [(expect["value"] as? String) ?? ""]
        case "all-of", "any-of": return parts(expect).flatMap(errorCodes)
        default: return []
        }
    }

    /// Does an expected code accept CODE? The catalog's `*` and an empty
    /// code accept any; an EQName `Q{uri}local` names the expanded code,
    /// namespace included (try-catch-fn-error-1, fn-parse-json-943:
    /// fn:error's own QNames; plan-0026 S4); a bare name is the local
    /// part, as the catalog writes the specifications' codes.
    static func codeMatches(_ expected: String, _ code: ErrorCode) -> Bool {
        if expected.isEmpty || expected == "*" { return true }
        if expected.hasPrefix("Q{"), let close = expected.firstIndex(of: "}") {
            let uri = String(expected[expected.index(expected.startIndex, offsetBy: 2)..<close])
            return uri == code.namespaceURI && String(expected[expected.index(after: close)...]) == code.value
        }
        return expected == code.value
    }

    /// Whether any branch would accept a VALUE.
    func acceptsValue(_ expect: [String: Any]) -> Bool {
        switch expect["kind"] as? String ?? "" {
        case "error": return false
        case "all-of", "any-of": return parts(expect).contains(where: acceptsValue)
        default: return true
        }
    }

    /// fn:normalize-space's rule: XML whitespace runs collapsed to one
    /// space, the ends trimmed.
    static func normalizedSpace(_ text: String) -> String {
        text.unicodeScalars.split(whereSeparator: { " \t\n\r".unicodeScalars.contains($0) })
            .map { String(String.UnicodeScalarView($0)) }.joined(separator: " ")
    }

    /// assert-eq's operand is an XPath literal in text form.
    private func matchesLiteral(_ result: XDMSequence, _ literal: String) -> Bool {
        let actual = result.map(\.stringValue).joined(separator: " ")
        let trimmed = literal.trimmingCharacters(in: .whitespacesAndNewlines)

        // A quoted string literal.
        if trimmed.count >= 2,
           (trimmed.hasPrefix("\"") && trimmed.hasSuffix("\""))
            || (trimmed.hasPrefix("'") && trimmed.hasSuffix("'")) {
            return actual == String(trimmed.dropFirst().dropLast())
        }
        // A constructor call — `xs:dayTimeDuration("P1D")`, or
        // `xs:float(1.13)`. assert-eq's operand is an EXPRESSION, not
        // a literal, and a constructor's argument is the value's
        // lexical form, so comparing against it compares lexical forms
        // rather than guessing.
        //
        // The quotes are optional: an earlier version required them
        // and so silently declined to unwrap `xs:float(1.13)`, then
        // compared "1.13" against the whole call text. Any accompanying
        // assert-type still carries the type, so unwrapping here cannot
        // turn a type error into a pass.
        if trimmed.hasPrefix("xs:"), trimmed.hasSuffix(")"),
           let open = trimmed.firstIndex(of: "(") {
            var inner = trimmed[trimmed.index(after: open)..<trimmed.index(before: trimmed.endIndex)]
            if inner.count >= 2, (inner.hasPrefix("\"") && inner.hasSuffix("\""))
                || (inner.hasPrefix("'") && inner.hasSuffix("'")) {
                inner = inner.dropFirst().dropLast()
            }
            if let wanted = Double(inner), let got = Double(actual) { return wanted == got }
            return actual == String(inner)
        }
        // Numeric: compare as numbers so 1 matches 1.0.
        if let expectedNumber = Double(trimmed), let actualNumber = Double(actual) {
            return expectedNumber == actualNumber
        }
        return actual == trimmed
    }

    // MARK: - The run

    /// assert-xml's judge, on its own: trees, not text.
    func testAssertXMLJudgesTrees() throws {
        let element = try XPathEvaluator.eval(try XPathParser.parse("parse-xml('<a x=\"1\"><b/>t</a>')/a"),
                                              XPathEnvironment())
        func judge(_ xml: String, _ value: XDMSequence) throws -> Bool {
            try matchesXML(value, ["kind": "xml", "value": xml])
        }
        XCTAssertTrue(try judge("<a x='1'><b/>t</a>", element))
        XCTAssertTrue(try judge("<a x=\"1\"><b></b>t</a>", element))
        XCTAssertFalse(try judge("<a x='2'><b/>t</a>", element))
        XCTAssertFalse(try judge("<a x='1'><b/>t</a><c/>", element))
        XCTAssertFalse(try judge("<a x='1'><b/></a>", element))
        XCTAssertTrue(try judge("1 2", [.atomic(.number(.integer(1))), .atomic(.number(.integer(2)))]))
        XCTAssertFalse(try judge("<not-xml", element))
    }

    func testAgainstQT3Corpus() throws { try runCorpus("qt3-cases", minimumPassed: 2700) }

    /// The whole universe (plan-0014 S1): every QT3 case the CL engine
    /// passes on the XPath route and that needs no schema, 22,502 at
    /// qt3tests 83993587. qt3-cases.json is its hand-picked quick subset.
    /// Its floor rose from 22,322 to 22,492 at plan-0038 P3, when
    /// fn:load-xquery-module's 55 cases came in (its universe supplement),
    /// and from 22,494 to 22,496 at plan-0065 S2, the fe8d5646 export:
    /// cbcl-fn-normalize-unicode-001 and -006 (FULLY-NORMALIZED) in place of
    /// -001a and -006a (FOCH0003, which this port never raised).
    /// 22,503 of 22,509 since the b256e6c4 export (cl plan-0234 S2): the six
    /// Lookup / UnaryLookup cases cl plan-0222 brought in, and
    /// default-language-006, whose fr-CA the row now carries (cl plan-0220).
    func testAgainstQT3Universe() throws { try runCorpus("qt3-universe", minimumPassed: 22_503) }

    /// The same universe with every case body's and assertion operand's IR
    /// read from its TEXT by the generated parser (plan-0036 H3(a),
    /// QT3FromText) rather than taken from the export: the parser held to
    /// the evaluator's verdicts, case by case. QT3_OUTCOMES names its rows
    /// qt3-universe-from-text. Its floor is the export run's: until the
    /// b256e6c4 export (cl plan-0234 S2) it was ONE less, K-FunctionProlog-63,
    /// `local:myFunction(1)', whose set is XQuery-only and was exported in
    /// XQuery's static context (`local' predeclared), which the row did not
    /// carry, so read as XPath it was XPST0081 where the case wants
    /// XPST0017 (plan-0036 S5); the row carries its route's prefixes now
    /// ("static-namespaces", cl plan-0220), which QT3FromText binds.
    func testAgainstQT3UniverseFromText() throws {
        try runCorpus("qt3-universe", minimumPassed: 22_503, irFromText: true)
    }

    /// fn:matches, fn:replace, fn:tokenize and fn:analyze-string, exported
    /// apart (tools/emit-qt3-cases.lisp with those four sets) so the regex
    /// engines can be compared on them: run once as is (heddle) and once
    /// with SWIFT_XPATH_REGEX_ENGINE=icu.
    ///
    /// Its floor is below both engines' passes (ICU 560, heddle 578 of 593
    /// on 2026-10-16); the 11 that fail under both are analyze-string, which
    /// the library lacks, static type checks, and two expectations the
    /// harness cannot evaluate.
    func testAgainstQT3RegexCorpus() throws { try runCorpus("qt3-regex-cases", minimumPassed: 555) }

    func runCorpus(_ resource: String, export given: QT3Export? = nil, minimumPassed: Int,
                   irFromText: Bool = false, mode: Mode = .xpath) throws {
        let export = try given ?? QT3Export.load(resource)
        let allCases = irFromText ? QT3FromText.rewrite(export, mode: mode) : export.cases
        // QT3_ONLY=<regex> narrows the run to the cases whose names match,
        // for diagnosing one; the floor is not judged on a narrowed run.
        let only = ProcessInfo.processInfo.environment["QT3_ONLY"]
        let cases = only.map { pattern in
            allCases.filter { ($0["name"] as? String ?? "").range(of: pattern, options: .regularExpression) != nil }
        } ?? allCases

        var passed = 0, failed = 0, unsupported = 0, unsupportedCollation = 0
        var unsupportedHeads: [String: Int] = [:]
        var failures: [String] = []
        /// One row per case (QT3_OUTCOMES=<file>): set, name, outcome,
        /// detail — the per-set table plan-0014 counts against the
        /// universe the CL engine passes.
        var outcomes: [String] = []
        func note(_ testCase: [String: Any], _ outcome: String, _ detail: String = "") {
            let set = testCase["set"] as? String ?? "?"
            let name = testCase["name"] as? String ?? "?"
            outcomes.append([set, name, outcome,
                             detail.replacingOccurrences(of: "\t", with: " ")
                                .replacingOccurrences(of: "\n", with: " ")]
                                .joined(separator: "\t"))
        }
        /// Raised-where-a-value-was-expected, grouped by code and by a
        /// normalised message — the shape of the gap rather than 435
        /// individual symptoms.
        var raisedUnexpectedly: [String: Int] = [:]
        var raisedExamples: [String: [String]] = [:]

        let documents = QT3Documents(export)
        // the universe's library modules, for fn:load-xquery-module
        // (plan-0038 P3)
        if resource == "qt3-universe",
           let url = Bundle.module.url(forResource: "qt3-universe-modules", withExtension: "json"),
           let supplement = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any] {
            for (name, table) in supplement["cases"] as? [String: [[String: String]]] ?? [:] {
                documents.moduleTables[name] = table.compactMap { m in m["uri"].flatMap { u in m["file"].map { (u, $0) } } }
            }
            documents.moduleFiles = supplement["files"] as? [String: String] ?? [:]
        }
        let regexCache = RegexCache()
        // Cases slower than a second, named: a run that takes minutes
        // should say which cases took them.
        var slow: [(String, Double)] = []
        let clock = ContinuousClock()
        for testCase in cases {
            let name = testCase["name"] as? String ?? "?"
            let started = clock.now
            defer {
                let elapsed = clock.now - started
                if elapsed > .seconds(1) {
                    let seconds = Double(elapsed.components.seconds)
                        + Double(elapsed.components.attoseconds) / 1e18
                    slow.append((name, seconds))
                    FileHandle.standardError.write("SLOW \(name) \(seconds)s\n".data(using: .utf8)!)
                }
            }
            if ProcessInfo.processInfo.environment["QT3_TRACE"] != nil {
                FileHandle.standardError.write("CASE \(name)\n".data(using: .utf8)!)
            }
            // Named by the EXPORT: a case of the universe the exporter
            // could not express (version 2 writes it with its reason
            // rather than leaving it out).
            if let reason = testCase["unsupported"] as? String {
                unsupported += 1
                unsupportedHeads["export: " + reason, default: 0] += 1
                note(testCase, "unsupported", "export: " + reason)
                continue
            }
            guard let irNode = testCase["ir"],
                  let expect = testCase["expect"] as? [String: Any] else {
                unsupported += 1
                note(testCase, "unsupported", "no ir or expect")
                continue
            }

            let acceptedCodes = errorCodes(expect)
            let valueAccepted = acceptsValue(expect)
            // DECODE AND EVALUATE IN ONE `do`, deliberately.
            //
            // Decoding now RESOLVES function names, so an unknown name
            // or a wrong arity raises XPST0017 here rather than at
            // evaluation — which is the whole point of the change. A
            // separate decode block with `catch { unsupported += 1 }`
            // swallowed exactly those cases: 55 of the corpus's
            // XPST0017 negatives went from passing to "unsupported IR"
            // in one run, a silent 1.6% hole in the tally that looked
            // like a decoder gap. `Unsupported` is still its own arm —
            // an IR head this bridge cannot build is a real skip — but
            // an XDMError from either phase is judged against the
            // case's expected codes.
            do {
                let ir = productRoute ? try productIR(testCase, export) : try decode(irNode)
                let env = try environment(for: testCase, documents, regexCache: regexCache)
                let result = try XPathEvaluator.eval(ir, env)
                if !valueAccepted {
                    failed += 1
                    failures.append("\(name): expected error, got a value")
                    note(testCase, "fail", "expected error, got a value")
                } else if try satisfies(result, expect) {
                    passed += 1
                    note(testCase, "pass")
                } else {
                    failed += 1
                    let got = result.map(\.stringValue).joined(separator: " ")
                    failures.append("\(name): \(describe(expect)) vs " + got)
                    note(testCase, "fail", "wrong value: \(describe(expect)) vs \(got.prefix(120))")
                }
            } catch Unsupported.head(let head) {
                unsupported += 1
                unsupportedHeads[head, default: 0] += 1
                note(testCase, "unsupported", head)
            } catch let error as XDMError where error.code == .FOCH0002
                        && acceptedCodes.isEmpty {
                // The corpus assumes UCA collations; this
                // implementation supports codepoint and
                // html-ascii-case-insensitive and says FOCH0002 for
                // the rest, which is a conforming answer. Counting
                // these as failures would overstate the gap, and
                // counting them as passes would hide it — so they get
                // their own bucket and are named in the report.
                unsupportedCollation += 1
                note(testCase, "collation", error.message)
            } catch let error as XDMError {
                if !acceptedCodes.isEmpty {
                    // The corpus asserts on CODES, which is why the
                    // shared code space matters: a wrong code here is
                    // a real failure, not a cosmetic one.
                    // `<error code="*"/>` accepts any error (the QT3
                    // catalog schema's wildcard), plan-0019 S4.
                    if acceptedCodes.contains(where: { Self.codeMatches($0, error.code) }) {
                        passed += 1
                        note(testCase, "pass")
                    } else {
                        failed += 1
                        failures.append("\(name): wanted \(acceptedCodes.joined(separator: "|")), "
                                        + "raised \(error.code)")
                        note(testCase, "fail", "wanted \(acceptedCodes.joined(separator: "|")), "
                             + "raised \(error.code): \(error.message.prefix(120))")
                    }
                } else {
                    failed += 1
                    failures.append("\(name): unexpected \(error)")
                    note(testCase, "fail", "raised \(error.code): \(error.message.prefix(160))")
                    // Normalise: keep the code and the shape of the
                    // message, drop the specific values, so the same
                    // gap counts once rather than 200 times.
                    var shape = error.message
                    if let range = shape.range(of: "\"") {
                        shape = String(shape[..<range.lowerBound]) + "…"
                    }
                    shape = shape.split(separator: " ").prefix(7).joined(separator: " ")
                    let key = "\(error.code) — \(shape)"
                    raisedUnexpectedly[key, default: 0] += 1
                    raisedExamples[key, default: []].append(name)
                }
            } catch {
                failed += 1
                failures.append("\(name): \(error)")
                note(testCase, "fail", "other error: \(error)")
            }
        }
        if let path = ProcessInfo.processInfo.environment["QT3_OUTCOMES"] {
            let file = path.replacingOccurrences(of: "{}", with: resource + (irFromText ? "-from-text" : "")
                                                     + (productRoute ? "-product" : ""))
            try (outcomes.joined(separator: "\n") + "\n").write(toFile: file, atomically: true,
                                                                encoding: .utf8)
        }
        // Each case noted once: the per-case rows are a second, independent
        // count of the same partition the counters below make.
        XCTAssertEqual(outcomes.count, cases.count, "a case was noted twice or not at all")

        // PARITY. Every exported case must land in exactly one
        // bucket. Without this the buckets are just counters that
        // happen to look plausible: a `continue` that forgot to
        // increment anything would quietly shrink the denominator and
        // RAISE the pass rate, which is the one direction of error a
        // conformance number must not be able to drift in.
        //
        // Note that `attempted` is DERIVED (passed + failed), so
        // "passed + failed == attempted" is vacuous — the real
        // statement is the one below, against the case count.
        let accountedFor = passed + failed + unsupported + unsupportedCollation
        XCTAssertEqual(accountedFor, cases.count,
                       """
                       Parity failure: \(cases.count) cases exported but \(accountedFor) \
                       accounted for (\(passed) passed, \(failed) failed, \
                       \(unsupported) unsupported IR, \(unsupportedCollation) unsupported \
                       collation). \(cases.count - accountedFor) case(s) fell through \
                       without being counted.
                       """)

        let attempted = passed + failed
        print("""

        ================ QT3 (evaluator + fn: library) ================
          exported cases : \(cases.count)
          attempted      : \(attempted)
          passed         : \(passed)
          failed         : \(failed)
          unsupported IR : \(unsupported)
          unsupported collation (conforming FOCH0002) : \(unsupportedCollation)
          pass rate      : \(attempted == 0 ? 0 : passed * 100 / attempted)% of attempted
          parity         : \(accountedFor)/\(cases.count) accounted for\
        \(accountedFor == cases.count ? " ✓" : "  *** MISMATCH ***")
          top unsupported heads: \
        \(unsupportedHeads.sorted { $0.value > $1.value }.prefix(6)
            .map { "\($0.key)×\($0.value)" }.joined(separator: ", "))
        ===============================================================
        """)
        // A taxonomy rather than a sample: which KIND of gap each
        // failure is says what to build next; fifteen arbitrary lines
        // do not.
        var byCause: [String: Int] = [:]
        for failure in failures {
            let cause: String
            if failure.contains("XPST0017") && failure.contains("argument") {
                cause = "function exists, arity not implemented (collation args, mostly)"
            } else if failure.contains("XPST0017") {
                cause = "function not implemented"
            } else if failure.contains("expected error, got a value") {
                cause = "should have raised, returned a value"
            } else if failure.contains("wanted ") {
                cause = "raised the wrong error code"
            } else if failure.contains("unexpected ") {
                cause = "raised where a value was expected"
            } else {
                cause = "wrong value"
            }
            byCause[cause, default: 0] += 1
        }
        // Which functions/arities are actually missing — the work
        // queue, rather than a sample of symptoms.
        var missing: [String: Int] = [:]
        for failure in failures {
            if let range = failure.range(of: "no function ") {
                let tail = failure[range.upperBound...]
                let signature = tail.prefix(while: { $0 != "," })
                missing[String(signature), default: 0] += 1
            }
        }
        var xpst: [String: Int] = [:]
        for failure in failures where failure.contains("XPST0017") {
            let tail = failure.split(separator: ":").dropFirst().joined(separator: ":")
            xpst[String(tail.prefix(60)), default: 0] += 1
        }
        if !xpst.isEmpty {
            print("  XPST0017 messages:")
            for (m, c) in xpst.sorted(by: { $0.value > $1.value }).prefix(8) {
                print("    \(c)×  \(m)")
            }
        }
        if !missing.isEmpty {
            print("  missing functions/arities:")
            for (signature, count) in missing.sorted(by: { $0.value > $1.value }) {
                print("    \(count)×  \(signature)")
            }
        }
        if !raisedUnexpectedly.isEmpty {
            print("  raised where a value was expected, by shape:")
            for (shape, count) in raisedUnexpectedly.sorted(by: { $0.value > $1.value }).prefix(14) {
                print("    \(count)×  \(shape)\n         e.g. \((raisedExamples[shape] ?? []).prefix(5).joined(separator: ", "))")
            }
        }
        var wrongBySet: [String: Int] = [:]
        for failure in failures where !failure.contains("XPST0017")
            && !failure.contains("unexpected") && !failure.contains("expected error")
            && !failure.contains("wanted ") {
            let name = failure.split(separator: ":").first.map(String.init) ?? "?"
            let family = name.split(separator: "-").prefix(2).joined(separator: "-")
            wrongBySet[family, default: 0] += 1
        }
        if !wrongBySet.isEmpty {
            print("  wrong values by test family:")
            for (family, count) in wrongBySet.sorted(by: { $0.value > $1.value }).prefix(10) {
                print("    \(count)×  \(family)")
            }
        }
        print("  failures by cause:")
        for (cause, count) in byCause.sorted(by: { $0.value > $1.value }) {
            print("    \(count)×  \(cause)")
        }
        for failure in failures.prefix(8) { print("  e.g. \(failure)") }
        if !slow.isEmpty {
            print("  slow cases (over 1 s): " + slow.sorted { $0.1 > $1.1 }.prefix(10)
                .map { "\($0.0) \(String(format: "%.1f", $0.1))s" }.joined(separator: ", "))
        }
        // The taxonomy is for deciding what to build next; QT3_FAILURES
        // is for diagnosing one. A sample of 8 was enough until a
        // 12-case family failed entirely and none of them appeared in
        // it.
        if ProcessInfo.processInfo.environment["QT3_FAILURES"] != nil {
            print("---- all failures ----")
            for failure in failures { print("  \(failure)") }
        }

        // A ratchet, not a target: this asserts the number does not go
        // BACKWARDS. Setting it to 100% would just mean deleting cases
        // until it passed.
        XCTAssertGreaterThanOrEqual(passed, only == nil ? minimumPassed : 0,
                                    "QT3 pass count regressed below the recorded floor")
    }
}
