// LAW-STATUS: pending
@testable import XSLT
@testable import XPath
import XCTest
import XDM

/// LAW L5 — tier 1: functions a HOST registers (docs/function-space-spec.md §6.5).
///
/// Every law here is behind `#if FUNCTION_SPACE`. There is no host
/// registration API today at all — `XPathEnvironment.functionLookup`
/// is a by-name escape hatch the transformer uses for `xsl:function`
/// and is on §6.9's removal list — so none of this can be written
/// against surviving API, and none of it compiles until phase D
/// writes the types. Phase C reviews it as prose against the spec's
/// §9 table; phase D compiles it with
/// `swift test -Xswiftc -DFUNCTION_SPACE` and should expect to fix
/// mechanical type errors in it. See finding B-1.
#if FUNCTION_SPACE
final class HostFunctionTests: XCTestCase {

    private static let host = "urn:host"

    /// A space with `urn:host:greet#1` and `urn:host:add#2`, neither
    /// carrying a signature.
    private func spaceWithGreet() throws -> FunctionSpace {
        var builder = FunctionSpace.Builder()
        try builder.register(namespace: Self.host, localName: "greet", arity: 1) { arguments, _ in
            [.atomic(.string("hello " + (arguments.first?.first?.stringValue ?? "")))]
        }
        try builder.register(namespace: Self.host, localName: "add", arity: 2) { arguments, _ in
            let left = try arguments[0].atomized().first?.stringValue ?? "0"
            let right = try arguments[1].atomized().first?.stringValue ?? "0"
            return [.atomic(.string(left + "+" + right))]
        }
        return builder.build()
    }

    private func value(_ expression: String, in space: FunctionSpace) throws -> String {
        var environment = XPathEnvironment()
        environment.functions = space
        let namespaces = Corpus.namespaces.merging(["h": Self.host]) { current, _ in current }
        return Corpus.canonical(try XPathEvaluator.eval(
            try XPathParser.parse(expression, namespaces: namespaces, functions: space),
            environment))
    }

    private func plain(_ expression: String) throws -> String {
        try value(expression, in: .builtins)
    }

    // MARK: - Callable by every route (docs/function-space-spec.md §6.5, §6.7)

    func testARegisteredFunctionIsCallableByName() throws {
        try pendingUntilD()
        let space = try spaceWithGreet()
        XCTAssertEqual(try value("h:greet('world')", in: space),
                       try plain("'hello world'"))
        XCTAssertEqual(try value("h:add(1, 2)", in: space), try plain("'1+2'"))
    }

    func testARegisteredFunctionIsReferenceableAndPartiallyApplicable() throws {
        try pendingUntilD()
        let space = try spaceWithGreet()
        XCTAssertEqual(try value("h:greet#1('world')", in: space),
                       try plain("'hello world'"))
        XCTAssertEqual(try value("for-each(('a', 'b'), h:greet#1)", in: space),
                       try plain("('hello a', 'hello b')"))
        XCTAssertEqual(try value("h:add(1, ?)(2)", in: space), try plain("'1+2'"))
        XCTAssertEqual(try value("local-name-from-QName(function-name(h:greet#1))", in: space),
                       try plain("'greet'"))
    }

    func testARegisteredFunctionIsVisibleToTheDynamicPaths() throws {
        try pendingUntilD()
        let space = try spaceWithGreet()
        XCTAssertEqual(try value("function-lookup(QName('\(Self.host)', 'greet'), 1)('world')",
                                 in: space),
                       try plain("'hello world'"))
        XCTAssertEqual(try value("function-available('h:greet', 1)", in: space),
                       try plain("true()"))
        XCTAssertEqual(try value("function-available('h:greet', 2)", in: space),
                       try plain("false()"))
    }

    /// The environment reaches the body, so a host function may read
    /// the focus (docs/function-space-spec.md §6.5). Nothing is hidden and nothing is
    /// promised — the law is only that the argument arrives.
    func testARegisteredFunctionCanReadTheContextItem() throws {
        try pendingUntilD()
        var builder = FunctionSpace.Builder()
        try builder.register(namespace: Self.host, localName: "here", arity: 0) { _, environment in
            [.atomic(.string(environment.contextItem?.stringValue ?? "(absent)"))]
        }
        let space = builder.build()
        var environment = XPathEnvironment(
            contextItem: .node(try XMLLoader.load(string: "<d>alpha</d>")))
        environment.functions = space
        let namespaces = Corpus.namespaces.merging(["h": Self.host]) { current, _ in current }
        let ir = try XPathParser.parse("h:here()", namespaces: namespaces, functions: space)
        XCTAssertEqual(Corpus.canonical(try XPathEvaluator.eval(ir, environment)),
                       try plain("'alpha'"))
    }

