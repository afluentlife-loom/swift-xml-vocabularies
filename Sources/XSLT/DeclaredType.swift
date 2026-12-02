import XDM
import XPath

/// A variable-binding element's `as` (XSLT 3.0 §9.3): "the supplied value
/// is converted to the required type using the function conversion
/// rules". THE ONE OWNER of that rule for every non-static binding —
/// xsl:variable, xsl:param, xsl:with-param, global and local — with
/// StaticScope.typed its twin for static ones, through the same
/// Coercion.convert.
///
/// The conversion is one; the error CODE depends on which door the value
/// came through (`Door`), and that mapping is the one place to change it.
enum DeclaredType {

    /// Where a value meets a declared type — each door its own code.
    enum Door {
        /// xsl:variable's value, and xsl:with-param's against its OWN
        /// `as` — both are "the supplied value of a variable" (§9.3).
        case variable
        /// A value supplied to an xsl:param — by xsl:with-param, a
        /// tunnel, xsl:next-iteration or the caller of the transform —
        /// against the parameter's `as` (§9.10).
        case suppliedParameter
        /// An xsl:param's own default, select or content. XSLT 2.0's
        /// code, kept for 3.0 as the CL engine does (see XTTE0600's
        /// generated note: XSLT30TS error-0600a pins it, Saxon agrees).
        case parameterDefault
        /// An xsl:param with NO default, given none: its implicit default
        /// is the empty sequence, and one that cannot convert makes the
        /// parameter "implicitly mandatory" (§9.3) — XTDE0700 for a
        /// template's, XTDE0050 for a stylesheet's.
        case implicitDefault(global: Bool)

        var code: ErrorCode {
            switch self {
            case .variable: return .XTTE0570
            case .suppliedParameter: return .XTTE0590
            case .parameterDefault: return .XTTE0600
            case .implicitDefault(let global): return global ? .XTDE0050 : .XTDE0700
            }
        }

        var noun: String {
            switch self {
            case .variable: return "variable"
            case .suppliedParameter: return "supplied parameter"
            case .parameterDefault: return "parameter default"
            case .implicitDefault: return "implicitly mandatory parameter, not supplied,"
            }
        }

        /// The door for an xsl:param's OWN value: its default, or —
        /// with no select and no content — its implicit default.
        static func forDefault(select: XPathIR?, body: [Instruction],
                                     global: Bool) -> Door {
            select == nil && body.isEmpty ? .implicitDefault(global: global) : .parameterDefault
        }
    }

    /// VALUE, arriving through DOOR, as NAME's declared TYPE.
    static func convert(_ value: XDMSequence, _ type: SequenceType?, name: String,
                        at door: Door, functions: FunctionSpace) throws -> XDMSequence {
        guard let type else { return value }
        do {
            return try Coercion.convert(value, to: type,
                                        function: QName(namespaceURI: "", localName: name),
                                        position: 0, in: functions)
        } catch let error as XDMError {
            throw XDMError(door.code, "\(door.noun) $\(name): \(error.message)")
        }
    }

    /// VALUE as variable NAME's declared TYPE.
    static func variable(_ value: XDMSequence, _ type: SequenceType?, name: String,
                         functions: FunctionSpace) throws -> XDMSequence {
        try convert(value, type, name: name, at: .variable, functions: functions)
    }

    /// At compile: a CONSTANT select (literals, and sequences of them)
    /// that cannot be converted to TYPE fails however the stylesheet
    /// runs, so it is refused now — §2.14 lets a type error be raised
    /// statically when the construct would always fail. Anything else
    /// waits for its value. For an xsl:variable or xsl:with-param only:
    /// a parameter's DEFAULT is used only when nothing is supplied, so a
    /// default that cannot convert does not always fail.
    static func refuseConstant(_ select: XPathIR?, _ type: SequenceType?, name: String) throws {
        guard let select, let type, isConstant(select) else { return }
        let value = try XPathEvaluator.eval(select, XPathEnvironment())
        do {
            _ = try variable(value, type, name: name, functions: StylesheetCompiler.CompileContext.functions)
        } catch let error as XDMError {
            throw XSLTError.staticError(.XTTE0570, error.message)
        }
    }

    static func isConstant(_ ir: XPathIR) -> Bool {
        switch ir {
        case .literal, .number, .integer, .decimal, .boolean, .emptySequence: return true
        case .sequence(let items): return items.allSatisfy(isConstant)
        default: return false
        }
    }
}
