import Foundation

/// plan-0036's parity run, shared by the xquery-parity tool and the tests:
/// an export's expressions read by the generated parser, written by the
/// ported IR->JSON in each row's static context, and compared with the IR
/// the export carries, node by node.
///
/// XQuery (qt3-xquery-cases.json, the CL reader's IR): each row's "ir" and
/// the module members the exporter writes beside it ("namespaces",
/// "language", "settings", "library", "prolog", "externals"), and each
/// imported library module. XPath (qt3-universe.json, the CL XPath
/// parser's IR): every case body, every assertion operand that carries
/// IR, every environment select.
///
/// Rust's crates/xpath-ir/src/parse/parity.rs (plan-0030) is the model.
///
/// The technique: spec:doc-swift-grammar#two-readers (implements) “Two readers check each other”.
public enum Parity {
    public enum Outcome: Sendable {
        case same
        /// The first path that differs, and both sides there.
        case differs(String)
        /// The parse has no IR for it: a production with no action, or an
        /// internal refusal.
        case unsupported(String)
        /// The export carries no IR for it.
        case noOracle
        /// cl plan-0490: a form of the XQuery Update Facility, in the row's
        /// `expr' or in one of its `steps', refused by its name (the
        /// reader's `xqufEval' refusal); the form named.
        case refused(String)

        public var label: String {
            switch self {
            case .same: return "same"
            case .differs: return "differs"
            case .unsupported: return "unsupported"
            case .noOracle: return "no-oracle"
            case .refused: return "refused-by-name"
            }
        }

        public var detail: String {
            switch self {
            case .differs(let d), .unsupported(let d), .refused(let d): return d
            default: return ""
            }
        }
    }

    public struct Row: Sendable {
        /// body, operand, select
        public let kind: String
        public let set: String
        public let name: String
        public let outcome: Outcome
    }

    /// The first path at which OURS and THEIRS differ (JSON.firstDifference).
    public static func firstDifference(_ path: String, _ ours: JSON, _ theirs: JSON) -> String? {
        JSON.firstDifference(path, ours, theirs)
    }

    static func pairs(_ j: JSON?) -> [(String, String)] {
        (j?.array ?? []).compactMap { p in
            guard let a = p.array, a.count == 2, let x = a[0].string, let y = a[1].string else { return nil }
            return (x, y)
        }
    }

    static func s(_ j: JSON, _ k: String) -> String { j[k]?.string ?? "" }

    static func xml11(_ c: JSON) -> Bool { c["dependencies"]?["xml-version"]?.string == "1.1" }

    static func staticError(_ code: String) -> JSON {
        .object([("h", .string("static-error")), ("a", .array([.string(code)]))])
    }

    static func environmentNamespaces(_ doc: JSON, _ c: JSON) -> [(String, String)] {
        guard let e = c["env"]?.string, let env = doc["environments"]?[e] else { return [] }
        return pairs(env["namespaces"])
    }

    /// One XQuery row: its members as this port writes them, or the
    /// refusal's text.
    public static func xqueryMembers(_ doc: JSON, _ c: JSON) -> Result<[(String, JSON)], ParityFailure> {
        let expr = s(c, "expr")
        let envns = environmentNamespaces(doc, c)
        let defaultElement = envns.first { $0.0.isEmpty }?.1 ?? ""
        let ns = envns.filter { !$0.0.isEmpty }
        let ir: Sx, bindings: [(String, String)]
        do {
            (ir, bindings) = try XQueryReader.readHere(expr, mode: .xquery, xml11: xml11(c))
        } catch let e as ReadError {
            if e.code == "unsupported" || e.code == "internal" { return .failure(ParityFailure(e.message)) }
            // cl plan-0490: a form of the XQuery Update Facility, refused by its name
            if e.code == xqufEval { return .failure(ParityFailure("\(xqufEval): \(e.message)")) }
            return .success([("ir", staticError(e.code))])
        } catch {
            return .failure(ParityFailure("\(error)"))
        }
        var namespaces = ns
        if ir.isForm("module"), let p = ir.getf(1, "prefix")?.string, let u = ir.getf(1, "uri")?.string {
            namespaces.append((p, u))
        }
        namespaces += bindings
        let statics = Statics(namespaces: namespaces + xqueryPredeclaredNamespaces + implicitNamespaces,
                              defaultElementNamespace: defaultElement)
        do {
            let m = try statics.moduleJSON(ir)
            var out: [(String, JSON)] = []
            if !bindings.isEmpty {
                out.append(("namespaces", .array(bindings.map { .array([.string($0.0), .string($0.1)]) })))
            }
            out += withModuleDefaults(doc, m.members)
            out.append(("ir", m.body ?? .null))
            return .success(out)
        } catch let u as Untranslatable {
            return .failure(ParityFailure("untranslatable \(u.what)"))
        } catch {
            return .failure(ParityFailure("\(error)"))
        }
    }

