import Foundation

let xsltNamespace = "http://www.w3.org/1999/XSL/Transform"

/// What `fn:system-property` answers for the XSLT namespace — THIS
/// engine's capabilities.
///
/// Deliberately hand-written rather than emitted from the CL engine,
/// unlike the cast matrix and the spec codes beside it. Those are
/// SEMANTICS: one language, one answer, and a second hand-maintained
/// copy is a second thing to be wrong. This is CAPABILITY, and the
/// two processors genuinely differ — schema-awareness, dynamic
/// evaluation and accumulators are CL-side today. Emitting the CL
/// table here would have this engine answer `yes` to
/// `is-schema-aware`, to a stylesheet that may branch on the answer
/// and then use a feature that is not here. A capability claim is
/// the one thing a port must NOT inherit.
///
/// Update a line when the capability lands, not before; the survey
/// measures the cost of every early claim.
public enum SystemProperties {
    /// What fn:system-property answers for the property NAMESPACE /
    /// LOCAL: its row in the XSLT namespace, "" for anything else — the
    /// answer fn:transform's requested-properties are held to (F&O 3.1
    /// §16.3.2; plan-0028 S2).
    public static func value(namespace: String, local: String) -> String {
        namespace == xsltNamespace ? xslt[local] ?? "" : ""
    }

    static let xslt: [String: String] = [
        "version": "3.0",
        "vendor": "swift-xml-vocabularies",
        "vendor-url": "https://davidhart.id.au/",
        "product-name": "swift-xml-vocabularies",
        "product-version": "0.1.0",
        "xpath-version": "3.1",
        "xsd-version": "1.1",
        // XSLT 3.0 §27.3: the feature "must provide all four output
        // methods, xml, xhtml, html, and text" — which it now does (O3,
        // 2026-10-22) — and "must respect all the attributes of the
        // xsl:output and xsl:character-map declarations": `encoding` is
        // not read (UTF-16 is required), nor `normalization-form`, nor is
        // fn:serialize implemented. (N2, 2026-10-21: was `yes`.)
        "supports-serialization": "no",
        // XSLT 3.0 §27.4: "XSLT 1.0 behavior, as defined in 3.9". (N2,
        // 2026-10-21: `no`, when version="1.0" ran as 3.0.) Since plan-0028
        // S3 it has it: an element whose effective
        // version is below 2.0 is evaluated in XPath 1.0 compatibility
        // mode, and xsl:value-of, value templates and sort keys take the
        // first item.
        "supports-backwards-compatibility": "yes",
        // The namespace axis is built (Axis.namespace, NamespaceAxisTests).
        "supports-namespace-axis": "yes",
        // XPath 3.1's higher-order function feature: named references,
        // dynamic calls, partial application and, since plan-0028 S3,
        // inline function expressions, which the parser now reads. (N2,
        // 2026-10-21: was `yes` before the parser was found not to.)
        "supports-higher-order-functions": "yes",
        // The CL engine answers these differently, and why:
        //   is-schema-aware — a CL-only feature (schema-aware slices
        //     2-4), 2026-08-14. (dynamic-evaluation was too, until
        //     plan-0028 S3 built xsl:evaluate.)
        //   streaming — neither engine streams.
        //   serialization / backwards-compatibility / higher-order
        //     functions — `yes` on the CL, which has them.
        "is-schema-aware": "no",
        // xsl:evaluate, since plan-0028 S3
        "supports-dynamic-evaluation": "yes",
        "supports-streaming": "no",
    ]
}

/// The XSLT elements this engine IMPLEMENTS — the one declared table
/// `fn:element-available` answers from (XSLT 3.0 §24.2.2: "true if and
/// only if the local name matches the name of an XSLT element that is
/// defined in this specification and implemented by the XSLT processor"
/// — every element, not only instructions: "in XSLT 3.0 the effect of the
/// function has therefore been aligned to do what its name might
/// suggest"), and the door the stylesheet compiler's instruction switch
/// sits behind (`StylesheetCompiler.compileInstruction` refuses a name
/// whose row is not `.instruction`, so an arm without a row is dead and a
/// row without an arm is refused — `ElementAvailableTests` compiles every
/// row both ways). A CAPABILITY claim, like `SystemProperties.xslt`:
/// update a row when the element lands, not before.
///
/// The keys are every element the spec defines (its `element-NAME`
/// anchors, appendix D; pinned by the test); `nil` is "defined, not
/// implemented".
public enum XSLTElements {
    /// How the compiler reads an element it implements.
    public enum Role: Equatable, Sendable {
        /// In a sequence constructor, through `compileInstruction`.
        case instruction
        /// A top-level declaration (or the outermost element).
        case declaration
        /// Read by its parent: xsl:sort, xsl:when, xsl:with-param, ...
        case part
    }

    public static let defined: [String: Role?] = [
        // Instructions (the spec's `Category: instruction`).
        "analyze-string": .instruction, "apply-imports": .instruction,
        "apply-templates": .instruction, "assert": .instruction, "attribute": .instruction,
        "break": .instruction, "call-template": .instruction, "choose": .instruction,
        "comment": .instruction, "copy": .instruction, "copy-of": .instruction,
        "document": .instruction, "element": .instruction, "evaluate": .instruction,
        // xsl:fallback is understood: inside an implemented instruction it
        // is ignored (XSLT 3.0 §24.2.3), read by compileBody, never compileInstruction.
        "fallback": .part,
        "for-each": .instruction, "for-each-group": .instruction, "fork": .instruction,
        "if": .instruction, "iterate": .instruction, "map": .instruction, "map-entry": .instruction,
        "merge": .instruction, "message": .instruction, "namespace": .instruction,
        "next-iteration": .instruction, "next-match": .instruction,
        "number": .instruction, "on-empty": .instruction, "on-non-empty": .instruction,
        "perform-sort": .instruction, "processing-instruction": .instruction,
        "result-document": .instruction, "sequence": .instruction,
        "source-document": .instruction, "text": .instruction, "try": .instruction,
        "value-of": .instruction, "variable": .instruction, "where-populated": .instruction,
        // Declarations and the outermost element.
        "accumulator": .declaration, "attribute-set": .declaration,
        "character-map": .declaration, "decimal-format": .declaration,
        "function": .declaration, "import": .declaration, "include": .declaration,
        "key": .declaration, "mode": .declaration, "namespace-alias": .declaration,
        "output": .declaration, "param": .declaration, "preserve-space": .declaration,
        "strip-space": .declaration, "template": .declaration,
        "stylesheet": .declaration, "transform": .declaration, "package": .declaration,
        "global-context-item": nil, "import-schema": nil, "use-package": nil,
        "expose": nil, "accept": nil, "override": nil,
        // Read by their parents.
        "accumulator-rule": .part, "catch": .part, "matching-substring": .part,
        "non-matching-substring": .part, "on-completion": .part,
        "otherwise": .part, "output-character": .part, "sort": .part,
        "when": .part, "with-param": .part, "context-item": .part,
        "merge-action": .part, "merge-key": .part, "merge-source": .part,
    ]

    /// The role of xsl:LOCALNAME when implemented, else nil.
    public static func role(_ localName: String) -> Role? {
        defined[localName] ?? nil
    }
}
