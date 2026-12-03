import Foundation
#if canImport(FoundationXML)
import FoundationXML   // Linux keeps XMLParser in a separate module
#endif

/// Build an XDM tree from XML text.
///
/// Backed by Foundation's `XMLParser`, which is a SAX-style pull over
/// libxml2 — so this is a builder over an event stream rather than a
/// DOM conversion, and the events are where the data model's rules
/// have to be enforced by hand.
public enum XMLLoader {

    /// Whether whitespace-only text between elements is kept.
    ///
    /// Default is to KEEP it, because that is what the data model
    /// says: a text node exists wherever character data does, and
    /// stripping is a host-language policy (`xsl:strip-space`), not a
    /// parser one. The option exists because almost every hand-written
    /// test document is indented and almost no test wants the
    /// whitespace.
    public struct Options: Sendable {
        public var preserveWhitespaceOnlyText: Bool

        public init(preserveWhitespaceOnlyText: Bool = true) {
            self.preserveWhitespaceOnlyText = preserveWhitespaceOnlyText
        }

        public static let `default` = Options()
        public static let stripWhitespace = Options(preserveWhitespaceOnlyText: false)
    }

    public static func load(string: String,
                            options: Options = .default) throws -> TreeNode {
        guard let data = declaringUTF8(string).data(using: .utf8) else {
            throw XDMError(.FODC0006, "input is not valid UTF-8")
        }
        return try load(data: data, options: options)
    }

    /// Rewrite an XML declaration's `encoding` to UTF-8.
    ///
    /// A Swift String is ALREADY DECODED: whatever bytes it came from,
    /// the characters are here and this function is about to encode
    /// them as UTF-8. A declaration saying `encoding="iso-8859-1"`
    /// describes bytes that no longer exist, and the parser — which
    /// believes the declaration over the bytes — rejected the whole
    /// document for a mismatch that is an artifact of having a string
    /// at all.
    ///
    /// Only the DECLARATION is touched, and only when loading from a
    /// string. `load(data:)` is handed real bytes and the declaration
    /// is the truth about them, so it is left alone. The scaffold
    /// loader's string door applies the same rule (plan-0028 S1).
    static func declaringUTF8(_ text: String) -> String {
        guard text.hasPrefix("<?xml"), let close = text.range(of: "?>") else { return text }
        let declaration = text[text.startIndex..<close.lowerBound]
        guard let encoding = declaration.range(of: "encoding=") else { return text }
        // The value, in whichever quote it used.
        let afterEquals = declaration[encoding.upperBound...]
        guard let quote = afterEquals.first, quote == "\"" || quote == "'" else { return text }
        let valueStart = afterEquals.index(after: afterEquals.startIndex)
        guard let valueEnd = afterEquals[valueStart...].firstIndex(of: quote) else { return text }
        let name = afterEquals[valueStart..<valueEnd].lowercased()
        guard name != "utf-8" else { return text }
        return text.replacingCharacters(
            in: encoding.upperBound..<afterEquals.index(after: valueEnd),
            with: "\"UTF-8\"")
    }

    /// Load from a URL, RECORDING it as the document's URI.
    ///
    /// The URI is what `fn:base-uri` and `fn:resolve-uri` resolve
    /// against, and it is knowable only here — which is why this
    /// overload exists rather than a caller setting it afterwards and
    /// sometimes forgetting.
    public static func load(contentsOf url: URL,
                            options: Options = .default) throws -> TreeNode {
        let document = try load(data: try Data(contentsOf: url), options: options)
        document.documentURI = url.absoluteString
        return document
    }

    public static func load(data: Data,
                            options: Options = .default) throws -> TreeNode {
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = true
        parser.shouldReportNamespacePrefixes = true
        parser.shouldResolveExternalEntities = false   // no network, no local files

        let builder = TreeBuildingDelegate(options: options, data: data)
        parser.delegate = builder

        guard parser.parse(), builder.failure == nil else {
            // XMLParser is libxml2 reading XML 1.0: an XML 1.1 document's
            // characters (a C0 control as a reference, 1.1 name characters)
            // are fatal to it. A document that DECLARES version 1.1 is read
            // by the scaffold loader instead, which knows 1.1 (XML 1.1
            // §2.2), and copied into a tree (xml-version-002 …, catalog-004:
            // plan-0028 S3). Only those: the scaffold is laxer about some
            // 1.0 errors XMLParser rightly reports (a DOCTYPE inside a
            // parse-xml-fragment wrapper, QT3 parse-xml-fragment-020).
            if builder.failure == nil || builder.parserRefused,
               Self.declaresXML11(data),
               let scaffold = try? ScaffoldLoader.load(bytes: [UInt8](data)) {
                let tree = TreeNode.deepCopy(of: scaffold.root, sealed: false)
                tree.sealDocumentOrder()
                return tree
            }
            let detail = builder.failure?.message
                ?? parser.parserError.map { String(describing: $0) }
                ?? "malformed XML"
            throw XDMError(.FODC0006, detail)
        }
        restorePrefixUndeclarations(in: builder.document, from: data)
        builder.document.sealDocumentOrder()
        return builder.document
    }