    public struct ParityFailure: Error, Sendable {
        public let message: String
        init(_ message: String) { self.message = message }
    }

    /// cl plan-0548 (decisions 906, 907): the settings a module that
    /// declares none carries in the export that states them — the update
    /// export from version 3, written with the update facility on, where
    /// every module, main or library, carries the facility's default
    /// revalidation mode, skip, in its own static context (XQUF 3.0 §5.6,
    /// CL's XQ::*MODULE-DEFAULT-SETTINGS*). None for the XQuery export
    /// (written with the facility off) or an update export before version 3.
    public static func moduleDefaults(_ doc: JSON) -> [(String, String)] {
        guard doc["format"]?.string == "xquf-cases", let v = doc["version"], let n = Int(v.text), n >= 3 else { return [] }
        return [("revalidation", "skip")]
    }

    /// MEMBERS (a module's, as Statics.moduleJSON writes them) with each of
    /// `moduleDefaults' the module does not declare set last in its
    /// "settings" — innermost, as CL's stamp chain orders it — the member
    /// made, after "language", when it has none.
    static func withModuleDefaults(_ doc: JSON, _ members: [(String, JSON)]) -> [(String, JSON)] {
        let defaults = moduleDefaults(doc)
        if defaults.isEmpty { return members }
        var members = members
        let at: Int
        if let i = members.firstIndex(where: { $0.0 == "settings" }) {
            at = i
        } else {
            at = members.first?.0 == "language" ? 1 : 0
            members.insert(("settings", .object([])), at: at)
        }
        var settings = members[at].1.members ?? []
        for (k, v) in defaults where !settings.contains(where: { $0.0 == k }) {
            settings.append((k, .string(v)))
        }
        members[at].1 = .object(settings)
        return members
    }

    static let moduleMembers = ["namespaces", "language", "settings", "library", "prolog", "externals", "ir"]

    /// CASE-MODULES-JSON's "module" (or "refused") for one library module
    /// file: read as PARSE-XQUERY reads it, written in its own static
    /// context (its prefix, its prolog's bindings, the predeclared and
    /// implicit ones).
    /// SETTINGS: with the library's own settings as its module's "settings",
    /// which the CL export writes since cl plan-0548 (decision 907).
    public static func libraryModuleMembers(_ text: String, xml11: Bool, settings: Bool = false) -> [(String, JSON)] {
        let ir: Sx, bindings: [(String, String)]
        do {
            (ir, bindings) = try XQueryReader.readHere(text, mode: .xquery, xml11: xml11)
        } catch let e as ReadError {
            return [("module", .null), ("refused", .string(e.code))]
        } catch {
            return [("module", .null), ("refused", .string("\(error)"))]
        }
        var namespaces: [(String, String)] = []
        if ir.isForm("module"), let p = ir.getf(1, "prefix")?.string, let u = ir.getf(1, "uri")?.string {
            namespaces.append((p, u))
        }
        namespaces += bindings
        var statics = Statics(namespaces: namespaces + xqueryPredeclaredNamespaces + implicitNamespaces,
                              defaultElementNamespace: "")
        statics.writesLibrarySettings = settings
        do {
            return [("module", .object(try statics.moduleJSON(ir).members))]
        } catch {
            return [("module", .null), ("refused", .string("untranslatable \((error as? Untranslatable)?.what ?? "\(error)")"))]
        }
    }

    static func modulesDifference(_ doc: JSON, _ c: JSON) -> String? {
        guard let theirs = c["modules"]?.array else { return nil }
        for (i, m) in theirs.enumerated() {
            guard let file = m["file"]?.string else { continue }  // no file to read: not a parse
            guard let b64 = doc["documents"]?[file]?["base64"]?.string, let bytes = Data(base64Encoded: b64) else {
                return "modules[\(i)]: no document \(file)"
            }
            let text = String(decoding: bytes, as: UTF8.self)
            // cl plan-0548 (decision 907): the export writes a library's own
            // settings from then on, so they are compared when its module
            // carries them; an export from before writes none
            let carried = m["module"]?["settings"] != nil
            var ours = libraryModuleMembers(text, xml11: xml11(c), settings: carried)
            if carried {
                ours = ours.map { k, v in
                    if k == "module", let members = v.members { return (k, .object(withModuleDefaults(doc, members))) }
                    return (k, v)
                }
            }
            for (k, v) in ours {
                if let d = firstDifference("modules[\(i)].\(k)", v, m[k] ?? .null) { return d }
            }
        }
        return nil
    }

