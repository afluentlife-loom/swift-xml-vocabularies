// LAW-STATUS: pending
@testable import XSLT
@testable import XPath
import XCTest
import XDM

/// LAW L8 — what a function item says about itself (docs/function-space-spec.md §4.6, §6.7).
///
/// Ids are an implementation's bookkeeping and the language may not
/// see them: `is` and `deep-equal` behave exactly as before, and
/// `fn:function-name` still answers the QName the author wrote. The
/// one visible change is that TYPED FUNCTION TESTS stop being answered
/// by local name — today `my:abs#1` borrows `fn:abs`'s signature (spec
/// F7, `SequenceType.swift:201`), which is a wrong answer that happens
/// to look right.
final class IdentityTests: XCTestCase {

    private func value(_ expression: String) throws -> String {
        Corpus.canonical(try XPathEvaluator.eval(
            try XPathParser.parse(expression, namespaces: Corpus.namespaces),
            XPathEnvironment()))
    }

    private func run(_ body: String, document: String = "<d><i>1</i><i>2</i></d>") throws -> String {
        try Transformer.transform(stylesheet: Corpus.Sheet.wrap(body), document: document)
    }

    // MARK: - Unchanged

    /// `is` is node identity and nothing else; a function item is not
    /// a node, so it is XPTY0004 — before and after.
    func testIsOnFunctionItemsIsStillATypeError() throws {
        try pendingUntilD()
        XCTAssertThrowsError(try value("abs#1 is abs#1")) { error in
            XCTAssertEqual(Corpus.specCode(of: error), "XPTY0004")
        }
    }

    /// FOTY0015 — `deep-equal` refuses function items. An id would make
    /// an equality easy to offer; the spec does not offer one, so
    /// neither may the implementation.
    func testDeepEqualOnFunctionItemsIsStillFOTY0015() throws {
        try pendingUntilD()
        XCTAssertThrowsError(try value("deep-equal(abs#1, abs#1)")) { error in
            XCTAssertEqual(Corpus.specCode(of: error), "FOTY0015")
        }
    }

    func testFunctionNameAnswersTheQName() throws {
        try pendingUntilD()
        XCTAssertEqual(try value("local-name-from-QName(function-name(abs#1))"),
                       try value("'abs'"))
        XCTAssertEqual(try value("namespace-uri-from-QName(function-name(abs#1))"),
                       try value("'http://www.w3.org/2005/xpath-functions'"))
    }

    /// A variadic id keeps the name of its family and the arity of the
    /// reference (docs/function-space-spec.md §6.1) — the id is `concat`'s, the item is #3.
    func testAVariadicReferenceReportsItsOwnArityAndItsFamilysName() throws {
        try pendingUntilD()
        XCTAssertEqual(try value("local-name-from-QName(function-name(concat#3))"),
                       try value("'concat'"))
        XCTAssertEqual(try value("function-arity(concat#3)"), try value("3"))
        XCTAssertEqual(try value("function-arity(concat#5)"), try value("5"))
    }

    func testAStylesheetFunctionReportsItsOwnName() throws {
        try pendingUntilD()
        XCTAssertEqual(try run("""
          <xsl:function name="my:inc"><xsl:param name="n"/>
            <xsl:value-of select="$n + 1"/></xsl:function>
          <xsl:template match="/"><xsl:value-of
            select="local-name-from-QName(function-name(my:inc#1))"/>/<xsl:value-of
            select="namespace-uri-from-QName(function-name(my:inc#1))"/></xsl:template>
        """), "inc/urn:my")
    }

    /// An inline function has no name (F&O: the empty sequence), and
    /// the space has no row for it — `XDMFunction.id` is nil (§4.6).
    func testAnInlineFunctionHasNoName() throws {
        try pendingUntilD()
        XCTAssertEqual(try value("function-name(function($x) { $x })"), try value("()"))
        XCTAssertEqual(try value("function-arity(function($x, $y) { 1 })"), try value("2"))
    }

    // MARK: - Changed: typed function tests answer from the id

