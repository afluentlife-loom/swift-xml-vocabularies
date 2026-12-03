import Foundation

/// The declarations a NON-VALIDATING processor must use (XML 1.0 (Fifth
/// Edition) §5.1): "[it] MUST use the information in those declarations to
/// normalize attribute values, include the replacement text of internal
/// entities, and supply default attribute values" — plus the element
/// declarations, whose element-only content models decide which whitespace
/// is element content whitespace (XML 1.0 §2.10; XDM 3.1 §6.7.3).
///
/// Read from the internal subset (XML 1.0 §2.8), then from the external subset and
/// external parameter entities when the loader has a resolver for them —
/// a non-validating processor may read them or not (XML 1.0 §5.1); the CL engine
/// does, and the two are each other's oracle. One that is not read stops
/// the processing of later entity and attribute-list declarations (XML 1.0 §5.1:
/// "it MUST NOT process entity declarations or attribute-list declarations
/// encountered after a reference to a parameter entity that is not read")
/// unless the document is standalone.
///
/// The scaffold's own reader. `DTDAttributeTypes` answers the tree loader's
/// one question (which attributes are IDs) over Foundation's parser, which
/// does all the rest itself.
struct DocumentTypeDeclaration {

    /// An element declaration's content specification (§3.2).
    enum ContentSpec { case empty, any, mixed, children }

    /// A general entity (§4.2).
    enum GeneralEntity {
        /// Its replacement text (§4.5): character references and
        /// parameter-entity references in the literal already expanded,
        /// general-entity references bypassed.
        case `internal`([UInt8])
        /// An external parsed entity: its system identifier as written.
        case external(systemID: String)
        /// An unparsed entity (NDATA) — never referenced in content (§4.4.4).
        case unparsed
    }

    /// One attribute definition of an ATTLIST (§3.3).
    struct AttributeDefinition {
        /// The attribute's name as written (`prefix:local`).
        let name: String
        /// `CDATA`, `ID`, …, `NOTATION`, or `(` for an enumeration.
        let type: String
        /// The default value, normalised as §3.3.3 says, for `#FIXED` and
        /// plain defaults; nil for `#REQUIRED` and `#IMPLIED`.
        let defaultValue: [UInt8]?

        /// §3.3.3: a value of any type but CDATA is further normalised —
        /// leading and trailing spaces dropped, runs of spaces made one.
        var isTokenized: Bool { type != "CDATA" }
    }

    /// The element's name as written → its content specification. The
    /// first declaration binds (a second is a validity error, §3.2).
    var elementContent: [String: ContentSpec] = [:]
    /// The entity's name → the entity. The first declaration binds (§4.2).
    var generalEntities: [String: GeneralEntity] = [:]
    /// The element's name as written → its attribute definitions, in
    /// declaration order. The first definition of an attribute binds (§3.3).
    var attributeLists: [String: [AttributeDefinition]] = [:]
    /// Whether a reference to an unread parameter entity was met, after
    /// which entity and attribute-list declarations were not processed.
    var skippedDeclarations = false

    var isEmpty: Bool { elementContent.isEmpty && generalEntities.isEmpty && attributeLists.isEmpty }

    /// The predefined entities (§4.6), which a document may also declare.
    static let predefined: [String: UInt8] = [
        "lt": UInt8(ascii: "<"), "gt": UInt8(ascii: ">"), "amp": UInt8(ascii: "&"),
        "apos": UInt8(ascii: "'"), "quot": UInt8(ascii: "\""),
    ]