    /// Every row of an XQuery export (call on the parser's stack).
    public static func xqueryRows(_ doc: JSON) -> [Row] {
        var rows: [Row] = []
        for c in doc["cases"]?.array ?? [] {
            rows.append(Row(kind: "body", set: s(c, "set"), name: s(c, "name"), outcome: xqueryOutcome(doc, c)))
        }
        return rows
    }

    public static func xqueryOutcome(_ doc: JSON, _ c: JSON) -> Outcome {
        if let refused = stepsRefused(doc, c) { return refused }
        guard let theirsIR = c["ir"], !theirsIR.isNull else { return .noOracle }
        let ours: [(String, JSON)]
        switch xqueryMembers(doc, c) {
        case .failure(let f) where f.message.hasPrefix(xqufEval): return .refused(f.message)
        case .failure(let f): return .unsupported(f.message)
        case .success(let m): ours = m
        }
        let theirsStatic = theirsIR["h"]?.string == "static-error"
        for k in moduleMembers {
            if theirsStatic && k != "ir" { continue }
            let o = ours.first { $0.0 == k }?.1
            if theirsStatic && o == nil { continue }
            let t = c[k]
            if o == nil && t == nil { continue }
            if let d = firstDifference(k, o ?? .null, t ?? .null) { return .differs(d) }
        }
        if !theirsStatic, let d = modulesDifference(doc, c) { return .differs(d) }
        return .same
    }

    /// cl plan-0490 (decision 791): a multi-step row's `steps' (the update
    /// export's earlier queries) read in order before its `expr' is
    /// compared. A step has no IR oracle (cl plan-0489 S1): it is read, and
    /// the first one the reader refuses decides the row — by the facility's
    /// name, or unsupported. nil when every step reads.
    static func stepsRefused(_ doc: JSON, _ c: JSON) -> Outcome? {
        guard case .object(let members) = c else { return nil }
        for (i, step) in (c["steps"]?.array ?? []).enumerated() {
            let row = JSON.object(members.filter { $0.0 != "expr" } + [("expr", step)])
            if case .failure(let f) = xqueryMembers(doc, row) {
                return f.message.hasPrefix(xqufEval) ? .refused("step \(i + 1): \(f.message)")
                                                    : .unsupported("step \(i + 1): \(f.message)")
            }
        }
        return nil
    }

    /// One XPath expression read in XPath mode and written in STATICS
    /// (call on the parser's stack).
    public static func xpathJSON(_ text: String, xml11: Bool, _ statics: Statics,
                                 mode: Mode = .xpath) -> Result<JSON, ParityFailure> {
        let ir: Sx
        do {
            ir = try XQueryReader.readHere(text, mode: mode, xml11: xml11).0
        } catch let e as ReadError {
            if e.code == "unsupported" || e.code == "internal" { return .failure(ParityFailure(e.message)) }
            return .success(staticError(e.code))
        } catch {
            return .failure(ParityFailure("\(error)"))
        }
        do {
            return .success(try statics.ir(ir))
        } catch {
            return .failure(ParityFailure("untranslatable \((error as? Untranslatable)?.what ?? "\(error)")"))
        }
    }

    static func compare(_ ours: Result<JSON, ParityFailure>, _ theirs: JSON) -> Outcome {
        switch ours {
        case .failure(let f): return .unsupported(f.message)
        case .success(let o): return firstDifference("ir", o, theirs).map(Outcome.differs) ?? .same
        }
    }

    static func operands(_ e: JSON, _ acc: inout [JSON]) {
        if let k = e["kind"]?.string, ["eq", "deep-equal", "permutation", "assert"].contains(k),
           e["value"] != nil, e["ir"] != nil {
            acc.append(e)
        }
        for p in e["parts"]?.array ?? [] { operands(p, &acc) }
    }

