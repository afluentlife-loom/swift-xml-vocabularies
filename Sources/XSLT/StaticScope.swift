import Foundation
import XDM
import XPath

/// XSLT 3.0 §9.7 STATIC EXPRESSIONS: the static variables and parameters
/// a stylesheet declares (`static="yes"`), and the one evaluator for the
/// expressions that may read them — a static variable's `select` and a
/// SHADOW ATTRIBUTE's value template (§3.13.2) — and the third kind,
/// `[xsl:]use-when` (§3.13.1, `includes`).
///
/// THE ONE OWNER of what a static expression sees. Its static context is
/// the spec's table, not the stylesheet's: the namespaces in scope at the
/// element; the default element namespace of the element's raw
/// `xpath-default-namespace` (unshadowed — a shadow `_xpath-default-namespace`
/// is itself evaluated here, and reading it to evaluate itself would
/// recurse); the BUILT-IN functions only ("stylesheet functions are not
/// included in the context"); and as in-scope variables, "the static
/// variables ... whose declarations occur prior to the element containing
/// the static expression in stylesheet tree order". No context item.
///
/// A variable that is not static — or a static one declared later — is
/// therefore not in scope, and a reference to it is XPST0008, the XPath
/// static error for an undeclared variable; §9.7: "If a static error is
/// present in a static expression, it is treated in the same way as any
/// other static error in the stylesheet module."
///
/// Tree order falls out of WHEN `declare` is called: each walk over the
/// module tree (the function pre-pass, then the compile) reads the
/// top-level declarations in document order and recurses into an
/// included or imported module at the point of its declaration, which is
/// exactly "all xsl:import and xsl:include declarations replaced by the
/// declarations in the imported or included stylesheet module". Each walk
/// starts from a fresh scope (`fresh()`), so neither sees the other's
/// bindings early.
///
/// A reference, not a value: every module's compile appends to one scope.
/// Locked for the same reason as `CompileContext.NameLedger`.
final class StaticScope: @unchecked Sendable {
    /// Externally supplied static parameters, by name as written.
    let supplied: [String: XDMSequence]

    private let lock = NSLock()
    private var bound: [String: Binding] = [:]
    /// The import units (a module and the modules it includes) whose walk
    /// is in progress, outermost first; 0 is the principal module's. A
    /// unit no longer open was walked earlier and imported, so everything
    /// declared in it has LOWER import precedence than what is declared
    /// now; an open unit other than the innermost imported the current
    /// one, so its declarations have HIGHER precedence.
    private var openUnits: [Int] = [0]
    private var nextUnit = 1

    /// One static declaration as bound: its value, the import unit that
    /// declared it, and what §9.6's consistency rule compares.
    private struct Binding {
        let value: XDMSequence
        let unit: Int
        let isParameter: Bool
        /// False for a parameter whose value was supplied externally.
        let initialized: Bool
    }

    init(supplied: [String: XDMSequence] = [:]) { self.supplied = supplied }

    /// The same supplied parameters, nothing yet declared.
    func fresh() -> StaticScope { StaticScope(supplied: supplied) }

    /// The static variables in scope: per name, the declaration with the
    /// highest import precedence seen so far (see `declare`).
    var variables: [String: XDMSequence] {
        lock.lock(); defer { lock.unlock() }
        return bound.mapValues(\.value)
    }

    /// Walk an IMPORTED module's tree inside BODY: its declarations, and
    /// those of the modules it includes, form one import unit below the
    /// importing one. (An included module is walked without this: it is
    /// part of the including module's unit, at the same precedence.)
    func importing<T>(_ body: () throws -> T) rethrows -> T {
        lock.lock()
        let unit = nextUnit
        nextUnit += 1
        openUnits.append(unit)
        lock.unlock()
        defer { lock.lock(); openUnits.removeLast(); lock.unlock() }
        return try body()
    }

