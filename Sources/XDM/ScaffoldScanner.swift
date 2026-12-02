import Foundation

/// The scan: one pass over the bytes, building `ScaffoldDocument`'s
/// arrays. Checks what it must (tag nesting and name matching,
/// attribute quoting, entity syntax) and refuses what it does not
/// model (DTD internal subsets with entity definitions).
///
/// PERFORMANCE SHAPE (2026-08-16).
/// The scan was 2–3x slower than the SBCL twin, and the gap had three
/// Swift-specific owners, none of them the algorithm:
///   1. `matches("<!--")` allocated `Array(pattern.utf8)` per call —
///      five times at every `<`, once PER BYTE in terminator loops.
///      Now the `Tok` constants.
///   2. Every record wrote 15 arrays stored on a CLASS — dynamic
///      exclusivity check + uniqueness check + retain/release each.
///      Now the columns are a value-type `Columns` OWNED BY THE
///      SCANNER (static exclusivity, no ARC traffic), reserved once
///      from the input size, and INSTALLED into the document when the
///      scan ends — one move, no copy.
///   3. Byte reads through a class-property array. See `Scanner.bytes`.
public enum ScaffoldLoader {

    /// The byte patterns the scan compares against, built once. Every
    /// site that used to write `matches("<!--")` now names one of these;
    /// nothing in the scan allocates to recognise a delimiter.
    enum Tok {
        static let commentOpen  = Array("<!--".utf8)
        static let commentClose = Array("-->".utf8)
        static let cdataOpen    = Array("<![CDATA[".utf8)
        static let cdataClose   = Array("]]>".utf8)
        static let doctype      = Array("<!DOCTYPE".utf8)
        static let piClose      = Array("?>".utf8)
        static let xmlDeclSpace = Array("<?xml ".utf8)
        static let xmlDeclClose = Array("<?xml?".utf8)
        static let selfClose    = Array("/>".utf8)
        static let xmlns        = Array("xmlns".utf8)
        static let xml          = Array("xml".utf8)
        static let id           = Array("id".utf8)
        static let xmlURI       = Array("http://www.w3.org/XML/1998/namespace".utf8)
        static let amp  = Array("amp".utf8),  lt = Array("lt".utf8), gt = Array("gt".utf8)
        static let quot = Array("quot".utf8), apos = Array("apos".utf8)
    }

    /// Parse, and hand back the DOCUMENT — the owner.
    ///
    /// It returned the root NODE until 2026-08-16, which read nicely
    /// and leaked every document ever parsed: the document owns its
    /// wrapper cache, each wrapper owned the document back, and ARC
    /// frees neither half of a cycle (13 MB per 3.2 MB file, measured;
    /// `LifetimeProbe` is the guard). Nodes now BORROW their document,
    /// so something has to hold it — and the natural something is the
    /// caller, holding what the loader returned. Take `.root` from it
    /// and keep the document alive for as long as you use any node.
    public static func load(string: String,
                            stripWhitespaceOnlyText: Bool = false) throws -> ScaffoldDocument {
        // A String is already characters: its declaration's encoding
        // describes bytes that no longer exist, and decoding the UTF-8
        // below by it read "père" from an ISO-8859-1 file as "pÃ¨re"
        // (the 6cf9ec03 export carries such files as their characters).
        var text = XMLLoader.declaringUTF8(string)
        text.makeContiguousUTF8()
        return try load(bytes: Array(text.utf8),
                        stripWhitespaceOnlyText: stripWhitespaceOnlyText)
    }

    /// EXTERNAL ENTITY is how an external parsed entity's system
    /// identifier becomes its octets (XML 1.0 §4.4.3: a non-validating
    /// processor MAY include them). Without it, or when it fails, a
    /// reference to one is refused: never left out silently.
    public static func load(bytes: [UInt8],
                            stripWhitespaceOnlyText: Bool = false,
                            externalEntity: ((String) throws -> [UInt8])? = nil) throws -> ScaffoldDocument {
        let entity = try XMLEntityDecoding.documentEntity(bytes)
        let prolog = try Prolog(entity, externalEntity: externalEntity)
        let document = ScaffoldDocument(source: prolog.source)
        // THE BORROW. `buf` is a non-owning view of `bytes`' storage,
        // valid ONLY inside this closure; the scanner lives and dies
        // inside it and stores nothing but offsets. `document.source`
        // is a `let`, so nothing can reallocate the storage underneath
        // us. This is what a `&[u8]` borrow is in Rust, checked here by
        // discipline rather than by the compiler:
        //   - never store `buf` (or a pointer derived from it) in
        //     anything that outlives the closure;
        //   - never mutate the array while inside;
        //   - `buf.count` is the bound; release builds check nothing.
        try document.source.withUnsafeBufferPointer { buf in
            var scanner = Scanner(document: document, buf: buf,
                                  strip: stripWhitespaceOnlyText, start: entity.start)
            scanner.limit = prolog.documentEnd
            scanner.doctypeEnd = prolog.doctypeEnd
            scanner.dtd = prolog.dtd
            scanner.entityRegions = prolog.entityRegions
            scanner.attributeDeclarations = prolog.attributeDeclarations
            try scanner.scan()
            scanner.install()
        }
        document.markAttributes()
        return document
    }

    /// What is known before the scan: the document type declaration's
    /// extent and declarations, and the SOURCE the scan reads — the
    /// document entity, followed (only when the internal subset declares
    /// parsed general entities) by each entity's replacement text, so that
    /// markup in an entity is scanned like markup anywhere (XML 1.0 §4.4.2:
    /// the replacement text "is processed in place of the reference itself
    /// as though it were part of the document at the location the
    /// reference was recognized"). A document without entities is not
    /// copied.
    struct Prolog {
        var source: [UInt8]
        var documentEnd: Int
        var doctypeEnd = -1
        var dtd: DocumentTypeDeclaration?
        /// An entity's replacement text in `source`, or why it has none.
        var entityRegions: [String: Result<Range<Int>, XDMError>] = [:]
        /// The element's name as written → what its ATTLISTs declare.
        var attributeDeclarations: [String: DeclaredAttributes] = [:]

