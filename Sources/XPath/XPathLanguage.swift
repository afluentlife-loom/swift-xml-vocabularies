import XDM

/// The XPath language a host runs: XPath 3.1, the Recommendation, by
/// default, or XPath 4.0 (the W3C drafts of 13 October 2026) (plan-0051).
///
/// One choice, from which three things follow TOGETHER, so a host cannot
/// run a mixture of the two languages:
///
/// - the GRAMMAR its text is read with: the XPath 3.1 REC's, or the XPath
///   4.0 mode generated from the 4.0 grammar (plan-0046 S5). The parser
///   lives in XQueryParser, which depends on nothing; the XQuery target
///   maps this value to it (`XPathLanguage.mode`, `XPathExpression`).
/// - the STATIC CONTEXT'S FUNCTIONS (spec:xpath-40#static_context “Static Context”: "[Definition:
///   Statically known function definitions. This is a set of function
///   definitions.]"): F&O 3.1's, `FunctionSpace.builtins`, or F&O 4.0's,
///   `FunctionSpace.builtins40` — the 3.1 built-ins extended with the
///   functions and arities F&O 4.0 adds, which answer first in that space
///   only.
/// - the REGULAR EXPRESSION dialect fn:matches, fn:replace, fn:tokenize and
///   fn:analyze-string read (spec:fn-40#regex-syntax “Regular expression syntax”, Changes in 4.0: "Regular
///   expressions can include comments (starting and ending with `#`) if
///   the `c` flag is set", "Word boundaries can be matched. Lookahead and
///   lookbehind assertions are supported", "Capturing groups can be
///   named"): 3.1's, or heddle's 4.0 tier.
///
/// A 3.1 host sets nothing and keeps exactly what it had.
public enum XPathLanguage: Sendable, Hashable, CaseIterable {
    /// XPath 3.1 and F&O 3.1 (W3C Recommendation, 21 March 2017).
    case xpath31
    /// XPath 4.0 and F&O 4.0 (the drafts of 13 October 2026).
    case xpath40

    /// The functions this language's static context holds.
    public var functions: FunctionSpace {
        switch self {
        case .xpath31: return .builtins
        case .xpath40: return .builtins40
        }
    }

    /// The regular expression dialect this language's functions read.
    public var regexDialect: XPathRegex.Dialect {
        switch self {
        case .xpath31: return .maximal
        case .xpath40: return .xpath40
        }
    }
}
