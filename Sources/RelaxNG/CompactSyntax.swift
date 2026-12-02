import XDM

// The RELAX NG COMPACT syntax (OASIS 2002-11-21), read by translating it to
// the XML syntax — two readers, one semantics: the result goes through the
// same §4 simplification and §7 restrictions as a schema written in XML.
// The CL engine's src/relaxng/compact.lisp, ported. Bare section numbers in
// this file are the COMPACT syntax's; its errors carry "compact N".
//
// Text → tokens (§3; \x{N} escapes first, being "completely equivalent to
// entering the corresponding character directly") → a recursive-descent
// parse of §2's grammar, with §4's declarations and §5's annotations → an
// XML tree → serialized → parsed by XMLLoader.

let annotationsNamespace = "http://relaxng.org/ns/compatibility/annotations/1.0"
private let xsdLibraryURI = "http://www.w3.org/2001/XMLSchema-datatypes"

/// The compact syntax, as the XML syntax it means.
public enum RelaxNGCompactSyntax {
    /// The XML-syntax schema of the compact schema TEXT.
    ///
    /// - Throws: `RelaxNGSchemaError` with a "compact N" section.
    public static func xml(_ text: String) throws -> String {
        var parser = try CompactParser(text)
        return try parser.schema().xml
    }

    /// The XML-syntax schema of TEXT, parsed: its root element.
    public static func root(_ text: String) throws -> any XDMNode {
        let xml = try xml(text)
        let document: TreeNode
        do { document = try XMLLoader.load(string: xml) } catch {
            throw cfail("2", "the translated schema is not well-formed XML: \(error)")
        }
        guard let root = document.documentElement else { throw cfail("2", "the schema is empty") }
        return root
    }
}

func cfail(_ section: String, _ message: String) -> RelaxNGSchemaError {
    RelaxNGSchemaError(section: "compact \(section)", message: message)
}

// MARK: - The XML tree the parse builds

/// (:el NAME ATTRS CHILDREN) in the CL engine: NAME unprefixed for RELAX NG
/// elements, "prefix:local" for foreign ones; children elements or text.
struct XElement {
    var name: String
    var attributes: [(String, String)]
    var children: [XChild]

    init(_ name: String, _ attributes: [(String, String)] = [], _ children: [XChild] = []) {
        self.name = name
        self.attributes = attributes
        self.children = children
    }

    /// NODE with ATTRS added and ELS as its initial children (§5.1).
    func annotated(_ attrs: [(String, String)], _ els: [XElement]) -> XElement {
        if attrs.isEmpty && els.isEmpty { return self }
        return XElement(name, attributes + attrs, els.map(XChild.element) + children)
    }

    var xml: String {
        var out = "<" + name
        for (k, v) in attributes { out += " \(k)=\"\(escape(v, attribute: true))\"" }
        if children.isEmpty { return out + "/>" }
        out += ">"
        for c in children {
            switch c {
            case .text(let s): out += escape(s, attribute: false)
            case .element(let e): out += e.xml
            }
        }
        return out + "</\(name)>"
    }

    private func escape(_ s: String, attribute: Bool) -> String {
        var out = ""
        for c in s.unicodeScalars {
            switch c {
            case "&": out += "&amp;"
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            case "\"": out += attribute ? "&quot;" : "\""
            case "\n": out += attribute ? "&#10;" : "\n"
            case "\r": out += "&#13;"
            case "\t": out += attribute ? "&#9;" : "\t"
            default: out.unicodeScalars.append(c)
            }
        }
        return out
    }
}

indirect enum XChild {
    case element(XElement)
    case text(String)
}

// MARK: - §3 Lexical structure

enum CompactToken: Equatable {
    case name(String)
    case cname(String, String)
    case nsname(String)
    case qid(String)
    case literal(String)
    case punct(String)
    case doc(String)
    case eof
}