        init(_ entity: (bytes: [UInt8], start: Int),
             externalEntity: ((String) throws -> [UInt8])?) throws {
            source = entity.bytes
            documentEnd = entity.bytes.count
            let located = try entity.bytes.withUnsafeBufferPointer { buf in
                try DocumentTypeDeclaration.locate(in: buf, from: entity.start)
            }
            guard let located else { return }
            doctypeEnd = located.declaration.upperBound
            // The external subset is read only through the resolver.
            let externalSubset = externalEntity == nil ? nil : located.systemID
            guard located.subset != nil || externalSubset != nil else { return }
            let declarations = try DocumentTypeDeclaration.read(
                located.subset.map { Array(entity.bytes[$0]) } ?? [],
                externalSubset: externalSubset, externalEntity: externalEntity)
            dtd = declarations
            for (name, declared) in declarations.generalEntities.sorted(by: { $0.key < $1.key }) {
                let text: [UInt8]
                switch declared {
                case .internal(let replacement):
                    text = replacement
                case .external(let systemID):
                    guard let externalEntity else {
                        entityRegions[name] = .failure(XDMError(.FODC0006,
                            "scaffold: external entity &\(name); (\(systemID)) is not read: no resolver"))
                        continue
                    }
                    do { text = try XMLEntityDecoding.externalParsedEntity(try externalEntity(systemID)) }
                    catch {
                        entityRegions[name] = .failure(XDMError(.FODC0006,
                            "scaffold: external entity &\(name); (\(systemID)) could not be read: \(error)"))
                        continue
                    }
                case .unparsed:
                    entityRegions[name] = .failure(XDMError(.FODC0006,
                        "scaffold: reference to the unparsed entity &\(name); (WFC: Parsed Entity)"))
                    continue
                }
                entityRegions[name] = .success(source.count..<source.count + text.count)
                source.append(contentsOf: text)
            }
            // Each default's name and value go into the source too, so a
            // defaulted attribute is slices like any other: names are
            // always source slices.
            for (element, definitions) in declarations.attributeLists {
                var declared = DeclaredAttributes()
                for definition in definitions {
                    if definition.isTokenized { declared.tokenized.insert(definition.name) }
                    guard let value = definition.defaultValue else { continue }
                    let nameStart = source.count
                    source.append(contentsOf: Array(definition.name.utf8))
                    let nameEnd = source.count
                    source.append(contentsOf: value)
                    let colon = definition.name.utf8.firstIndex(of: UInt8(ascii: ":"))
                        .map { nameStart + definition.name.utf8.distance(from: definition.name.utf8.startIndex, to: $0) }
                    declared.defaults.append(DeclaredAttributes.Default(
                        name: definition.name,
                        prefix: colon.map { nameStart..<$0 } ?? nameStart..<nameStart,
                        local: colon.map { ($0 + 1)..<nameEnd } ?? nameStart..<nameEnd,
                        value: nameEnd..<source.count))
                }
                attributeDeclarations[element] = declared
            }
        }
    }

    /// An element's ATTLIST declarations as the scan applies them: the
    /// defaults to supply (XML 1.0 §3.3.2, in declaration order, after the
    /// specified attributes) and the attributes of a tokenized type, whose
    /// values §3.3.3 normalises further.
    struct DeclaredAttributes {
        struct Default {
            let name: String
            let prefix: Range<Int>, local: Range<Int>, value: Range<Int>
        }
        var defaults: [Default] = []
        var tokenized: Set<String> = []
    }

    /// The record columns as ONE VALUE, so the scanner's writes are
    /// static-exclusivity struct mutations rather than class-property
    /// accesses. Same columns as `ScaffoldDocument`; the document
    /// receives them by `install()` after the scan.
    struct Columns {
        var decoded: [UInt8] = []
        var kind: [UInt8] = []
        var flags: [UInt8] = []
        var parentIndex: [Int32] = []
        var nextSibling: [Int32] = []
        var firstChild: [Int32] = []
        var attrCount: [Int32] = []
        var prefixOffset: [Int32] = []; var prefixLength: [Int32] = []
        var localOffset: [Int32] = [];  var localLength: [Int32] = []
        var uriOffset: [Int32] = [];    var uriLength: [Int32] = []
        var contentOffset: [Int32] = []; var contentLength: [Int32] = []
        /// Index into the document's interned name table; 0 = no name.
        var nameIds: [Int32] = []

        var count: Int { kind.count }

        /// One record ≈ 16 source bytes on markup-dense documents;
        /// reserving from that guess removes the early doublings and
        /// costs nothing but address space when it overshoots.
        init(reservingFor byteCount: Int) {
            let n = max(16, byteCount / 16)
            kind.reserveCapacity(n); flags.reserveCapacity(n)
            parentIndex.reserveCapacity(n); nextSibling.reserveCapacity(n)
            firstChild.reserveCapacity(n); attrCount.reserveCapacity(n)
            prefixOffset.reserveCapacity(n); prefixLength.reserveCapacity(n)
            localOffset.reserveCapacity(n); localLength.reserveCapacity(n)
            uriOffset.reserveCapacity(n); uriLength.reserveCapacity(n)
            contentOffset.reserveCapacity(n); contentLength.reserveCapacity(n)
            nameIds.reserveCapacity(n)
        }

        @inline(__always)
        mutating func appendRecord(kind k: UInt8, flags f: UInt8, parent: Int32) -> Int {
            kind.append(k); flags.append(f)
            parentIndex.append(parent)
            nextSibling.append(-1); firstChild.append(-1); attrCount.append(0)
            prefixOffset.append(0); prefixLength.append(0)
            localOffset.append(0); localLength.append(0)
            uriOffset.append(0); uriLength.append(0)
            contentOffset.append(0); contentLength.append(0)
            nameIds.append(0)
            return kind.count - 1
        }
    }

    struct Scanner {
        let document: ScaffoldDocument
        let strip: Bool
        var i = 0
        /// The input, as a borrowed pointer view (see `load(bytes:)`).
        /// Reads are `bytes[i]` exactly as with the array — but this is
        /// a trivial struct (no retain/release on access) and its
        /// subscript is `_debugPrecondition`-checked only: bounds are
        /// enforced in debug builds and NOT in release. Every loop
        /// below tests `i < limit` itself; that is the contract.
        let bytes: UnsafeBufferPointer<UInt8>
        var c: Columns

        // Open elements: record index + how many namespace frames the
        // element pushed (popped with it), and whether its declared
        // content is element-only (XML 1.0 §3.2.1), so that whitespace in
        // it is element content whitespace.
        var stack: [(record: Int, framesPushed: Int, lastChild: Int32, elementOnly: Bool)] = []
        /// The internal subset's declarations (`DocumentTypeDeclaration`),
        /// when the document has one; and where its DOCTYPE ends.
        var dtd: DocumentTypeDeclaration?
        var doctypeEnd = -1
        /// Where the scan stops: the document entity's end, or while an
        /// entity's replacement text is being read, that text's end.
        var limit: Int
        var entityRegions: [String: Result<Range<Int>, XDMError>] = [:]
        var attributeDeclarations: [String: DeclaredAttributes] = [:]
        /// The entity references being read, innermost last: where to
        /// resume, the bound to restore, and how many elements were open
        /// (XML 1.0 §4.3.2: an entity's content is balanced).
        var entityFrames: [(name: String, resume: Int, limit: Int, depth: Int)] = []
        // In-scope prefix bindings, innermost last: (prefix RANGE in
        // the source, uri slice, uri-in-decode flag). A range, not a
        // slice: nothing here holds a reference to the array.
        var scopes: [(prefix: Range<Int>, uriOffset: Int32, uriLength: Int32,
                      uriInDecode: Bool)] = []
        var documentLastChild: Int32 = -1
        var documentElementSeen = false
        var namespaceDeclarations: [Int32: [(prefix: String, uri: String)]] = [:]

