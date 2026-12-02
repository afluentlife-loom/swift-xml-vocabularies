import Foundation
import XDM

/// The front end's entry points (the CL reader's src/xquery/reader.lisp):
/// XQuery 3.1 and XPath 3.1 text read, by the parser generated from the CL
/// engine's grammar JSON, into the IR the CL engine builds — so the
/// export's IR is the oracle, node by node (plan-0036).
public enum XQueryReader {
    /// XQuery 3.1 §A.2.3 (reader.lisp NORMALIZE-LINE-BREAKS): CR LF and a
    /// lone CR become LF; under XML 1.1 also CR NEL, NEL and LINE
    /// SEPARATOR.
    public static func normalizeLineBreaks(_ text: String, xml11: Bool) -> String {
        func isBreak(_ c: Unicode.Scalar) -> Bool {
            c == "\r" || (xml11 && (c == "\u{85}" || c == "\u{2028}"))
        }
        guard text.unicodeScalars.contains(where: isBreak) else { return text }
        var out = String.UnicodeScalarView()
        var previous: Unicode.Scalar?
        for c in text.unicodeScalars {
            let dropped = previous == "\r" && (c == "\n" || (xml11 && c == "\u{85}"))
            if !dropped { out.append(isBreak(c) ? "\n" : c) }
            previous = c
        }
        return String(out)
    }

    /// TEXT read to the CL engine's IR, on the caller's stack: XQuery as
    /// PARSE-XQUERY reads it (line breaks normalized, start [1] Module; the
    /// second value the prolog's namespace bindings), XPath as
    /// PARSE-XPATH-31 reads it (the XPath 3.1 REC's grammar, start [1]
    /// XPath, nothing normalized), XPath 4.0 as PARSE-XPATH-40 reads it
    /// (Mode.xpath40). A syntax error is ReadError XPST0003.
    public static func readHere(_ text: String, mode: Mode, xml11: Bool = false) throws -> (Sx, [(String, String)]) {
        let normalized = mode == .xquery ? normalizeLineBreaks(text, xml11: xml11) : text
        let src = normalized.unicodeScalars.map(\.value)
        // a module that declares version "4.0" is read under 4.0 (reader.lisp
        // PARSE-XQUERY, DECLARED-VERSION-OF-TEXT): in this port, the draft's
        // Axis (cl plan-0347) and its character rules (cl plan-0355)
        let v40 = mode == .xquery && declaresVersion40(src)
        // REFUSE-RAW-NON-CHAR: a character query text may not hold raw is
        // refused before the grammar reads (cl plan-0246; this reader's
        // XQuery since cl plan-0335), under the generation just chosen, as
        // PARSE-XQUERY binds it before it asks — .xpath40's, or a module's
        // declared 4.0 (since cl plan-0355, decision 581: until then a
        // declared 4.0 read a raw C1 control as 3.1 does). XPath text, which
        // has no references, is asked without them
        // (FN::REFUSE-RAW-XPATH-NON-CHAR; since cl plan-0338): a non-Char of
        // the version in use, its controls kept (decision 497).
        if let p = QueryTextChars.queryTextRefusal(src, references: mode == .xquery, xml11: xml11, v40: mode.is40 || v40) {
            throw ReadError("XPST0003", "syntax error at \(p): a character query text may hold raw, not U+\(String(format: "%04X", src[p]))")
        }
        let peg = Peg(src, mode: mode)
        peg.v40 = v40
        let start: ProductionName = mode == .xquery ? .Module : .XPath
        let tree: PNode
        do {
            tree = try peg.parse(mode.grammar.index(of: start)!)
        } catch let e as SyntaxError {
            throw ReadError("XPST0003", "syntax error at \(e.position): expecting \(e.expecting.prefix(8).joined(separator: " or "))")
        }
        let reader = Reader(src, mode: mode)
        reader.xml11 = xml11
        reader.v40 = v40
        let ir = try reader.transform(tree)
        // MODULE-NAMESPACE-BINDINGS: a main or a library module's prolog's
        var bindings: [(String, String)] = []
        if let m = tree.child(.MainModule) ?? tree.child(.LibraryModule) {
            bindings = try reader.prologNamespaceBindings(m.child(.Prolog))
        }
        return (ir, bindings)
    }