    /// Where the document type declaration is in a document entity: its
    /// whole extent and its internal subset's, if it has one. Nil when the
    /// prolog (§2.8) holds none. Walks the prolog only: the XML declaration,
    /// comments, PIs and whitespace before the first element.
    static func locate(in bytes: UnsafeBufferPointer<UInt8>, from start: Int) throws
        -> (declaration: Range<Int>, subset: Range<Int>?, systemID: String?)? {
        var i = start
        let n = bytes.count
        func at(_ s: String) -> Bool {
            let p = Array(s.utf8)
            guard i + p.count <= n else { return false }
            for k in 0..<p.count where bytes[i + k] != p[k] { return false }
            return true
        }
        while i < n {
            let b = bytes[i]
            if b == 0x20 || b == 0x09 || b == 0x0A || b == 0x0D { i += 1; continue }
            if at("<?") {
                while i < n, !at("?>") { i += 1 }
                i += 2; continue
            }
            if at("<!--") {
                i += 4
                while i < n, !at("-->") { i += 1 }
                i += 3; continue
            }
            guard at("<!DOCTYPE") else { return nil }
            let begin = i
            i += 9
            var quote: UInt8? = nil
            var literalStart = 0
            // ExternalID ::= 'SYSTEM' S SystemLiteral | 'PUBLIC' S PubidLiteral S SystemLiteral (§4.2.2)
            var literals: [String] = []
            var isPublic = false
            func systemID() -> String? { literals.count > (isPublic ? 1 : 0) ? literals[isPublic ? 1 : 0] : nil }
            while i < n {
                let c = bytes[i]
                if let q = quote {
                    if c == q {
                        quote = nil
                        literals.append(String(decoding: bytes[literalStart..<i], as: UTF8.self))
                    }
                } else if c == UInt8(ascii: "\"") || c == UInt8(ascii: "'") {
                    quote = c
                    literalStart = i + 1
                } else if c == UInt8(ascii: "P"), literals.isEmpty, at("PUBLIC") {
                    isPublic = true
                } else if c == UInt8(ascii: "[") {
                    let subsetStart = i + 1
                    let end = try subsetEnd(bytes, from: i + 1)
                    i = end + 1
                    while i < n, bytes[i] != UInt8(ascii: ">") { i += 1 }
                    guard i < n else { break }
                    return (begin..<i + 1, subsetStart..<end, systemID())
                } else if c == UInt8(ascii: ">") {
                    return (begin..<i + 1, nil, systemID())
                }
                i += 1
            }
            throw XDMError(.FODC0006, "scaffold: unterminated document type declaration at byte \(begin)")
        }
        return nil
    }

    /// The `]` that closes an internal subset starting at FROM: past every
    /// declaration's literals, comments and PIs, where a `]` is data.
    static func subsetEnd(_ bytes: UnsafeBufferPointer<UInt8>, from: Int) throws -> Int {
        var i = from
        let n = bytes.count
        func at(_ p: [UInt8]) -> Bool {
            guard i + p.count <= n else { return false }
            for k in 0..<p.count where bytes[i + k] != p[k] { return false }
            return true
        }
        let commentOpen = Array("<!--".utf8), commentClose = Array("-->".utf8)
        let piOpen = Array("<?".utf8), piClose = Array("?>".utf8)
        var quote: UInt8? = nil
        while i < n {
            let c = bytes[i]
            if let q = quote {
                if c == q { quote = nil }
                i += 1; continue
            }
            if at(commentOpen) {
                i += 4
                while i < n, !at(commentClose) { i += 1 }
                i += 3; continue
            }
            if at(piOpen) {
                i += 2
                while i < n, !at(piClose) { i += 1 }
                i += 2; continue
            }
            if c == UInt8(ascii: "]") { return i }
            if c == UInt8(ascii: "\"") || c == UInt8(ascii: "'") { quote = c }
            i += 1
        }
        throw XDMError(.FODC0006, "scaffold: unterminated internal subset at byte \(from)")
    }

