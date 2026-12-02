import XCTest
import XDM
@testable import XPath

/// plan-0094 S1: under XPath 4.0 a function test on a built-in reads F&O
/// 4.0's declared types (as the CL engine's, cl plan-0085 S3, plan-0087 S2),
/// or the arity alone where this parser does not read one of them; never
/// the F&O 3.1 row the 750c870b export now carries for 123 more arities.
final class Declared40Tests: XCTestCase {

    private func eval40(_ source: String) throws -> String {
        try XPathEvaluator.eval(try XPathParser.parse(source, functions: .builtins40), XPathEnvironment(language: .xpath40))
            .map(\.stringValue).joined(separator: " ")
    }

    func testTheDeclaredTypesAreF_O40s() throws {
        guard case .declared(let contains?) = Functions40.declared40("contains", arity: 3) else {
            return XCTFail("contains#3")
        }
        // F&O 3.1: `$collation as xs:string'; F&O 4.0: `xs:string?'
        XCTAssertEqual(contains.parameters[2], SequenceType(.atomic("string"), .optional))
        XCTAssertEqual(FunctionSignatures.table["fn:contains#3"]?.parameters[2], SequenceType(.atomic("string")))
        guard case .declared(let analyze?) = Functions40.declared40("analyze-string", arity: 2) else {
            return XCTFail("analyze-string#2")
        }
        XCTAssertEqual(analyze.result.itemType,
                       .namedNode(.element, QName(namespaceURI: fnNamespace, localName: "analyze-string-result")))
        guard case .declared(let name?) = Functions40.declared40("name", arity: 1) else { return XCTFail("name#1") }
        // xnode()? read as .xnode? since cl plan-0355 (decision 580), as node()? until then
        XCTAssertEqual(name.parameters, [SequenceType(.xnode, .optional)])
        // a choice, which the export's index left out until emitter version 5
        // (cl plan-0105's leftOut, `choice-type': the arity alone) and carries
        // since (cl plan-0218), (xs:string | map(*))? as this port's own
        // reading of the draft read it until plan-0109 S3
        guard case .declared(let formatNumber?) = Functions40.declared40("format-number", arity: 3) else {
            return XCTFail("format-number#3")
        }
        XCTAssertEqual(formatNumber.parameters[2],
                       SequenceType(.choice([.atomic("string"), .map(key: nil, value: nil)]), .optional))
        // F&O 4.0's function type, its parameters named (plan-0094 S3)
        guard case .declared(let fold?) = Functions40.declared40("fold-left", arity: 3) else {
            return XCTFail("fold-left#3")
        }
        XCTAssertEqual(fold.parameters[2], SequenceType(.function(.typed(
            parameters: [SequenceType(.anyItem, .zeroOrMore), SequenceType(.anyItem)],
            result: SequenceType(.anyItem, .zeroOrMore)))))
        // a labeled record type by its name, which the index left out until
        // emitter version 5 (the arity alone) and carries since (cl plan-0218)
        guard case .declared(let random?) = Functions40.declared40("random-number-generator", arity: 1) else {
            return XCTFail("random-number-generator#1")
        }
        XCTAssertEqual(random.result, SequenceType(.labeledRecord("random-number-generator-record")))
        // F&O 4.0 does not declare it at that arity: the 3.1 row stands
        guard case .notDeclared = Functions40.declared40("contains", arity: 4) else { return XCTFail("contains#4") }
    }

    /// plan-0109 S3 (cl plan-0096 Q4): declared40 reads the export's F&O 4.0
    /// index, and absence is unambiguous: a key in `table', its types; in
    /// `leftOut', with its reasons, the arity alone; in neither, not declared.
    /// Since emitter version 5 (cl plan-0149 S2; the export at f6b127b7, cl
    /// plan-0218) every key is in `table': the 82 emitter version 4 left out
    /// (a choice, a labeled record, a GNode, a JNode, an enumeration) are
    /// carried in the ItemType members it writes for them.
    func testTheExportsIndexIsWhatDeclared40Reads() throws {
        XCTAssertEqual(FunctionSignaturesFO40.table.count, 550)
        XCTAssertEqual(FunctionSignaturesFO40.leftOut.count, 0)
        XCTAssertEqual(FunctionSignaturesFO40.table["fn:root#1"]?.parameters, [SequenceType(.gnode, .optional)])
        XCTAssertEqual(FunctionSignaturesFO40.table["fn:parse-uri#1"]?.result,
                       SequenceType(.namedRecord(QName(namespaceURI: fnNamespace, localName: "uri-structure-record")), .optional))
        guard case .choice? = FunctionSignaturesFO40.table["fn:char#1"]?.parameters[0].itemType else {
            return XCTFail("char#1")
        }
        for (local, arity) in [("contains", 3), ("csv-to-xml", 1), ("every", 2),
                               ("root", 1), ("char", 1), ("parse-uri", 1)] {
            guard case .declared(let s?) = Functions40.declared40(local, arity: arity) else { return XCTFail("\(local)#\(arity)") }
            let row = try XCTUnwrap(FunctionSignaturesFO40.table["fn:\(local)#\(arity)"])
            XCTAssertEqual(s.parameters, row.parameters)
            XCTAssertEqual(s.result, row.result)
        }
        // name#1: the index's row with the draft's xnode()? read back as
        // .xnode? (Functions40.fo40Signature; cl plan-0355, decision 580): the
        // index writes it .node(nil)?, which is also .gnode
        guard case .declared(let name?) = Functions40.declared40("name", arity: 1) else { return XCTFail("name#1") }
        XCTAssertEqual(FunctionSignaturesFO40.table["fn:name#1"]?.parameters, [SequenceType(.node(nil), .optional)])
        XCTAssertEqual(name.parameters, [SequenceType(.xnode, .optional)])
        XCTAssertEqual(name.result, FunctionSignaturesFO40.table["fn:name#1"]?.result)
        // fn:concat by the index's variadic rule, xs:anyAtomicType* each
        guard case .declared(let concat?) = Functions40.declared40("concat", arity: 3) else { return XCTFail("concat#3") }
        XCTAssertEqual(concat.parameters, Array(repeating: SequenceType(.atomic("anyAtomicType"), .zeroOrMore), count: 3))
        guard case .notDeclared = Functions40.declared40("contains", arity: 4) else { return XCTFail("contains#4") }
        // the door: every#2's predicate, from the index; transitive-closure#2's
        // GNode callback, left out (no door) until emitter version 5, is
        // carried since (cl plan-0218)
        XCTAssertEqual(Functions40.functionParameters("every", arity: 2).map(\.position), [1])
        XCTAssertEqual(Functions40.functionParameters("transitive-closure", arity: 2).map(\.position), [1])
        // under 4.0 a function test of a kept 3.1 row reads the index's types:
        // format-number#3's $options is a choice, (xs:string | map(*))?, so an
        // xs:integer parameter is not within it — false, as this port's own
        // reading answered at 4becda1, and the arity alone ("true") while the
        // index left the key out (plan-0109 S3 until cl plan-0218)
        XCTAssertEqual(try eval40("format-number#3 instance of function(xs:double?, xs:string, xs:integer) as xs:string"), "false")
    }

