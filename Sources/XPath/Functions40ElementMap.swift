import Foundation
import XDM

/// spec:fn-40#xml-to-json-mappings “Converting elements to maps” Conversion of XML to maps (plan-0051 S3): fn:element-to-map,
/// fn:map-to-element and fn:element-to-map-plan, ported from the CL engine's
/// src/eval/fn40-element-map.lisp (cl 98ae45c8), whose readings of the draft
/// against the qt4tests corpus it keeps (each named where it applies). This
/// processor is not schema-aware, so spec:fn-40#id-schema-based-conversion “Schema-based conversion”'s schema-determined
/// layouts never apply: every element is untyped, and no element is nilled.
extension Functions40 {
    static let elementMapRows: [Row] = [
        // spec:fn-40#func-element-to-map “fn:element-to-map”($element as (document-node(*) |
        // element())?, $options as map(*)? := {}) as map(xs:string, item()?)?
        fn("element-to-map", 1...2) { args, env in
            var options = try ElementMap.Options(args.count > 1 ? args[1] : [], "fn:element-to-map")
            options.env = env
            return try ElementMap.elementToMap(args[0], options, env)
        },
        // spec:fn-40#func-map-to-element “fn:map-to-element”($map as map(*)?, $options as map(*)? :=
        // {}) as element()?
        fn("map-to-element", 1...2) { args, env in
            var options = try ElementMap.Options(args.count > 1 ? args[1] : [], "fn:map-to-element")
            return try ElementMap.mapToElement(args[0], &options, env)
        },
        // spec:fn-40#func-element-to-map-plan “fn:element-to-map-plan”($input as (document-node() |
        // element())*) as map(xs:string, (fn:element-conversion-plan-record |
        // fn:attribute-conversion-plan-record))
        fn("element-to-map-plan", 1) { args, _ in
            try ElementMap.plan(args[0])
        },
    ].flatMap { $0 }
}

enum ElementMap {
    static let xsi = "http://www.w3.org/2001/XMLSchema-instance"
    static let xml = "http://www.w3.org/XML/1998/namespace"
    static let layouts = ["empty", "empty-plus", "simple", "simple-plus", "list", "list-plus",
                          "record", "sequence", "mixed", "xml", "error", "deep-skip"]
    static let contentTypes = ["integer", "decimal", "double", "boolean", "string"]
    static let nameFormats = ["default", "eqname", "local", "lexical"]

    /// A plan entry: an element's layout, child and type, or an attribute's
    /// type.
    struct Entry {
        var layout: String?
        var child: String?
        var type: String?
    }

    /// A layout "cannot be used" for an element (spec:fn-40#id-element-layouts “Element Layouts”).
    struct LayoutFailure: Error {}

    /// The no-value marker of a deep-skip element.
    enum Value {
        case value(XDMSequence)
        case deepSkip
    }

    // MARK: - Options and the plan

    struct Options {
        var plan: [String: Entry] = [:]
        var attributeMarker = "@"
        var contentKey = "#content"
        var nameFormat = "default"
        var liberal = false
        /// "Namespace prefixes are always synthesized" (spec:fn-40#id-converting-maps-to-elements “Converting maps to elements”).
        var prefixCount = 0
        /// The caller's environment: the xml layout serializes with its
        /// markup writer.
        var env = XPathEnvironment()

        /// "The option parameter conventions apply" (spec:fn-40#func-element-to-map “fn:element-to-map”).
        init(_ given: XDMSequence, _ who: String) throws {
            guard let first = given.first else { return }
            guard given.count == 1, case .map(let map) = first else {
                throw XDMError(.XPTY0004, "\(who): the options are not a map")
            }
            try Functions40.checkDescribed(map, ["plan", "attribute-marker", "content-key", "name-format", "liberal"], who)
            func string(_ name: String, _ allowed: [String]?) throws -> String? {
                guard let v = map.get(.string(name)) else { return nil }
                guard v.count == 1, case .atomic(let a) = v[0], let text = ElementMap.text(a) else {
                    throw XDMError(.XPTY0004, "\(who): the option \(name) is not a string")
                }
                if let allowed, !allowed.contains(text) {
                    throw XDMError(.XPTY0004, "\(who): the option \(name) is \"\(text)\", not one of \(allowed.joined(separator: ", "))")
                }
                return text
            }
            attributeMarker = try string("attribute-marker", nil) ?? "@"
            contentKey = try string("content-key", nil) ?? "#content"
            nameFormat = try string("name-format", ElementMap.nameFormats) ?? "default"
            if let v = map.get(.string("liberal")) {
                guard v.count == 1, case .atomic(let a) = v[0], case .boolean(let b) = a.primitive else {
                    throw XDMError(.XPTY0004, "\(who): the option liberal is not a boolean")
                }
                liberal = b
            }
            if let p = map.get(.string("plan")), let item = p.first {
                guard p.count == 1, case .map(let planMap) = item else {
                    throw XDMError(.XPTY0004, "\(who): the plan is not a map")
                }
                plan = try ElementMap.readPlan(planMap, who)
            }
        }
    }

    static func text(_ a: AtomicValue) -> String? {
        switch a.primitive {
        case .string(let s), .untypedAtomic(let s), .anyURI(let s): return s
        default: return nil
        }
    }