    /// Read a document type declaration's declarations: the internal
    /// SUBSET, then — when EXTERNAL ENTITY can read it — the external subset
    /// named by SYSTEMID (§2.8: "the internal subset is considered to
    /// occur before the external subset", so with first-declaration-binds
    /// the internal one wins). External parameter entities are read the
    /// same way. STANDALONE is the XML declaration's standalone="yes"
    /// (§2.9), which keeps declarations after an unread parameter entity in
    /// force.
    static func read(_ subset: [UInt8], externalSubset systemID: String? = nil, standalone: Bool = false,
                     externalEntity: ((String) throws -> [UInt8])? = nil) throws -> DocumentTypeDeclaration {
        var reader = Reader(standalone: standalone, externalEntity: externalEntity)
        try reader.declarations(subset, depth: 0)
        if let systemID {
            try reader.externalDeclarations(systemID, relativeTo: "", depth: 0)
        }
        return reader.result
    }

    // MARK: - The reader

    struct Reader {
        var result = DocumentTypeDeclaration()
        var parameterEntities: [String: [UInt8]?] = [:]     // nil: external
        /// An external parameter entity's system identifier, resolved
        /// against the entity that declared it.
        var parameterSystemIDs: [String: String] = [:]
        let standalone: Bool
        let externalEntity: ((String) throws -> [UInt8])?
        var processing = true
        /// Reading the external subset or an external parameter entity
        /// (§2.8: there a parameter-entity reference may occur within a
        /// declaration, and conditional sections are allowed), and the
        /// system identifier of the entity being read, for relative ones.
        var external = false
        var base = ""

        init(standalone: Bool, externalEntity: ((String) throws -> [UInt8])? = nil) {
            self.standalone = standalone
            self.externalEntity = externalEntity
        }

        func fail(_ what: String) -> XDMError {
            XDMError(.FODC0006, "scaffold: \(external ? "external subset" : "internal subset"): \(what)")
        }

        /// SYSTEMID relative to the entity whose declaration names it
        /// (§4.2.2: "relative to the location of the resource within which
        /// the entity declaration occurs"), still relative to the document
        /// when that is.
        static func resolved(_ systemID: String, against base: String) -> String {
            guard !base.isEmpty, let root = URL(string: "file:///.document/"),
                  let baseURL = URL(string: base, relativeTo: root),
                  let url = URL(string: systemID, relativeTo: baseURL)?.absoluteURL else { return systemID }
            if url.isFileURL, url.path.hasPrefix("/.document/") { return String(url.path.dropFirst(11)) }
            return url.absoluteString
        }

        /// Read the external entity SYSTEMID as declarations (§2.8,
        /// extSubset; §4.4.8 for a parameter entity). Not read — no
        /// resolver, or it fails — is what §5.1 allows a non-validating
        /// processor, and then later entity and attribute-list declarations
        /// are not processed.
        mutating func externalDeclarations(_ systemID: String, relativeTo declaringBase: String,
                                           depth: Int) throws {
            let id = Self.resolved(systemID, against: declaringBase)
            guard let externalEntity,
                  let octets = try? externalEntity(id),
                  let text = try? XMLEntityDecoding.externalParsedEntity(octets) else {
                if !standalone { processing = false; result.skippedDeclarations = true }
                return
            }
            let (wasExternal, wasBase) = (external, base)
            external = true
            base = id
            defer { external = wasExternal; base = wasBase }
            try declarations(text, depth: depth + 1)
        }