    /// plan-0109 S2 (cl plan-0105 Q3): XPath 4.0's `document-node(fn:csv)'
    /// is document-node(element(fn:csv)), and the name is kept, as the
    /// export's index keeps it; a wildcard stays the bare kind. And the 3.1
    /// table's analyze-string rows now carry their element's name too (the
    /// 61e3b4b6 export, plan-0109 S1): a 3.1 function test naming it is true,
    /// false on the 9ab8fc91 file's element().
    func testADocumentTestsNameIsKept() throws {
        let csv = SequenceType(.namedNode(.document, QName(namespaceURI: fnNamespace, localName: "csv")), .optional)
        for arity in [1, 2] {
            guard case .declared(let s?) = Functions40.declared40("csv-to-xml", arity: arity) else {
                return XCTFail("csv-to-xml#\(arity)")
            }
            XCTAssertEqual(s.result, csv, "csv-to-xml#\(arity)")
        }
        XCTAssertEqual(Functions40.declaredType("document-node(*:html)?"), SequenceType(.node(.document), .optional))
        XCTAssertEqual(Functions40.declaredType("document-node(fn:*)?"), SequenceType(.node(.document), .optional))
        XCTAssertEqual(Functions40.declaredType("document-node(element(fn:csv))?"), csv)
        // csv-to-xml is one of this port's own 4.0 rows, which carry no
        // declared signature: a function test of it is answered by the arity
        // alone, the name read or not (plan-0109 S2, measured)
        XCTAssertEqual(try eval40("csv-to-xml#1 instance of function(xs:string?) as document-node(element(fn:other))?"), "true")
        func eval31(_ source: String) throws -> String {
            try XPathEvaluator.eval(try XPathParser.parse(source), XPathEnvironment()).map(\.stringValue).joined()
        }
        XCTAssertEqual(try eval31("analyze-string#2 instance of function(xs:string?, xs:string) as element(fn:analyze-string-result)"), "true")
        XCTAssertEqual(try eval31("analyze-string#2 instance of function(xs:string?, xs:string) as element(fn:other)"), "false")
    }

    func testAFunctionTestUnder40ReadsThem() throws {
        XCTAssertEqual(try eval40("contains#3 instance of function(xs:string?, xs:string?, xs:string?) as xs:boolean"), "true")
        XCTAssertEqual(try eval40("contains#3 instance of function(xs:string?, xs:string?, xs:integer) as xs:boolean"), "false")
        XCTAssertEqual(try eval40("name#1 instance of function(item()) as xs:string"), "false")
        // under 3.1 the 3.1 row's
        XCTAssertEqual(try XPathEvaluator.eval(try XPathParser.parse(
            "contains#3 instance of function(xs:string?, xs:string?, xs:string?) as xs:boolean"), XPathEnvironment())
            .map(\.stringValue), ["false"])
    }

    /// plan-0100 S2: the fifteen prototypes with no parameters have their
    /// return types (tools/fo40-signatures.py read them as "" before), so
    /// under 4.0 a function test of one reads it where the arity alone
    /// answered: fn:true#0 is a function() as xs:boolean and no function()
    /// as xs:string (true before); math:pi and math:e are no fn: row, which
    /// declared40 does not read.
    func testAZeroArityPrototypeReadsItsReturnType() throws {
        for (local, result) in [("true", SequenceType(.atomic("boolean"))), ("position", SequenceType(.atomic("integer"))),
                                ("current-dateTime", SequenceType(.atomic("dateTimeStamp"))),
                                ("static-base-uri", SequenceType(.atomic("anyURI"), .optional)),
                                ("available-environment-variables", SequenceType(.atomic("string"), .zeroOrMore))] {
            guard case .declared(let s?) = Functions40.declared40(local, arity: 0) else { return XCTFail("\(local)#0") }
            XCTAssertEqual(s.parameters, [], local)
            XCTAssertEqual(s.result, result, local)
        }
        XCTAssertFalse(FunctionSignatures40.all.contains { $0.parameters.isEmpty && $0.returns.isEmpty })
        XCTAssertEqual(try eval40("true#0 instance of function() as xs:boolean"), "true")
        XCTAssertEqual(try eval40("true#0 instance of function() as xs:string"), "false")
    }
}
