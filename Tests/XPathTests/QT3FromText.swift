import Foundation
import XQueryParser

/// plan-0036 H3(a): the universe with its IR taken from the TEXT. Each
/// case body and each assertion operand the export carries IR for is read
/// by the generated parser in XPath mode (XQueryParser, the CL engine's
/// grammar JSON and PARSE-XPATH-31's actions), written to the wire by the
/// exporter's IR->JSON in the case's static context, and put where the
/// export's IR was — so the same decoder, environment and judge run on it,
/// and the run can be diffed with the export's by case id.
///
/// An expression the parser refuses is written as the static error it
/// raised (the export's own form for a refusal); one it has no IR for
/// keeps no IR, and is counted unsupported.
enum QT3FromText {
    /// MODE: XPath 3.1's grammar, or the XPath 4.0 mode (plan-0046 S6, the
    /// qt4tests universe read by the generated XPath 4.0 parser).
    static func rewrite(_ export: QT3Export, mode: Mode = .xpath) -> [[String: Any]] {
        XQueryReader.onParserStack {
            export.cases.map { rewrite($0, export, mode: mode) }
        }
    }

    static func rewrite(_ testCase: [String: Any], _ export: QT3Export, mode: Mode = .xpath) -> [[String: Any]].Element {
        var c = testCase
        let namespaces = ((testCase["env"] as? String).flatMap { export.environments[$0] }?["namespaces"] as? [[String]]) ?? []
        // behind the environment's, the route's prefixes in an XQuery-only set
        // (cl plan-0220's "static-namespaces", decision 344)
        let route = (testCase["static-namespaces"] as? [[String]] ?? []).filter { $0.count == 2 }.map { ($0[0], $0[1]) }
        var statics = Statics(namespaces: namespaces.filter { $0.count == 2 && !$0[0].isEmpty }.map { ($0[0], $0[1]) }
                                  + route + implicitNamespaces,
                              defaultElementNamespace: namespaces.first { $0.count == 2 && $0[0].isEmpty }?[1] ?? "")
        // the 4.0 run's wire carries what the CL exporter's drops: a
        // binding's declared type and its :over (plan-0046 S6)
        statics.marksWrittenNames = mode == .xpath40
        let xml11 = (testCase["dependencies"] as? [String: Any])?["xml-version"] as? String == "1.1"
        if let ir = testCase["ir"], !(ir is NSNull), let text = testCase["expr"] as? String {
            c["ir"] = wire(text, xml11, statics, mode: mode) ?? NSNull()
        }
        if let expect = testCase["expect"] as? [String: Any] {
            c["expect"] = rewriteOperands(expect, xml11, statics, mode: mode)
        }
        return c
    }

    /// The operands the parity run reads (eq, deep-equal, permutation,
    /// assert), at any depth of an all-of or any-of.
    static func rewriteOperands(_ expect: [String: Any], _ xml11: Bool, _ statics: Statics,
                                mode: Mode = .xpath) -> [String: Any] {
        var e = expect
        if let kind = e["kind"] as? String, ["eq", "deep-equal", "permutation", "assert"].contains(kind),
           let text = e["value"] as? String, let ir = e["ir"], !(ir is NSNull) {
            e["ir"] = wire(text, xml11, statics, mode: mode) ?? NSNull()
        }
        if let parts = e["parts"] as? [[String: Any]] {
            e["parts"] = parts.map { rewriteOperands($0, xml11, statics, mode: mode) }
        }
        return e
    }

    /// TEXT's IR on the wire, as JSONSerialization reads the export's
    /// (through QT3Export.exactIntegers, so a long integer keeps its
    /// digits); nil when the parser has no IR for it.
    static func wire(_ text: String, _ xml11: Bool, _ statics: Statics, mode: Mode = .xpath) -> Any? {
        let json: JSON
        do {
            json = try statics.ir(try XQueryReader.readHere(text, mode: mode, xml11: xml11).0)
        } catch let e as ReadError where e.code != "unsupported" && e.code != "internal" {
            json = .object([("h", .string("static-error")), ("a", .array([.string(e.code)]))])
        } catch {
            return nil
        }
        return try? JSONSerialization.jsonObject(with: QT3Export.exactIntegers(Data(json.text.utf8)),
                                                 options: [.fragmentsAllowed])
    }
}