private let keywords: Set<String> = [
    "attribute", "default", "datatypes", "div", "element", "empty", "external", "grammar",
    "include", "inherit", "list", "mixed", "namespace", "notAllowed", "parent", "start",
    "string", "text", "token",
]

private func isLetter(_ c: Unicode.Scalar) -> Bool {
    switch c.properties.generalCategory {
    case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter: return true
    default: return false
    }
}
private func ncnameStart(_ c: Unicode.Scalar) -> Bool { isLetter(c) || c == "_" || c.value > 127 }
private func ncnameChar(_ c: Unicode.Scalar) -> Bool {
    ncnameStart(c) || ("0"..."9").contains(c) || c == "." || c == "-"
}

private func isXMLCharCode(_ code: UInt32) -> Bool {
    code == 0x9 || code == 0xA || code == 0xD || (0x20...0xD7FF).contains(code)
        || (0xE000...0xFFFD).contains(code) || (0x10000...0x10FFFF).contains(code)
}

struct CompactLexer {
    /// The escape-expanded text.
    private let src: [Unicode.Scalar]
    /// True where a character came from an escape. §3's equivalence has one
    /// exception the tests pin: an escaped newline may sit inside a
    /// single-quoted literal (compacttest 41, 43).
    private let escaped: [Bool]
    private var pos = 0

    init(_ text: String) throws {
        (src, escaped) = try Self.expandEscapes(text)
    }

    /// CR read as a newline, then \x{N} → the character N (hex), everywhere
    /// (§3): the text, and which of its characters came from an escape.
    private static func expandEscapes(_ text: String) throws -> ([Unicode.Scalar], [Bool]) {
        let input = Array(text.unicodeScalars.map { $0 == "\r" ? "\n" : $0 })
        var out: [Unicode.Scalar] = []
        var marks: [Bool] = []
        var i = 0
        while i < input.count {
            var j = i + 1
            if input[i] == "\\" { while j < input.count, input[j] == "x" { j += 1 } }
            guard j > i + 1, j < input.count, input[j] == "{" else {
                out.append(input[i]); marks.append(false)
                i += 1
                continue
            }
            guard let close = input[j...].firstIndex(of: "}"), close > j + 1,
                  input[(j + 1)..<close].allSatisfy({ $0.properties.isASCIIHexDigit }),
                  let code = UInt32(String(String.UnicodeScalarView(input[(j + 1)..<close])), radix: 16),
                  isXMLCharCode(code), let scalar = Unicode.Scalar(code) else {
                throw cfail("3", "bad escape at \(i)")
            }
            out.append(scalar); marks.append(true)
            i = close + 1
        }
        return (out, marks)
    }

    private func peek(_ k: Int = 0) -> Unicode.Scalar? {
        let j = pos + k
        return j >= 0 && j < src.count ? src[j] : nil
    }

    private func string(_ range: Range<Int>) -> String { String(String.UnicodeScalarView(src[range])) }

    private mutating func readNCName() -> String {
        let start = pos
        while let c = peek(), ncnameChar(c) { pos += 1 }
        return string(start..<pos)
    }

    /// The closing Q of a one-quote literal from FROM; an UNescaped newline
    /// first is an error, an escaped one is content (compacttest 41, 43).
    private func literalEnd(_ q: Unicode.Scalar, _ from: Int) throws -> Int {
        var k = from
        while k < src.count {
            if src[k] == q { return k }
            if src[k] == "\n" {
                if escaped[k] { k += 1; continue }
                throw cfail("2", "unterminated literal")
            }
            k += 1
        }
        throw cfail("2", "unterminated literal")
    }

    private mutating func scanLiteral() throws -> CompactToken {
        let q = peek()!
        if peek(1) == q && peek(2) == q {
            var k = pos + 3
            while k + 2 < src.count, !(src[k] == q && src[k + 1] == q && src[k + 2] == q) { k += 1 }
            guard k + 2 < src.count else { throw cfail("2", "unterminated literal") }
            defer { pos = k + 3 }
            return .literal(string((pos + 3)..<k))
        }
        let end = try literalEnd(q, pos + 1)
        defer { pos = end + 1 }
        return .literal(string((pos + 1)..<end))
    }