        /// The distinct names, in id order (id 1 is `nameSlices[0]`;
        /// id 0 is the no-name sentinel). Held as SLICES, not Strings:
        /// interning compares bytes, so the scan still never builds a
        /// String for a name. The `QName`s are made once, in `install`.
        /// Parallel FLAT columns, not an array of tuples: the compare
        /// below runs once per record, and a tuple element load copies
        /// six words where four Int32 loads suffice. Same lesson as
        /// `Columns` itself.
        var nameLocalOff: [Int32] = [], nameLocalLen: [Int32] = []
        var namePrefixOff: [Int32] = [], namePrefixLen: [Int32] = []
        var nameURIOff: [Int32] = [], nameURILen: [Int32] = []
        var nameURIDecoded: [Bool] = []
        /// Open-addressed slots holding ids (0 = empty), sized by the
        /// number of DISTINCT names and grown by doubling; plus each
        /// id's hash, so growing can re-place without re-reading bytes.
        var nameSlots = [Int32](repeating: 0, count: 64)
        var nameSlotMask = 63
        var nameHashes: [UInt64] = []
        /// The previous record's name id — see `internName`.


        init(document: ScaffoldDocument, buf: UnsafeBufferPointer<UInt8>, strip: Bool,
             start: Int = 0) {
            self.document = document
            self.i = start
            self.limit = buf.count
            self.bytes = buf
            self.strip = strip
            self.c = Columns(reservingFor: buf.count)
        }

        /// Hand the columns to the document — a move of each buffer,
        /// not a copy — and size the wrapper cache to match.
        mutating func install() {
            let d = document
            d.decoded = c.decoded
            d.kind = c.kind; d.flags = c.flags
            d.parentIndex = c.parentIndex
            d.nextSibling = c.nextSibling; d.firstChild = c.firstChild
            d.attrCount = c.attrCount
            d.prefixOffset = c.prefixOffset; d.prefixLength = c.prefixLength
            d.localOffset = c.localOffset; d.localLength = c.localLength
            d.uriOffset = c.uriOffset; d.uriLength = c.uriLength
            d.contentOffset = c.contentOffset; d.contentLength = c.contentLength
            d.nameIds = c.nameIds
            // The only place a name becomes a String: once per DISTINCT
            // name, after the scan. Six of them for a 160k-record OOXML manual.
            d.qnames = [nil] + (0..<nameLocalOff.count).map { e in
                QName(namespaceURI: string(offset: nameURIOff[e], length: nameURILen[e],
                                           fromDecoded: nameURIDecoded[e]),
                      localName: string(offset: nameLocalOff[e], length: nameLocalLen[e],
                                        fromDecoded: false),
                      prefix: string(offset: namePrefixOff[e], length: namePrefixLen[e],
                                     fromDecoded: false))
            }
            d.namespaceDeclarations = namespaceDeclarations
            d.wrappers = [SliceNode?](repeating: nil, count: c.count)
        }

        // MARK: record plumbing

        /// Append a CHILD record under the current element (or the
        /// document), maintaining the sibling chain.
        mutating func appendChild(kind: UInt8, flags: UInt8) throws -> Int {
            if stack.isEmpty, kind == 1 {
                // XML 1.0 §2.1: "exactly one element, called the root, or
                // document element".
                guard !documentElementSeen else {
                    throw fail("a second document element (XML 1.0 §2.1)")
                }
                documentElementSeen = true
            }
            let parent = stack.last?.record ?? 0
            let record = c.appendRecord(kind: kind, flags: flags, parent: Int32(parent))
            let previous = stack.isEmpty ? documentLastChild : stack[stack.count - 1].lastChild
            if previous == -1 {
                c.firstChild[parent] = Int32(record)
            } else {
                c.nextSibling[Int(previous)] = Int32(record)
            }
            if stack.isEmpty { documentLastChild = Int32(record) }
            else { stack[stack.count - 1].lastChild = Int32(record) }
            return record
        }

        mutating func fail(_ what: String) -> XDMError {
            XDMError(.FODC0006, "scaffold: \(what) at byte \(i)")
        }

        /// One byte of either buffer, chosen by the slice's own flag.
        /// Interning compares ACROSS buffers — the same URI text can be
        /// a source slice on one element and a decode-buffer slice on
        /// another (`xml:` is always decoded; a clean `xmlns` is not),
        /// and those must intern to ONE id or name-id equality stops
        /// meaning name equality.
        @inline(__always)
        func byteAt(_ offset: Int, decoded: Bool) -> UInt8 {
            decoded ? c.decoded[offset] : bytes[offset]
        }

        /// Give RECORD's name an id in the interned table, adding it if
        /// this is the first time the document has said that name.
        ///
        /// Called once per named record at scan time. The cost is a
        /// hash of the name's bytes plus, on a hit, one byte compare —
        /// against a table that stays tiny, because documents have
        /// thousands of elements and a handful of names.
        /// Is the name already interned as ID the one at these slices?
        ///
        /// Ordered by what is cheapest and most selective, which is the
        /// whole performance story of interning:
        ///   1. lengths — three integer compares;
        ///   2. the URI by SLICE IDENTITY. `resolveName` copies the URI
        ///      slice straight off the scope stack, so every element
        ///      under one `xmlns` declaration carries the IDENTICAL
        ///      (offset, decoded) pair — one compare answers the URI
        ///      for almost every record in a real document;
        ///   3. local, then prefix bytes — short;
        ///   4. URI BYTES only when the offsets differ, which happens
        ///      when the same URI text is declared twice, or once in
        ///      `source` and once in `decoded` (`xml:` is always
        ///      decoded). Rare, and skipping it would let one name take
        ///      two ids, which would make id equality stop meaning name
        ///      equality.
        @inline(__always)
        func nameAt(_ id: Int32, matches pOff: Int, _ pLen: Int, _ lOff: Int, _ lLen: Int,
                    _ uOff: Int, _ uLen: Int, _ uDec: Bool) -> Bool {
            let e = Int(id) - 1
            guard Int(nameLocalLen[e]) == lLen, Int(namePrefixLen[e]) == pLen,
                  Int(nameURILen[e]) == uLen else { return false }
            let eL = Int(nameLocalOff[e])
            for k in 0..<lLen where bytes[eL + k] != bytes[lOff + k] { return false }
            let eP = Int(namePrefixOff[e])
            for k in 0..<pLen where bytes[eP + k] != bytes[pOff + k] { return false }
            let eU = Int(nameURIOff[e]), eDec = nameURIDecoded[e]
            if eU == uOff && eDec == uDec { return true }
            for k in 0..<uLen
            where byteAt(eU + k, decoded: eDec) != byteAt(uOff + k, decoded: uDec) {
                return false
            }
            return true
        }

