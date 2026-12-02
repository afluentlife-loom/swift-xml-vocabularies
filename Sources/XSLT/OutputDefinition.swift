import Foundation
import XDM

/// The UNNAMED OUTPUT DEFINITION (XSLT 3.0 §26.1): every unnamed
/// xsl:output in the stylesheet's modules, merged by import precedence —
/// THE ONE place xsl:output's attributes become serialization parameters.
///
/// "All the xsl:output declarations within a package that share the same
/// name are grouped into a named output definition; those that have no
/// name are grouped into a single unnamed output definition." ... "For
/// other attributes, the output definition uses the value of that
/// attribute from the xsl:output declaration with the highest import
/// precedence." And [ERR XTSE1560] "It is a static error if two
/// xsl:output declarations within an output definition specify explicit
/// values for the same attribute (other than cdata-section-elements,
/// suppress-indentation, and use-character-maps), with the values of the
/// attributes being not equal, unless there is another xsl:output
/// declaration within the same output definition that has higher import
/// precedence and that specifies an explicit value for the same attribute."
/// Values are compared as written, whitespace-trimmed (not as expanded
/// QNames: a `method` written with two prefixes for one URI would be a
/// false conflict — none of this serializer's methods is a QName).
///
/// Collected as LAYERS, lowest precedence first, one per module walk: a
/// module's layers are its imports' layers in import order (a later
/// xsl:import has the higher precedence), then the lower layers of the
/// modules it includes, then its OWN layer — its declarations and those
/// of the modules it includes, which are at its precedence. Values are
/// kept as written (after the attribute door, so a shadow computes them)
/// and read once, here, when the principal module is complete.
struct OutputDefinition {
    /// One xsl:output: attribute name → value as written.
    typealias Declaration = [String: String]

    /// Lowest precedence first; never empty — the last is the module's own.
    private(set) var layers: [[Declaration]] = [[]]

    /// The attributes merged without the conflict rule: lists that
    /// accumulate rather than override.
    static let cumulative: Set<String> = ["cdata-section-elements", "suppress-indentation",
                                          "use-character-maps"]

    /// An unnamed xsl:output in THIS module.
    mutating func declare(_ declaration: Declaration) {
        layers[layers.count - 1].append(declaration)
    }

    /// Splice a compiled sub-module's definition: an imported one sits
    /// wholly below this module's own layer, after the imports before it;
    /// an included one's own layer joins this module's.
    mutating func splice(_ other: OutputDefinition, imported: Bool) {
        let own = layers.removeLast()
        if imported {
            layers += other.layers
            layers.append(own)
        } else {
            layers += other.layers.dropLast()
            layers.append(own + (other.layers.last ?? []))
        }
    }

    /// Each attribute's merged value: from the highest layer that gives
    /// one; two different values there is XTSE1560.
    func merged() throws -> [String: String] {
        var result: [String: String] = [:]
        var settled: Set<String> = []
        for layer in layers.reversed() {
            var here: [String: String] = [:]
            for declaration in layer {
                for (name, value) in declaration where !settled.contains(name) {
                    if Self.cumulative.contains(name) { continue }
                    let value = StylesheetCompiler.trimmed(value)
                    if let other = here[name], other != value {
                        throw XSLTError.staticError(ErrorCode("XTSE1560"),
                            "two xsl:output declarations at the same import precedence give "
                            + "\(name) the values \"\(other)\" and \"\(value)\"")
                    }
                    here[name] = value
                }
            }
            for (name, value) in here { result[name] = value; settled.insert(name) }
        }
        return result
    }

    /// use-character-maps, merged: "the concatenation of the sequences of
    /// expanded QNames values from all the constituent xsl:output
    /// declarations, taking them in order of increasing import precedence,
    /// or where several have the same import precedence, in declaration
    /// order" (§26). Names arrive expanded (the compiler's door).
    func useCharacterMaps() -> [String] {
        layers.joined().flatMap { declaration in
            (declaration["use-character-maps"] ?? "")
                .split(whereSeparator: \.isWhitespace).map(String.init)
        }
    }

    /// cdata-section-elements, merged: the union over every declaration
    /// (§26: one of the three attributes exempt from XTSE1560). Names
    /// arrive expanded (the compiler's door, with the default namespace).
    func cdataSectionElements() -> Set<String> {
        Set(layers.joined().flatMap { declaration in
            (declaration["cdata-section-elements"] ?? "")
                .split(whereSeparator: \.isWhitespace).map(String.init)
        })
    }