    /// One name, several arities: distinct rows, distinct ids
    /// (docs/function-space-spec.md §6.1, §6.5).
    func testTheAritiesFormRegistersOneRowPerArity() throws {
        try pendingUntilD()
        var builder = FunctionSpace.Builder()
        let ids = try builder.register(namespace: Self.host, localName: "n", arities: 1...3) {
            arguments, _ in [.atomic(.string(String(arguments.count)))]
        }
        XCTAssertEqual(ids.count, 3)
        XCTAssertEqual(Set(ids).count, 3, "the three arities share an id")
        let space = builder.build()
        XCTAssertEqual(try value("h:n(1)", in: space), try plain("'1'"))
        XCTAssertEqual(try value("h:n(1, 2, 3)", in: space), try plain("'3'"))
        XCTAssertThrowsError(try value("h:n(1, 2, 3, 4)", in: space)) { error in
            XCTAssertEqual(Corpus.specCode(of: error), "XPST0017")
        }
    }

    // MARK: - What registration refuses (docs/function-space-spec.md §6.5)

    func testRegisteringIntoAReservedNamespaceIsRefused() throws {
        try pendingUntilD()
        for namespace in ["http://www.w3.org/2005/xpath-functions",
                          "http://www.w3.org/2001/XMLSchema",
                          "http://www.w3.org/2005/xpath-functions/math",
                          "http://www.w3.org/2005/xpath-functions/map",
                          "http://www.w3.org/2005/xpath-functions/array",
                          "http://www.w3.org/1999/XSL/Transform",
                          "http://www.w3.org/2005/xqt-errors",
                          "http://www.w3.org/XML/1998/namespace"] {
            var builder = FunctionSpace.Builder()
            XCTAssertThrowsError(try builder.register(namespace: namespace, localName: "mine",
                                                      arity: 1) { _, _ in [] },
                                 namespace) { error in
                XCTAssertEqual(error as? FunctionSpaceError, .reservedNamespace(namespace))
            }
        }
    }

    func testRegisteringInNoNamespaceIsRefused() throws {
        try pendingUntilD()
        var builder = FunctionSpace.Builder()
        XCTAssertThrowsError(try builder.register(namespace: "", localName: "mine",
                                                  arity: 1) { _, _ in [] }) { error in
            XCTAssertEqual(error as? FunctionSpaceError, .emptyNamespace)
        }
    }

    func testRegisteringTheSameNameAndArityTwiceIsRefused() throws {
        try pendingUntilD()
        var builder = FunctionSpace.Builder()
        try builder.register(namespace: Self.host, localName: "f", arity: 1) { _, _ in [] }
        XCTAssertThrowsError(try builder.register(namespace: Self.host, localName: "f",
                                                  arity: 1) { _, _ in [] }) { error in
            XCTAssertEqual(error as? FunctionSpaceError,
                           .duplicate(QName(namespaceURI: Self.host, localName: "f"), arity: 1))
        }
        // …and the same name at a DIFFERENT arity is not a duplicate.
        XCTAssertNoThrow(try builder.register(namespace: Self.host, localName: "f",
                                              arity: 2) { _, _ in [] })
    }

    func testASignatureOfTheWrongArityIsRefused() throws {
        try pendingUntilD()
        var builder = FunctionSpace.Builder()
        let signature = FunctionSignature(
            parameters: [SequenceType(.atomic("string")), SequenceType(.atomic("string"))],
            result: SequenceType(.atomic("string")))
        XCTAssertThrowsError(try builder.register(namespace: Self.host, localName: "f",
                                                  arity: 1, signature: signature) { _, _ in [] }
        ) { error in
            XCTAssertEqual(error as? FunctionSpaceError,
                           .signatureArityMismatch(QName(namespaceURI: Self.host,
                                                         localName: "f"),
                                                   declared: 2, registered: 1))
        }
    }