    /// "Any error in the conversion plan … is treated as a type error
    /// [err:XPTY0004]" (spec:fn-40#func-element-to-map “fn:element-to-map”).
    static func planError(_ who: String, _ what: String) -> XDMError {
        XDMError(.XPTY0004, "\(who): \(what)")
    }

    /// A plan's name — `local-name' or `Q{uri}local-name' (spec:fn-40#id-conversion-plan-structure “Structure of the conversion plan”) — as
    /// (uri, local), nil when it is neither.
    static func eqnameParts(_ text: String) -> (String, String)? {
        if text.hasPrefix("Q{") {
            guard let close = text.firstIndex(of: "}") else { return nil }
            let local = String(text[text.index(after: close)...])
            guard XMLNameChars.isNCName(local) else { return nil }
            return (String(text[text.index(text.startIndex, offsetBy: 2)..<close]), local)
        }
        return XMLNameChars.isNCName(text) ? ("", text) : nil
    }

    /// `Q{uri}local' in a namespace, the local name alone in none.
    static func eqname(_ uri: String, _ local: String) -> String {
        uri.isEmpty ? local : "Q{\(uri)}\(local)"
    }

    static func uri(_ node: any XDMNode) -> String { node.nodeName?.namespaceURI ?? "" }
    static func local(_ node: any XDMNode) -> String { node.nodeName?.localName ?? "" }
    static func key(_ node: any XDMNode) -> String { eqname(uri(node), local(node)) }
    static func lexical(_ node: any XDMNode) -> String { node.nodeName?.lexicalForm ?? "" }

    static func field(_ record: XDMMap, _ name: String, _ allowed: [String]?, _ who: String, _ key: String) throws -> String? {
        guard let v = record.get(.string(name)) else { return nil }
        if v.isEmpty { return nil }
        guard v.count == 1, case .atomic(let a) = v[0], let text = text(a) else {
            throw planError(who, "the \(name) of plan entry \(key) is not a string")
        }
        if text.isEmpty { return nil }
        if let allowed, !allowed.contains(text) {
            throw planError(who, "the \(name) of plan entry \(key) is \"\(text)\"")
        }
        return text
    }

    /// An fn:element-conversion-plan-record (spec:fn-40#id-conversion-plan-structure “Structure of the conversion plan”): "The layout entry is
    /// always non-empty"; "The type entry is empty unless the layout is
    /// simple or simple-plus"; a child belongs to the list layouts only.
    /// CORPUS OVER DRAFT (the CL engine's reading): a list entry without a
    /// child is accepted (QT4 element-to-map-420a, map-to-element-155).
    static func elementEntry(_ record: XDMMap, _ who: String, _ key: String) throws -> Entry {
        let layout = try field(record, "layout", layouts, who, key)
        let child = try field(record, "child", nil, who, key)
        let type = try field(record, "type", contentTypes, who, key)
        guard let layout else { throw planError(who, "plan entry \(key) has no layout") }
        if let child {
            guard eqnameParts(child) != nil else { throw planError(who, "the child \(child) of plan entry \(key) is not an element name") }
            guard layout == "list" || layout == "list-plus" else {
                throw planError(who, "plan entry \(key) gives a child to the layout \(layout)")
            }
        }
        if type != nil, layout != "simple" && layout != "simple-plus" {
            throw planError(who, "plan entry \(key) gives a type to the layout \(layout)")
        }
        return Entry(layout: layout, child: child, type: type)
    }

    /// The plan's entries by canonical key: "Any entries whose keys are not
    /// in this format will be ignored" (spec:fn-40#id-conversion-plan-structure “Structure of the conversion plan”).
    static func readPlan(_ plan: XDMMap, _ who: String) throws -> [String: Entry] {
        var out: [String: Entry] = [:]
        for (k, v) in plan.entries {
            guard case .string(let key) = k.value.primitive else { continue }
            func record() throws -> XDMMap {
                guard v.count == 1, case .map(let m) = v[0] else { throw planError(who, "plan entry \(key) is not a map") }
                return m
            }
            if key == "*" {
                out["*"] = try elementEntry(try record(), who, key)
            } else if key.hasPrefix("@") {
                guard let (u, l) = eqnameParts(String(key.dropFirst())) else { continue }
                out["@" + eqname(u, l)] = Entry(layout: nil, child: nil,
                                                 type: try field(try record(), "type", ["skip"] + contentTypes, who, key))
            } else if let (u, l) = eqnameParts(key) {
                out[eqname(u, l)] = try elementEntry(try record(), who, key)
            }
        }
        return out
    }

    // MARK: - spec:fn-40#id-inferring-data-type “Inferring a data type”

    static func isWhitespace(_ s: String) -> Bool {
        s.unicodeScalars.allSatisfy { $0 == " " || $0 == "\t" || $0 == "\n" || $0 == "\r" }
    }

    static func trimmed(_ s: String) -> String {
        s.trimmingCharacters(in: CharacterSet(charactersIn: " \t\n\r"))
    }

    enum NumericKind { case integer, leadingZero, decimal, double }