    /// Is there a blank line between position I and the line above it?
    private func blankLineBefore(_ i: Int) -> Bool {
        func backOverSpace(_ k: Int) -> Int {
            var k = k
            while k >= 0, src[k] == " " || src[k] == "\t" { k -= 1 }
            return k
        }
        let k = backOverSpace(i - 1)
        guard k >= 1, src[k] == "\n" else { return false }
        let m = backOverSpace(k - 1)
        return m >= 0 && src[m] == "\n"
    }

    /// A ## line: merged into a doc directly above it unless a blank line
    /// separates them (§5.2).
    private mutating func scanDoc(_ toks: inout [CompactToken]) {
        let eol = src[pos...].firstIndex(of: "\n") ?? src.count
        var body = Substring(string((pos + 2)..<eol)).drop { $0 == "#" }
        if body.first == " " { body = body.dropFirst() }
        if case .doc(let prev)? = toks.last, !blankLineBefore(pos) {
            toks[toks.count - 1] = .doc(prev + "\n" + body)
        } else {
            toks.append(.doc(String(body)))
        }
        pos = eol
    }

    private mutating func scanName() -> CompactToken {
        let a = readNCName()
        if peek() == ":" && peek(1) == "*" { pos += 2; return .nsname(a) }
        if peek() == ":", let c = peek(1), ncnameStart(c) {
            pos += 1
            return .cname(a, readNCName())
        }
        return .name(a)
    }

    private mutating func scanPunct() throws -> CompactToken {
        if let a = peek(), let b = peek(1) {
            let two = String(String.UnicodeScalarView([a, b]))
            if ["|=", "&=", ">>"].contains(two) { pos += 2; return .punct(two) }
        }
        let c = peek()!
        guard "{}()[]=,&|?*+-~".unicodeScalars.contains(c) else {
            throw cfail("3", "unexpected character \"\(c)\"")
        }
        pos += 1
        return .punct(String(c))
    }

    /// The tokens: ## lines become doc tokens, adjacent ones merged unless a
    /// blank line separates them (§5.2).
    mutating func tokenize() throws -> [CompactToken] {
        var toks: [CompactToken] = []
        while true {
            guard let c = peek() else { toks.append(.eof); return toks }
            if c == " " || c == "\t" || c == "\n" {
                pos += 1
            } else if c == "#" && peek(1) == "#" {
                scanDoc(&toks)
            } else if c == "#" {
                pos = src[pos...].firstIndex(of: "\n") ?? src.count
            } else if c == "\"" || c == "'" {
                toks.append(try scanLiteral())
            } else if c == "\\" {
                pos += 1
                guard let s = peek(), ncnameStart(s) else { throw cfail("3", "\\ must quote an identifier") }
                toks.append(.qid(readNCName()))
            } else if ncnameStart(c) {
                toks.append(scanName())
            } else {
                toks.append(try scanPunct())
            }
        }
    }
}

// MARK: - The parser (§2 grammar, §4 declarations, §5 annotations)

/// A namespace URI as declared: a URI, or `inherit`.
enum NamespaceValue: Equatable {
    case uri(String)
    case inherit
}

struct CompactParser {
    private var toks: [CompactToken]
    private var i = 0
    /// prefix → uri or inherit, most recent first (the CL engine's push order).
    private var nsDecls: [(String, NamespaceValue)] = []
    private var defaultNS: NamespaceValue = .inherit
    private var dtDecls: [(String, String)] = []

    init(_ text: String) throws {
        var lexer = try CompactLexer(text)
        toks = try lexer.tokenize()
    }

    private var tok: CompactToken { toks[i] }
    private var tok2: CompactToken { i + 1 < toks.count ? toks[i + 1] : .eof }
    @discardableResult private mutating func next() -> CompactToken {
        defer { if i < toks.count - 1 { i += 1 } }
        return toks[i]
    }