    /// reader.lisp DECLARED-VERSION-OF-TEXT: does SRC begin with a [2]
    /// VersionDecl whose version is "4.0" (DECLARED-LANGUAGE-VERSION)? Asked
    /// before the parse, since the declaration names the generation the rest
    /// is read by, and VersionDecl has one right-hand side in both grammars,
    /// so reading it alone commits to nothing; a text with no `version' in it
    /// is answered without a parse.
    static func declaresVersion40(_ src: [UInt32]) -> Bool {
        let version = "version".unicodeScalars.map(\.value)
        guard src.count >= version.count,
              (0...(src.count - version.count)).contains(where: { src[$0..<($0 + version.count)].elementsEqual(version) })
        else { return false }
        let peg = Peg(src, mode: .xquery)
        var kids: [Kid] = []
        guard peg.matchProduction(.VersionDecl, 0, &kids) != nil, case .node(let decl)? = kids.first else { return false }
        let reader = Reader(src, mode: .xquery)
        guard reader.tokens(decl).contains("version"), let literal = decl.child(.StringLiteral) else { return false }
        return (try? reader.stringLiteralValue(reader.opText(literal))) == "4.0"
    }

    /// The parser's stack. The descent is as deep as the precedence ladder
    /// times the nesting (some twenty productions a level, several frames
    /// each), so a deep query overflows a thread's default 512 KB, and a
    /// debug build's frames are large: reading the QT3 universe's library
    /// modules for fn:load-xquery-module takes 171 KB to 2.4 MB of it in a
    /// debug build (cl plan-0387), past the 1 MB an iOS app's main thread
    /// has.
    public static let stackSize = 512 << 20

    private static let onParserStackKey = "au.id.davidhart.xmlvocabularies.onParserStack"

    /// BODY on a thread whose stack is `stackSize`, waited for; on this
    /// thread when it is already one. A thread the system will not create
    /// stops the process with the reason (`parserStack` throws it instead).
    public static func onParserStack<T>(_ body: @escaping () -> T) -> T {
        do {
            return try parserStack(body)
        } catch {
            preconditionFailure("the parser's stack: \(error)")
        }
    }

    /// `onParserStack`, the thread's refusal thrown (BigStackThread.Unavailable):
    /// until cl plan-0387 a Thread that did not start was waited for for ever.
    static func parserStack<T>(_ body: @escaping () -> T) throws -> T {
        if Thread.current.threadDictionary[onParserStackKey] != nil { return body() }
        let box = ParserStackBox<T>()
        box.body = body
        let done = DispatchSemaphore(value: 0)
        try BigStackThread.start(stackSize: stackSize) {
            Thread.current.threadDictionary[onParserStackKey] = true
            box.result = box.body!()
            done.signal()
        }
        done.wait()
        return box.result!
    }

    /// `readHere` on the parser's stack, from any thread: a thread the
    /// system will not create is ReadError "internal".
    public static func read(_ text: String, mode: Mode, xml11: Bool = false) throws -> (Sx, [(String, String)]) {
        let r: Result<(Sx, [(String, String)]), Error>
        do {
            r = try parserStack { Result { try readHere(text, mode: mode, xml11: xml11) } }
        } catch {
            throw ReadError("internal", "\(error)")
        }
        return try r.get()
    }
}

/// The closure and the answer handed between a caller and the parser's
/// thread, which the semaphore orders.
private final class ParserStackBox<T>: @unchecked Sendable {
    var body: (() -> T)?
    var result: T?
}