    /// How TEXT reads as a finite number "after trimming leading and
    /// trailing whitespace" (spec:fn-40#id-inferring-data-type “Inferring a data type”).
    static func numericKind(_ text: String) -> NumericKind? {
        let s = Array(trimmed(text).unicodeScalars)
        func digitsEnd(_ i: Int) -> Int {
            var j = i
            while j < s.count, ("0"..."9").contains(s[j]) { j += 1 }
            return j
        }
        let start = !s.isEmpty && (s[0] == "+" || s[0] == "-") ? 1 : 0
        let intEnd = digitsEnd(start)
        let point = intEnd < s.count && s[intEnd] == "."
        let fracEnd = point ? digitsEnd(intEnd + 1) : intEnd
        let digits = (intEnd - start) + (fracEnd - (point ? intEnd + 1 : intEnd))
        guard digits > 0 else { return nil }
        var end = fracEnd
        if end < s.count, s[end] == "e" || s[end] == "E" {
            let signed = end + 1 < s.count && (s[end + 1] == "+" || s[end + 1] == "-") ? end + 2 : end + 1
            let e = digitsEnd(signed)
            guard e > signed else { return nil }
            end = e
        }
        guard end == s.count else { return nil }
        if end > fracEnd { return .double }
        if point { return .decimal }
        if intEnd - start > 1, s[start] == "0" { return .leadingZero }
        return .integer
    }

    /// The type spec:fn-40#id-inferring-data-type “Inferring a data type” selects for the strings, nil for string.
    static func inferType(_ strings: [String]) -> String? {
        guard !strings.isEmpty else { return nil }
        let kinds = strings.map(numericKind)
        if kinds.allSatisfy({ $0 != nil }) {
            if kinds.contains(.double) { return "double" }
            if kinds.contains(.decimal) { return "decimal" }
            if kinds.contains(.leadingZero) { return nil }
            return "integer"
        }
        if strings.allSatisfy({ ["0", "1", "false", "true"].contains(trimmed($0)) }) { return "boolean" }
        return nil
    }

    // MARK: - spec:fn-40#id-creating-a-conversion-plan “Creating a conversion plan”

    /// "all attributes in the xsi namespace are ignored" (spec:fn-40#id-xsi-attributes “Attributes in the xsi namespace”).
    static func plainAttributes(_ e: any XDMNode) -> [any XDMNode] {
        e.attributes.filter { uri($0) != xsi }
    }

    static func childElements(_ e: any XDMNode) -> [any XDMNode] {
        e.children.filter { $0.nodeKind == .element }
    }

    static func hasText(_ e: any XDMNode, significant: Bool = false) -> Bool {
        e.children.contains { $0.nodeKind == .text && !(significant && isWhitespace($0.stringValue)) }
    }

    static func isXsiNil(_ e: any XDMNode) -> Bool {
        e.attributes.contains { uri($0) == xsi && local($0) == "nil" && ["true", "1"].contains(trimmed($0.stringValue)) }
    }

    /// The entry spec:fn-40#id-xsi-attributes “Attributes in the xsi namespace” selects for like-named ELEMENTS; "elements having
    /// the attribute xsi:nil="true" are ignored. If all elements with a given
    /// name have this attribute, allocate the layout mixed" (spec:fn-40#id-xsi-attributes “Attributes in the xsi namespace”).
    static func inferredEntry(_ all: [any XDMNode]) -> Entry {
        let elements = all.filter { !isXsiNil($0) }
        let plus = elements.contains { !plainAttributes($0).isEmpty }
        if elements.isEmpty { return Entry(layout: "mixed") }
        if !elements.contains(where: { !childElements($0).isEmpty || hasText($0) }) {
            return Entry(layout: plus ? "empty-plus" : "empty")
        }
        if !elements.contains(where: { !childElements($0).isEmpty }) {
            return Entry(layout: plus ? "simple-plus" : "simple", type: inferType(elements.map(\.stringValue)))
        }
        if elements.contains(where: { hasText($0, significant: true) }) { return Entry(layout: "mixed") }
        // "if all child elements have the same name, and at least one element
        // has multiple child elements": list; uniquely named: record;
        // "Otherwise, sequence"
        let names = elements.map { childElements($0).map(key) }
        let flat = names.flatMap { $0 }
        if flat.allSatisfy({ $0 == flat.first }), names.contains(where: { $0.count > 1 }) {
            return Entry(layout: plus ? "list-plus" : "list", child: flat.first)
        }
        if names.allSatisfy({ Set($0).count == $0.count }) { return Entry(layout: "record") }
        return Entry(layout: "sequence")
    }

    static func descendantElements(_ node: any XDMNode, _ out: inout [any XDMNode]) {
        if node.nodeKind == .element { out.append(node) }
        for c in node.children where c.nodeKind == .element { descendantElements(c, &out) }
    }

    static func grouped(_ nodes: [any XDMNode]) -> [(String, [any XDMNode])] {
        var order: [String] = []
        var groups: [String: [any XDMNode]] = [:]
        for n in nodes {
            let k = key(n)
            if groups[k] == nil { order.append(k) }
            groups[k, default: []].append(n)
        }
        return order.map { ($0, groups[$0]!) }
    }

    static func str(_ s: String) -> XDMSequence { [.atomic(.string(s))] }