    /// An environment's selects that carry IR: (text, IR).
    static func selects(_ env: JSON) -> [(String, JSON)] {
        var out: [(String, JSON)] = []
        for prm in env["params"]?.array ?? [] {
            if let sel = prm["select"]?.string, let ir = prm["ir"], !ir.isNull { out.append((sel, ir)) }
        }
        if let ci = env["context-item"], let sel = ci["select"]?.string, let ir = ci["ir"], !ir.isNull {
            out.append((sel, ir))
        }
        return out
    }

    /// The static context a universe case's expressions are written in: the
    /// environment's prefixes, then the route's in an XQuery-only set (the
    /// row's "static-namespaces", cl plan-0220: K-FunctionProlog-63's
    /// `local'), then the implicit ones.
    public static func xpathStatics(_ doc: JSON, _ c: JSON) -> Statics {
        let envns = environmentNamespaces(doc, c)
        return Statics(namespaces: envns.filter { !$0.0.isEmpty } + pairs(c["static-namespaces"]) + implicitNamespaces,
                       defaultElementNamespace: envns.first { $0.0.isEmpty }?.1 ?? "")
    }

    /// Every expression of an XPath export (call on the parser's stack).
    public static func xpathRows(_ doc: JSON) -> [Row] {
        var rows: [Row] = []
        var seenEnv = Set<String>()
        for c in doc["cases"]?.array ?? [] {
            let statics = xpathStatics(doc, c)
            let set = s(c, "set"), name = s(c, "name")
            let x11 = xml11(c)
            let body: Outcome
            if let t = c["ir"], !t.isNull {
                body = compare(xpathJSON(s(c, "expr"), xml11: x11, statics), t)
            } else {
                body = .noOracle
            }
            rows.append(Row(kind: "body", set: set, name: name, outcome: body))
            var acc: [JSON] = []
            if let e = c["expect"] { operands(e, &acc) }
            for o in acc {
                rows.append(Row(kind: "operand", set: set, name: name,
                                outcome: compare(xpathJSON(s(o, "value"), xml11: x11, statics), o["ir"]!)))
            }
            if let env = c["env"]?.string, seenEnv.insert(env).inserted {
                let e = doc["environments"]?[env] ?? .null
                let est = Statics(namespaces: pairs(e["namespaces"]).filter { !$0.0.isEmpty } + implicitNamespaces,
                                  defaultElementNamespace: "")
                for (sel, ir) in selects(e) {
                    rows.append(Row(kind: "select", set: "env", name: env,
                                    outcome: compare(xpathJSON(sel, xml11: false, est), ir)))
                }
            }
        }
        return rows
    }

    /// Every expression of an XPath export held to the IR of
    /// qt3-xpath-oracle.json (plan-0035; plan-0038 S0): the IR of the CL
    /// engine's XPath mode over the generated XPath 3.1 grammar, where
    /// `xpathRows' holds the export's own (src/parser's). The oracle carries
    /// the IR and the operands' and selects' text; the texts of the bodies
    /// and every static context are the export's, the oracle's cases being
    /// the export's in its order (call on the parser's stack).
    public static func xpathOracleRows(_ doc: JSON, oracle: JSON) -> [Row] {
        var rows: [Row] = []
        var seenEnv = Set<String>()
        let theirs = oracle["cases"]?.array ?? []
        for (i, c) in (doc["cases"]?.array ?? []).enumerated() {
            let statics = xpathStatics(doc, c)
            let set = s(c, "set"), name = s(c, "name")
            let x11 = xml11(c)
            guard i < theirs.count, s(theirs[i], "name") == name, s(theirs[i], "set") == set else {
                rows.append(Row(kind: "body", set: set, name: name, outcome: .unsupported("not the oracle's case \(i)")))
                continue
            }
            let o = theirs[i]
            let body: Outcome
            if let t = o["ir"], !t.isNull {
                body = compare(xpathJSON(s(c, "expr"), xml11: x11, statics), t)
            } else {
                body = .noOracle
            }
            rows.append(Row(kind: "body", set: set, name: name, outcome: body))
            for op in o["operands"]?.array ?? [] {
                guard let t = op["ir"], !t.isNull else {
                    rows.append(Row(kind: "operand", set: set, name: name, outcome: .noOracle))
                    continue
                }
                rows.append(Row(kind: "operand", set: set, name: name,
                                outcome: compare(xpathJSON(s(op, "text"), xml11: x11, statics), t)))
            }
            if let env = c["env"]?.string, seenEnv.insert(env).inserted {
                let e = doc["environments"]?[env] ?? .null
                let est = Statics(namespaces: pairs(e["namespaces"]).filter { !$0.0.isEmpty } + implicitNamespaces,
                                  defaultElementNamespace: "")
                for sel in oracle["environments"]?[env]?.array ?? [] {
                    guard let t = sel["ir"], !t.isNull else { continue }
                    rows.append(Row(kind: "select", set: "env", name: env,
                                    outcome: compare(xpathJSON(s(sel, "text"), xml11: false, est), t)))
                }
            }
        }
        return rows
    }

