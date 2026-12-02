// The function signatures XSLT declares for its own fn: functions.
//
// GENERATED — DO NOT EDIT. tools/xslt-signatures.py over cl-xml-vocabularies
//   xslt-30  retrieved/xslt-rec30.html  sha256 d9626241dc8e53380a30fb4c4f37a46c72ddc997548b65ee2ae641d20a350ab7
//   xslt-40  drafts/xslt-40-20261028.html  sha256 27de71d5ea5f4a4344426685a99b2e24ad9ac1a64ff55fdcfeed695757f242a4
//   35 rows
//
// (source, local name, arity, result type, parameter types), the sequence
// types as the specification writes them.

extension DeclaredSignatures {
    static let xsltRows: [XSLTRow] = [
        XSLTRow("xslt-30", "accumulator-after", 1, "item()*", ["xs:string"]),
        XSLTRow("xslt-30", "accumulator-before", 1, "item()*", ["xs:string"]),
        XSLTRow("xslt-40", "apply-templates", 1, "item()*", ["item()*"]),
        XSLTRow("xslt-40", "apply-templates", 2, "item()*", ["item()*", "map(*)?"]),
        XSLTRow("xslt-30", "available-system-properties", 0, "xs:QName*", []),
        XSLTRow("xslt-30", "collation-key", 1, "xs:base64Binary", ["xs:string"]),
        XSLTRow("xslt-30", "collation-key", 2, "xs:base64Binary", ["xs:string", "xs:string"]),
        XSLTRow("xslt-30", "copy-of", 0, "item()", []),
        XSLTRow("xslt-30", "copy-of", 1, "item()*", ["item()*"]),
        XSLTRow("xslt-30", "current", 0, "item()", []),
        XSLTRow("xslt-30", "current-group", 0, "item()*", []),
        XSLTRow("xslt-30", "current-grouping-key", 0, "xs:anyAtomicType*", []),
        XSLTRow("xslt-30", "current-merge-group", 0, "item()*", []),
        XSLTRow("xslt-30", "current-merge-group", 1, "item()*", ["xs:string"]),
        XSLTRow("xslt-30", "current-merge-key", 0, "xs:anyAtomicType*", []),
        XSLTRow("xslt-30", "current-output-uri", 0, "xs:anyURI?", []),
        XSLTRow("xslt-30", "document", 1, "node()*", ["item()*"]),
        XSLTRow("xslt-30", "document", 2, "node()*", ["item()*", "node()"]),
        XSLTRow("xslt-30", "element-available", 1, "xs:boolean", ["xs:string"]),
        XSLTRow("xslt-30", "function-available", 1, "xs:boolean", ["xs:string"]),
        XSLTRow("xslt-30", "function-available", 2, "xs:boolean", ["xs:string", "xs:integer"]),
        XSLTRow("xslt-30", "key", 2, "node()*", ["xs:string", "xs:anyAtomicType*"]),
        XSLTRow("xslt-30", "key", 3, "node()*", ["xs:string", "xs:anyAtomicType*", "node()"]),
        XSLTRow("xslt-40", "map-for-key", 1, "map(xs:anyAtomicType, node()*)", ["(xs:string | xs:QName)"]),
        XSLTRow("xslt-40", "map-for-key", 2, "map(xs:anyAtomicType, node()*)", ["(xs:string | xs:QName)", "(document-node() | element())?"]),
        XSLTRow("xslt-30", "regex-group", 1, "xs:string", ["xs:integer"]),
        XSLTRow("xslt-30", "snapshot", 0, "item()", []),
        XSLTRow("xslt-30", "snapshot", 1, "item()*", ["item()*"]),
        XSLTRow("xslt-30", "stream-available", 1, "xs:boolean", ["xs:string?"]),
        XSLTRow("xslt-30", "system-property", 1, "xs:string", ["xs:string"]),
        XSLTRow("xslt-30", "type-available", 1, "xs:boolean", ["xs:string"]),
        XSLTRow("xslt-30", "unparsed-entity-public-id", 1, "xs:string", ["xs:string"]),
        XSLTRow("xslt-30", "unparsed-entity-public-id", 2, "xs:string", ["xs:string", "node()"]),
        XSLTRow("xslt-30", "unparsed-entity-uri", 1, "xs:anyURI", ["xs:string"]),
        XSLTRow("xslt-30", "unparsed-entity-uri", 2, "xs:anyURI", ["xs:string", "node()"]),
    ]
}