    /// spec:fn-40#func-element-to-map-plan “fn:element-to-map-plan”: one entry for each element name, and one for each attribute
    /// name whose strings infer a type other than string (QT4
    /// element-to-map-plan-012 omits the rest).
    static func plan(_ input: XDMSequence) throws -> XDMSequence {
        var elements: [any XDMNode] = []
        for item in input {
            guard case .node(let n) = item, n.nodeKind == .document || n.nodeKind == .element else {
                throw XDMError(.XPTY0004, "fn:element-to-map-plan: not a document or element node")
            }
            descendantElements(n, &elements)
        }
        var entries: [(AtomicValue, XDMSequence)] = []
        for (k, group) in grouped(elements) {
            let e = inferredEntry(group)
            let record = XDMMap([(.string("layout"), e.layout.map(str) ?? []),
                                 (.string("child"), e.child.map(str) ?? []),
                                 (.string("type"), e.type.map(str) ?? [])]).labeled("element-conversion-plan-record")
            entries.append((.string(k), [.map(record)]))
        }
        for (k, group) in grouped(elements.flatMap(plainAttributes)) {
            if let t = inferType(group.map(\.stringValue)) {
                entries.append((.string("@" + k), [.map(XDMMap([(.string("type"), str(t))]).labeled("attribute-conversion-plan-record"))]))
            }
        }
        return [.map(XDMMap(entries))]
    }

    // MARK: - spec:fn-40#element-and-attribute-names “Element and Attribute Names” Names

    static func elementName(_ e: any XDMNode, parentURI: String?, _ o: Options) -> String {
        let u = uri(e), l = local(e)
        switch o.nameFormat {
        case "local": return l
        case "lexical": return lexical(e)
        case "eqname": return eqname(u, l)
        default:
            guard let parentURI else { return eqname(u, l) }
            return u == parentURI ? l : "Q{\(u)}\(l)"
        }
    }

    /// "attributes in the xml namespace … are output using a lexical QName,
    /// with the prefix xml" whatever the format.
    static func attributeName(_ a: any XDMNode, _ o: Options) -> String {
        let u = uri(a), l = local(a)
        if u == xml { return "xml:" + l }
        switch o.nameFormat {
        case "local": return l
        case "lexical": return lexical(a)
        default: return eqname(u, l)
        }
    }

    // MARK: - spec:fn-40#element-and-attribute-content “Element and Attribute Content” Content

    /// "the QName fn:QName("http://www.w3.org/2005/xpath-functions",
    /// "null")" (spec:fn-40#id-empty-layout “Layout: Empty Content”). Computed, not a stored static: XDM's Item is
    /// not Sendable (it carries nodes), and an atomic item is built where it
    /// is asked for at no cost worth sharing (cl plan-0243).
    static var null: Item {
        .atomic(.qName(QName(namespaceURI: "http://www.w3.org/2005/xpath-functions",
                             localName: "null", prefix: "fn")))
    }

    static func isNull(_ item: Item) -> Bool {
        if case .atomic(let a) = item, case .qName(let q) = a.primitive {
            return q.namespaceURI == "http://www.w3.org/2005/xpath-functions" && q.localName == "null"
        }
        return false
    }

    /// An untyped node's content "is output as an instance of
    /// xs:untypedAtomic, retaining its original lexical form" unless a type
    /// is prescribed; "if the content to be converted is empty or consists
    /// entirely of whitespace, the prescribed type is not applied"; a failed
    /// cast is err:FOJS0010 unless liberal, when "the value is retained in
    /// its original form".
    static func nodeValue(_ node: any XDMNode, _ type: String?, _ o: Options) throws -> Item {
        let text = node.stringValue
        let untyped = Item.atomic(.untypedAtomic(text))
        guard let type, type != "string", type != "skip", !isWhitespace(text) else { return untyped }
        do {
            guard let v = try Constructors.construct(type, [untyped]).first else { return untyped }
            return v
        } catch {
            if o.liberal { return untyped }
            throw XDMError(ErrorCode("FOJS0010"), "the content \"\(text)\" cannot be cast to the type \(type) its conversion plan prescribes")
        }
    }

    // MARK: - spec:fn-40#id-element-layouts “Element Layouts” Layouts

    static func attributeEntries(_ e: any XDMNode, _ o: Options) throws -> [(String, Item)] {
        var out: [(String, Item)] = []
        for a in plainAttributes(e) {
            let type = o.plan["@" + key(a)]?.type
            if type == "skip" { continue }
            out.append((attributeName(a, o), try nodeValue(a, type, o)))
        }
        return out
    }

    static func checkChildren(_ e: any XDMNode, elements: Bool, text: Bool) throws {
        for c in e.children {
            switch c.nodeKind {
            case .element: if !elements { throw LayoutFailure() }
            case .text: if !text && !isWhitespace(c.stringValue) { throw LayoutFailure() }
            default: break
            }
        }
    }

    /// The map of an element's attributes, children and content (spec:fn-40#element-and-attribute-names “Element and Attribute Names”):
    /// a conflict "between the names of attributes and child elements
    /// reverts the marker to "@""; like-named entries combine "into an
    /// array"; the content key takes "as many # characters as are needed to
    /// make the key unique".
    static func map(_ attributes: [(String, Item)], _ children: [(String, XDMSequence)],
                    _ content: XDMSequence?, _ o: Options) -> Item {
        let marker = attributes.contains(where: { a in children.contains { $0.0 == o.attributeMarker + a.0 } })
            ? "@" : o.attributeMarker
        var keys: [String] = []
        var values: [String: [XDMSequence]] = [:]
        func add(_ k: String, _ v: XDMSequence) {
            if values[k] == nil { keys.append(k) }
            values[k, default: []].append(v)
        }
        for (n, v) in attributes { add(marker + n, [v]) }
        for (n, v) in children { add(n, v) }
        if let content {
            var k = o.contentKey
            while values[k] != nil { k = "#" + k }
            add(k, content)
        }
        return .map(XDMMap(keys.map { k in
            let vs = values[k]!
            return (.string(k), vs.count > 1 ? [.array(XDMArray(vs))] : vs[0])
        }))
    }