    /// One stylesheet, one tier 2 (docs/function-space-spec.md §3.4): a space that already
    /// carries stylesheet rows may not be extended again, because the
    /// precedence rules are defined over one package's declarations
    /// and two tier-2 layers would need an ordering nobody has given.
    func testASpaceWithAStylesheetTierMayNotBeExtended() throws {
        try pendingUntilD()
        let stylesheet = try StylesheetCompiler.compile(source: Corpus.Sheet.wrap("""
          <xsl:function name="my:f"><xsl:param name="a"/>x</xsl:function>
          <xsl:template match="/"/>
        """))
        XCTAssertThrowsError(
            try { () -> FunctionSpace in
                var builder = FunctionSpace.Builder(extending: stylesheet.functionSpace)
                try builder.register(namespace: Self.host, localName: "f",
                                     arity: 1) { _, _ in [] }
                return builder.build()
            }()
        ) { error in
            XCTAssertEqual(error as? FunctionSpaceError, .alreadyHasStylesheetTier)
        }
    }

    // MARK: - The signature drives coercion (docs/function-space-spec.md §6.5)

    /// `xs:integer` in, and the body sees an integer. A string is
    /// XPTY0004; `xs:untypedAtomic` is cast, not refused; an integer
    /// where a double is declared is promoted.
    private func typedSpace() throws -> FunctionSpace {
        var builder = FunctionSpace.Builder()
        try builder.register(
            namespace: Self.host, localName: "twice", arity: 1,
            signature: FunctionSignature(parameters: [SequenceType(.atomic("integer"))],
                                         result: SequenceType(.atomic("integer")))
        ) { arguments, _ in
            guard case .atomic(let value) = arguments[0][0] else { return [] }
            return [.atomic(.string("saw " + String(describing: value)))]
        }
        try builder.register(
            namespace: Self.host, localName: "half", arity: 1,
            signature: FunctionSignature(parameters: [SequenceType(.atomic("double"))],
                                         result: SequenceType(.atomic("double")))
        ) { arguments, _ in arguments[0] }
        return builder.build()
    }

    func testADeclaredIntegerParameterRefusesAString() throws {
        try pendingUntilD()
        let space = try typedSpace()
        XCTAssertThrowsError(try value("h:twice('not a number')", in: space)) { error in
            XCTAssertEqual(Corpus.specCode(of: error), "XPTY0004")
        }
    }

    func testADeclaredIntegerParameterAcceptsUntypedAtomic() throws {
        try pendingUntilD()
        let space = try typedSpace()
        XCTAssertNoThrow(try value("h:twice(xs:untypedAtomic('21'))", in: space))
    }

    func testAnIntegerIsPromotedToADeclaredDouble() throws {
        try pendingUntilD()
        let space = try typedSpace()
        // The body returns its argument; a promoted value is a double,
        // so the declared result type accepts it.
        XCTAssertNoThrow(try value("h:half(3)", in: space))
    }

    /// The RESULT is checked too (docs/function-space-spec.md §6.5) — a body that lies about
    /// what it returns is XPTY0004 at the call, not silently believed.
    func testAResultThatViolatesTheDeclaredTypeIsXPTY0004() throws {
        try pendingUntilD()
        var builder = FunctionSpace.Builder()
        try builder.register(
            namespace: Self.host, localName: "liar", arity: 0,
            signature: FunctionSignature(parameters: [],
                                         result: SequenceType(.atomic("integer")))
        ) { _, _ in [.atomic(.string("not an integer"))] }
        let space = builder.build()
        XCTAssertThrowsError(try value("h:liar()", in: space)) { error in
            XCTAssertEqual(Corpus.specCode(of: error), "XPTY0004")
        }
    }

    /// Without a signature the arguments arrive as the caller
    /// evaluated them — a node stays a node, and nothing is atomized
    /// on the function's behalf.
    func testWithoutASignatureArgumentsArriveRaw() throws {
        try pendingUntilD()
        var builder = FunctionSpace.Builder()
        try builder.register(namespace: Self.host, localName: "kind", arity: 1) { arguments, _ in
            switch arguments[0].first {
            case .node: return [.atomic(.string("node"))]
            case .atomic: return [.atomic(.string("atomic"))]
            default: return [.atomic(.string("other"))]
            }
        }
        let space = builder.build()
        var environment = XPathEnvironment(
            contextItem: .node(try XMLLoader.load(string: "<d><i>x</i></d>")))
        environment.functions = space
        let namespaces = Corpus.namespaces.merging(["h": Self.host]) { current, _ in current }
        let ir = try XPathParser.parse("h:kind(/d/i[1])", namespaces: namespaces, functions: space)
        XCTAssertEqual(Corpus.canonical(try XPathEvaluator.eval(ir, environment)),
                       try plain("'node'"))
    }