        /// The caller already holds every slice in a local — the
        /// prefix and local ranges it just scanned, and the URI that
        /// `resolveName` just resolved. Taking them as PARAMETERS
        /// rather than reading the seven columns back costs the scan
        /// nothing and saves seven bounds-checked loads per record.
        mutating func internName(_ record: Int, prefix: Range<Int>, local: Range<Int>,
                                 uriOffset uOff: Int, uriLength uLen: Int,
                                 uriDecoded uDec: Bool) {
            let pOff = prefix.lowerBound, pLen = prefix.count
            let lOff = local.lowerBound, lLen = local.count
            guard lLen > 0 || pLen > 0 else { return }      // id stays 0 — no name

            // Documents come in RUNS of one name — a paragraph's runs,
            // a table's cells. One full compare against the previous
            // answer catches most records before any hashing.
            // Hash the PREFIX AND LOCAL only — never the URI. A
            // namespace URI is long (the OOXML one is 60 bytes) and
            // hashing it per record cost 24 ms of a 29 ms scan when
            // this was first written; the local name is 1–10 bytes and
            // is what distinguishes names in practice. The URI still
            // decides equality — in the compare, not in the hash.
            var hash: UInt64 = 0xcbf29ce484222325
            for k in 0..<pLen { hash = (hash ^ UInt64(bytes[pOff + k])) &* 0x100000001b3 }
            hash = (hash ^ 0x3a) &* 0x100000001b3     // ':' so ("a","bc") ≠ ("ab","c")
            for k in 0..<lLen { hash = (hash ^ UInt64(bytes[lOff + k])) &* 0x100000001b3 }

            // Open addressing in a flat [Int32], not a Dictionary: the
            // Dictionary this replaced hashed a UInt64 with SipHash and
            // retained a per-bucket array on every lookup, which is ARC
            // traffic once per record.
            var slot = Int(truncatingIfNeeded: hash) & nameSlotMask
            while true {
                let id = nameSlots[slot]
                if id == 0 { break }
                if nameAt(id, matches: pOff, pLen, lOff, lLen, uOff, uLen, uDec) {
                    c.nameIds[record] = id
                    return
                }
                slot = (slot + 1) & nameSlotMask
            }

            nameLocalOff.append(Int32(lOff)); nameLocalLen.append(Int32(lLen))
            namePrefixOff.append(Int32(pOff)); namePrefixLen.append(Int32(pLen))
            nameURIOff.append(Int32(uOff)); nameURILen.append(Int32(uLen))
            nameURIDecoded.append(uDec)
            nameHashes.append(hash)
            let id = Int32(nameLocalOff.count)
            nameSlots[slot] = id
            c.nameIds[record] = id
            if nameLocalOff.count * 2 >= nameSlots.count { growNameSlots() }
        }

        /// Double the slot table and re-place every id. Runs at most a
        /// handful of times — the table is sized by DISTINCT names.
        mutating func growNameSlots() {
            let capacity = nameSlots.count * 2
            nameSlots = [Int32](repeating: 0, count: capacity)
            nameSlotMask = capacity - 1
            for (index, hash) in nameHashes.enumerated() {
                var slot = Int(truncatingIfNeeded: hash) & nameSlotMask
                while nameSlots[slot] != 0 { slot = (slot + 1) & nameSlotMask }
                nameSlots[slot] = Int32(index + 1)
            }
        }

        /// A slice back to a String — for declarations and error
        /// messages only; the scan itself never materialises strings.
        func string(offset: Int32, length: Int32, fromDecoded: Bool) -> String {
            if length == 0 { return "" }
            let start = Int(offset), end = start + Int(length)
            return fromDecoded
                ? String(decoding: c.decoded[start..<end], as: UTF8.self)
                : String(decoding: bytes[start..<end], as: UTF8.self)
        }

        // MARK: the scan

        mutating func scan() throws {
            _ = c.appendRecord(kind: 0, flags: 0, parent: -1)   // the document node
            while true {
                if i >= limit {
                    guard !entityFrames.isEmpty else { break }
                    try leaveEntity()
                    continue
                }
                if bytes[i] == UInt8(ascii: "<") {
                    // Dispatch on the byte after `<` first; the pattern
                    // compares run only in the arm they can match.
                    let next: UInt8 = i + 1 < limit ? bytes[i + 1] : 0
                    if next == UInt8(ascii: "!") {
                        if matches(Tok.commentOpen) { try comment() }
                        else if matches(Tok.cdataOpen) { try text() }   // text() consumes runs incl. CDATA
                        else if matches(Tok.doctype) { try doctype() }
                        else { try openTag() }                          // will fail on the name, as before
                    }
                    else if next == UInt8(ascii: "?") { try processingInstruction() }
                    else if next == UInt8(ascii: "/") { try closeTag() }
                    else { try openTag() }
                } else {
                    try text()
                }
            }
            guard stack.isEmpty else {
                throw fail("unexpected end of input: <\(nameOf(stack.last!.record))> never closed")
            }
            guard documentElementSeen else { throw fail("no document element (XML 1.0 §2.1)") }
        }

        func nameOf(_ record: Int) -> String {
            string(offset: c.localOffset[record], length: c.localLength[record], fromDecoded: false)
        }

        /// Does the input at `i` start with this byte pattern? Patterns
        /// are the `Tok` constants — built once. The earlier form took a
        /// `String` and did `Array(pattern.utf8)` per call: a heap
        /// allocation five times at every `<` and ONCE PER BYTE in the
        /// comment / PI / CDATA terminator loops.
        @inline(__always)
        func matches(_ p: [UInt8]) -> Bool {
            guard i + p.count <= limit else { return false }
            for k in 0..<p.count where bytes[i + k] != p[k] { return false }
            return true
        }

        /// Advance `i` to the start of `terminator` (or to the end of
        /// input, leaving `i == limit`). Cheap first-byte test per
        /// position; the full compare only where the first byte hits.
        /// Sets `sawCR` if a 0x0D byte was passed — the callers that
        /// normalise line ends need to know.
        @inline(__always)
        mutating func scan(to terminator: [UInt8], sawCR: inout Bool) {
            let first = terminator[0], n = limit
            while i < n {
                let b = bytes[i]
                if b == first, matches(terminator) { return }
                if b == 0x0D { sawCR = true }
                i += 1
            }
        }

        mutating func skipWhitespace() {
            while i < limit,
                  bytes[i] == 0x20 || bytes[i] == 0x0A || bytes[i] == 0x09 || bytes[i] == 0x0D {
                i += 1
            }
        }

        // MARK: text — the ditamap move