    static func childValues(_ e: any XDMNode, _ o: Options) throws -> [(String, XDMSequence)] {
        var out: [(String, XDMSequence)] = []
        for c in childElements(e) {
            if case .value(let v) = try elementValue(c, o) {
                out.append((elementName(c, parentURI: uri(e), o), v))
            }
        }
        return out
    }

    /// The key of a list-plus layout's content property: the children's
    /// name, else the plan's child.
    static func listChildName(_ e: any XDMNode, _ entry: Entry, _ o: Options) -> String? {
        if let first = childElements(e).first { return elementName(first, parentURI: uri(e), o) }
        guard let child = entry.child, let (u, l) = eqnameParts(child) else { return nil }
        switch o.nameFormat {
        case "local", "lexical": return l
        case "eqname": return eqname(u, l)
        default: return u == uri(e) ? l : "Q{\(u)}\(l)"
        }
    }

    static func single(_ k: String, _ v: XDMSequence) -> Item { .map(XDMMap([(.string(k), v)])) }

    /// A child node's contribution to a sequence or mixed layout (spec:fn-40#id-mixed-layout “Layout: Mixed”).
    static func mixedMember(_ c: any XDMNode, _ parentURI: String, _ o: Options) throws -> [Item] {
        switch c.nodeKind {
        case .text: return [.atomic(.untypedAtomic(c.stringValue))]
        case .comment: return [single("#comment", str(c.stringValue))]
        case .processingInstruction:
            return [single("#processing-instruction",
                           [.map(XDMMap([(.string("#target"), [.atomic(.derived(.string(local(c)), type: "NCName"))]),
                                         (.string("#data"), str(c.stringValue))]))])]
        case .element:
            guard case .value(let v) = try elementValue(c, o) else { return [] }
            return [single(elementName(c, parentURI: parentURI, o), v)]
        default: return []
        }
    }

    /// The element's content under ENTRY (spec:fn-40#id-element-layouts “Element Layouts”), or a LayoutFailure.
    static func apply(_ e: any XDMNode, _ entry: Entry, _ o: Options) throws -> Value {
        let layout = entry.layout ?? "mixed"
        switch layout {
        case "deep-skip": return .deepSkip
        case "error":
            throw XDMError(ErrorCode("FOJS0008"), "the conversion plan gives the element \(key(e)) the layout error")
        case "xml":
            // spec:fn-40#id-xml-layout “Layout: Serialized XML”: "serialized as if by the fn:serialize function",
            // method xml, indent false, omit-xml-declaration true
            var request = SerializationRequest()
            request.method = "xml"
            request.indent = false
            request.omitXMLDeclaration = true
            return .value(str(try XPathSerialization.serialize([.node(e)], request, o.env)))
        case "empty", "empty-plus":
            // "If any other child nodes are present, this layout fails."
            try checkChildren(e, elements: false, text: false)
            return .value(layout == "empty-plus" ? [map(try attributeEntries(e, o), [], nil, o)] : str(""))
        case "simple", "simple-plus":
            try checkChildren(e, elements: false, text: true)
            let content = try nodeValue(e, entry.type, o)
            return .value(layout == "simple-plus" ? [map(try attributeEntries(e, o), [], [content], o)] : [content])
        case "list", "list-plus":
            // spec:fn-40#id-list-layout “Layout: Simple List”: fails "if any child element is present with a name
            // that differs from the expected child element name, or if there
            // are non-whitespace text node children". CORPUS OVER DRAFT: the
            // children's attributes are kept (QT4 element-to-map-274).
            try checkChildren(e, elements: true, text: false)
            let children = childElements(e)
            let expected = entry.child ?? children.first.map(key)
            guard children.allSatisfy({ key($0) == expected }) else { throw LayoutFailure() }
            var members: [XDMSequence] = []
            for c in children { if case .value(let v) = try elementValue(c, o) { members.append(v) } }
            let array = Item.array(XDMArray(members))
            guard layout == "list-plus" else { return .value([array]) }
            let name = listChildName(e, entry, o)
            return .value([map(try attributeEntries(e, o), name.map { [($0, [array])] } ?? [], nil, o)])
        case "record":
            try checkChildren(e, elements: true, text: false)
            return .value([map(try attributeEntries(e, o), try childValues(e, o), nil, o)])
        default:
            // spec:fn-40#id-mixed-layout “Layout: Mixed” mixed, spec:fn-40#id-sequence-layout “Layout: Sequence” sequence: "whitespace-only text
            // nodes are discarded" and it "fails if there are non-whitespace
            // text node children"
            let sequence = layout == "sequence"
            if sequence { try checkChildren(e, elements: true, text: false) }
            var members: [XDMSequence] = try attributeEntries(e, o).map { [single(o.attributeMarker + $0.0, [$0.1])] }
            for c in e.children where !(sequence && c.nodeKind == .text) {
                members += try mixedMember(c, uri(e), o).map { [$0] }
            }
            return .value([.array(XDMArray(members))])
        }
    }