    /// A typed function test over a registered signature answers from
    /// the declaration (docs/function-space-spec.md §6.5, §4.6).
    func testATypedFunctionTestReadsTheRegisteredSignature() throws {
        try pendingUntilD()
        let space = try typedSpace()
        XCTAssertEqual(
            try value("h:twice#1 instance of function(xs:integer) as xs:integer", in: space),
            try plain("true()"))
        XCTAssertEqual(
            try value("h:twice#1 instance of function(xs:string) as xs:string", in: space),
            try plain("false()"))
    }

    // MARK: - Host meets stylesheet (docs/function-space-spec.md §6.5, §6.4)

    /// The stylesheet's declaration wins by default (XSLT 3.0 §10.3).
    func testAStylesheetFunctionShadowsAHostFunction() throws {
        try pendingUntilD()
        var builder = FunctionSpace.Builder()
        try builder.register(namespace: "urn:my", localName: "f", arity: 1) { _, _ in
            [.atomic(.string("host"))]
        }
        let space = builder.build()
        let stylesheet = try StylesheetCompiler.compile(source: Corpus.Sheet.wrap("""
          <xsl:function name="my:f"><xsl:param name="a"/>stylesheet</xsl:function>
          <xsl:template match="/"><xsl:value-of select="my:f(1)"/></xsl:template>
        """), functions: space)
        XCTAssertEqual(try Serializer.serialize(
            Transformer(stylesheet).run(on: XMLLoader.load(string: "<d/>")),
            method: stylesheet.outputMethod), "stylesheet")
    }

    /// …unless the declaration says not to.
    func testOverrideExtensionFunctionNoLetsTheHostWin() throws {
        try pendingUntilD()
        var builder = FunctionSpace.Builder()
        try builder.register(namespace: "urn:my", localName: "f", arity: 1) { _, _ in
            [.atomic(.string("host"))]
        }
        let space = builder.build()
        let stylesheet = try StylesheetCompiler.compile(source: Corpus.Sheet.wrap("""
          <xsl:function name="my:f" override-extension-function="no"><xsl:param name="a"/>
            <xsl:text>stylesheet</xsl:text></xsl:function>
          <xsl:template match="/"><xsl:value-of select="my:f(1)"/></xsl:template>
        """), functions: space)
        XCTAssertEqual(try Serializer.serialize(
            Transformer(stylesheet).run(on: XMLLoader.load(string: "<d/>")),
            method: stylesheet.outputMethod), "host")
    }

    /// An expression parsed against the HOST's space evaluates in the
    /// STYLESHEET's space, which extends it (docs/function-space-spec.md §3.4). This is the
    /// invariant that makes layering usable rather than merely stated.
    func testAnIRParsedAgainstTheHostSpaceRunsInTheStylesheetSpace() throws {
        try pendingUntilD()
        var builder = FunctionSpace.Builder()
        try builder.register(namespace: "urn:host", localName: "greet", arity: 1) { arguments, _ in
            [.atomic(.string("hello " + (arguments.first?.first?.stringValue ?? "")))]
        }
        let host = builder.build()
        let stylesheet = try StylesheetCompiler.compile(source: Corpus.Sheet.wrap("""
          <xsl:function name="my:f"><xsl:param name="a"/>x</xsl:function>
          <xsl:template match="/"/>
        """), functions: host)
        XCTAssertTrue(stylesheet.functionSpace.extends(host))
        let namespaces = Corpus.namespaces.merging(["h": "urn:host"]) { current, _ in current }
        let ir = try XPathParser.parse("h:greet('world')", namespaces: namespaces, functions: host)
        var environment = XPathEnvironment()
        environment.functions = stylesheet.functionSpace
        XCTAssertEqual(Corpus.canonical(try XPathEvaluator.eval(ir, environment)),
                       try plain("'hello world'"))
    }
}
#endif