    private func isPunct(_ s: String, _ tk: CompactToken) -> Bool { tk == .punct(s) }
    private func isPunct(_ s: String) -> Bool { tok == .punct(s) }
    private func isKeyword(_ s: String, _ tk: CompactToken) -> Bool { tk == .name(s) }
    private func isKeyword(_ s: String) -> Bool { tok == .name(s) }

    private mutating func expect(_ s: String) throws {
        guard isPunct(s) else { throw cfail("2", "expected \(s), found \(tok)") }
        next()
    }

    private var isNameLike: Bool {
        switch tok { case .name, .qid, .cname: return true; default: return false }
    }

    private mutating func identifierOrKeyword() throws -> String {
        switch next() {
        case .name(let s), .qid(let s): return s
        case let tk: throw cfail("2", "expected a name, found \(tk)")
        }
    }

    private mutating func identifier() throws -> String {
        switch next() {
        case .qid(let s): return s
        case .name(let s):
            if keywords.contains(s) { throw cfail("2", "keyword \(s) used as an identifier (quote it with \\)") }
            return s
        case let tk: throw cfail("2", "expected an identifier, found \(tk)")
        }
    }

    private mutating func literal() throws -> String {
        guard case .literal(var s) = tok else { throw cfail("2", "expected a literal, found \(tok)") }
        next()
        while isPunct("~") {
            next()
            guard case .literal(let more) = tok else { throw cfail("2", "~ must join literals") }
            next()
            s += more
        }
        return s
    }

    /// §4: xmlns is not a prefix, its URI binds no prefix, and the xml URI
    /// binds only xml.
    private func checkBinding(_ prefix: String?, _ u: NamespaceValue) throws {
        if prefix == "xmlns" { throw cfail("4", "xmlns cannot be declared") }
        if u == .uri(xmlnsNamespace) { throw cfail("4", "the xmlns namespace cannot be bound") }
        if prefix == "xml" && u != .uri(xmlNamespace) { throw cfail("4", "xml is bound to its own namespace") }
        if u == .uri(xmlNamespace) && prefix != "xml" {
            throw cfail("4", "\(prefix ?? ""): the xml namespace binds only xml")
        }
    }

    private func nsURI(_ prefix: String) throws -> NamespaceValue {
        if prefix == "xml" { return .uri(xmlNamespace) }
        guard let u = nsDecls.first(where: { $0.0 == prefix })?.1 else {
            throw cfail("4", "undeclared namespace prefix \(prefix)")
        }
        return u
    }

    private func nsAttribute(_ u: NamespaceValue) -> [(String, String)] {
        if case .uri(let s) = u { return [("ns", s)] }
        return []
    }

    // MARK: §5 annotations

    /// Attributes of an annotation; §5: none named xmlns, none twice by
    /// EXPANDED name (eg1:x and eg2:x collide when both prefixes bind one URI).
    private mutating func annotationAttributes() throws -> [(String, String)] {
        var seen: [(NamespaceValue, String)] = []
        var out: [(String, String)] = []
        while isNameLike, isPunct("=", tok2) {
            let tk = next()
            let key: (NamespaceValue, String)
            let name: String
            switch tk {
            case .cname(let p, let l): key = (try nsURI(p), l); name = "\(p):\(l)"
            case .name(let s), .qid(let s): key = (.uri(""), s); name = s
            default: preconditionFailure("isNameLike")
            }
            if tk == .name("xmlns") { throw cfail("5", "xmlns is not an annotation attribute") }
            if seen.contains(where: { $0.0 == key.0 && $0.1 == key.1 }) {
                throw cfail("5", "annotation attribute \(key.1) repeated")
            }
            seen.append(key)
            next()
            out.append((name, try literal()))
        }
        return out
    }