    /// The bug the id fixes. `my:abs#1` is a stylesheet function with
    /// no declared type, so it is `function(item()*) as item()*` and
    /// does NOT match a numeric signature. Today the matcher looks the
    /// name `abs` up in `FunctionSignatures` and answers TRUE — the
    /// right answer to a question about `fn:abs`, asked about somebody
    /// else's function.
    func testAStylesheetFunctionDoesNotBorrowABuiltInsSignature() throws {
        try pendingUntilD()
        XCTAssertEqual(try run("""
          <xsl:function name="my:abs"><xsl:param name="n"/>
            <xsl:value-of select="-$n"/></xsl:function>
          <xsl:template match="/"><xsl:value-of
            select="my:abs#1 instance of function(xs:numeric?) as xs:numeric?"/></xsl:template>
        """), "false")
    }

    /// …and it still matches the type it actually has.
    func testAnUndeclaredStylesheetFunctionMatchesItemStar() throws {
        try pendingUntilD()
        XCTAssertEqual(try run("""
          <xsl:function name="my:abs"><xsl:param name="n"/>
            <xsl:value-of select="-$n"/></xsl:function>
          <xsl:template match="/"><xsl:value-of
            select="my:abs#1 instance of function(item()*) as item()*"/>/<xsl:value-of
            select="my:abs#1 instance of function(*)"/></xsl:template>
        """), "true/true")
    }

    /// With `as` on the declaration and on the parameter, the typed
    /// test answers from what was DECLARED (docs/function-space-spec.md §6.4, §6.5).
    func testADeclaredStylesheetFunctionMatchesItsDeclaredType() throws {
        try pendingUntilD()
        XCTAssertEqual(try run("""
          <xsl:function name="my:len" as="xs:integer">
            <xsl:param name="s" as="xs:string"/>
            <xsl:value-of select="string-length($s)"/></xsl:function>
          <xsl:template match="/"><xsl:value-of
            select="my:len#1 instance of function(xs:string) as xs:integer"/>/<xsl:value-of
            select="my:len#1 instance of function(xs:string) as xs:string"/></xsl:template>
        """), "true/false")
    }

    /// A built-in keeps answering from its emitted signature.
    func testABuiltInStillAnswersFromItsSignature() throws {
        try pendingUntilD()
        XCTAssertEqual(try value("count#1 instance of function(item()*) as xs:integer"),
                       try value("true()"))
        XCTAssertEqual(try value("count#1 instance of function(item()*) as xs:string"),
                       try value("false()"))
    }

    /// A built-in the CL side declares NO signature for answers by
    /// arity alone — the sparse column behaving as the property list
    /// says it should, rather than inventing a type.
    ///
    /// Behind the flag because there is no way to ASK the question
    /// with surviving API: today's `FunctionLibrary.implementedNames`
    /// and `FunctionSignatures.signature(_:arity:)` are both on §6.9's
    /// removal list, so a test written against them would compile now
    /// and stop compiling the day it became meaningful. Which names
    /// have no signature is deliberately not hard-coded: the law reads
    /// the space and picks one, so it survives the table growing.
    #if FUNCTION_SPACE
    func testABuiltInWithoutASignatureAnswersByArityAlone() throws {
        try pendingUntilD()
        let space = FunctionSpace.builtins
        let candidate = (0..<space.count).map { FunctionID(raw: Int32($0)) }.first {
            space.arity(of: $0) == .fixed(1)
                && space.implementation(of: $0) != nil
                && space.signature(of: $0, arity: 1) == nil
                && space.name(of: $0).namespaceURI == fnNamespace
        }
        guard let id = candidate else {
            throw XCTSkip("every implemented unary built-in now has a declared signature")
        }
        let name = space.name(of: id).localName
        XCTAssertEqual(try value("\(name)#1 instance of function(*)"), try value("true()"))
        XCTAssertEqual(try value("\(name)#1 instance of function(item()*) as item()*"),
                       try value("true()"))
    }
    #endif
}