    /// The scope of the compile in progress, or an empty one outside a
    /// compile (a caller of the attribute door with no stylesheet).
    static var current: StaticScope {
        StylesheetCompiler.CompileContext.staticScope ?? StaticScope()
    }

    // MARK: - Declarations

    /// True when ELEMENT (a top-level xsl:variable or xsl:param) is a
    /// static declaration. `static` is read through the attribute door,
    /// so `_static="{…}"` decides it as well (shadow-002).
    static func isStatic(_ element: any XDMNode) throws -> Bool {
        guard let raw = try StylesheetCompiler.attribute(element, "static") else { return false }
        return try StylesheetCompiler.booleanAttribute(raw, "static", on: element)
    }

    /// Declare ELEMENT, a static variable or parameter, and return its
    /// value: a supplied value for a parameter that has one, else its
    /// `select` evaluated as a static expression (in the scope BEFORE
    /// this declaration — "a static variable is not in scope within its
    /// own declaration"), else the empty string a declaration with
    /// neither select nor content has (§9.3). A required static parameter
    /// with no supplied value is XTDE0050.
    ///
    /// Duplicates, §9.6: "If two static variables declared within the
    /// same package have the same name, the one that has higher import
    /// precedence is used ... However, if the declaration with higher
    /// import precedence occurs after the one with lower import precedence
    /// in stylesheet tree order, then the two declarations must be
    /// consistent" — XTSE3450 when not. A later declaration at the SAME
    /// precedence (an included module) replaces the earlier one, as before.
    @discardableResult
    func declare(_ element: any XDMNode) throws -> XDMSequence {
        guard let rawName = try StylesheetCompiler.attribute(element, "name") else {
            throw XSLTError.missingAttribute(
                element: "xsl:\(element.nodeName?.localName ?? "variable")", attribute: "name")
        }
        let name = StylesheetCompiler.trimmed(rawName)
        let isParameter = element.nodeName?.localName == "param"
        let select = try StylesheetCompiler.attribute(element, "select")
        let required = try StylesheetCompiler.attribute(element, "required")
            .map { try StylesheetCompiler.booleanAttribute($0, "required", on: element) } ?? false
        try Self.refuseContent(of: element, name: name, select: select, required: required)
        let type = try StylesheetCompiler.attribute(element, "as")
            .map { try StylesheetCompiler.sequenceType($0, on: element) }
        let value: XDMSequence
        var initialized = true
        if isParameter, let given = supplied[name] {
            value = try Self.typed(given, type, supplied: true, name: name)
            initialized = false
        } else if isParameter, required {
            throw XDMError(ErrorCode("XTDE0050"),
                           "required static parameter $\(name) was not supplied")
        } else if let select {
            value = try Self.typed(try evaluate(select, on: element), type, supplied: false, name: name)
        } else if let type {
            // §9.2.2: the implicit default "is the empty sequence if there
            // is an as attribute"; one the type does not admit makes the
            // parameter IMPLICITLY MANDATORY, and an unsupplied mandatory
            // stylesheet parameter is XTDE0050 ("If the parameter is a
            // static parameter then the value must be supplied prior to
            // the static analysis phase").
            guard type.matches([], in: .builtins) else {
                throw XDMError(ErrorCode("XTDE0050"),
                               "static parameter $\(name) is implicitly mandatory "
                               + "(its type does not admit the empty sequence) and was not supplied")
            }
            value = []
        } else {
            value = [.atomic(.string(""))]      // "a zero-length string if not"
        }
        let binding = Binding(value: value, unit: 0, isParameter: isParameter,
                              initialized: initialized)
        try bind(name, binding)
        return binding.value
    }