    /// An annotation element; §5: the outermost may not be in the RELAX NG
    /// namespace (an element nested inside one may).
    private mutating func annotationElement(nested: Bool = false) throws -> XElement {
        let tk = next()
        let name: String
        switch tk {
        case .cname(let p, let l):
            if !nested, try nsURI(p) == .uri(rngNamespace) {
                throw cfail("5", "annotation element \(p):\(l) in the RELAX NG namespace")
            }
            name = "\(p):\(l)"
        case .name(let s), .qid(let s): name = s
        default: throw cfail("5", "expected an annotation element name")
        }
        try expect("[")
        let attrs = try annotationAttributes()
        var kids: [XChild] = []
        while !isPunct("]") {
            if case .literal = tok { kids.append(.text(try literal())) } else {
                kids.append(.element(try annotationElement(nested: true)))
            }
        }
        next()
        // an unprefixed annotation element is in NO namespace, not the
        // RELAX NG default the serialized root declares
        if case .cname = tk { return XElement(name, attrs, kids) }
        return XElement(name, [("xmlns", "")] + attrs, kids)
    }

    /// (attrs, elements) from ## documentation and an initial [annotation].
    private mutating func leading() throws -> ([(String, String)], [XElement]) {
        var docs: [XElement] = []
        var attrs: [(String, String)] = []
        var els: [XElement] = []
        while case .doc(let text) = tok {
            next()
            docs.append(XElement("a:documentation", [], [.text(text)]))
        }
        if isPunct("[") {
            next()
            attrs = try annotationAttributes()
            for (name, _) in attrs {
                guard let colon = name.firstIndex(of: ":") else {
                    throw cfail("5", "annotation attribute \(name) needs a prefix")
                }
                if try nsURI(String(name[..<colon])) == .uri(rngNamespace) {
                    throw cfail("5", "annotation attribute in the RELAX NG namespace")
                }
            }
            while !isPunct("]") { els.append(try annotationElement()) }
            next()
        }
        return (attrs, docs + els)
    }

    private mutating func follow() throws -> [XElement] {
        var out: [XElement] = []
        while isPunct(">>") {
            next()
            out.append(try annotationElement())
        }
        return out
    }

    // MARK: Name classes

    private mutating func ncPrimary(_ forAttribute: Bool) throws -> XElement {
        let (attrs, els) = try leading()
        let tk = tok
        let node: XElement
        switch tk {
        case .punct("("):
            next()
            node = try ncExpr(forAttribute)
            try expect(")")
        case .punct("*"):
            next()
            node = XElement("anyName")
        case .nsname(let p):
            next()
            node = XElement("nsName", nsAttribute(try nsURI(p)))
        case .cname(let p, let l):
            next()
            node = XElement("name", nsAttribute(try nsURI(p)), [.text(l)])
        case .name(let s), .qid(let s):
            next()
            node = XElement("name", forAttribute ? [("ns", "")] : nsAttribute(defaultNS), [.text(s)])
        default:
            throw cfail("2", "expected a name class, found \(tk)")
        }
        return node.annotated(attrs, els)
    }

    /// nameClass: primaries joined by | or a single - except; mixing requires
    /// parentheses (§2).
    private mutating func ncExpr(_ forAttribute: Bool) throws -> XElement {
        let first = try ncPrimary(forAttribute)
        if isPunct("-") {
            guard first.name == "anyName" || first.name == "nsName" else {
                throw cfail("2", "only * and ns:* take an except")
            }
            next()
            let ex = try ncPrimary(forAttribute)
            if isPunct("|") { throw cfail("2", "| and - mixed without parentheses") }
            return first.annotated([], [XElement("except", [], [.element(ex)])])
        }
        if isPunct("|") {
            var items = [first]
            while isPunct("|") {
                next()
                items.append(try ncPrimary(forAttribute))
            }
            if isPunct("-") { throw cfail("2", "| and - mixed without parentheses") }
            return XElement("choice", [], items.map(XChild.element))
        }
        return first
    }