        /// intSubset ::= (markupdecl | DeclSep)* (§2.8). A parameter-entity
        /// reference between declarations includes its replacement text as
        /// declarations (§4.4.8); within one it is a well-formedness error
        /// in the internal subset (WFC: PEs in Internal Subset).
        mutating func declarations(_ text: [UInt8], depth: Int) throws {
            guard depth < 32 else { throw fail("parameter entities nest too deeply") }
            var s = Cursor(text)
            while true {
                s.skipSpace()
                guard !s.atEnd else { return }
                if s.at("<!--") {
                    guard s.skip(past: "-->") else { throw fail("unterminated comment") }
                } else if s.at("<?") {
                    guard s.skip(past: "?>") else { throw fail("unterminated processing instruction") }
                } else if external, s.at("<![") {
                    try conditionalSection(&s, depth: depth)
                } else if external, s.at("<!") {
                    // §2.8: in the external subset a parameter-entity
                    // reference may occur within a markup declaration; its
                    // replacement text is included as a PE (§4.4.8), or in
                    // an entity value as a literal (§4.4.5).
                    let end = try declarationEnd(s)
                    var d = Cursor(try expandingParameterReferences(Array(s.text[s.i..<end]), depth: depth))
                    s.i = end
                    guard try markupDeclaration(&d) else { throw fail("unexpected \(d.context)") }
                } else if try markupDeclaration(&s) {
                    continue
                } else if s.peek == UInt8(ascii: "%") {
                    s.i += 1
                    let name = try s.name()
                    guard s.take(UInt8(ascii: ";")) else { throw fail("malformed parameter-entity reference %\(name)") }
                    guard let entry = parameterEntities[name] else {
                        // Its declaration may be one not processed (§5.1);
                        // then WFC: Entity Declared does not apply.
                        if !processing { continue }
                        throw fail("undeclared parameter entity %\(name);")
                    }
                    if let replacement = entry {
                        try declarations(replacement, depth: depth + 1)
                    } else if let systemID = parameterSystemIDs[name] {
                        try externalDeclarations(systemID, relativeTo: "", depth: depth)
                    }
                } else {
                    throw fail("unexpected \(s.context) in the internal subset")
                }
            }
        }

        /// One markup declaration at the cursor, if one starts there.
        mutating func markupDeclaration(_ s: inout Cursor) throws -> Bool {
            if s.at("<!ELEMENT") { s.i += 9; try element(&s) }
            else if s.at("<!ATTLIST") { s.i += 9; try attributeList(&s) }
            else if s.at("<!ENTITY") { s.i += 8; try entity(&s) }
            else if s.at("<!NOTATION") { s.i += 10; try skipDeclaration(&s) }
            else { return false }
            return true
        }

        /// Just past the `>` of the declaration at the cursor, its literals
        /// skipped.
        func declarationEnd(_ s: Cursor) throws -> Int {
            var t = s
            while !t.atEnd {
                let c = t.peek
                if c == UInt8(ascii: "\"") || c == UInt8(ascii: "'") { _ = try t.literal(); continue }
                t.i += 1
                if c == UInt8(ascii: ">") { return t.i }
            }
            throw fail("unterminated declaration")
        }

        /// One declaration's text with its parameter-entity references
        /// replaced: outside literals by the replacement text with a space
        /// either side (§4.4.8, included as PE); inside an entity value by
        /// the replacement text alone (§4.4.5, included in literal); in any
        /// other literal not at all (§4.4.1, not recognized).
        mutating func expandingParameterReferences(_ declaration: [UInt8], depth: Int) throws -> [UInt8] {
            let isEntity = declaration.starts(with: Array("<!ENTITY".utf8))
            var out: [UInt8] = []
            out.reserveCapacity(declaration.count)
            var quote: UInt8? = nil
            var literals = 0
            var sawExternalID = false
            var k = 0
            while k < declaration.count {
                let b = declaration[k]
                if let q = quote {
                    if b == q { quote = nil; out.append(b); k += 1; continue }
                    let inEntityValue = isEntity && literals == 1 && !sawExternalID
                    if b == UInt8(ascii: "%"), inEntityValue, let (name, end) = referenceName(declaration, at: k) {
                        out.append(contentsOf: try parameterReplacement(name, depth: depth))
                        k = end
                        continue
                    }
                    out.append(b); k += 1; continue
                }
                if b == UInt8(ascii: "\"") || b == UInt8(ascii: "'") {
                    quote = b; literals += 1; out.append(b); k += 1; continue
                }
                if b == UInt8(ascii: "%"), let (name, end) = referenceName(declaration, at: k) {
                    out.append(0x20)
                    out.append(contentsOf: try parameterReplacement(name, depth: depth))
                    out.append(0x20)
                    k = end
                    continue
                }
                if isEntity, literals == 0, b == UInt8(ascii: "S") || b == UInt8(ascii: "P"),
                   declaration[k...].starts(with: Array("SYSTEM".utf8))
                    || declaration[k...].starts(with: Array("PUBLIC".utf8)) {
                    sawExternalID = true
                }
                out.append(b); k += 1
            }
            return out
        }