    /// Whether DATA's XML declaration says version 1.1.
    static func declaresXML11(_ data: Data) -> Bool {
        let head = String(decoding: data.prefix(64), as: UTF8.self)
        guard head.hasPrefix("<?xml"), let close = head.range(of: "?>") else { return false }
        let declaration = head[..<close.lowerBound]
        return declaration.contains("version=\"1.1\"") || declaration.contains("version='1.1'")
    }

    /// Put back the Namespaces-1.1 PREFIX UNDECLARATIONS (`xmlns:p=""`,
    /// Namespaces in XML 1.1 §5) that XMLParser drops.
    ///
    /// libxml2 parses namespaces by the 1.0 rules, where `xmlns:p=""` is
    /// an error, and XMLParser drops it without a word: no mapping event,
    /// no attribute, no error (probed 2026-10-17). So `p` stayed in scope
    /// below the undeclaring element, and the tree's namespace axis
    /// disagreed with the scaffold's, which reads the declaration itself.
    ///
    /// Only a document whose bytes contain one pays anything: those are
    /// scanned again by the scaffold scanner and its undeclarations copied
    /// onto the tree's elements pairwise in document order. When the
    /// scanner refuses the document, or the two disagree on how many
    /// elements there are (an entity expanding to markup), nothing is
    /// copied — the tree keeps the 1.0 reading.
    private static func restorePrefixUndeclarations(in document: TreeNode, from data: Data) {
        let bytes = [UInt8](data)
        guard containsPrefixUndeclaration(bytes),
              let scaffold = try? ScaffoldLoader.load(bytes: bytes) else { return }
        var treeElements: [TreeNode] = []
        func collect(_ node: TreeNode) {
            if node.nodeKind == .element { treeElements.append(node) }
            node.childNodes.forEach(collect)
        }
        collect(document)
        let records = (0..<scaffold.count).filter { scaffold.kind[$0] == 1 }
        guard records.count == treeElements.count else { return }
        for (element, record) in zip(treeElements, records) {
            for (prefix, uri) in scaffold.namespaceDeclarations[Int32(record)] ?? []
            where !prefix.isEmpty && uri.isEmpty {
                element.namespaceDeclarations[prefix] = ""
            }
        }
    }

    /// Does `xmlns:NAME = ""` (either quote) occur anywhere in BYTES?
    static func containsPrefixUndeclaration(_ bytes: [UInt8]) -> Bool {
        let marker = Array("xmlns:".utf8)
        func isSpace(_ b: UInt8) -> Bool { b == 0x20 || b == 0x09 || b == 0x0A || b == 0x0D }
        var i = 0
        while i + marker.count < bytes.count {
            guard bytes[i] == marker[0], Array(bytes[i..<i + marker.count]) == marker else {
                i += 1; continue
            }
            var j = i + marker.count
            while j < bytes.count, !isSpace(bytes[j]), bytes[j] != UInt8(ascii: "=") { j += 1 }
            while j < bytes.count, isSpace(bytes[j]) { j += 1 }
            if j < bytes.count, bytes[j] == UInt8(ascii: "=") {
                j += 1
                while j < bytes.count, isSpace(bytes[j]) { j += 1 }
                if j + 1 < bytes.count, bytes[j] == UInt8(ascii: "\"") || bytes[j] == UInt8(ascii: "'"),
                   bytes[j + 1] == bytes[j] {
                    return true
                }
            }
            i += marker.count
        }
        return false
    }
}

// MARK: - The delegate

private final class TreeBuildingDelegate: NSObject, XMLParserDelegate {
    let document = TreeNode(kind: .document)
    var failure: XDMError?

    private let options: XMLLoader.Options
    private var open: [TreeNode] = []

    /// Character data arrives in arbitrary chunks — entity boundaries
    /// and buffer boundaries both split it — so it is accumulated and
    /// flushed at the next structural event. The data model has no
    /// adjacent text nodes: `a &amp; b` is ONE text node, not three,
    /// and a parser that emits three breaks `text()`, `string()`, and
    /// every count in sight.
    private var pendingText = ""

    /// Prefix→URI frames, one per open element. Maintained here
    /// because XMLParser reports element namespaces but does not
    /// resolve attribute prefixes for us.
    private var namespaceFrames: [[String: String]] = []
    private var pendingMappings: [String: String] = [:]

