import Foundation
import XCTest
import XDM
import RelaxNG

/// RN3, performance as a PROPERTY, not a project: for a fixed schema,
/// validation is linear in the document. One growth cell — the document
/// doubled must validate within ~2.5× the time — over Resources/spectest.xml
/// (135 KB) concatenated with itself, against a schema for the test-suite
/// format written for the purpose: interleave in every testCase and a
/// recursive any-element pattern for the schemas and instances it carries,
/// so the derivatives do real work at every node.
final class GrowthTests: XCTestCase {

    static let schema = """
        datatypes xsd = "http://www.w3.org/2001/XMLSchema-datatypes"
        start = suite
        suite = element testSuite {
          (element author { text } | element email { text } | documentation | section | requires | suite | case)*
        }
        documentation = element documentation { text }
        section = element section { text }
        requires = element requires { attribute datatypeLibrary { xsd:anyURI } }
        case = element testCase {
          section* & documentation? & (resource | dir)*
          & requires?
          & (element incorrect { any } | (element correct { any } & element valid { any }* & element invalid { any }*))
        }
        resource = element resource { attribute name { text }, any }
        dir = element dir { attribute name { text }, (resource | dir)* }
        any = element * { attribute * { text }*, (text | any)* }
        """

    /// The suite's body repeated N times inside one testSuite root, its
    /// DOCTYPE kept (an internal entity the body uses).
    static func document(copies n: Int) throws -> TreeNode {
        let text = try String(contentsOf: try SpecSuiteTests.resource("spectest.xml"), encoding: .utf8)
        let open = try XCTUnwrap(text.range(of: "<testSuite>"))
        let close = try XCTUnwrap(text.range(of: "</testSuite>", options: .backwards))
        let body = String(text[open.upperBound..<close.lowerBound])
        return try XMLLoader.load(string: String(text[..<open.lowerBound]) + "<testSuite>"
                                  + String(repeating: body, count: n) + "</testSuite>")
    }

    /// The fastest of five validations, in seconds.
    static func time(_ schema: RelaxNGSchema, _ doc: TreeNode) -> Double {
        (0..<5).map { _ in
            let t = DispatchTime.now().uptimeNanoseconds
            _ = schema.validate(doc)
            return Double(DispatchTime.now().uptimeNanoseconds - t) / 1e9
        }.min()!
    }

    func testValidationIsLinearInTheDocument() throws {
        let schema = try RelaxNGSchema(compact: Self.schema)
        let base = try Self.document(copies: 2)
        let doubled = try Self.document(copies: 4)
        // the cell means nothing unless both are VALID: an invalid document
        // stops at its first error
        XCTAssertTrue(schema.isValid(base), "\(schema.validate(base))")
        XCTAssertTrue(schema.isValid(doubled))
        let t1 = Self.time(schema, base)
        let t2 = Self.time(schema, doubled)
        let line = String(format: "RELAX NG growth: 2 copies %.4f s, 4 copies %.4f s, ratio %.2f", t1, t2, t2 / t1)
        print(line)
        if let out = ProcessInfo.processInfo.environment["RELAXNG_GROWTH_REPORT"] {
            try line.write(toFile: out, atomically: true, encoding: .utf8)
        }
        XCTAssertLessThan(t2 / t1, 2.5, line)
    }
}