        /// `%name;` at K: the name and the index past the `;`; nil when K
        /// is a `%` not followed by a name (the PE declaration's own `%`).
        func referenceName(_ text: [UInt8], at k: Int) -> (String, Int)? {
            var e = k + 1
            while e < text.count, e - k < 256 {
                let c = text[e]
                if c == UInt8(ascii: ";") { break }
                if [0x20, 0x09, 0x0A, 0x0D].contains(c) || c == UInt8(ascii: "%") || c == UInt8(ascii: "\"")
                    || c == UInt8(ascii: "'") || c == UInt8(ascii: ">") || c == UInt8(ascii: "(")
                    || c == UInt8(ascii: ")") || c == UInt8(ascii: "|") || c == UInt8(ascii: ",") { return nil }
                e += 1
            }
            guard e < text.count, text[e] == UInt8(ascii: ";"), e > k + 1 else { return nil }
            return (String(decoding: text[(k + 1)..<e], as: UTF8.self), e + 1)
        }

        /// A parameter entity's replacement text, an external one read
        /// through the resolver (its text declaration removed).
        mutating func parameterReplacement(_ name: String, depth: Int) throws -> [UInt8] {
            guard depth < 32 else { throw fail("parameter entities nest too deeply") }
            switch parameterEntities[name] {
            case .some(.some(let text)): return text
            case .some(.none):
                let id = parameterSystemIDs[name] ?? ""
                guard let externalEntity, let octets = try? externalEntity(id) else {
                    throw fail("external parameter entity %\(name); (\(id)) could not be read")
                }
                return try XMLEntityDecoding.externalParsedEntity(octets)
            case .none:
                throw fail("undeclared parameter entity %\(name);")
            }
        }

        /// conditionalSect ::= includeSect | ignoreSect (§3.4), the keyword
        /// written or a parameter-entity reference.
        mutating func conditionalSection(_ s: inout Cursor, depth: Int) throws {
            s.i += 3
            s.skipSpace()
            var keyword: String
            if s.peek == UInt8(ascii: "%"), let (name, end) = referenceName(s.text, at: s.i) {
                keyword = String(decoding: try parameterReplacement(name, depth: depth), as: UTF8.self)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                s.i = end
            } else {
                keyword = try s.name()
            }
            s.skipSpace()
            guard s.take(UInt8(ascii: "[")) else { throw fail("malformed conditional section") }
            let start = s.i
            var nesting = 1
            while !s.atEnd {
                if s.at("<![") { nesting += 1; s.i += 3; continue }
                if s.at("]]>") {
                    nesting -= 1
                    if nesting == 0 { break }
                    s.i += 3; continue
                }
                s.i += 1
            }
            guard !s.atEnd else { throw fail("unterminated conditional section") }
            let body = Array(s.text[start..<s.i])
            s.i += 3
            switch keyword {
            case "INCLUDE": try declarations(body, depth: depth + 1)
            case "IGNORE": break
            default: throw fail("conditional section keyword \(keyword)")
            }
        }

        /// The rest of a declaration, through its `>`, past its literals;
        /// a parameter-entity reference inside it is refused (WFC: PEs in
        /// Internal Subset).
        mutating func skipDeclaration(_ s: inout Cursor) throws {
            while !s.atEnd {
                let c = s.peek
                if c == UInt8(ascii: "\"") || c == UInt8(ascii: "'") { _ = try s.literal(); continue }
                if c == UInt8(ascii: "%") { throw fail("parameter-entity reference within a declaration") }
                s.i += 1
                if c == UInt8(ascii: ">") { return }
            }
            throw fail("unterminated declaration")
        }