    /// `element attribute` (qualified names as the DTD writes them) for
    /// every attribute the DTD declares with type ID — XML 1.0 §3.3.1.
    /// The declarations arrive before the root element, so every
    /// attribute is marked as it is made.
    private var declaredMarkings: [String: DTDAttributeTypes.Marking] = [:]

    /// The document's bytes, for the DTD's attribute types (see the
    /// attribute-declaration callback).
    private let data: Data

    init(options: XMLLoader.Options, data: Data) {
        self.options = options
        self.data = data
    }

    private var current: TreeNode { open.last ?? document }

    private func flushText() {
        guard !pendingText.isEmpty else { return }
        defer { pendingText = "" }
        if !options.preserveWhitespaceOnlyText,
           pendingText.allSatisfy(\.isWhitespace) {
            return
        }
        // Whitespace outside the document element is Misc (XML 1.0 §2.8,
        // XML 1.0 §2.1), not character data, and a document node has no text
        // children (XDM 3.1 §6.1). XMLParser reports it as characters:
        // "\n<doc>" loaded with a text child before the element, which
        // the built-in rules then output (conflict-resolution-0101: the
        // catalogue's inline sources begin with a newline; plan-0028 S3).
        if current.nodeKind == .document, pendingText.allSatisfy(\.isWhitespace) {
            return
        }
        current.appendChild(TreeNode(kind: .text, content: pendingText))
    }

    /// Namespaces in XML 1.0 §5, constraint "Prefix Declared": "The
    /// namespace prefix, unless it is xml or xmlns, MUST have been
    /// declared". The parser reports an undeclared prefix as a warning
    /// and carries on, so the loader refuses it here — before this a
    /// `p:a` with no `xmlns:p` loaded as if in no namespace (found by
    /// Schematron over Selvedge's ib-oracle/q1/unknown-attribute.xib,
    /// which the CL engine refuses to read).
    private func refuseUndeclared(_ prefix: String, in qualifiedName: String,
                                  _ parser: XMLParser) -> Bool {
        guard !prefix.isEmpty, prefix != "xml", prefix != "xmlns" else { return false }
        for frame in namespaceFrames.reversed() {
            if let uri = frame[prefix] { if uri.isEmpty { break } else { return false } }
        }
        if failure == nil {
            failure = XDMError(.FODC0006, "line \(parser.lineNumber), column \(parser.columnNumber): "
                               + "the prefix \(prefix) of \(qualifiedName) is not declared")
        }
        parser.abortParsing()
        return true
    }

    private func resolve(prefix: String) -> String {
        for frame in namespaceFrames.reversed() {
            if let uri = frame[prefix] { return uri }
        }
        // `xml` is bound in EVERY document without being declared
        // (XML Names §3), and the parser does not report a mapping for
        // it because there is no declaration to report. Without this,
        // `xml:base` and `xml:lang` arrived in NO namespace: a query
        // for `@xml:lang` — which the XPath parser resolves to the
        // real URI — matched nothing, silently, and fn:base-uri could
        // not see an xml:base it was standing on.
        if prefix == "xml" { return "http://www.w3.org/XML/1998/namespace" }
        return ""
    }

    // MARK: namespaces

    func parser(_ parser: XMLParser,
                didStartMappingPrefix prefix: String,
                toURI namespaceURI: String) {
        // Arrives BEFORE the element that declares it.
        pendingMappings[prefix] = namespaceURI
    }

    /// One NATIVE, SHARED string per distinct name in the document.
    ///
    /// XMLParser hands over NSString-bridged strings, and comparing a
    /// bridged string goes through CoreFoundation per comparison — a
    /// profile of one real document showed _CFStringGetCStringPtr
    /// under the name tests, which run tens of millions of times.
    /// Interning does two things at once: the stored string is native
    /// (comparisons are memcmp), and every `w:p` in the document
    /// SHARES storage, so most comparisons take String's
    /// identical-storage fast path without touching bytes at all.
    private var internedNames: [String: String] = [:]

    private func intern(_ text: String) -> String {
        if let known = internedNames[text] { return known }
        var native = text
        native.makeContiguousUTF8()
        internedNames[native] = native
        return native
    }

    // MARK: elements