    /// "A dynamic error [err:FOJS0008] occurs if any element cannot be
    /// processed using the selected layout for that element, unless fallback
    /// processing is defined" (spec:fn-40#func-element-to-map “fn:element-to-map”).
    static func applyOrRefuse(_ e: any XDMNode, _ entry: Entry, _ o: Options) throws -> Value {
        do {
            return try apply(e, entry, o)
        } catch is LayoutFailure {
            throw XDMError(ErrorCode("FOJS0008"), "the element \(key(e)) cannot be converted with the layout \(entry.layout ?? "?")")
        }
    }

    /// The layout spec:fn-40#id-selecting-element-layout “Selecting an element layout” selects, "applied in order": the element's own,
    /// with the fallback "*" if it fails; the fallback; the plan of spec:fn-40#id-selecting-element-layout “Selecting an element layout”
    /// for "the single element E and no others".
    static func elementValue(_ e: any XDMNode, _ o: Options) throws -> Value {
        let explicit = o.plan[key(e)], fallback = o.plan["*"]
        if let explicit, let fallback {
            do { return try apply(e, explicit, o) } catch is LayoutFailure { return try applyOrRefuse(e, fallback, o) }
        }
        if let explicit { return try applyOrRefuse(e, explicit, o) }
        if let fallback { return try applyOrRefuse(e, fallback, o) }
        return try applyOrRefuse(e, inferredEntry([e]), o)
    }

    /// spec:fn-40#func-element-to-map “fn:element-to-map”: "If $element is the empty sequence, the result is the empty
    /// sequence"; a document node is its single element child; otherwise "a
    /// single-entry map"; the empty sequence when the element's layout is
    /// deep-skip (QT4 element-to-map-513).
    static func elementToMap(_ input: XDMSequence, _ o: Options, _ env: XPathEnvironment) throws -> XDMSequence {
        guard let item = input.first else { return [] }
        guard input.count == 1, case .node(let n) = item, n.nodeKind == .document || n.nodeKind == .element else {
            throw XDMError(.XPTY0004, "fn:element-to-map: not one document or element node")
        }
        let root: any XDMNode
        if n.nodeKind == .document {
            let kids = childElements(n)
            guard kids.count == 1, !n.children.contains(where: { $0.nodeKind == .text }) else {
                throw XDMError(.XPTY0004, "fn:element-to-map: the document node is not document-node(*)")
            }
            root = kids[0]
        } else {
            root = n
        }
        guard case .value(let v) = try elementValue(root, o) else { return [] }
        return [single(elementName(root, parentURI: nil, o), v)]
    }

    // MARK: - spec:fn-40#id-converting-maps-to-elements “Converting maps to elements”

    static func refuse(_ what: String) -> XDMError {
        XDMError(ErrorCode("FOJS0009"), "fn:map-to-element: \(what)")
    }

    /// An entry's value or array member as its one item, nil for empty.
    static func one(_ v: XDMSequence, _ what: String) throws -> Item? {
        guard v.count <= 1 else { throw refuse("\(what) is a sequence of \(v.count) items") }
        return v.first
    }

    static func isAtomic(_ i: Item) -> Bool { if case .atomic = i { return true }; return false }

    /// "if a value that contributes attribute, simple, or text content is not
    /// a single atomic item" — and fn:null is not content.
    static func lexicalForm(_ i: Item?, _ what: String) throws -> String {
        guard let i, isAtomic(i), !isNull(i) else { throw refuse("\(what) is not a single atomic item") }
        return i.stringValue
    }

    static func keyString(_ k: AtomicValue) throws -> String {
        guard let s = text(k) else { throw refuse("the key \(k) is not a string") }
        return s
    }

    /// The name KEY decodes to (the inverse of spec:fn-40#id-converting-maps-to-elements “Converting maps to elements”): "A key of the form
    /// Q{uri}local always yields a name in the namespace uri"; under the
    /// default format a local name is "in no namespace if it is the top-level
    /// element and otherwise … in the namespace of the parent element"; a
    /// prefixed key only with the xml prefix or "under name-format lexical",
    /// "only if its prefix is bound in the static context".
    static func decodeName(_ key: String, parentURI: String?, attribute: Bool, _ o: inout Options,
                           _ env: XPathEnvironment) throws -> QName {
        let bad = refuse("the key \"\(key)\" does not decode to \(attribute ? "an attribute" : "an element") name")
        let afterBrace = key.hasPrefix("Q{") ? key.firstIndex(of: "}").map { key.index(after: $0) } ?? key.endIndex : key.startIndex
        if let colon = key[afterBrace...].firstIndex(of: ":") {
            let prefix = String(key[..<colon]), localPart = String(key[key.index(after: colon)...])
            let u: String?
            if prefix == "xml" { u = xml }
            else if prefix == "xmlns" { u = nil }
            else if o.nameFormat == "lexical" { u = env.staticNamespaces[prefix] }
            else { u = nil }
            guard let u, !u.isEmpty, XMLNameChars.isNCName(prefix), XMLNameChars.isNCName(localPart) else { throw bad }
            return QName(namespaceURI: u, localName: localPart, prefix: prefix)
        }
        guard let (u, l) = eqnameParts(key), !(attribute && key == "xmlns") else { throw bad }
        if key.hasPrefix("Q{") {
            if attribute && !u.isEmpty {
                o.prefixCount += 1
                return QName(namespaceURI: u, localName: l, prefix: "ns\(o.prefixCount)")
            }
            return QName(namespaceURI: u, localName: l)
        }
        if !attribute, let parentURI, o.nameFormat == "default" { return QName(namespaceURI: parentURI, localName: l) }
        return QName(localName: l)
    }

