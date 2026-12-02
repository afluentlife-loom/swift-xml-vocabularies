import Foundation

/// The transformer's one diagnostic channel: what xsl:message writes, and
/// the warnings a lenient reading owes the reader (plan-0046 S4). Standard
/// error, not standard output: a transform's output may BE standard output,
/// and a diagnostic that lands in the result is a diagnostic that corrupts
/// it.
///
/// `sink`, when bound, receives each line instead — for a host that shows
/// diagnostics itself, and for the tests that pin what is said. One channel
/// with a redirect, not a second channel.
public enum XSLTDiagnostics {
    @TaskLocal public static var sink: (@Sendable (String) -> Void)?

    /// TEXT, one diagnostic, to the bound sink or standard error.
    public static func emit(_ text: String) {
        if let sink {
            sink(text)
        } else {
            FileHandle.standardError.write(Data((text + "\n").utf8))
        }
    }

    /// A warning: XSLT 3.0 lets a processor say what it did not do where it
    /// read past something (David, 2026-10-29: "Beyond the REC: lenient +
    /// warn, strict flag rejects").
    public static func warn(_ code: String, _ text: String) {
        emit("warning \(code): \(text)")
    }
}

extension StylesheetCompiler {
    /// How the compiler answers a stylesheet the REC says this processor
    /// must refuse but the W3C tests expect it to run (David, 2026-10-29:
    /// "Beyond the REC: lenient + warn, strict flag rejects"). `.lenient`,
    /// the default, reads on and warns through XSLTDiagnostics; `.strict`
    /// gives the REC's answer, the static error.
    public enum Conformance: Sendable {
        case lenient
        case strict
    }

    /// The conformance a compile runs under, bound for its duration:
    /// `StylesheetCompiler.$conformance.withValue(.strict) { … }`.
    @TaskLocal public static var conformance: Conformance = .lenient
}