    func parser(_ parser: XMLParser,
                didStartElement elementName: String,
                namespaceURI: String?,
                qualifiedName qName: String?,
                attributes attributeDict: [String: String]) {
        flushText()
        namespaceFrames.append(pendingMappings)
        pendingMappings = [:]

        let prefix = qName.flatMap { qualified -> String? in
            guard let colon = qualified.firstIndex(of: ":") else { return nil }
            return String(qualified[..<colon])
        } ?? ""
        if refuseUndeclared(prefix, in: qName ?? elementName, parser) { return }

        let element = TreeNode(kind: .element,
                               name: QName(namespaceURI: intern(namespaceURI ?? ""),
                                           localName: intern(elementName),
                                           prefix: intern(prefix)))
        // Record the declarations this element makes. They were being
        // used to resolve attribute prefixes and then discarded, so
        // nothing downstream could ask what a prefix meant.
        element.namespaceDeclarations = namespaceFrames.last ?? [:]

        for key in attributeDict.keys.sorted() {
            // Namespace declarations are NOT attributes in the data
            // model — they are namespace nodes. Dropping them here
            // rather than letting them show up on the attribute axis.
            if key == "xmlns" || key.hasPrefix("xmlns:") { continue }

            let (attributePrefix, localName): (String, String) = {
                guard let colon = key.firstIndex(of: ":") else { return ("", key) }
                return (String(key[..<colon]), String(key[key.index(after: colon)...]))
            }()

            // Unprefixed attributes are in NO namespace — they do not
            // inherit the default namespace. That is an XML rule that
            // catches people out, so it is stated rather than implied.
            if refuseUndeclared(attributePrefix, in: key, parser) { return }
            let uri = attributePrefix.isEmpty ? "" : resolve(prefix: attributePrefix)

            var value = attributeDict[key]!
            // xml:id 1.0 §4: an xml:id processor normalizes the value as
            // an attribute declared ID would be — runs of spaces to one,
            // the ends trimmed (fn-doc-37; plan-0026 S4).
            if localName == "id", attributePrefix == "xml" {
                value = value.split(separator: " ", omittingEmptySubsequences: true).joined(separator: " ")
            }
            let attribute = TreeNode(kind: .attribute,
                                     name: QName(namespaceURI: intern(uri),
                                                 localName: intern(localName),
                                                 prefix: intern(attributePrefix)),
                                     content: value)
            if !declaredMarkings.isEmpty {
                switch declaredMarkings["\(qName ?? elementName) \(key)"] {
                case .id?: attribute.isDeclaredID = true
                case .idrefs?: attribute.isDeclaredIDREFS = true
                case nil: break
                }
            }
            element.addAttribute(attribute)
        }

        current.appendChild(element)
        open.append(element)
    }

    func parser(_ parser: XMLParser,
                didEndElement elementName: String,
                namespaceURI: String?,
                qualifiedName qName: String?) {
        flushText()
        open.removeLast()
        if !namespaceFrames.isEmpty { namespaceFrames.removeLast() }
    }

    // MARK: the DTD

    /// XMLParser reports the declaration but not its type (it passes an
    /// empty string), so the types are read from the internal subset —
    /// once, and only for a document that has an ATTLIST at all.
    private var readDTDTypes = false

    func parser(_ parser: XMLParser,
                foundAttributeDeclarationWithName attributeName: String,
                forElement elementName: String,
                type: String?,
                defaultValue: String?) {
        if let type, let marking = DTDAttributeTypes.Marking(declaredType: type) {
            declaredMarkings["\(elementName) \(attributeName)"] = marking
        }
        guard !readDTDTypes else { return }
        readDTDTypes = true
        declaredMarkings.merge(DTDAttributeTypes.markings(in: data)) { mine, _ in mine }
    }

    // MARK: leaves

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        pendingText += string
    }

    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
        // CDATA is character data with different spelling; it is text,
        // and it coalesces with adjacent text like any other.
        pendingText += String(decoding: CDATABlock, as: UTF8.self)
    }

    func parser(_ parser: XMLParser, foundComment comment: String) {
        flushText()
        current.appendChild(TreeNode(kind: .comment, content: comment))
    }

    func parser(_ parser: XMLParser,
                foundProcessingInstructionWithTarget target: String,
                data: String?) {
        flushText()
        current.appendChild(TreeNode(kind: .processingInstruction,
                                     name: QName(localName: target),
                                     content: data ?? ""))
    }

    // MARK: failure

    /// The DTD's unparsed entities (XML 1.0 §4.2.2, NDATA): name → system
    /// and public identifier, for fn:unparsed-entity-uri (plan-0028 S3).
    func parser(_ parser: XMLParser, foundUnparsedEntityDeclarationWithName name: String,
                publicID: String?, systemID: String?, notationName: String?) {
        document.unparsedEntities[name] = (systemID ?? "", publicID)
    }

    /// The failure is XMLParser's own, not one of this loader's refusals
    /// (an undeclared prefix): the scaffold loader may still read it.
    var parserRefused = false

    func parser(_ parser: XMLParser, parseErrorOccurred parseError: Error) {
        let nsError = parseError as NSError
        if failure == nil { parserRefused = true }
        failure = XDMError(.FODC0006,
                           "line \(parser.lineNumber), column \(parser.columnNumber): "
                           + nsError.localizedDescription)
    }
}