    private mutating func nameClass(_ forAttribute: Bool) throws -> (XElement, [XElement]) {
        let nc = try ncExpr(forAttribute)
        return (nc, try follow())
    }

    // MARK: Patterns

    private func datatypeLibrary(_ prefix: String) throws -> String {
        if let u = dtDecls.first(where: { $0.0 == prefix })?.1 { return u }
        if prefix == "xsd" { return xsdLibraryURI }
        throw cfail("4", "undeclared datatypes prefix \(prefix)")
    }

    private mutating func params() throws -> [XElement] {
        try expect("{")
        var out: [XElement] = []
        while !isPunct("}") {
            let (attrs, els) = try leading()
            let name = try identifierOrKeyword()
            try expect("=")
            out.append(XElement("param", [("name", name)], [.text(try literal())]).annotated(attrs, els))
        }
        next()
        return out
    }

    /// Pattern elements whose content is text: §5.1 turns their annotation
    /// elements into FOLLOWING siblings rather than children.
    private static let textOnly: Set<String> = ["value", "param", "name"]

    /// (node, following) — following are annotation elements that §5.1
    /// places after a text-only element.
    private mutating func primary() throws -> (XElement, [XElement]) {
        let (attrs, els) = try leading()
        let node = try primaryBare()
        if Self.textOnly.contains(node.name) { return (node.annotated(attrs, []), els) }
        return (node.annotated(attrs, els), [])
    }

    private mutating func braced() throws -> XElement {
        try expect("{")
        let p = try pattern()
        try expect("}")
        return p
    }

    private mutating func primaryBare() throws -> XElement {
        let tk = tok
        if isKeyword("element") || isKeyword("attribute") {
            let attribute = isKeyword("attribute")
            next()
            let (nc, follow) = try nameClass(attribute)
            let p = try braced()
            return XElement(attribute ? "attribute" : "element", [],
                            [.element(nc)] + follow.map(XChild.element) + [.element(p)])
        }
        if isKeyword("list") || isKeyword("mixed") {
            let name = isKeyword("list") ? "list" : "mixed"
            next()
            return XElement(name, [], [.element(try braced())])
        }
        if isKeyword("parent") {
            next()
            return XElement("parentRef", [("name", try identifier())])
        }
        for k in ["empty", "text", "notAllowed"] where isKeyword(k) {
            next()
            return XElement(k)
        }
        if isKeyword("external") {
            next()
            let href = try literal()
            return XElement("externalRef", [("href", href)] + (try inherit()))
        }
        if isKeyword("grammar") {
            next()
            try expect("{")
            let content = try grammarContentList(close: "}")
            try expect("}")
            return XElement("grammar", [], content.map(XChild.element))
        }
        if isPunct("(") {
            next()
            let p = try pattern()
            try expect(")")
            return p
        }
        if isKeyword("string") || isKeyword("token") { return try datatypePattern() }
        switch tk {
        case .cname: return try datatypePattern()
        case .literal:
            return XElement("value", [("datatypeLibrary", ""), ("type", "token")], [.text(try literal())])
        case .name, .qid:
            return XElement("ref", [("name", try identifier())])
        default:
            throw cfail("2", "expected a pattern, found \(tk)")
        }
    }

    private mutating func datatypePattern() throws -> XElement {
        let tk = next()
        let base: [(String, String)]
        switch tk {
        case .cname(let p, let l): base = [("datatypeLibrary", try datatypeLibrary(p)), ("type", l)]
        case .name(let s): base = [("datatypeLibrary", ""), ("type", s)]
        default: preconditionFailure("a datatype name")
        }
        if case .literal = tok { return XElement("value", base, [.text(try literal())]) }
        let ps = isPunct("{") ? try params() : []
        var except: [XElement] = []
        if isPunct("-") {
            next()
            except = [XElement("except", [], [.element(try particle().0)])]
        }
        return XElement("data", base, (ps + except).map(XChild.element))
    }