        /// A maximal run of character data and CDATA sections becomes
        /// ONE text node. A single clean piece — no entities, no CR,
        /// no CDATA — slices the SOURCE; anything else is decoded once
        /// into the side buffer and slices THAT. Comments and PIs end
        /// the run: they are nodes of their own, and XDM gives the
        /// text on either side separate identities.
        mutating func text() throws {
            var clean = true
            var pieces: [(start: Int, end: Int, cdata: Bool)] = []
            while true {
                if i >= limit {
                    // The end of an entity's replacement text does not end
                    // the run: text after the reference joins it.
                    guard !entityFrames.isEmpty else { break }
                    try leaveEntity()
                    continue
                }
                let n = limit
                if bytes[i] == UInt8(ascii: "<") {
                    if matches(Tok.cdataOpen) {
                        clean = false                    // structure, not a slice
                        i += 9
                        let start = i
                        var ignoredCR = false
                        scan(to: Tok.cdataClose, sawCR: &ignoredCR)
                        guard i < n else { throw fail("unterminated CDATA section") }
                        pieces.append((start, i, true))
                        i += 3
                        continue
                    }
                    break
                }
                let start = i
                var entity: (name: String, end: Int)? = nil
                while i < n {
                    let b = bytes[i]
                    if b == UInt8(ascii: "<") { break }
                    if b == UInt8(ascii: "]"), matches(Tok.cdataClose) { break }
                    if b == UInt8(ascii: "&") {
                        clean = false
                        if !entityRegions.isEmpty, let declared = declaredEntityReference() {
                            entity = declared
                            break
                        }
                    }
                    if b == 0x0D { clean = false }
                    i += 1
                }
                if i < n, bytes[i] == UInt8(ascii: "]") {
                    throw fail("]]> in character data")
                }
                if i > start { pieces.append((start, i, false)) }
                if let entity { try enterEntity(entity.name, resumingAt: entity.end) }
            }
            guard !pieces.isEmpty else { return }
            if stack.isEmpty, entityFrames.isEmpty {
                // XML 1.0 §2.1, [1] document ::= prolog element Misc*:
                // around the document element only comments, PIs and
                // whitespace — no character data, CDATA or references.
                guard pieces.allSatisfy({ !$0.cdata && allWhitespaceInSource($0.start..<$0.end) }) else {
                    throw fail("character data outside the document element (XML 1.0 §2.1)")
                }
            }

            // Whitespace at the DOCUMENT level is prolog formatting,
            // not data — the XDM has no text nodes there. In element-only
            // content it is element content whitespace, whose text node
            // XDM 3.1 §6.7.3 makes the zero-length string — and so none.
            let atTopLevel = stack.isEmpty || stack[stack.count - 1].elementOnly
            if clean, pieces.count == 1 {
                let (start, end, _) = pieces[0]
                if (strip || atTopLevel) && allWhitespaceInSource(start..<end) { return }
                let record = try appendChild(kind: 3, flags: 0)
                c.contentOffset[record] = Int32(start)
                c.contentLength[record] = Int32(end - start)
                return
            }
            let start = c.decoded.count
            for piece in pieces {
                if piece.cdata { appendNormalisingLineEnds(piece.start..<piece.end) }
                else { try appendDecodingEntities(piece.start..<piece.end) }
            }
            let end = c.decoded.count
            if (strip || atTopLevel) && allWhitespaceInDecoded(start..<end) {
                c.decoded.removeLast(end - start)
                return
            }
            let record = try appendChild(kind: 3, flags: 1)
            c.contentOffset[record] = Int32(start)
            c.contentLength[record] = Int32(end - start)
        }

        // MARK: entities — XML 1.0 §4.4.2, included

        /// The `&name;` at `i`, when NAME is a general entity the internal
        /// subset declares (not one of the five predefined, §4.6, which the
        /// decoder answers). `end` is just past the `;`.
        func declaredEntityReference() -> (name: String, end: Int)? {
            var k = i + 1
            while k < limit, k - i < 256 {
                let b = bytes[k]
                if b == UInt8(ascii: ";") { break }
                if b == UInt8(ascii: "#") || b == UInt8(ascii: "&") || b == UInt8(ascii: "<")
                    || b == 0x20 || b == 0x0A || b == 0x09 || b == 0x0D { return nil }
                k += 1
            }
            guard k < limit, bytes[k] == UInt8(ascii: ";"), k > i + 1 else { return nil }
            let name = String(decoding: bytes[(i + 1)..<k], as: UTF8.self)
            guard DocumentTypeDeclaration.predefined[name] == nil,
                  entityRegions[name] != nil else { return nil }
            return (name, k + 1)
        }

        /// Read NAME's replacement text in place of its reference: the scan
        /// moves into the text's region of the source, and returns to
        /// RESUME when it reaches the region's end (`leaveEntity`).
        mutating func enterEntity(_ name: String, resumingAt resume: Int) throws {
            guard let region = entityRegions[name] else { throw fail("undefined entity &\(name);") }
            if stack.isEmpty { throw fail("entity reference &\(name); outside the document element (XML 1.0 §2.1)") }
            let range: Range<Int>
            switch region {
            case .success(let r): range = r
            case .failure(let error): throw error
            }
            guard !entityFrames.contains(where: { $0.name == name }) else {
                throw fail("entity &\(name); refers to itself (WFC: No Recursion)")
            }
            entityFrames.append((name: name, resume: resume, limit: limit, depth: stack.count))
            i = range.lowerBound
            limit = range.upperBound
        }

        /// Back from an entity's replacement text to just past its
        /// reference — which is only well-formed if every element the text
        /// opened it also closed (XML 1.0 §4.3.2).
        mutating func leaveEntity() throws {
            let frame = entityFrames.removeLast()
            guard stack.count == frame.depth else {
                throw fail("entity &\(frame.name); leaves <\(nameOf(stack.last!.record))> open (XML 1.0 §4.3.2)")
            }
            i = frame.resume
            limit = frame.limit
        }

        func allWhitespaceInSource(_ range: Range<Int>) -> Bool {
            for k in range {
                let b = bytes[k]
                if b != 0x20 && b != 0x0A && b != 0x09 && b != 0x0D { return false }
            }
            return true
        }

        func allWhitespaceInDecoded(_ range: Range<Int>) -> Bool {
            for k in range {
                let b = c.decoded[k]
                if b != 0x20 && b != 0x0A && b != 0x09 && b != 0x0D { return false }
            }
            return true
        }

        mutating func appendNormalisingLineEnds(_ range: Range<Int>) {
            var k = range.lowerBound
            while k < range.upperBound {
                if bytes[k] == 0x0D {
                    c.decoded.append(0x0A)
                    if k + 1 < range.upperBound, bytes[k + 1] == 0x0A { k += 1 }
                } else {
                    c.decoded.append(bytes[k])
                }
                k += 1
            }
        }

        /// Character data into the decode buffer: the five predefined
        /// entities, numeric references, and XML line-end
        /// normalisation. An entity nothing defines is an error — this
        /// scanner does not read DTDs, and pretending otherwise would
        /// silently drop content.
        mutating func appendDecodingEntities(_ range: Range<Int>) throws {
            var k = range.lowerBound
            while k < range.upperBound {
                let b = bytes[k]
                if b == UInt8(ascii: "&") {
                    guard let semi = index(of: UInt8(ascii: ";"), from: k + 1,
                                           limit: min(range.upperBound, k + 256)) else {
                        throw fail("unterminated entity reference")
                    }
                    try appendEntity(k + 1..<semi)
                    k = semi + 1
                } else if b == 0x0D {
                    c.decoded.append(0x0A)
                    if k + 1 < range.upperBound, bytes[k + 1] == 0x0A { k += 1 }
                    k += 1
                } else {
                    c.decoded.append(b)
                    k += 1
                }
            }
        }

        func index(of byte: UInt8, from: Int, limit: Int) -> Int? {
            var k = from
            while k < limit { if bytes[k] == byte { return k }; k += 1 }
            return nil
        }