    /// suppress-indentation, merged as cdata-section-elements is: the
    /// union over every declaration (§26). Names arrive expanded.
    func suppressIndentation() -> Set<String> {
        Set(layers.joined().flatMap { declaration in
            (declaration["suppress-indentation"] ?? "")
                .split(whereSeparator: \.isWhitespace).map(String.init)
        })
    }

    /// The merged definition applied to STYLESHEET: method,
    /// omit-xml-declaration, standalone, version, doctype-system and
    /// doctype-public — the parameters this serializer reads. Values
    /// outside an attribute's domain are XTSE0020.
    func apply(to stylesheet: inout Stylesheet, on element: any XDMNode) throws {
        let parameters: SerializationParameters
        do {
            parameters = try Self.parameters(try merged(), characterMap: stylesheet.characterMap,
                                             invalid: ErrorCode("XTSE0020"))
        } catch let error as XDMError {
            throw XSLTError.staticError(error.code,
                "xsl:\(element.nodeName?.localName ?? "output"): \(error.message)")
        }
        stylesheet.outputMethod = parameters.method
        stylesheet.omitXMLDeclaration = parameters.omitXMLDeclaration
        stylesheet.standalone = parameters.standalone
        stylesheet.outputVersion = parameters.version
        stylesheet.doctypeSystem = parameters.doctypeSystem
        stylesheet.doctypePublic = parameters.doctypePublic
    }

    /// The definition as a run reads it: its merged values, and the
    /// character map its use-character-maps resolve to.
    struct Resolved {
        var values: [String: String]
        var characterMap: [Character: String]
        var cdataSectionElements: Set<String> = []
        var suppressIndentation: Set<String> = []
    }

    /// THE ONE DOOR from attribute values to serialization parameters,
    /// for xsl:output (statically, INVALID = XTSE0020) and for
    /// xsl:result-document, whose attributes are AVTs over its output
    /// definition's (dynamically, XTDE0030). A method this serializer
    /// does not have (json, adaptive) is left as xml, as it always was:
    /// system-property('xsl:supports-serialization') says no.
    static func parameters(_ values: [String: String], characterMap: [Character: String],
                           cdataSectionElements: Set<String> = [],
                           suppressIndentation: Set<String> = [],
                           invalid: ErrorCode) throws -> SerializationParameters {
        func boolean(_ name: String) throws -> Bool? {
            guard let raw = values[name] else { return nil }
            switch StylesheetCompiler.trimmed(raw) {
            case "yes", "true", "1": return true
            case "no", "false", "0": return false
            default:
                throw XDMError(invalid, "\(name) must be yes or no, not \"\(raw)\"")
            }
        }
        var parameters = SerializationParameters(characterMap: characterMap)
        if let raw = values["method"],
           let method = Stylesheet.OutputMethod(rawValue: StylesheetCompiler.trimmed(raw)) {
            parameters.method = method
        }
        if let omit = try boolean("omit-xml-declaration") { parameters.omitXMLDeclaration = omit }
        if let raw = values["standalone"] {
            parameters.standalone = StylesheetCompiler.trimmed(raw) == "omit" ? .omit
                : try boolean("standalone")! ? .yes : .no
        }
        if let raw = values["version"] { parameters.version = StylesheetCompiler.trimmed(raw) }
        parameters.doctypeSystem = values["doctype-system"]
        parameters.doctypePublic = values["doctype-public"]
        // Serialization 3.1 §7.4.1: the html method's requested version is
        // html-version, else version; xhtml reads html-version alone.
        parameters.htmlVersion = values["html-version"].map(StylesheetCompiler.trimmed)
            ?? (parameters.method == .html ? values["version"].map(StylesheetCompiler.trimmed) : nil)
        parameters.mediaType = values["media-type"].map(StylesheetCompiler.trimmed)
        if let include = try boolean("include-content-type") { parameters.includeContentType = include }
        if let escape = try boolean("escape-uri-attributes") { parameters.escapeURIAttributes = escape }
        if let indent = try boolean("indent") { parameters.indent = indent }
        // indent=yes indents html and xhtml too, as the CL engine does
        // (Serialization 3.1 §7.1's MAY); measured on the W3C XSLT 3.0
        // survey, +3 and 0 lost (plan-0042 S2, D4)
        parameters.indentsHTML = true
        parameters.cdataSectionElements = cdataSectionElements
        parameters.suppressIndentation = suppressIndentation
        return parameters
    }
}