    static func planEntry(_ name: QName, _ o: Options) -> Entry? {
        o.plan[eqname(name.namespaceURI, name.localName)] ?? o.plan["*"]
    }

    /// The element node under construction, its namespace bindings kept
    /// beside it so a prefix is declared where it is first needed.
    static func declare(_ e: TreeNode, _ prefix: String, _ uri: String) {
        guard prefix != "xml" else { return }
        if (e.inScopeNamespaces[prefix] ?? "") != uri { e.namespaceDeclarations[prefix] = uri }
    }

    /// "the element is nilled: the attribute xsi:nil="true" is added,
    /// together with a declaration of the xsi namespace" (spec:fn-40#id-map-to-element-plan “Selecting a layout”).
    static func addNil(_ e: TreeNode) {
        declare(e, "xsi", xsi)
        e.addAttribute(TreeNode(kind: .attribute, name: QName(namespaceURI: xsi, localName: "nil", prefix: "xsi"),
                                content: "true"))
    }

    static func addAttribute(_ e: TreeNode, _ key: String, _ value: XDMSequence, _ o: inout Options,
                             _ env: XPathEnvironment) throws {
        let name = try decodeName(key, parentURI: nil, attribute: true, &o, env)
        let text = try lexicalForm(try one(value, "an attribute's value"), "an attribute's value")
        if !name.namespaceURI.isEmpty { declare(e, name.prefix, name.namespaceURI) }
        e.addAttribute(TreeNode(kind: .attribute, name: name, content: text))
    }

    /// The element of NAME with VALUE as its content, appended to PARENT
    /// (nil: the result).
    static func element(_ name: QName, _ value: XDMSequence, parent: TreeNode?, _ o: inout Options,
                        _ env: XPathEnvironment) throws -> TreeNode {
        let entry = planEntry(name, o)
        let item = try one(value, "the value of the element \(name.localName)")
        if entry?.layout == "xml" {
            // spec:fn-40#id-map-to-element-plan “Selecting a layout”: "It is parsed as an XML fragment, and the resulting
            // element node is the result of the conversion"
            guard let item, case .atomic(let a) = item, let text = text(a) else {
                throw refuse("the value of an element of xml layout is not a string")
            }
            guard let doc = try? XMLLoader.load(string: text), doc.children.count == 1,
                  doc.children[0].nodeKind == .element else {
                throw refuse("the value of an element of xml layout is not one well-formed element")
            }
            let copy = TreeNode.deepCopy(of: doc.children[0], sealed: false)
            parent?.appendChild(copy)
            return copy
        }
        let e = TreeNode(kind: .element, name: name)
        parent?.appendChild(e)
        declare(e, name.prefix, name.namespaceURI)
        try content(e, item, entry, name.namespaceURI, &o, env)
        return e
    }

    static func content(_ e: TreeNode, _ value: Item?, _ entry: Entry?, _ uri: String, _ o: inout Options,
                        _ env: XPathEnvironment) throws {
        guard let value else { return }
        if isNull(value) { addNil(e); return }
        switch value {
        case .map(let m): try mapContent(e, m, uri, &o, env)
        case .array(let a) where entry?.layout == "list" || entry?.layout == "list-plus":
            // "the array members are instead interpreted as the content of
            // children all having the child element name given in the plan …
            // no child name is available … [err:FOJS0009]"
            guard let child = entry?.child, let (cu, cl) = eqnameParts(child) else {
                throw refuse("the plan selects a list layout and supplies no child element name")
            }
            for member in a.members { _ = try element(QName(namespaceURI: cu, localName: cl), member, parent: e, &o, env) }
        case .array(let a): try arrayContent(e, a, uri, &o, env)
        case .atomic:
            e.appendText(try lexicalForm(value, "an element's content"))
        default:
            throw refuse("the value is not an atomic item, a map or an array")
        }
    }

    enum KeyKind { case content, attribute, child }

    /// "If a key both begins with the attribute-marker and equals the
    /// content-key, the content interpretation takes precedence"; an empty
    /// marker is FOJS0009 (QT4 map-to-element-065).
    static func keyKind(_ key: String, _ o: Options) throws -> KeyKind {
        if key == o.contentKey { return .content }
        if o.attributeMarker.isEmpty {
            throw refuse("with an empty attribute-marker the key \"\(key)\" is an attribute or a child element")
        }
        return key.hasPrefix(o.attributeMarker) ? .attribute : .child
    }