    /// spec:xquery-40#id-namespaces-and-qnames “Namespaces and QNames”'s prefixes beyond XQuery 3.1's
    /// (+XQUERY-40-PREDECLARED-NAMESPACES+).
    static let xquery40PredeclaredNamespaces: [(String, String)] = [
        ("output", "http://www.w3.org/2010/xslt-xquery-serialization"),
        ("xq", "http://www.w3.org/2012/xquery"),
    ]

    /// The static context a qt4-xpath-oracle.json case was written in
    /// (QT4-ORACLE-ENTRY): its environment's namespaces, behind them — in a
    /// set whose spec names XQuery only — the prefixes XQuery 4.0
    /// predeclares (QT3-XPATH-ROUTE-NAMESPACES), then the implicit ones; the
    /// default element namespace its "" binding. CONTEXT is the case itself:
    /// the oracle writes each case's "namespaces" and "xquery-only" (cl
    /// plan-0054 S6, Q5), which plan-0046 S5 carried in a supplement.
    public static func xpath40Statics(_ context: JSON?) -> Statics {
        let envns = pairs(context?["namespaces"])
        var route = envns.filter { !$0.0.isEmpty }
        if context?["xquery-only"] == .bool(true) {
            route += (xqueryPredeclaredNamespaces + xquery40PredeclaredNamespaces)
                .filter { p in !route.contains { $0.0 == p.0 } }
        }
        return Statics(namespaces: route + implicitNamespaces,
                       defaultElementNamespace: envns.first { $0.0.isEmpty }?.1 ?? "")
    }

    /// Every expression of qt4-xpath-oracle.json read by the XPath 4.0 mode
    /// and held to its "ir" (plan-0046 S5, D2): each case body, each
    /// assertion operand, each environment's selects (read in the static
    /// context of the first case that names the environment, as the
    /// exporter gathered them). A null "ir" is the export's wire gap
    /// (plan-0037 R2): no oracle (call on the parser's stack).
    public static func xpath40OracleRows(_ oracle: JSON) -> [Row] {
        var rows: [Row] = []
        var seenEnv = Set<String>()
        for c in oracle["cases"]?.array ?? [] {
            let set = s(c, "set"), name = s(c, "name")
            let statics = xpath40Statics(c)
            let body: Outcome
            if let t = c["ir"], !t.isNull {
                body = compare(xpathJSON(s(c, "expr"), xml11: false, statics, mode: .xpath40), t)
            } else {
                body = .noOracle
            }
            rows.append(Row(kind: "body", set: set, name: name, outcome: body))
            for op in c["operands"]?.array ?? [] {
                guard let t = op["ir"], !t.isNull else {
                    rows.append(Row(kind: "operand", set: set, name: name, outcome: .noOracle))
                    continue
                }
                rows.append(Row(kind: "operand", set: set, name: name,
                                outcome: compare(xpathJSON(s(op, "text"), xml11: false, statics, mode: .xpath40), t)))
            }
            if let env = c["env"]?.string, seenEnv.insert(env).inserted {
                for sel in oracle["environments"]?[env]?.array ?? [] {
                    guard let t = sel["ir"], !t.isNull else { continue }
                    rows.append(Row(kind: "select", set: "env", name: env,
                                    outcome: compare(xpathJSON(s(sel, "text"), xml11: false, statics, mode: .xpath40), t)))
                }
            }
        }
        return rows
    }

    /// Every universe expression's text and XML version: bodies, the
    /// operands that carry IR, the selects (H4's input).
    public static func universeTexts(_ doc: JSON) -> [(String, Bool)] {
        var out: [(String, Bool)] = []
        var seenEnv = Set<String>()
        for c in doc["cases"]?.array ?? [] {
            let x11 = xml11(c)
            out.append((s(c, "expr"), x11))
            var acc: [JSON] = []
            if let e = c["expect"] { operands(e, &acc) }
            out += acc.map { (s($0, "value"), x11) }
            if let env = c["env"]?.string, seenEnv.insert(env).inserted {
                out += selects(doc["environments"]?[env] ?? .null).map { ($0.0, false) }
            }
        }
        return out
    }
}