        /// elementdecl ::= '<!ELEMENT' S Name S contentspec S? '>' (§3.2).
        mutating func element(_ s: inout Cursor) throws {
            try s.requireSpace()
            let name = try s.name()
            try s.requireSpace()
            let spec: ContentSpec
            if s.at("EMPTY") { spec = .empty }
            else if s.at("ANY") { spec = .any }
            else if s.peek == UInt8(ascii: "(") {
                var t = s
                t.i += 1
                t.skipSpace()
                spec = t.at("#PCDATA") ? .mixed : .children
            } else if s.peek == UInt8(ascii: "%") {
                throw fail("parameter-entity reference within a declaration")
            } else {
                throw fail("malformed content specification for \(name)")
            }
            try skipDeclaration(&s)
            if result.elementContent[name] == nil { result.elementContent[name] = spec }
        }

        /// AttlistDecl ::= '<!ATTLIST' S Name AttDef* S? '>' (§3.3).
        mutating func attributeList(_ s: inout Cursor) throws {
            try s.requireSpace()
            let element = try s.name()
            var definitions: [AttributeDefinition] = []
            while true {
                s.skipSpace()
                if s.take(UInt8(ascii: ">")) { break }
                guard !s.atEnd else { throw fail("unterminated ATTLIST \(element)") }
                if s.peek == UInt8(ascii: "%") { throw fail("parameter-entity reference within a declaration") }
                let name = try s.name()
                try s.requireSpace()
                let type: String
                if s.peek == UInt8(ascii: "(") {
                    type = "("
                    guard s.skip(past: ")") else { throw fail("unterminated enumeration") }
                } else {
                    type = try s.name()
                    if type == "NOTATION" {
                        try s.requireSpace()
                        guard s.peek == UInt8(ascii: "("), s.skip(past: ")") else {
                            throw fail("malformed NOTATION type")
                        }
                    }
                }
                try s.requireSpace()
                var value: [UInt8]? = nil
                if s.at("#REQUIRED") { s.i += 9 }
                else if s.at("#IMPLIED") { s.i += 8 }
                else {
                    if s.at("#FIXED") { s.i += 6; try s.requireSpace() }
                    let raw = try s.literal()
                    value = try normalised(raw, tokenized: type != "CDATA")
                }
                definitions.append(AttributeDefinition(name: name, type: type, defaultValue: value))
            }
            guard processing else { return }
            var list = result.attributeLists[element] ?? []
            for definition in definitions where !list.contains(where: { $0.name == definition.name }) {
                list.append(definition)
            }
            result.attributeLists[element] = list
        }

        /// EntityDecl (§4.2): general or parameter, internal or external.
        mutating func entity(_ s: inout Cursor) throws {
            try s.requireSpace()
            let parameter = s.take(UInt8(ascii: "%"))
            if parameter { try s.requireSpace() }
            let name = try s.name()
            try s.requireSpace()
            var value: [UInt8]? = nil
            var systemID: String? = nil
            var unparsed = false
            if s.peek == UInt8(ascii: "\"") || s.peek == UInt8(ascii: "'") {
                value = try replacementText(try s.literal())
            } else if s.at("SYSTEM") {
                s.i += 6
                try s.requireSpace()
                systemID = String(decoding: try s.literal(), as: UTF8.self)
            } else if s.at("PUBLIC") {
                s.i += 6
                try s.requireSpace()
                _ = try s.literal()
                try s.requireSpace()
                systemID = String(decoding: try s.literal(), as: UTF8.self)
            } else {
                throw fail("malformed entity declaration \(name)")
            }
            s.skipSpace()
            if s.at("NDATA") {
                guard !parameter else { throw fail("a parameter entity cannot be unparsed") }
                unparsed = true
            }
            try skipDeclaration(&s)
            guard processing else { return }
            let located = systemID.map { Self.resolved($0, against: base) }
            if parameter {
                if parameterEntities[name] == nil {
                    parameterEntities[name] = .some(value)
                    if let located { parameterSystemIDs[name] = located }
                }
            } else if result.generalEntities[name] == nil {
                if let value { result.generalEntities[name] = .internal(value) }
                else if unparsed { result.generalEntities[name] = .unparsed }
                else { result.generalEntities[name] = .external(systemID: located ?? "") }
            }
        }