    /// §4: inherit = prefix gives the referenced file's ns; absent, the
    /// default namespace is inherited.
    private mutating func inherit() throws -> [(String, String)] {
        if isKeyword("inherit") {
            next()
            try expect("=")
            return nsAttribute(try nsURI(try identifierOrKeyword()))
        }
        return nsAttribute(defaultNS)
    }

    private mutating func particle() throws -> (XElement, [XElement]) {
        var (p, after) = try primary()
        while true {
            if isPunct("?") { next(); p = XElement("optional", [], [.element(p)]) }
            else if isPunct("*") { next(); p = XElement("zeroOrMore", [], [.element(p)]) }
            else if isPunct("+") { next(); p = XElement("oneOrMore", [], [.element(p)]) }
            else { break }
        }
        return (p, after + (try follow()))
    }

    /// Particles joined by one operator throughout: , & or | (§2: no
    /// precedence). At TOP a lone particle's following annotations have no
    /// parent (§5).
    private mutating func pattern(top: Bool = false) throws -> XElement {
        var items: [XElement] = []
        var op: String?
        var follows = false
        func take(_ parser: inout CompactParser) throws {
            let (p, follow) = try parser.particle()
            items.append(p)
            if !follow.isEmpty { follows = true }
            items += follow
        }
        try take(&self)
        while true {
            let o = [",", "&", "|"].first { isPunct($0) }
            guard let o else { break }
            if let op, op != o { throw cfail("2", "\(op) and \(o) mixed without parentheses") }
            op = o
            next()
            try take(&self)
        }
        if top && follows && op == nil { throw cfail("5", "an annotation follows the schema's only pattern") }
        guard let op else {
            return items.count == 1 ? items[0] : XElement("group", [], items.map(XChild.element))
        }
        let name = op == "," ? "group" : op == "&" ? "interleave" : "choice"
        return XElement(name, [], items.map(XChild.element))
    }

    // MARK: Grammar content

    private mutating func assignMethod() throws -> [(String, String)] {
        if isPunct("=") { next(); return [] }
        if isPunct("|=") { next(); return [("combine", "choice")] }
        if isPunct("&=") { next(); return [("combine", "interleave")] }
        throw cfail("2", "expected =, |= or &=, found \(tok)")
    }

    private mutating func grammarContent(inInclude: Bool) throws -> XElement {
        let (attrs, els) = try leading()
        let tk = tok
        let node: XElement
        if isKeyword("start") {
            next()
            let c = try assignMethod()
            node = XElement("start", c, [.element(try pattern())])
        } else if isKeyword("div") {
            next()
            try expect("{")
            let content = try grammarContentList(close: "}", inInclude: inInclude)
            try expect("}")
            node = XElement("div", [], content.map(XChild.element))
        } else if isKeyword("include") && !inInclude {
            next()
            let href = try literal()
            let inh = try inherit()
            var content: [XElement] = []
            if isPunct("{") {
                next()
                content = try grammarContentList(close: "}", inInclude: true)
                try expect("}")
            }
            node = XElement("include", [("href", href)] + inh, content.map(XChild.element))
        } else if isNameLike, isPunct("[", tok2) {
            // §5.4: a grammar annotation element
            node = try annotationElement()
        } else {
            switch tk {
            case .name, .qid: node = try define()
            default: throw cfail("2", "expected grammar content, found \(tk)")
            }
        }
        return node.annotated(attrs, els)
    }

    private mutating func define() throws -> XElement {
        let name = try identifier()
        let c = try assignMethod()
        return XElement("define", [("name", name)] + c, [.element(try pattern())])
    }

    private mutating func grammarContentList(close: String?, inInclude: Bool = false) throws -> [XElement] {
        var out: [XElement] = []
        while !(close.map { isPunct($0) } ?? false) && tok != .eof {
            out.append(try grammarContent(inInclude: inInclude))
        }
        return out
    }