    /// spec:fn-40#id-map-to-element-plan “Selecting a layout” for a map value: attributes, simple content or a nilled
    /// marker, then children; FOJS0009 "if simple content is combined with
    /// child elements".
    static func mapContent(_ e: TreeNode, _ m: XDMMap, _ uri: String, _ o: inout Options,
                           _ env: XPathEnvironment) throws {
        var attributes: [(String, XDMSequence)] = [], children: [(String, XDMSequence)] = []
        var content: Item?? = nil
        for (k, v) in m.entries {
            let key = try keyString(k.value)
            switch try keyKind(key, o) {
            case .content: content = .some(try one(v, "simple content"))
            case .attribute: attributes.append((String(key.dropFirst(o.attributeMarker.count)), v))
            case .child: children.append((key, v))
            }
        }
        for (n, v) in attributes { try addAttribute(e, n, v, &o, env) }
        if case .some(let c) = content {
            if let c, isNull(c) {
                addNil(e)
            } else if !children.isEmpty {
                throw refuse("simple content is combined with child elements")
            } else if c != nil {
                e.appendText(try lexicalForm(c, "simple content"))
            } else {
                throw refuse("simple content is not a single atomic item")
            }
        }
        // "an atomic or map value contributes a single child; an array value
        // contributes one child per array member … If, however, the plan
        // assigns list layout to the decoded key, the array is the content of
        // a single child"
        for (key, v) in children {
            let name = try decodeName(key, parentURI: uri, attribute: false, &o, env)
            let item = try one(v, "the value of the element \(name.localName)")
            if case .array(let a)? = item, planEntry(name, o)?.layout != "list" {
                for member in a.members { _ = try element(name, member, parent: e, &o, env) }
            } else {
                _ = try element(name, item.map { [$0] } ?? [], parent: e, &o, env)
            }
        }
    }

    enum MemberKind { case text, comment, processingInstruction, nilled, attribute, child }

    static func memberKind(_ member: Item?, _ o: Options) throws -> (MemberKind, String, XDMSequence) {
        guard let member else { throw refuse("an array member is the empty sequence") }
        if isAtomic(member) { return (.text, "", [member]) }
        guard case .map(let m) = member, m.count == 1, let (k, v) = m.entries.first else {
            throw refuse("an array member is neither an atomic item nor a single-entry map")
        }
        let key = try keyString(k.value)
        if key == "#comment" { return (.comment, key, v) }
        if key == "#processing-instruction" { return (.processingInstruction, key, v) }
        if key == o.contentKey {
            if let i = try one(v, "a nilled marker"), isNull(i) { return (.nilled, key, v) }
            return (.child, key, v)
        }
        switch try keyKind(key, o) {
        case .attribute: return (.attribute, key, v)
        default: return (.child, key, v)
        }
    }

    /// spec:fn-40#id-map-to-element-plan “Selecting a layout” for an array value: "its members contribute children (and
    /// attributes) in order, as the inverse of the sequence and mixed
    /// layouts"; "If the array contains two consecutive atomic members and
    /// the plan does not select a list layout, the function fails".
    static func arrayContent(_ e: TreeNode, _ a: XDMArray, _ uri: String, _ o: inout Options,
                             _ env: XPathEnvironment) throws {
        let members = try a.members.map { try one($0, "an array member") }
        var seen: Set<String> = []
        for m in members {
            let (kind, key, v) = try memberKind(m, o)
            switch kind {
            case .attribute:
                guard seen.insert(key).inserted else { throw refuse("the attribute \(key) appears twice") }
                try addAttribute(e, String(key.dropFirst(o.attributeMarker.count)), v, &o, env)
            case .nilled: addNil(e)
            default: break
            }
        }
        var previous: MemberKind?
        for m in members {
            let (kind, key, v) = try memberKind(m, o)
            switch kind {
            case .text:
                if previous == .text { throw refuse("the array has two consecutive atomic members") }
                e.appendChild(TreeNode(kind: .text, content: try lexicalForm(m, "text content")))
            case .comment:
                guard let c = try one(v, "a comment"), case .atomic(let ca) = c, let text = text(ca),
                      !text.contains("--"), !text.hasSuffix("-") else {
                    throw refuse("the comment would not be well-formed")
                }
                e.appendChild(TreeNode(kind: .comment, content: text))
            case .processingInstruction:
                guard let r = try one(v, "a processing instruction"), case .map(let pm) = r, pm.count == 2,
                      let tv = pm.get(.string("#target")), let dv = pm.get(.string("#data")),
                      let ti = try one(tv, "a target"), case .atomic(let ta) = ti, let target = text(ta),
                      let di = try one(dv, "the data"), case .atomic(let da) = di, let data = text(da),
                      XMLNameChars.isNCName(target), target.lowercased() != "xml", !data.contains("?>") else {
                    throw refuse("a processing instruction does not have the required form")
                }
                e.appendChild(TreeNode(kind: .processingInstruction, name: QName(localName: target), content: data))
            case .child:
                let name = try decodeName(key, parentURI: uri, attribute: false, &o, env)
                _ = try element(name, v, parent: e, &o, env)
            default: break
            }
            previous = kind
        }
    }

    /// spec:fn-40#id-converting-maps-to-elements “Converting maps to elements”: "If $map is the empty sequence, the result is the empty
    /// sequence"; "If the supplied map is not a single-entry map, the
    /// function fails with a dynamic error [err:FOJS0009]". The element is
    /// parentless.
    static func mapToElement(_ input: XDMSequence, _ o: inout Options, _ env: XPathEnvironment) throws -> XDMSequence {
        guard let item = input.first else { return [] }
        guard input.count == 1, case .map(let m) = item else {
            throw XDMError(.XPTY0004, "fn:map-to-element: not a map")
        }
        guard m.count == 1, let (k, v) = m.entries.first else {
            throw refuse("the map has \(m.count) entries, not one")
        }
        let name = try decodeName(try keyString(k.value), parentURI: nil, attribute: false, &o, env)
        let e = try element(name, v, parent: nil, &o, env)
        e.sealDocumentOrder()
        return [.node(e)]
    }
}