        /// §4.5: the replacement text of an internal entity — character
        /// references expanded, general-entity references bypassed (left
        /// as written). A parameter-entity reference in an entity value is
        /// refused in the internal subset (WFC: PEs in Internal Subset).
        func replacementText(_ literal: [UInt8]) throws -> [UInt8] {
            var out: [UInt8] = []
            out.reserveCapacity(literal.count)
            var k = 0
            while k < literal.count {
                let b = literal[k]
                if b == UInt8(ascii: "%") { throw fail("parameter-entity reference in an entity value") }
                if b == UInt8(ascii: "&"), k + 1 < literal.count, literal[k + 1] == UInt8(ascii: "#") {
                    guard let semi = literal[k...].firstIndex(of: UInt8(ascii: ";")) else {
                        throw fail("unterminated character reference")
                    }
                    out.append(contentsOf: try Self.characterReference(literal[(k + 2)..<semi]))
                    k = semi + 1
                    continue
                }
                if b == 0x0D {
                    // §2.11: a line end in the literal is a line feed.
                    out.append(0x0A)
                    k += k + 1 < literal.count && literal[k + 1] == 0x0A ? 2 : 1
                    continue
                }
                out.append(b)
                k += 1
            }
            return out
        }

        /// A default value normalised as §3.3.3 says: references replaced,
        /// each whitespace character a space; then, for a tokenized type,
        /// leading and trailing spaces dropped and runs made one.
        func normalised(_ literal: [UInt8], tokenized: Bool) throws -> [UInt8] {
            var out: [UInt8] = []
            try Self.appendAttributeValue(literal, entities: result.generalEntities, into: &out,
                                          active: [], fail: fail)
            return tokenized ? Self.collapsed(out) : out
        }

        /// §3.3.3's algorithm over one value, into OUT: a character
        /// reference appends its character, an entity reference its
        /// replacement text (normalised in turn), a whitespace character a
        /// space. Shared by default values and the scanner's attributes.
        static func appendAttributeValue(_ value: some Collection<UInt8>,
                                         entities: [String: GeneralEntity],
                                         into out: inout [UInt8], active: Set<String>,
                                         fail: (String) -> XDMError) throws {
            let v = Array(value)
            var k = 0
            while k < v.count {
                let b = v[k]
                if b == UInt8(ascii: "<") { throw fail("< in attribute value") }
                if b == UInt8(ascii: "&") {
                    guard let semi = v[k...].firstIndex(of: UInt8(ascii: ";")) else {
                        throw fail("unterminated reference in attribute value")
                    }
                    let body = v[(k + 1)..<semi]
                    if body.first == UInt8(ascii: "#") {
                        out.append(contentsOf: try characterReference(body.dropFirst()))
                    } else {
                        let name = String(decoding: body, as: UTF8.self)
                        if let c = predefined[name], entities[name] == nil { out.append(c) }
                        else {
                            switch entities[name] {
                            case .internal(let text)?:
                                guard !active.contains(name) else { throw fail("entity &\(name); refers to itself") }
                                try appendAttributeValue(text, entities: entities, into: &out,
                                                         active: active.union([name]), fail: fail)
                            case .external?, .unparsed?:
                                throw fail("external entity &\(name); in attribute value")
                            case nil:
                                if let c = predefined[name] { out.append(c) }
                                else { throw fail("undefined entity &\(name);") }
                            }
                        }
                    }
                    k = semi + 1
                    continue
                }
                out.append(b == 0x09 || b == 0x0A || b == 0x0D ? 0x20 : b)
                k += 1
            }
        }

