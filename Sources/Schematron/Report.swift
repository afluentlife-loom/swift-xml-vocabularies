import XDM

/// The SVRL of one validation, read into values: what fired, what failed,
/// what was reported. Sendable — it holds strings, not nodes — so it can
/// cross to the UI from wherever the validation ran. The SVRL document
/// itself (`SchematronValidation.svrl`) is the full answer; this is the
/// part an editor shows.
public struct SchematronReport: Sendable, Equatable {

    /// One svrl:failed-assert or svrl:successful-report.
    public struct Finding: Sendable, Equatable {
        public enum Kind: String, Sendable { case failedAssert, successfulReport }
        public let kind: Kind
        /// The assertion's test, as written in the schema.
        public let test: String
        /// An fn:path to the node the finding is about (the rule's context,
        /// or the assertion's subject): `/Q{}r[1]/Q{}e[2]`.
        public let location: String
        public let id: String?
        public let role: String?
        public let flag: String?
        public let severity: String?
        /// The message: svrl:text's string value, whitespace as written.
        public let text: String
        /// Each diagnostic the assertion names, by id, with its text.
        public let diagnostics: [(id: String, text: String)]

        public static func == (a: Finding, b: Finding) -> Bool {
            a.kind == b.kind && a.test == b.test && a.location == b.location && a.id == b.id
                && a.role == b.role && a.flag == b.flag && a.severity == b.severity && a.text == b.text
                && a.diagnostics.map(\.id) == b.diagnostics.map(\.id)
                && a.diagnostics.map(\.text) == b.diagnostics.map(\.text)
        }
    }

    /// Failed assertions and successful reports, in SVRL order.
    public let findings: [Finding]
    /// How many svrl:fired-rule elements the SVRL holds.
    public let firedRules: Int
    /// The ids of the active patterns and groups ("" for one without an id).
    public let activePatterns: [String]

    /// THE validity rule, the CL driver's SVRL-VALID-P: no failed
    /// assertion and no successful report.
    public var isValid: Bool { findings.isEmpty }

    public var failedAsserts: [Finding] { findings.filter { $0.kind == .failedAssert } }
    public var successfulReports: [Finding] { findings.filter { $0.kind == .successfulReport } }

    static let svrl = "http://purl.oclc.org/dsdl/svrl"

    /// Read from an SVRL document.
    public init(svrl document: any XDMNode) {
        var findings: [Finding] = []
        var fired = 0
        var active: [String] = []
        func attribute(_ node: any XDMNode, _ name: String) -> String? {
            node.attributes.first {
                $0.nodeName?.localName == name && ($0.nodeName?.namespaceURI ?? "").isEmpty
            }?.stringValue
        }
        func children(_ node: any XDMNode, _ local: String) -> [any XDMNode] {
            node.children.filter {
                $0.nodeKind == .element && $0.nodeName?.namespaceURI == Self.svrl
                    && $0.nodeName?.localName == local
            }
        }
        func walk(_ node: any XDMNode) {
            for child in node.children where child.nodeKind == .element {
                guard child.nodeName?.namespaceURI == Self.svrl else { continue }
                switch child.nodeName?.localName {
                case "fired-rule":
                    fired += 1
                case "active-pattern", "active-group":
                    active.append(attribute(child, "id") ?? "")
                case "failed-assert", "successful-report":
                    findings.append(Finding(
                        kind: child.nodeName?.localName == "failed-assert" ? .failedAssert : .successfulReport,
                        test: attribute(child, "test") ?? "",
                        location: attribute(child, "location") ?? "",
                        id: attribute(child, "id"), role: attribute(child, "role"),
                        flag: attribute(child, "flag"), severity: attribute(child, "severity"),
                        text: children(child, "text").map(\.stringValue).joined(),
                        diagnostics: children(child, "diagnostic-reference").map {
                            (attribute($0, "diagnostic") ?? "", children($0, "text").map(\.stringValue).joined())
                        }))
                default:
                    walk(child)
                }
            }
        }
        walk(document)
        self.findings = findings
        self.firedRules = fired
        self.activePatterns = active
    }
}