    /// §9.6: "When the attribute static="yes" is specified, the xsl:variable
    /// or xsl:param element must have empty content. In the case of
    /// xsl:variable the select attribute must be present" — XTSE0010, as
    /// for an explicitly mandatory parameter with a select (§9.2.2: "the
    /// xsl:param element must be empty and must not have a select
    /// attribute"). A select AND content is XTSE0620, the rule for every
    /// variable-binding element. Content is what the children door keeps
    /// (use-when applies) less whitespace text.
    private static func refuseContent(of element: any XDMNode, name: String,
                                      select: String?, required: Bool) throws {
        let content = try StylesheetCompiler.children(of: element).contains {
            $0.nodeKind == .element || ($0.nodeKind == .text && !$0.stringValue.allSatisfy(\.isWhitespace))
        }
        let what = "static xsl:\(element.nodeName?.localName ?? "variable") $\(name)"
        if content && select != nil {
            throw XSLTError.staticError(ErrorCode("XTSE0620"),
                                        "\(what) has both a select attribute and content")
        }
        if content {
            throw XSLTError.staticError(.XTSE0010, "\(what) must have empty content")
        }
        if element.nodeName?.localName == "variable", select == nil {
            throw XSLTError.staticError(.XTSE0010, "\(what) must have a select attribute")
        }
        if required, select != nil {
            throw XSLTError.staticError(.XTSE0010,
                                        "\(what) is required and so must not have a select attribute")
        }
    }

    /// THE SEAM for a static declaration's `as` type: VALUE converted to
    /// TYPE by the function conversion rules (XSLT 3.0 §9.3: "the supplied
    /// value is converted to the required type using the function
    /// conversion rules"), through XPath's one implementation. A failure
    /// is the XSLT type error for where the value came from: XTTE0590
    /// ("the conversion of the supplied value of a parameter to its
    /// required type fails") for an externally supplied value, XTTE0570
    /// ("the supplied value of a variable cannot be converted to the
    /// required type") for one the declaration computed. No `as`: the
    /// value as it is.
    static func typed(_ value: XDMSequence, _ type: SequenceType?, supplied: Bool,
                      name: String) throws -> XDMSequence {
        guard let type else { return value }
        do {
            return try Coercion.convert(value, to: type,
                                        function: QName(namespaceURI: "", localName: name),
                                        position: 0, in: StylesheetCompiler.CompileContext.functions)
        } catch let error as XDMError {
            throw XDMError(ErrorCode(supplied ? "XTTE0590" : "XTTE0570"),
                           "static \(supplied ? "parameter" : "variable") $\(name): \(error.message)")
        }
    }

    private func bind(_ name: String, _ declared: Binding) throws {
        lock.lock()
        let unit = openUnits.last ?? 0
        let earlier = bound[name]
        let open = openUnits
        lock.unlock()
        let binding = Binding(value: declared.value, unit: unit,
                              isParameter: declared.isParameter, initialized: declared.initialized)
        if let earlier, earlier.unit != unit {
            // An earlier declaration in a unit still open: it imported
            // this one and has the higher precedence, so it stays.
            if open.contains(earlier.unit) { return }
            // An earlier declaration in a closed (imported) unit: lower
            // precedence, so this one wins — and must be consistent.
            guard try Self.consistent(earlier, binding) else {
                throw XSLTError.staticError(ErrorCode("XTSE3450"),
                    "static variable $\(name) is inconsistent with an earlier declaration "
                    + "of lower import precedence")
            }
        }
        lock.lock(); defer { lock.unlock() }
        bound[name] = binding
    }

    /// §9.6: "(a) they are either both xsl:variable elements, or both
    /// xsl:param elements, and (b) if the variables are initialized ...
    /// then the values of both variables must be identical, and must not
    /// contain function items." Identical is fn:deep-equal (identicalFO30
    /// links there), the library's own rather than re-derived.
    private static func consistent(_ a: Binding, _ b: Binding) throws -> Bool {
        guard a.isParameter == b.isParameter else { return false }
        guard a.initialized && b.initialized else { return true }
        func hasFunction(_ value: XDMSequence) -> Bool {
            // maps and arrays are function items too (XDM 3.1 §2.8.1)
            value.contains {
                switch $0 {
                case .function, .map, .array: return true
                // a JNode is a GNode, no function item (spec:xdm-40#generic-nodes “Generic Nodes (GNodes)”); XSLT
                // 3.0 never holds one (plan-0053)
                case .atomic, .node, .jnode: return false
                }
            }
        }
        if hasFunction(a.value) || hasFunction(b.value) { return false }
        guard let deepEqual = FunctionLibrary.lookup(localName: "deep-equal", arity: 2) else {
            throw XDMError(.XPST0017, "fn:deep-equal is not available")
        }
        return try deepEqual.implementation([a.value, b.value], XPathEnvironment())
            .effectiveBooleanValue()
    }