        mutating func appendEntity(_ name: Range<Int>) throws {
            if equal(name, Tok.amp) { c.decoded.append(UInt8(ascii: "&")); return }
            if equal(name, Tok.lt) { c.decoded.append(UInt8(ascii: "<")); return }
            if equal(name, Tok.gt) { c.decoded.append(UInt8(ascii: ">")); return }
            if equal(name, Tok.quot) { c.decoded.append(UInt8(ascii: "\"")); return }
            if equal(name, Tok.apos) { c.decoded.append(UInt8(ascii: "'")); return }
            if bytes[name.lowerBound] == UInt8(ascii: "#") {
                let hex = bytes[name.lowerBound + 1] == UInt8(ascii: "x")
                let digits = name.lowerBound + (hex ? 2 : 1)..<name.upperBound
                var value: UInt32 = 0
                for k in digits {
                    let d = bytes[k]
                    let digit: UInt32
                    switch d {
                    case 0x30...0x39: digit = UInt32(d - 0x30)
                    case 0x41...0x46 where hex: digit = UInt32(d - 0x41 + 10)
                    case 0x61...0x66 where hex: digit = UInt32(d - 0x61 + 10)
                    default: throw fail("malformed character reference")
                    }
                    value = value * (hex ? 16 : 10) + digit
                }
                guard let scalar = Unicode.Scalar(value) else {
                    throw fail("character reference out of range")
                }
                c.decoded.append(contentsOf: Array(String(scalar).utf8))
                return
            }
            throw fail("undefined entity &\(string(offset: Int32(name.lowerBound), length: Int32(name.count), fromDecoded: false));")
        }

        /// A reference in an attribute value: a declared entity's
        /// replacement text, normalised as XML 1.0 §3.3.3 says (its
        /// references in turn, each whitespace character a space; WFC: No
        /// External Entity References, No < in Attribute Values); else a
        /// predefined entity or a character reference.
        mutating func appendAttributeEntity(_ name: Range<Int>) throws {
            if let entities = dtd?.generalEntities, !entities.isEmpty,
               bytes[name.lowerBound] != UInt8(ascii: "#") {
                let written = String(decoding: bytes[name], as: UTF8.self)
                if DocumentTypeDeclaration.predefined[written] == nil, entities[written] != nil {
                    let at = i
                    try DocumentTypeDeclaration.Reader.appendAttributeValue(
                        bytes[(name.lowerBound - 1)..<(name.upperBound + 1)], entities: entities,
                        into: &c.decoded, active: [],
                        fail: { XDMError(.FODC0006, "scaffold: \($0) at byte \(at)") })
                    return
                }
            }
            try appendEntity(name)
        }

        // MARK: tags

        mutating func openTag() throws {
            i += 1
            let (prefix, local) = try qname(in: "element name")
            // Attributes: collected RAW first, because an xmlns on this
            // very tag is in scope for the tag's own name.
            var raw: [(prefix: Range<Int>, local: Range<Int>,
                       valueOffset: Int32, valueLength: Int32, valueInDecode: Bool)] = []
            var framesPushed = 0
            var declarations: [(String, String)] = []
            var selfClosing = false
            while true {
                skipWhitespace()
                guard i < limit else { throw fail("unterminated start tag") }
                if bytes[i] == UInt8(ascii: ">") { i += 1; break }
                if bytes[i] == UInt8(ascii: "/") {
                    guard matches(Tok.selfClose) else { throw fail("stray / in start tag") }
                    i += 2; selfClosing = true; break
                }
                let (aPrefix, aLocal) = try qname(in: "attribute name")
                skipWhitespace()
                guard i < limit, bytes[i] == UInt8(ascii: "=") else {
                    throw fail("attribute without =")
                }
                i += 1
                skipWhitespace()
                let (vOff, vLen, vDecoded) = try attributeValue()
                let prefixIsXmlns = equal(aPrefix, Tok.xmlns)
                let isXmlns = prefixIsXmlns || (aPrefix.isEmpty && equal(aLocal, Tok.xmlns))
                if isXmlns {
                    // A namespace DECLARATION — scope, not an attribute.
                    let declaredPrefix = prefixIsXmlns ? aLocal : aLocal.lowerBound..<aLocal.lowerBound
                    scopes.append((prefix: declaredPrefix,
                                   uriOffset: vOff, uriLength: vLen, uriInDecode: vDecoded))
                    framesPushed += 1
                    declarations.append((string(offset: Int32(declaredPrefix.lowerBound),
                                                length: Int32(declaredPrefix.count), fromDecoded: false),
                                         string(offset: vOff, length: vLen, fromDecoded: vDecoded)))
                } else if equal(aLocal, Tok.id), equal(aPrefix, Tok.xml) {
                    // xml:id processing is performed (XDM 3.1 §6.3.3):
                    // its value normalised as an ID's is (xml:id 1.0 §4).
                    let normalised = collapsedValue(vOff, vLen, vDecoded)
                    raw.append((aPrefix, aLocal, normalised.0, normalised.1, normalised.2))
                } else {
                    raw.append((aPrefix, aLocal, vOff, vLen, vDecoded))
                }
            }
            if !attributeDeclarations.isEmpty,
               let declared = attributeDeclarations[writtenName(prefix, local)] {
                applyDeclarations(declared, raw: &raw, declarations: &declarations,
                                  framesPushed: &framesPushed)
            }

            let record = try appendChild(kind: 1, flags: 0)
            c.prefixOffset[record] = Int32(prefix.lowerBound)
            c.prefixLength[record] = Int32(prefix.count)
            c.localOffset[record] = Int32(local.lowerBound)
            c.localLength[record] = Int32(local.count)
            let elementURI = try resolveName(record, prefix: prefix, isAttribute: false)
            internName(record, prefix: prefix, local: local, uriOffset: elementURI.0,
                       uriLength: elementURI.1, uriDecoded: elementURI.2)
            if !declarations.isEmpty {
                namespaceDeclarations[Int32(record)] = declarations
            }
            c.attrCount[record] = Int32(raw.count)
            for attribute in raw {
                let a = c.appendRecord(kind: 2, flags: attribute.valueInDecode ? 1 : 0,
                                       parent: Int32(record))
                c.prefixOffset[a] = Int32(attribute.prefix.lowerBound)
                c.prefixLength[a] = Int32(attribute.prefix.count)
                c.localOffset[a] = Int32(attribute.local.lowerBound)
                c.localLength[a] = Int32(attribute.local.count)
                c.contentOffset[a] = attribute.valueOffset
                c.contentLength[a] = attribute.valueLength
                let attributeURI = try resolveName(a, prefix: attribute.prefix,
                                                   isAttribute: true)
                internName(a, prefix: attribute.prefix, local: attribute.local,
                           uriOffset: attributeURI.0, uriLength: attributeURI.1,
                           uriDecoded: attributeURI.2)
            }
            if raw.count > 1 || declarations.count > 1 { try requireUniqueAttributes(of: record) }

            if selfClosing {
                for _ in 0..<framesPushed { scopes.removeLast() }
            } else {
                var elementOnly = false
                if let declared = dtd?.elementContent, !declared.isEmpty {
                    elementOnly = declared[writtenName(prefix, local)] == .children
                }
                stack.append((record: record, framesPushed: framesPushed, lastChild: -1,
                              elementOnly: elementOnly))
            }
        }

        /// A value slice with leading and trailing spaces dropped and each
        /// run of spaces made one (XML 1.0 §3.3.3, for every type but
        /// CDATA): the same slice when nothing changes, else the collapsed
        /// value in the decode buffer.
        mutating func collapsedValue(_ offset: Int32, _ length: Int32,
                                     _ inDecode: Bool) -> (Int32, Int32, Bool) {
            let range = Int(offset)..<Int(offset + length)
            let value: [UInt8] = inDecode ? Array(c.decoded[range]) : Array(bytes[range])
            let collapsed = DocumentTypeDeclaration.Reader.collapsed(value)
            guard collapsed != value else { return (offset, length, inDecode) }
            let start = c.decoded.count
            c.decoded.append(contentsOf: collapsed)
            return (Int32(start), Int32(collapsed.count), true)
        }