    /// Does the top level continue as grammar content rather than a
    /// pattern? Decided past any leading annotation, which both may carry.
    private func grammarContentStarts() -> Bool {
        var j = i
        while case .doc = toks[j] { j += 1 }
        if toks[j] == .punct("[") {
            var depth = 0
            while j < toks.count {
                let tk = toks[j]
                j += 1
                if tk == .punct("[") { depth += 1 }
                if tk == .punct("]") { depth -= 1; if depth == 0 { break } }
            }
        }
        let tk = j < toks.count ? toks[j] : .eof
        let tk2 = j + 1 < toks.count ? toks[j + 1] : .eof
        if isKeyword("start", tk) || isKeyword("div", tk) || isKeyword("include", tk) { return true }
        switch tk {
        case .name, .qid, .cname:
            if isPunct("[", tk2) { return true }
        default:
            break
        }
        switch tk {
        case .name, .qid: return isPunct("=", tk2) || isPunct("|=", tk2) || isPunct("&=", tk2)
        default: return false
        }
    }

    // MARK: Top level (§2 topLevel, §4 declarations)

    /// A namespace declaration (§4): checked, then bound unless it is the
    /// default's unprefixed form.
    private mutating func bind(_ prefix: String?, _ u: NamespaceValue) throws {
        try checkBinding(prefix, u)
        guard let prefix else { return }
        if nsDecls.contains(where: { $0.0 == prefix }) { throw cfail("4", "\(prefix) declared twice") }
        nsDecls.insert((prefix, u), at: 0)
    }

    private mutating func namespaceValue() throws -> NamespaceValue {
        if isKeyword("inherit") {
            next()
            return .inherit
        }
        return .uri(try literal())
    }

    private mutating func declarations() throws {
        while true {
            if isKeyword("namespace") {
                next()
                let prefix = try identifierOrKeyword()
                try expect("=")
                try bind(prefix, try namespaceValue())
            } else if isKeyword("default") {
                next()
                guard isKeyword("namespace") else { throw cfail("2", "expected namespace after default") }
                next()
                let prefix = isPunct("=") ? nil : try identifierOrKeyword()
                try expect("=")
                let u = try namespaceValue()
                try bind(prefix, u)
                defaultNS = u
            } else if isKeyword("datatypes") {
                next()
                let prefix = try identifierOrKeyword()
                try expect("=")
                let u = try literal()
                if dtDecls.contains(where: { $0.0 == prefix }) { throw cfail("4", "datatypes \(prefix) declared twice") }
                dtDecls.insert((prefix, u), at: 0)
            } else {
                return
            }
        }
    }

    /// The XML-syntax tree of the schema.
    mutating func schema() throws -> XElement {
        try declarations()
        let root: XElement
        if grammarContentStarts() || tok == .eof {
            root = XElement("grammar", [], try grammarContentList(close: nil).map(XChild.element))
        } else {
            root = try pattern(top: true)
        }
        guard tok == .eof else { throw cfail("2", "unexpected \(tok) after the schema") }
        // the root carries every declaration, so annotations and QName
        // values resolve; the default namespace becomes an inherited ns (§4)
        var attrs: [(String, String)] = [("xmlns", rngNamespace), ("xmlns:a", annotationsNamespace)]
        // A prefix bound to "" (no namespace) is NOT declared: XML 1.0 has
        // no `xmlns:p=""` (Namespaces in XML §5), and the names it qualifies
        // are already written with ns="".
        for (p, u) in nsDecls {
            if case .uri(let s) = u, !s.isEmpty, p != "a", p != "xml" { attrs.append(("xmlns:\(p)", s)) }
        }
        attrs += nsAttribute(defaultNS)
        // the root's own attributes last; a declaration it repeats (its own
        // ns, from `external` or `inherit`) is not written twice
        let own = Set(root.attributes.map(\.0))
        attrs = attrs.filter { !own.contains($0.0) } + root.attributes
        return XElement(root.name, attrs, root.children)
    }
}