    // MARK: - Conditional element inclusion

    /// False when NODE is "effectively excluded from the stylesheet
    /// module" (XSLT 3.0 §3.13.1): an element whose use-when condition
    /// has an effective boolean value of false. The condition is
    /// `use-when` on an element in the XSLT namespace — read through the
    /// attribute door, so `_use-when` computes it (shadow-005) — and
    /// `xsl:use-when` on "a literal result element, or any other element
    /// within a stylesheet module that is not in the XSLT namespace".
    ///
    /// The condition is a static expression ("follows the rules for
    /// static expressions, including the rules for handling errors"), so
    /// it is evaluated by `evaluate` below in this scope's static context:
    /// a non-static variable is XPST0008, a stylesheet function XPST0017,
    /// the context item absent (XPDY0002), each raised as the static
    /// error it is. The one seam for the decision: `StylesheetCompiler
    /// .forEachChild(of:_:)` is its only caller.
    func includes(_ node: any XDMNode) throws -> Bool {
        guard node.nodeKind == .element else { return true }
        guard let condition = try StylesheetCompiler.standardAttribute(node, "use-when")
        else { return true }
        return try evaluate(condition, on: node).effectiveBooleanValue()
    }

    // MARK: - Evaluation

    /// A static XPath expression written on ELEMENT.
    func evaluate(_ source: String, on element: any XDMNode) throws -> XDMSequence {
        let ir = try XPathParser.parse(source, namespaces: StylesheetCompiler.staticNamespaces(element),
                                       defaultElementNamespace: Self.defaultElementNamespace(element),
                                       functions: .builtins)
        return try XPathEvaluator.eval(ir, environment(on: element))
    }

    /// A SHADOW ATTRIBUTE's value template, evaluated: §3.13.2, "a value
    /// template in which all expressions enclosed between curly braces
    /// must be static expressions. The value V is the result of
    /// evaluating the value template." Each expression's value is joined
    /// as any value template's is (§5.7.2: separator a single space).
    func evaluateShadow(_ source: String, on element: any XDMNode) throws -> String {
        let template = try AttributeValueTemplate.parse(
            source, namespaces: StylesheetCompiler.staticNamespaces(element),
            defaultElementNamespace: Self.defaultElementNamespace(element),
            functions: .builtins)
        let environment = environment(on: element)
        var out = ""
        for part in template.parts {
            switch part {
            case .literal(let text): out += text
            case .expression(let ir):
                out += Transformer.simpleContentString(try XPathEvaluator.eval(ir, environment),
                                                       separator: " ")
            }
        }
        return out
    }

    private func environment(on element: any XDMNode) -> XPathEnvironment {
        var environment = XPathEnvironment(variables: variables)
        environment.staticNamespaces = StylesheetCompiler.staticNamespaces(element)
        environment.staticBaseURI = StylesheetCompiler.staticBaseURI(of: element)
        environment.functions = .builtins
        return environment
    }

    /// `xpath-default-namespace` from ELEMENT or its nearest ancestor that
    /// carries it, read RAW (see the type's note), or the null namespace.
    static func defaultElementNamespace(_ element: any XDMNode) -> String {
        var node: (any XDMNode)? = element
        while let current = node {
            if current.nodeKind == .element,
               let declared = StylesheetCompiler.unshadowedStandardAttribute(current, "xpath-default-namespace") {
                return declared
            }
            node = current.parent
        }
        return ""
    }
}