        /// Leading and trailing spaces dropped, each run of spaces one.
        static func collapsed(_ value: [UInt8]) -> [UInt8] {
            var out: [UInt8] = []
            out.reserveCapacity(value.count)
            var pendingSpace = false
            for b in value {
                if b == 0x20 { pendingSpace = !out.isEmpty; continue }
                if pendingSpace { out.append(0x20); pendingSpace = false }
                out.append(b)
            }
            return out
        }

        /// The UTF-8 of a character reference's digits (`x` + hex, or
        /// decimal), checked against the Char production (§2.2).
        static func characterReference(_ digits: some Collection<UInt8>) throws -> [UInt8] {
            let d = Array(digits)
            let hex = d.first == UInt8(ascii: "x")
            let body = hex ? d.dropFirst() : d[...]
            guard !body.isEmpty, let value = UInt32(String(decoding: body, as: UTF8.self), radix: hex ? 16 : 10),
                  let scalar = Unicode.Scalar(value) else {
                throw XDMError(.FODC0006, "scaffold: malformed character reference")
            }
            return Array(String(Character(scalar)).utf8)
        }
    }

    /// A position in a declaration's text.
    struct Cursor {
        let text: [UInt8]
        var i = 0
        init(_ text: [UInt8]) { self.text = text }

        var atEnd: Bool { i >= text.count }
        var peek: UInt8 { i < text.count ? text[i] : 0 }
        var context: String { String(decoding: text[i..<min(text.count, i + 20)], as: UTF8.self) }

        func at(_ s: String) -> Bool {
            let p = Array(s.utf8)
            guard i + p.count <= text.count else { return false }
            for k in 0..<p.count where text[i + k] != p[k] { return false }
            return true
        }

        mutating func take(_ b: UInt8) -> Bool {
            guard peek == b, !atEnd else { return false }
            i += 1
            return true
        }

        mutating func skipSpace() {
            while i < text.count, [0x20, 0x09, 0x0A, 0x0D].contains(text[i]) { i += 1 }
        }

        mutating func requireSpace() throws {
            let before = i
            skipSpace()
            guard i > before else {
                throw XDMError(.FODC0006, "scaffold: DTD: whitespace required before \(context)")
            }
        }

        mutating func skip(past s: String) -> Bool {
            while !atEnd { if at(s) { i += s.utf8.count; return true }; i += 1 }
            return false
        }

        mutating func name() throws -> String {
            let start = i
            while i < text.count {
                let b = text[i]
                if [0x20, 0x09, 0x0A, 0x0D].contains(b) || b == UInt8(ascii: ">") || b == UInt8(ascii: ";")
                    || b == UInt8(ascii: "(") || b == UInt8(ascii: ")") || b == UInt8(ascii: "\"")
                    || b == UInt8(ascii: "'") || b == UInt8(ascii: "%") || b == UInt8(ascii: "|")
                    || b == UInt8(ascii: ",") || b == UInt8(ascii: "[") { break }
                i += 1
            }
            guard i > start else {
                throw XDMError(.FODC0006, "scaffold: DTD: a name expected at \(context)")
            }
            return String(decoding: text[start..<i], as: UTF8.self)
        }

        /// A quoted literal's content, the quotes consumed.
        mutating func literal() throws -> [UInt8] {
            let q = peek
            guard q == UInt8(ascii: "\"") || q == UInt8(ascii: "'") else {
                throw XDMError(.FODC0006, "scaffold: DTD: a quoted literal expected at \(context)")
            }
            i += 1
            let start = i
            while i < text.count, text[i] != q { i += 1 }
            guard i < text.count else {
                throw XDMError(.FODC0006, "scaffold: DTD: unterminated literal")
            }
            i += 1
            return Array(text[start..<(i - 1)])
        }
    }
}