        /// XML 1.0 §3.1, WFC: Unique Att Spec — "No attribute name may
        /// appear more than once in the same start-tag or empty-element
        /// tag" — and Namespaces in XML 1.0 §6.3: "No element must have two
        /// attributes with the same expanded name", nor two declarations of
        /// one prefix. Pairwise over the element's few attribute records:
        /// the interned expanded names compared as slices, no allocation.
        mutating func requireUniqueAttributes(of element: Int) throws {
            let first = element + 1, count = Int(c.attrCount[element])
            if count > 1 {
                for x in first..<first + count - 1 {
                    for y in x + 1..<first + count where sameExpandedName(x, y) {
                        throw fail("attribute \(nameOf(y)) twice on <\(nameOf(element))> (XML 1.0 §3.1, Namespaces in XML 1.0 §6.3)")
                    }
                }
            }
            if let declared = namespaceDeclarations[Int32(element)], declared.count > 1 {
                for (k, d) in declared.enumerated().dropLast()
                where declared[(k + 1)...].contains(where: { $0.prefix == d.prefix }) {
                    throw fail("namespace prefix \"\(d.prefix)\" declared twice on <\(nameOf(element))> (XML 1.0 §3.1)")
                }
            }
        }

        func sameExpandedName(_ x: Int, _ y: Int) -> Bool {
            if c.nameIds[x] == c.nameIds[y] { return true }
            guard c.localLength[x] == c.localLength[y], c.uriLength[x] == c.uriLength[y],
                  equalSlices(Int(c.localOffset[x])..<Int(c.localOffset[x] + c.localLength[x]),
                              Int(c.localOffset[y]), Int(c.localLength[y])) else { return false }
            let (ux, uy) = (Int(c.uriOffset[x]), Int(c.uriOffset[y]))
            let (dx, dy) = (c.flags[x] & 2 != 0, c.flags[y] & 2 != 0)
            for k in 0..<Int(c.uriLength[x]) where byteAt(ux + k, decoded: dx) != byteAt(uy + k, decoded: dy) {
                return false
            }
            return true
        }

        /// A name as written in the source: `prefix:local`, or `local`.
        func writtenName(_ prefix: Range<Int>, _ local: Range<Int>) -> String {
            String(decoding: bytes[(prefix.isEmpty ? local.lowerBound : prefix.lowerBound)..<local.upperBound],
                   as: UTF8.self)
        }

        /// What the element's ATTLISTs say about its attributes (XML 1.0
        /// §5.1: a non-validating processor MUST "normalize attribute
        /// values ... and supply default attribute values"). A default not
        /// specified is supplied — a defaulted `xmlns` or `xmlns:p` as the
        /// namespace declaration it is (Namespaces in XML 1.0 §3; Infoset
        /// §2.2, [namespace attributes] "specified or defaulted from the
        /// DTD"), in scope for the element's own name; a value of a
        /// tokenized type loses leading and trailing spaces and runs of
        /// spaces become one (§3.3.3).
        mutating func applyDeclarations(
            _ declared: DeclaredAttributes,
            raw: inout [(prefix: Range<Int>, local: Range<Int>,
                         valueOffset: Int32, valueLength: Int32, valueInDecode: Bool)],
            declarations: inout [(String, String)], framesPushed: inout Int) {
            if !declared.tokenized.isEmpty {
                for k in raw.indices where declared.tokenized.contains(writtenName(raw[k].prefix, raw[k].local)) {
                    let a = raw[k]
                    (raw[k].valueOffset, raw[k].valueLength, raw[k].valueInDecode)
                        = collapsedValue(a.valueOffset, a.valueLength, a.valueInDecode)
                }
            }
            for d in declared.defaults {
                let prefixIsXmlns = equal(d.prefix, Tok.xmlns)
                if prefixIsXmlns || (d.prefix.isEmpty && equal(d.local, Tok.xmlns)) {
                    let declaredPrefix = prefixIsXmlns ? d.local : d.local.lowerBound..<d.local.lowerBound
                    let prefixString = String(decoding: bytes[declaredPrefix], as: UTF8.self)
                    guard !declarations.contains(where: { $0.0 == prefixString }) else { continue }
                    scopes.append((prefix: declaredPrefix, uriOffset: Int32(d.value.lowerBound),
                                   uriLength: Int32(d.value.count), uriInDecode: false))
                    framesPushed += 1
                    declarations.append((prefixString, String(decoding: bytes[d.value], as: UTF8.self)))
                    continue
                }
                guard !raw.contains(where: { writtenName($0.prefix, $0.local) == d.name }) else { continue }
                raw.append((d.prefix, d.local, Int32(d.value.lowerBound), Int32(d.value.count), false))
            }
        }

        mutating func closeTag() throws {
            i += 2
            let (prefix, local) = try qname(in: "close tag")
            skipWhitespace()
            guard i < limit, bytes[i] == UInt8(ascii: ">") else {
                throw fail("malformed close tag")
            }
            i += 1
            guard let top = stack.last else { throw fail("close tag with nothing open") }
            if let frame = entityFrames.last, stack.count <= frame.depth {
                throw fail("entity &\(frame.name); closes an element it did not open (XML 1.0 §4.3.2)")
            }
            let record = top.record
            guard equalSlices(prefix, Int(c.prefixOffset[record]), Int(c.prefixLength[record])),
                  equalSlices(local, Int(c.localOffset[record]), Int(c.localLength[record])) else {
                throw fail("</...> does not match <\(nameOf(record))>")
            }
            for _ in 0..<top.framesPushed { scopes.removeLast() }
            stack.removeLast()
        }

        func equalSlices(_ range: Range<Int>, _ offset: Int, _ length: Int) -> Bool {
            guard range.count == length else { return false }
            for k in 0..<length where bytes[range.lowerBound + k] != bytes[offset + k] {
                return false
            }
            return true
        }

        @inline(__always)
        func equal(_ range: Range<Int>, _ p: [UInt8]) -> Bool {
            guard range.count == p.count else { return false }
            for k in 0..<p.count where bytes[range.lowerBound + k] != p[k] { return false }
            return true
        }

        mutating func qname(in what: String) throws -> (Range<Int>, Range<Int>) {
            let start = i
            var colon = -1
            while i < limit {
                let b = bytes[i]
                if b == 0x20 || b == 0x0A || b == 0x09 || b == 0x0D
                    || b == UInt8(ascii: ">") || b == UInt8(ascii: "/")
                    || b == UInt8(ascii: "=") || b == UInt8(ascii: "?") { break }
                if b == UInt8(ascii: ":") { colon = i }
                i += 1
            }
            guard i > start else { throw fail("empty \(what)") }
            if colon == -1 { return (start..<start, start..<i) }
            return (start..<colon, colon + 1..<i)
        }

