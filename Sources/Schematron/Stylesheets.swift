import Foundation

/// The three stage stylesheets the package carries (Resources/, copied
/// verbatim from the CL engine — PROVENANCE.md there), in pipeline order.
///
/// THE ONLY DOOR to the resources: the driver reads a stage's source
/// through `source(of:)`, and the drift guard compares the same bytes, so
/// what is checked is what runs.
public enum SchematronStage: String, CaseIterable, Sendable {
    /// sch:include and sch:extends/@href replaced by what they reference.
    case include
    /// abstract patterns instantiated, abstract rules inlined.
    case expand
    /// the expanded schema compiled to an XSLT stylesheet whose output is SVRL.
    case compile
    /// the stylesheet `compile` produced, compiled by this package's XSLT.
    case generated
    /// the generated stylesheet run over an instance.
    case run

    /// The stages that are stylesheets the package carries.
    static let carried: [SchematronStage] = [.include, .expand, .compile]

    /// The resource's file name, for a carried stage.
    var fileName: String? {
        switch self {
        case .include, .expand, .compile: return "\(rawValue).xsl"
        case .generated, .run: return nil
        }
    }

    /// The resource URL of a carried stage's stylesheet.
    static func url(of stage: SchematronStage) -> URL? {
        guard stage.fileName != nil else { return nil }
        return Bundle.module.url(forResource: stage.rawValue, withExtension: "xsl")
    }

    /// deltas.xml, the editions ledger carried beside the stylesheets.
    static var deltasURL: URL? { Bundle.module.url(forResource: "deltas", withExtension: "xml") }

    /// The bytes of a carried stage's stylesheet.
    static func source(of stage: SchematronStage) throws -> Data {
        guard let url = url(of: stage) else {
            throw SchematronError(stage: stage, message: "no stylesheet resource for this stage")
        }
        return try Data(contentsOf: url)
    }
}

/// Any refusal along the pipeline — a stage's own fn:error, the XSLT
/// compiler rejecting the generated stylesheet, a dynamic error at
/// validation time — as ONE error naming the stage (the CL driver's
/// SCHEMATRON-ERROR).
public struct SchematronError: Error, Sendable, CustomStringConvertible {
    public let stage: SchematronStage
    public let message: String

    public init(stage: SchematronStage, message: String) {
        self.stage = stage
        self.message = message
    }

    public var description: String { "Schematron schema error (\(stage.rawValue)): \(message)" }
}