        /// The value, ATTRIBUTE-NORMALISED (§3.3.3): entities decoded,
        /// tab/CR/LF become spaces. A value needing neither slices the
        /// source.
        mutating func attributeValue() throws -> (Int32, Int32, Bool) {
            guard i < limit,
                  bytes[i] == UInt8(ascii: "\"") || bytes[i] == UInt8(ascii: "'") else {
                throw fail("attribute value must be quoted")
            }
            let quote = bytes[i]
            i += 1
            let start = i
            var clean = true
            while i < limit, bytes[i] != quote {
                if bytes[i] == UInt8(ascii: "<") { throw fail("< in attribute value") }
                if bytes[i] == UInt8(ascii: "&") || bytes[i] == 0x09
                    || bytes[i] == 0x0A || bytes[i] == 0x0D { clean = false }
                i += 1
            }
            guard i < limit else { throw fail("unterminated attribute value") }
            let end = i
            i += 1
            if clean { return (Int32(start), Int32(end - start), false) }
            let decodedStart = c.decoded.count
            var k = start
            while k < end {
                let b = bytes[k]
                if b == UInt8(ascii: "&") {
                    guard let semi = index(of: UInt8(ascii: ";"), from: k + 1,
                                           limit: min(end, k + 256)) else {
                        throw fail("unterminated entity in attribute value")
                    }
                    try appendAttributeEntity(k + 1..<semi)
                    k = semi + 1
                } else if b == 0x09 || b == 0x0A {
                    c.decoded.append(0x20); k += 1
                } else if b == 0x0D {
                    c.decoded.append(0x20)
                    if k + 1 < end, bytes[k + 1] == 0x0A { k += 1 }
                    k += 1
                } else {
                    c.decoded.append(b); k += 1
                }
            }
            return (Int32(decodedStart), Int32(c.decoded.count - decodedStart), true)
        }

        /// Resolve a record's prefix against the scope stack, writing
        /// the URI slice. Unprefixed ATTRIBUTES are in no namespace;
        /// unprefixed elements take the default. `xml:` is bound
        /// implicitly — to a URI that appears in no buffer, so it is
        /// interned into the decode buffer once.
        /// Returns the resolved URI slice, so the caller can hand it
        /// straight to `internName` instead of reading it back out of
        /// the columns.
        @discardableResult
        mutating func resolveName(_ record: Int, prefix: Range<Int>,
                                  isAttribute: Bool) throws -> (Int, Int, Bool) {
            if prefix.isEmpty {
                if isAttribute { return (0, 0, false) }   // no namespace
                for scope in scopes.reversed() where scope.prefix.isEmpty {
                    c.uriOffset[record] = scope.uriOffset
                    c.uriLength[record] = scope.uriLength
                    if scope.uriInDecode { c.flags[record] |= 2 }
                    return (Int(scope.uriOffset), Int(scope.uriLength), scope.uriInDecode)
                }
                return (0, 0, false)
            }
            if equal(prefix, Tok.xml) {
                if xmlURIOffset == -1 {
                    xmlURIOffset = Int32(c.decoded.count)
                    c.decoded.append(contentsOf: Tok.xmlURI)
                }
                c.uriOffset[record] = xmlURIOffset
                c.uriLength[record] = Int32(Tok.xmlURI.count)
                c.flags[record] |= 2
                return (Int(xmlURIOffset), Tok.xmlURI.count, true)
            }
            for scope in scopes.reversed() {
                if !scope.prefix.isEmpty,
                   scope.prefix.count == prefix.count,
                   sliceEqual(scope.prefix, prefix) {
                    c.uriOffset[record] = scope.uriOffset
                    c.uriLength[record] = scope.uriLength
                    if scope.uriInDecode { c.flags[record] |= 2 }
                    return (Int(scope.uriOffset), Int(scope.uriLength), scope.uriInDecode)
                }
            }
            throw fail("undeclared namespace prefix \(string(offset: Int32(prefix.lowerBound), length: Int32(prefix.count), fromDecoded: false)):")
        }
        var xmlURIOffset: Int32 = -1

        /// A scope's stored prefix range against a name range in the
        /// input — a byte loop over two source ranges, where
        /// `zip(...).allSatisfy` built a slice and went through generic
        /// iteration per prefixed name. Caller has checked the counts.
        @inline(__always)
        func sliceEqual(_ stored: Range<Int>, _ range: Range<Int>) -> Bool {
            var s = stored.lowerBound
            for k in range {
                if bytes[s] != bytes[k] { return false }
                s += 1
            }
            return true
        }

        // MARK: the rest

        mutating func comment() throws {
            i += 4
            let start = i
            var sawCR = false
            scan(to: Tok.commentClose, sawCR: &sawCR)
            let clean = !sawCR
            guard i < limit else { throw fail("unterminated comment") }
            let record = try appendChild(kind: 4, flags: clean ? 0 : 1)
            // §2.11 line-end normalisation applies to the WHOLE
            // document, comments included — the first differential run
            // caught CRLF surviving here, invisible in a 40-character
            // prefix and real all the same.
            if clean {
                c.contentOffset[record] = Int32(start)
                c.contentLength[record] = Int32(i - start)
            } else {
                let decodedStart = c.decoded.count
                appendNormalisingLineEnds(start..<i)
                c.contentOffset[record] = Int32(decodedStart)
                c.contentLength[record] = Int32(c.decoded.count - decodedStart)
            }
            i += 3
        }

        mutating func processingInstruction() throws {
            // The XML declaration is not a node.
            if matches(Tok.xmlDeclSpace) || matches(Tok.xmlDeclClose) {
                var ignoredCR = false
                scan(to: Tok.piClose, sawCR: &ignoredCR)
                i += 2
                return
            }
            i += 2
            let (_, target) = try qname(in: "processing instruction target")
            skipWhitespace()
            let start = i
            var sawCR = false
            scan(to: Tok.piClose, sawCR: &sawCR)
            let clean = !sawCR
            guard i < limit else { throw fail("unterminated processing instruction") }
            let record = try appendChild(kind: 5, flags: clean ? 0 : 1)
            c.localOffset[record] = Int32(target.lowerBound)
            c.localLength[record] = Int32(target.count)
            internName(record, prefix: target.lowerBound..<target.lowerBound, local: target,
                       uriOffset: 0, uriLength: 0, uriDecoded: false)
            if clean {
                c.contentOffset[record] = Int32(start)
                c.contentLength[record] = Int32(i - start)
            } else {
                let decodedStart = c.decoded.count
                appendNormalisingLineEnds(start..<i)
                c.contentOffset[record] = Int32(decodedStart)
                c.contentLength[record] = Int32(c.decoded.count - decodedStart)
            }
            i += 2
        }

        /// Skipped, with one refusal: an internal subset that DEFINES
        /// entities would make later references silently wrong, so it
        /// is an error rather than a skip.
        mutating func doctype() throws {
            if doctypeEnd > i {
                // Located and read before the scan (`Prolog`).
                i = doctypeEnd
                return
            }
            let start = i
            var depth = 0
            while i < limit {
                let b = bytes[i]
                if b == UInt8(ascii: "[") { depth += 1 }
                if b == UInt8(ascii: "]") { depth -= 1 }
                if b == UInt8(ascii: ">") && depth == 0 { break }
                i += 1
            }
            i += 1
            let skipped = String(decoding: bytes[start..<min(i, limit)], as: UTF8.self)
            if skipped.contains("<!ENTITY") {
                throw fail("DTD internal subset defines entities — not modelled")
            }
        }
    }
}
