// Declared signatures of F&O 4.0 (fn:, map:, array:, math:, xs:), as sequence types.
//
// GENERATED — DO NOT EDIT.
//
// Emitted from cl-xml-vocabularies by tools/emit-swift.lisp
//   engine revision : 6552562a
//   emitter version : 5
//
// Both commands are run FROM THE PROJECT ROOT — the
// load is a relative pathname.
// Regenerate:  sbcl --non-interactive --eval '(load "tools/emit-swift.lisp")' --eval '(cl-xml-vocabularies/swift-emit:emit-all)'
// Verify:      sbcl --non-interactive --eval '(load "tools/emit-swift.lisp")' --eval '(cl-xml-vocabularies/swift-emit:check-drift)'

import XDM

//  CL's F&O 4.0 signature index: for every arity F&O 4.0 declares
//  a fn:, map:, array:, math: or xs: function at (each key the
//  function's prefix:localName#arity), the declared types the engine's 4.0 static
//  context reads, parsed by the engine's own 4.0 grammar. The
//  draft is specs/functions-and-operators-40.xml in this export
//  (fn-40@2026-10-28), which declares every row.
//  Every key is carried: a choice item type is .choice, an
//  enumeration .enumeration, a labeled record .namedRecord by its
//  name, a JNode .jnode, node() — a GNode under 4.0 — .gnode,
//  xnode() the port's node, a map keyed by a choice .mapKeyed.
//  `leftOut' names a key a later draft's type has no case for;
//  a key in neither is not declared.

public enum FunctionSignaturesFO40 {
    /// Keyed by `prefix:localName#arity`, as FunctionSignatures.table is.
    public static let table: [String: FunctionSignature] = [
        "array:append#2": FunctionSignature(
            parameters: [SequenceType(.array(nil)),
                         SequenceType(.anyItem, .zeroOrMore)],
            result: SequenceType(.array(nil))),
        "array:build#1": FunctionSignature(
            parameters: [SequenceType(.anyItem, .zeroOrMore)],
            result: SequenceType(.array(nil))),
        "array:build#2": FunctionSignature(
            parameters: [SequenceType(.anyItem, .zeroOrMore),
                         SequenceType(.function(.typed(parameters: [SequenceType(.anyItem), SequenceType(.atomic("integer"))], result: SequenceType(.anyItem, .zeroOrMore))), .optional)],
            result: SequenceType(.array(nil))),
        "array:empty#1": FunctionSignature(
            parameters: [SequenceType(.array(nil))],
            result: SequenceType(.atomic("boolean"))),
        "array:filter#2": FunctionSignature(
            parameters: [SequenceType(.array(nil)),
                         SequenceType(.function(.typed(parameters: [SequenceType(.anyItem, .zeroOrMore), SequenceType(.atomic("integer"))], result: SequenceType(.atomic("boolean"), .optional))))],
            result: SequenceType(.array(nil))),
        "array:flatten#1": FunctionSignature(
            parameters: [SequenceType(.anyItem, .zeroOrMore)],
            result: SequenceType(.anyItem, .zeroOrMore)),
        "array:fold-left#3": FunctionSignature(
            parameters: [SequenceType(.array(nil)),
                         SequenceType(.anyItem, .zeroOrMore),
                         SequenceType(.function(.typed(parameters: [SequenceType(.anyItem, .zeroOrMore), SequenceType(.anyItem, .zeroOrMore)], result: SequenceType(.anyItem, .zeroOrMore))))],
            result: SequenceType(.anyItem, .zeroOrMore)),
        "array:fold-right#3": FunctionSignature(
            parameters: [SequenceType(.array(nil)),
                         SequenceType(.anyItem, .zeroOrMore),
                         SequenceType(.function(.typed(parameters: [SequenceType(.anyItem, .zeroOrMore), SequenceType(.anyItem, .zeroOrMore)], result: SequenceType(.anyItem, .zeroOrMore))))],
            result: SequenceType(.anyItem, .zeroOrMore)),
        "array:foot#1": FunctionSignature(
            parameters: [SequenceType(.array(nil))],
            result: SequenceType(.anyItem, .zeroOrMore)),
        "array:for-each#2": FunctionSignature(
            parameters: [SequenceType(.array(nil)),
                         SequenceType(.function(.typed(parameters: [SequenceType(.anyItem, .zeroOrMore), SequenceType(.atomic("integer"))], result: SequenceType(.anyItem, .zeroOrMore))))],
            result: SequenceType(.array(nil))),
        "array:for-each-pair#3": FunctionSignature(
            parameters: [SequenceType(.array(nil)),
                         SequenceType(.array(nil)),
                         SequenceType(.function(.typed(parameters: [SequenceType(.anyItem, .zeroOrMore), SequenceType(.anyItem, .zeroOrMore), SequenceType(.atomic("integer"))], result: SequenceType(.anyItem, .zeroOrMore))))],
            result: SequenceType(.array(nil))),
        "array:get#2": FunctionSignature(
            parameters: [SequenceType(.array(nil)),
                         SequenceType(.atomic("integer"))],
            result: SequenceType(.anyItem, .zeroOrMore)),
        "array:get#3": FunctionSignature(
            parameters: [SequenceType(.array(nil)),
                         SequenceType(.atomic("integer")),
                         SequenceType(.anyItem, .zeroOrMore)],
            result: SequenceType(.anyItem, .zeroOrMore)),
        "array:head#1": FunctionSignature(
            parameters: [SequenceType(.array(nil))],
            result: SequenceType(.anyItem, .zeroOrMore)),
        "array:index-of#2": FunctionSignature(
            parameters: [SequenceType(.array(nil)),
                         SequenceType(.anyItem, .zeroOrMore)],
            result: SequenceType(.atomic("integer"), .zeroOrMore)),
        "array:index-of#3": FunctionSignature(
            parameters: [SequenceType(.array(nil)),
                         SequenceType(.anyItem, .zeroOrMore),
                         SequenceType(.atomic("string"), .optional)],
            result: SequenceType(.atomic("integer"), .zeroOrMore)),
        "array:index-where#2": FunctionSignature(
            parameters: [SequenceType(.array(nil)),
                         SequenceType(.function(.typed(parameters: [SequenceType(.anyItem, .zeroOrMore), SequenceType(.atomic("integer"))], result: SequenceType(.atomic("boolean"), .optional))))],
            result: SequenceType(.atomic("integer"), .zeroOrMore)),
        "array:insert-before#3": FunctionSignature(
            parameters: [SequenceType(.array(nil)),
                         SequenceType(.atomic("integer")),
                         SequenceType(.anyItem, .zeroOrMore)],
            result: SequenceType(.array(nil))),
        "array:items#1": FunctionSignature(
            parameters: [SequenceType(.array(nil))],
            result: SequenceType(.anyItem, .zeroOrMore)),
        "array:join#1": FunctionSignature(
            parameters: [SequenceType(.array(nil), .zeroOrMore)],
            result: SequenceType(.array(nil))),
        "array:members#1": FunctionSignature(
            parameters: [SequenceType(.array(nil))],
            result: SequenceType(.jnode(root: false, value: nil), .zeroOrMore)),
        "array:of-members#1": FunctionSignature(
            parameters: [SequenceType(.jnode(root: false, value: nil), .zeroOrMore)],
            result: SequenceType(.array(nil))),
        "array:put#3": FunctionSignature(
            parameters: [SequenceType(.array(nil)),
                         SequenceType(.atomic("integer")),
                         SequenceType(.anyItem, .zeroOrMore)],
            result: SequenceType(.array(nil))),
        "array:remove#2": FunctionSignature(
            parameters: [SequenceType(.array(nil)),
                         SequenceType(.atomic("integer"), .zeroOrMore)],
            result: SequenceType(.array(nil))),
        "array:reverse#1": FunctionSignature(
            parameters: [SequenceType(.array(nil))],
            result: SequenceType(.array(nil))),
        "array:size#1": FunctionSignature(
            parameters: [SequenceType(.array(nil))],
            result: SequenceType(.atomic("integer"))),
        "array:slice#1": FunctionSignature(
            parameters: [SequenceType(.array(nil))],
            result: SequenceType(.array(nil))),
        "array:slice#2": FunctionSignature(
            parameters: [SequenceType(.array(nil)),
                         SequenceType(.atomic("integer"), .optional)],
            result: SequenceType(.array(nil))),
        "array:slice#3": FunctionSignature(
            parameters: [SequenceType(.array(nil)),
                         SequenceType(.atomic("integer"), .optional),
                         SequenceType(.atomic("integer"), .optional)],
            result: SequenceType(.array(nil))),
        "array:slice#4": FunctionSignature(
            parameters: [SequenceType(.array(nil)),
                         SequenceType(.atomic("integer"), .optional),
                         SequenceType(.atomic("integer"), .optional),
                         SequenceType(.atomic("integer"), .optional)],
            result: SequenceType(.array(nil))),
        "array:sort#1": FunctionSignature(
            parameters: [SequenceType(.array(nil))],
            result: SequenceType(.array(nil))),
        "array:sort#2": FunctionSignature(
            parameters: [SequenceType(.array(nil)),
                         SequenceType(.atomic("string"), .optional)],
            result: SequenceType(.array(nil))),
        "array:sort#3": FunctionSignature(
            parameters: [SequenceType(.array(nil)),
                         SequenceType(.atomic("string"), .optional),
                         SequenceType(.function(.typed(parameters: [SequenceType(.anyItem, .zeroOrMore)], result: SequenceType(.atomic("anyAtomicType"), .zeroOrMore))), .optional)],
            result: SequenceType(.array(nil))),
        "array:sort-by#2": FunctionSignature(
            parameters: [SequenceType(.array(nil)),
                         SequenceType(.namedRecord(QName(namespaceURI: "http://www.w3.org/2005/xpath-functions", localName: "array-sort-key-record")), .zeroOrMore)],
            result: SequenceType(.array(nil))),
        "array:sort-with#2": FunctionSignature(
            parameters: [SequenceType(.array(nil)),
                         SequenceType(.function(.typed(parameters: [SequenceType(.anyItem, .zeroOrMore), SequenceType(.anyItem, .zeroOrMore)], result: SequenceType(.atomic("integer")))), .oneOrMore)],
            result: SequenceType(.array(nil))),
        "array:split#1": FunctionSignature(
            parameters: [SequenceType(.array(nil))],
            result: SequenceType(.array(nil), .zeroOrMore)),
        "array:subarray#2": FunctionSignature(
            parameters: [SequenceType(.array(nil)),
                         SequenceType(.atomic("integer"))],
            result: SequenceType(.array(nil))),
        "array:subarray#3": FunctionSignature(
            parameters: [SequenceType(.array(nil)),
                         SequenceType(.atomic("integer")),
                         SequenceType(.atomic("integer"), .optional)],
            result: SequenceType(.array(nil))),
        "array:tail#1": FunctionSignature(
            parameters: [SequenceType(.array(nil))],
            result: SequenceType(.array(nil))),
        "array:trunk#1": FunctionSignature(
            parameters: [SequenceType(.array(nil))],
            result: SequenceType(.array(nil))),
        "fn:QName#2": FunctionSignature(
            parameters: [SequenceType(.atomic("string"), .optional),
                         SequenceType(.atomic("string"))],
            result: SequenceType(.atomic("QName"))),
        "fn:abs#1": FunctionSignature(
            parameters: [SequenceType(.atomic("numeric"), .optional)],
            result: SequenceType(.atomic("numeric"), .optional)),
        "fn:adjust-date-to-timezone#1": FunctionSignature(
            parameters: [SequenceType(.atomic("date"), .optional)],
            result: SequenceType(.atomic("date"), .optional)),
        "fn:adjust-date-to-timezone#2": FunctionSignature(
            parameters: [SequenceType(.atomic("date"), .optional),
                         SequenceType(.atomic("dayTimeDuration"), .optional)],
            result: SequenceType(.atomic("date"), .optional)),
        "fn:adjust-dateTime-to-timezone#1": FunctionSignature(
            parameters: [SequenceType(.atomic("dateTime"), .optional)],
            result: SequenceType(.atomic("dateTime"), .optional)),
        "fn:adjust-dateTime-to-timezone#2": FunctionSignature(
            parameters: [SequenceType(.atomic("dateTime"), .optional),
                         SequenceType(.atomic("dayTimeDuration"), .optional)],
            result: SequenceType(.atomic("dateTime"), .optional)),
        "fn:adjust-time-to-timezone#1": FunctionSignature(
            parameters: [SequenceType(.atomic("time"), .optional)],
            result: SequenceType(.atomic("time"), .optional)),
        "fn:adjust-time-to-timezone#2": FunctionSignature(
            parameters: [SequenceType(.atomic("time"), .optional),
                         SequenceType(.atomic("dayTimeDuration"), .optional)],
            result: SequenceType(.atomic("time"), .optional)),
        "fn:all-different#1": FunctionSignature(
            parameters: [SequenceType(.atomic("anyAtomicType"), .zeroOrMore)],
            result: SequenceType(.atomic("boolean"))),
        "fn:all-different#2": FunctionSignature(
            parameters: [SequenceType(.atomic("anyAtomicType"), .zeroOrMore),
                         SequenceType(.atomic("string"), .optional)],
            result: SequenceType(.atomic("boolean"))),
        "fn:all-equal#1": FunctionSignature(
            parameters: [SequenceType(.atomic("anyAtomicType"), .zeroOrMore)],
            result: SequenceType(.atomic("boolean"))),
        "fn:all-equal#2": FunctionSignature(
            parameters: [SequenceType(.atomic("anyAtomicType"), .zeroOrMore),
                         SequenceType(.atomic("string"), .optional)],
            result: SequenceType(.atomic("boolean"))),
        "fn:analyze-string#2": FunctionSignature(
            parameters: [SequenceType(.atomic("string"), .optional),
                         SequenceType(.atomic("string"))],
            result: SequenceType(.namedNode(.element, QName(namespaceURI: "http://www.w3.org/2005/xpath-functions", localName: "analyze-string-result")))),
        "fn:analyze-string#3": FunctionSignature(
            parameters: [SequenceType(.atomic("string"), .optional),
                         SequenceType(.atomic("string")),
                         SequenceType(.atomic("string"), .optional)],
            result: SequenceType(.namedNode(.element, QName(namespaceURI: "http://www.w3.org/2005/xpath-functions", localName: "analyze-string-result")))),
        "fn:apply#2": FunctionSignature(
            parameters: [SequenceType(.function(.wildcard)),
                         SequenceType(.array(nil))],
            result: SequenceType(.anyItem, .zeroOrMore)),
        "fn:atomic-equal#2": FunctionSignature(
            parameters: [SequenceType(.atomic("anyAtomicType")),
                         SequenceType(.atomic("anyAtomicType"))],
            result: SequenceType(.atomic("boolean"))),
        "fn:atomic-type-annotation#1": FunctionSignature(
            parameters: [SequenceType(.atomic("anyAtomicType"))],
            result: SequenceType(.namedRecord(QName(namespaceURI: "http://www.w3.org/2005/xpath-functions", localName: "schema-type-record")))),
        "fn:available-environment-variables#0": FunctionSignature(
            parameters: [],
            result: SequenceType(.atomic("string"), .zeroOrMore)),
        "fn:avg#1": FunctionSignature(
            parameters: [SequenceType(.atomic("anyAtomicType"), .zeroOrMore)],
            result: SequenceType(.atomic("anyAtomicType"), .optional)),
        "fn:base-uri#0": FunctionSignature(
            parameters: [],
            result: SequenceType(.atomic("anyURI"), .optional)),
        "fn:base-uri#1": FunctionSignature(
            parameters: [SequenceType(.node(nil), .optional)],
            result: SequenceType(.atomic("anyURI"), .optional)),
        "fn:boolean#1": FunctionSignature(
            parameters: [SequenceType(.anyItem, .zeroOrMore)],
            result: SequenceType(.atomic("boolean"))),
        "fn:build-dateTime#1": FunctionSignature(
            parameters: [SequenceType(.namedRecord(QName(namespaceURI: "http://www.w3.org/2005/xpath-functions", localName: "dateTime-record")), .optional)],
            result: SequenceType(.choice([.atomic("dateTime"), .atomic("date"), .atomic("time"), .atomic("gYear"), .atomic("gYearMonth"), .atomic("gMonth"), .atomic("gMonthDay"), .atomic("gDay")]), .optional)),
        "fn:build-uri#1": FunctionSignature(
            parameters: [SequenceType(.namedRecord(QName(namespaceURI: "http://www.w3.org/2005/xpath-functions", localName: "uri-structure-record")))],
            result: SequenceType(.atomic("string"))),
        "fn:build-uri#2": FunctionSignature(
            parameters: [SequenceType(.namedRecord(QName(namespaceURI: "http://www.w3.org/2005/xpath-functions", localName: "uri-structure-record"))),
                         SequenceType(.map(key: nil, value: nil), .optional)],
            result: SequenceType(.atomic("string"))),
        "fn:ceiling#1": FunctionSignature(
            parameters: [SequenceType(.atomic("numeric"), .optional)],
            result: SequenceType(.atomic("numeric"), .optional)),
        "fn:char#1": FunctionSignature(
            parameters: [SequenceType(.choice([.atomic("string"), .atomic("integer")]))],
            result: SequenceType(.atomic("string"))),
        "fn:characters#1": FunctionSignature(
            parameters: [SequenceType(.atomic("string"), .optional)],
            result: SequenceType(.atomic("string"), .zeroOrMore)),
        "fn:civil-timezone#1": FunctionSignature(
            parameters: [SequenceType(.atomic("dateTime"))],
            result: SequenceType(.atomic("dayTimeDuration"))),
        "fn:civil-timezone#2": FunctionSignature(
            parameters: [SequenceType(.atomic("dateTime")),
                         SequenceType(.atomic("string"), .optional)],
            result: SequenceType(.atomic("dayTimeDuration"))),
        "fn:codepoint-equal#2": FunctionSignature(
            parameters: [SequenceType(.atomic("string"), .optional),
                         SequenceType(.atomic("string"), .optional)],
            result: SequenceType(.atomic("boolean"), .optional)),
        "fn:codepoints-to-string#1": FunctionSignature(
            parameters: [SequenceType(.atomic("integer"), .zeroOrMore)],
            result: SequenceType(.atomic("string"))),
        "fn:collation#1": FunctionSignature(
            parameters: [SequenceType(.map(key: nil, value: nil))],
            result: SequenceType(.atomic("string"))),
        "fn:collation-available#1": FunctionSignature(
            parameters: [SequenceType(.atomic("string"))],
            result: SequenceType(.atomic("boolean"))),
        "fn:collation-key#1": FunctionSignature(
            parameters: [SequenceType(.atomic("string"))],
            result: SequenceType(.atomic("base64Binary"))),
        "fn:collation-key#2": FunctionSignature(
            parameters: [SequenceType(.atomic("string")),
                         SequenceType(.atomic("string"), .optional)],
            result: SequenceType(.atomic("base64Binary"))),
        "fn:collection#0": FunctionSignature(
            parameters: [],
            result: SequenceType(.anyItem, .zeroOrMore)),
        "fn:collection#1": FunctionSignature(
            parameters: [SequenceType(.atomic("anyURI"), .optional)],
            result: SequenceType(.anyItem, .zeroOrMore)),
        "fn:collection#2": FunctionSignature(
            parameters: [SequenceType(.atomic("anyURI"), .optional),
                         SequenceType(.map(key: nil, value: nil), .optional)],
            result: SequenceType(.anyItem, .zeroOrMore)),
        "fn:compare#2": FunctionSignature(
            parameters: [SequenceType(.atomic("anyAtomicType"), .optional),
                         SequenceType(.atomic("anyAtomicType"), .optional)],
            result: SequenceType(.atomic("integer"), .optional)),
        "fn:compare#3": FunctionSignature(
            parameters: [SequenceType(.atomic("anyAtomicType"), .optional),
                         SequenceType(.atomic("anyAtomicType"), .optional),
                         SequenceType(.atomic("string"), .optional)],
            result: SequenceType(.atomic("integer"), .optional)),
        "fn:contains#2": FunctionSignature(
            parameters: [SequenceType(.atomic("string"), .optional),
                         SequenceType(.atomic("string"), .optional)],
            result: SequenceType(.atomic("boolean"))),
        "fn:contains#3": FunctionSignature(
            parameters: [SequenceType(.atomic("string"), .optional),
                         SequenceType(.atomic("string"), .optional),
                         SequenceType(.atomic("string"), .optional)],
            result: SequenceType(.atomic("boolean"))),
        "fn:contains-subsequence#2": FunctionSignature(
            parameters: [SequenceType(.anyItem, .zeroOrMore),
                         SequenceType(.anyItem, .zeroOrMore)],
            result: SequenceType(.atomic("boolean"))),
        "fn:contains-subsequence#3": FunctionSignature(
            parameters: [SequenceType(.anyItem, .zeroOrMore),
                         SequenceType(.anyItem, .zeroOrMore),
                         SequenceType(.function(.typed(parameters: [SequenceType(.anyItem), SequenceType(.anyItem)], result: SequenceType(.atomic("boolean"), .optional))), .optional)],
            result: SequenceType(.atomic("boolean"))),
        "fn:contains-token#2": FunctionSignature(
            parameters: [SequenceType(.atomic("string"), .zeroOrMore),
                         SequenceType(.atomic("string"))],
            result: SequenceType(.atomic("boolean"))),
        "fn:contains-token#3": FunctionSignature(
            parameters: [SequenceType(.atomic("string"), .zeroOrMore),
                         SequenceType(.atomic("string")),
                         SequenceType(.atomic("string"), .optional)],
            result: SequenceType(.atomic("boolean"))),
        "fn:count#1": FunctionSignature(
            parameters: [SequenceType(.anyItem, .zeroOrMore)],
            result: SequenceType(.atomic("integer"))),
        "fn:csv-doc#1": FunctionSignature(
            parameters: [SequenceType(.atomic("string"), .optional)],
            result: SequenceType(.namedRecord(QName(namespaceURI: "http://www.w3.org/2005/xpath-functions", localName: "parsed-csv-structure-record")), .optional)),
        "fn:csv-doc#2": FunctionSignature(
            parameters: [SequenceType(.atomic("string"), .optional),
                         SequenceType(.map(key: nil, value: nil), .optional)],
            result: SequenceType(.namedRecord(QName(namespaceURI: "http://www.w3.org/2005/xpath-functions", localName: "parsed-csv-structure-record")), .optional)),
        "fn:csv-to-xml#1": FunctionSignature(
            parameters: [SequenceType(.atomic("string"), .optional)],
            result: SequenceType(.namedNode(.document, QName(namespaceURI: "http://www.w3.org/2005/xpath-functions", localName: "csv")), .optional)),
        "fn:csv-to-xml#2": FunctionSignature(
            parameters: [SequenceType(.atomic("string"), .optional),
                         SequenceType(.map(key: nil, value: nil), .optional)],
            result: SequenceType(.namedNode(.document, QName(namespaceURI: "http://www.w3.org/2005/xpath-functions", localName: "csv")), .optional)),
        "fn:current-date#0": FunctionSignature(
            parameters: [],
            result: SequenceType(.atomic("date"))),
        "fn:current-dateTime#0": FunctionSignature(
            parameters: [],
            result: SequenceType(.atomic("dateTimeStamp"))),
        "fn:current-time#0": FunctionSignature(
            parameters: [],
            result: SequenceType(.atomic("time"))),
        "fn:data#0": FunctionSignature(
            parameters: [],
            result: SequenceType(.atomic("anyAtomicType"), .zeroOrMore)),
        "fn:data#1": FunctionSignature(
            parameters: [SequenceType(.anyItem, .zeroOrMore)],
            result: SequenceType(.atomic("anyAtomicType"), .zeroOrMore)),
        "fn:dateTime#2": FunctionSignature(
            parameters: [SequenceType(.atomic("date"), .optional),
                         SequenceType(.atomic("time"), .optional)],
            result: SequenceType(.atomic("dateTime"), .optional)),
        "fn:day-from-date#1": FunctionSignature(
            parameters: [SequenceType(.atomic("date"), .optional)],
            result: SequenceType(.atomic("integer"), .optional)),
        "fn:day-from-dateTime#1": FunctionSignature(
            parameters: [SequenceType(.choice([.atomic("dateTime"), .atomic("date"), .atomic("time"), .atomic("gYear"), .atomic("gYearMonth"), .atomic("gMonth"), .atomic("gMonthDay"), .atomic("gDay")]), .optional)],
            result: SequenceType(.atomic("integer"), .optional)),
        "fn:days-from-duration#1": FunctionSignature(
            parameters: [SequenceType(.atomic("duration"), .optional)],
            result: SequenceType(.atomic("integer"), .optional)),
        "fn:days-in-month#1": FunctionSignature(
            parameters: [SequenceType(.choice([.atomic("dateTime"), .atomic("date"), .atomic("gYearMonth")]), .optional)],
            result: SequenceType(.atomic("integer"), .optional)),
        "fn:decode-from-uri#1": FunctionSignature(
            parameters: [SequenceType(.atomic("string"), .optional)],
            result: SequenceType(.atomic("string"))),
        "fn:deep-equal#2": FunctionSignature(
            parameters: [SequenceType(.anyItem, .zeroOrMore),
                         SequenceType(.anyItem, .zeroOrMore)],
            result: SequenceType(.atomic("boolean"))),
        "fn:deep-equal#3": FunctionSignature(
            parameters: [SequenceType(.anyItem, .zeroOrMore),
                         SequenceType(.anyItem, .zeroOrMore),
                         SequenceType(.choice([.atomic("string"), .map(key: nil, value: nil)]), .optional)],
            result: SequenceType(.atomic("boolean"))),
        "fn:default-collation#0": FunctionSignature(
            parameters: [],
            result: SequenceType(.atomic("string"))),
        "fn:default-language#0": FunctionSignature(
            parameters: [],
            result: SequenceType(.atomic("language"))),
        "fn:distinct-ordered-nodes#1": FunctionSignature(
            parameters: [SequenceType(.gnode, .zeroOrMore)],
            result: SequenceType(.gnode, .zeroOrMore)),
        "fn:distinct-values#1": FunctionSignature(
            parameters: [SequenceType(.atomic("anyAtomicType"), .zeroOrMore)],
            result: SequenceType(.atomic("anyAtomicType"), .zeroOrMore)),
        "fn:distinct-values#2": FunctionSignature(
            parameters: [SequenceType(.atomic("anyAtomicType"), .zeroOrMore),
                         SequenceType(.atomic("string"), .optional)],
            result: SequenceType(.atomic("anyAtomicType"), .zeroOrMore)),
        "fn:divide-decimals#2": FunctionSignature(
            parameters: [SequenceType(.atomic("decimal")),
                         SequenceType(.atomic("decimal"))],
            result: SequenceType(.namedRecord(QName(namespaceURI: "http://www.w3.org/2005/xpath-functions", localName: "division-record")))),
        "fn:divide-decimals#3": FunctionSignature(
            parameters: [SequenceType(.atomic("decimal")),
                         SequenceType(.atomic("decimal")),
                         SequenceType(.atomic("integer"), .optional)],
            result: SequenceType(.namedRecord(QName(namespaceURI: "http://www.w3.org/2005/xpath-functions", localName: "division-record")))),
        "fn:do-until#3": FunctionSignature(
            parameters: [SequenceType(.anyItem, .zeroOrMore),
                         SequenceType(.function(.typed(parameters: [SequenceType(.anyItem, .zeroOrMore), SequenceType(.atomic("integer"))], result: SequenceType(.anyItem, .zeroOrMore)))),
                         SequenceType(.function(.typed(parameters: [SequenceType(.anyItem, .zeroOrMore), SequenceType(.atomic("integer"))], result: SequenceType(.atomic("boolean"), .optional))))],
            result: SequenceType(.anyItem, .zeroOrMore)),
        "fn:doc#1": FunctionSignature(
            parameters: [SequenceType(.atomic("string"), .optional)],
            result: SequenceType(.node(.document), .optional)),
        "fn:doc#2": FunctionSignature(
            parameters: [SequenceType(.atomic("string"), .optional),
                         SequenceType(.map(key: nil, value: nil), .optional)],
            result: SequenceType(.node(.document), .optional)),
        "fn:doc-available#1": FunctionSignature(
            parameters: [SequenceType(.atomic("string"), .optional)],
            result: SequenceType(.atomic("boolean"))),
        "fn:doc-available#2": FunctionSignature(
            parameters: [SequenceType(.atomic("string"), .optional),
                         SequenceType(.map(key: nil, value: nil), .optional)],
            result: SequenceType(.atomic("boolean"))),
        "fn:document-uri#0": FunctionSignature(
            parameters: [],
            result: SequenceType(.atomic("anyURI"), .optional)),
        "fn:document-uri#1": FunctionSignature(
            parameters: [SequenceType(.node(nil), .optional)],
            result: SequenceType(.atomic("anyURI"), .optional)),
        "fn:drop-while#2": FunctionSignature(
            parameters: [SequenceType(.anyItem, .zeroOrMore),
                         SequenceType(.function(.typed(parameters: [SequenceType(.anyItem), SequenceType(.atomic("integer"))], result: SequenceType(.atomic("boolean"), .optional))))],
            result: SequenceType(.anyItem, .zeroOrMore)),
        "fn:duplicate-values#1": FunctionSignature(
            parameters: [SequenceType(.atomic("anyAtomicType"), .zeroOrMore)],
            result: SequenceType(.atomic("anyAtomicType"), .zeroOrMore)),
        "fn:duplicate-values#2": FunctionSignature(
            parameters: [SequenceType(.atomic("anyAtomicType"), .zeroOrMore),
                         SequenceType(.atomic("string"), .optional)],
            result: SequenceType(.atomic("anyAtomicType"), .zeroOrMore)),
        "fn:duration-to-seconds#1": FunctionSignature(
            parameters: [SequenceType(.atomic("dayTimeDuration"), .optional)],
            result: SequenceType(.atomic("decimal"), .optional)),
        "fn:element-to-map#1": FunctionSignature(
            parameters: [SequenceType(.choice([.node(.document), .node(.element)]), .optional)],
            result: SequenceType(.map(key: "string", value: SequenceType(.anyItem, .optional)), .optional)),
        "fn:element-to-map#2": FunctionSignature(
            parameters: [SequenceType(.choice([.node(.document), .node(.element)]), .optional),
                         SequenceType(.map(key: nil, value: nil), .optional)],
            result: SequenceType(.map(key: "string", value: SequenceType(.anyItem, .optional)), .optional)),
        "fn:element-to-map-plan#1": FunctionSignature(
            parameters: [SequenceType(.choice([.node(.document), .node(.element)]), .zeroOrMore)],
            result: SequenceType(.map(key: "string", value: SequenceType(.choice([.namedRecord(QName(namespaceURI: "http://www.w3.org/2005/xpath-functions", localName: "element-conversion-plan-record")), .namedRecord(QName(namespaceURI: "http://www.w3.org/2005/xpath-functions", localName: "attribute-conversion-plan-record"))]))))),
        "fn:element-with-id#1": FunctionSignature(
            parameters: [SequenceType(.atomic("string"), .zeroOrMore)],
            result: SequenceType(.node(.element), .zeroOrMore)),
        "fn:element-with-id#2": FunctionSignature(
            parameters: [SequenceType(.atomic("string"), .zeroOrMore),
                         SequenceType(.node(nil))],
            result: SequenceType(.node(.element), .zeroOrMore)),
        "fn:empty#1": FunctionSignature(
            parameters: [SequenceType(.anyItem, .zeroOrMore)],
            result: SequenceType(.atomic("boolean"))),
        "fn:encode-for-uri#1": FunctionSignature(
            parameters: [SequenceType(.atomic("string"), .optional)],
            result: SequenceType(.atomic("string"))),
        "fn:ends-with#2": FunctionSignature(
            parameters: [SequenceType(.atomic("string"), .optional),
                         SequenceType(.atomic("string"), .optional)],
            result: SequenceType(.atomic("boolean"))),
        "fn:ends-with#3": FunctionSignature(
            parameters: [SequenceType(.atomic("string"), .optional),
                         SequenceType(.atomic("string"), .optional),
                         SequenceType(.atomic("string"), .optional)],
            result: SequenceType(.atomic("boolean"))),
        "fn:ends-with-subsequence#2": FunctionSignature(
            parameters: [SequenceType(.anyItem, .zeroOrMore),
                         SequenceType(.anyItem, .zeroOrMore)],
            result: SequenceType(.atomic("boolean"))),
        "fn:ends-with-subsequence#3": FunctionSignature(
            parameters: [SequenceType(.anyItem, .zeroOrMore),
                         SequenceType(.anyItem, .zeroOrMore),
                         SequenceType(.function(.typed(parameters: [SequenceType(.anyItem), SequenceType(.anyItem)], result: SequenceType(.atomic("boolean"), .optional))), .optional)],
            result: SequenceType(.atomic("boolean"))),
        "fn:environment-variable#1": FunctionSignature(
            parameters: [SequenceType(.atomic("string"))],
            result: SequenceType(.atomic("string"), .optional)),
        "fn:error#0": FunctionSignature(
            parameters: [],
            result: SequenceType(.atomic("error"))),
        "fn:error#1": FunctionSignature(
            parameters: [SequenceType(.atomic("QName"), .optional)],
            result: SequenceType(.atomic("error"))),
        "fn:error#2": FunctionSignature(
            parameters: [SequenceType(.atomic("QName"), .optional),
                         SequenceType(.atomic("string"), .optional)],
            result: SequenceType(.atomic("error"))),
        "fn:error#3": FunctionSignature(
            parameters: [SequenceType(.atomic("QName"), .optional),
                         SequenceType(.atomic("string"), .optional),
                         SequenceType(.anyItem, .zeroOrMore)],
            result: SequenceType(.atomic("error"))),
        "fn:escape-html-uri#1": FunctionSignature(
            parameters: [SequenceType(.atomic("string"), .optional)],
            result: SequenceType(.atomic("string"))),
        "fn:every#1": FunctionSignature(
            parameters: [SequenceType(.anyItem, .zeroOrMore)],
            result: SequenceType(.atomic("boolean"))),
        "fn:every#2": FunctionSignature(
            parameters: [SequenceType(.anyItem, .zeroOrMore),
                         SequenceType(.function(.typed(parameters: [SequenceType(.anyItem), SequenceType(.atomic("integer"))], result: SequenceType(.atomic("boolean"), .optional))), .optional)],
            result: SequenceType(.atomic("boolean"))),
        "fn:exactly-one#1": FunctionSignature(
            parameters: [SequenceType(.anyItem, .zeroOrMore)],
            result: SequenceType(.anyItem)),
        "fn:exists#1": FunctionSignature(
            parameters: [SequenceType(.anyItem, .zeroOrMore)],
            result: SequenceType(.atomic("boolean"))),
        "fn:expanded-QName#1": FunctionSignature(
            parameters: [SequenceType(.atomic("QName"), .optional)],
            result: SequenceType(.atomic("string"), .optional)),
        "fn:false#0": FunctionSignature(
            parameters: [],
            result: SequenceType(.atomic("boolean"))),
        "fn:filter#2": FunctionSignature(
            parameters: [SequenceType(.anyItem, .zeroOrMore),
                         SequenceType(.function(.typed(parameters: [SequenceType(.anyItem), SequenceType(.atomic("integer"))], result: SequenceType(.atomic("boolean"), .optional))))],
            result: SequenceType(.anyItem, .zeroOrMore)),
        "fn:floor#1": FunctionSignature(
            parameters: [SequenceType(.atomic("numeric"), .optional)],
            result: SequenceType(.atomic("numeric"), .optional)),
        "fn:fold-left#3": FunctionSignature(
            parameters: [SequenceType(.anyItem, .zeroOrMore),
                         SequenceType(.anyItem, .zeroOrMore),
                         SequenceType(.function(.typed(parameters: [SequenceType(.anyItem, .zeroOrMore), SequenceType(.anyItem)], result: SequenceType(.anyItem, .zeroOrMore))))],
            result: SequenceType(.anyItem, .zeroOrMore)),
        "fn:fold-right#3": FunctionSignature(
            parameters: [SequenceType(.anyItem, .zeroOrMore),
                         SequenceType(.anyItem, .zeroOrMore),
                         SequenceType(.function(.typed(parameters: [SequenceType(.anyItem), SequenceType(.anyItem, .zeroOrMore)], result: SequenceType(.anyItem, .zeroOrMore))))],
            result: SequenceType(.anyItem, .zeroOrMore)),
        "fn:foot#1": FunctionSignature(
            parameters: [SequenceType(.anyItem, .zeroOrMore)],
            result: SequenceType(.anyItem, .optional)),
        "fn:for-each#2": FunctionSignature(
            parameters: [SequenceType(.anyItem, .zeroOrMore),
                         SequenceType(.function(.typed(parameters: [SequenceType(.anyItem), SequenceType(.atomic("integer"))], result: SequenceType(.anyItem, .zeroOrMore))))],
            result: SequenceType(.anyItem, .zeroOrMore)),
        "fn:for-each-pair#3": FunctionSignature(
            parameters: [SequenceType(.anyItem, .zeroOrMore),
                         SequenceType(.anyItem, .zeroOrMore),
                         SequenceType(.function(.typed(parameters: [SequenceType(.anyItem), SequenceType(.anyItem), SequenceType(.atomic("integer"))], result: SequenceType(.anyItem, .zeroOrMore))))],
            result: SequenceType(.anyItem, .zeroOrMore)),
        "fn:format-date#2": FunctionSignature(
            parameters: [SequenceType(.atomic("date"), .optional),
                         SequenceType(.atomic("string"))],
            result: SequenceType(.atomic("string"), .optional)),
        "fn:format-date#3": FunctionSignature(
            parameters: [SequenceType(.atomic("date"), .optional),
                         SequenceType(.atomic("string")),
                         SequenceType(.atomic("string"), .optional)],
            result: SequenceType(.atomic("string"), .optional)),
        "fn:format-date#4": FunctionSignature(
            parameters: [SequenceType(.atomic("date"), .optional),
                         SequenceType(.atomic("string")),
                         SequenceType(.atomic("string"), .optional),
                         SequenceType(.atomic("string"), .optional)],
            result: SequenceType(.atomic("string"), .optional)),
        "fn:format-date#5": FunctionSignature(
            parameters: [SequenceType(.atomic("date"), .optional),
                         SequenceType(.atomic("string")),
                         SequenceType(.atomic("string"), .optional),
                         SequenceType(.atomic("string"), .optional),
                         SequenceType(.atomic("string"), .optional)],
            result: SequenceType(.atomic("string"), .optional)),
        "fn:format-dateTime#2": FunctionSignature(
            parameters: [SequenceType(.atomic("dateTime"), .optional),
                         SequenceType(.atomic("string"))],
            result: SequenceType(.atomic("string"), .optional)),
        "fn:format-dateTime#3": FunctionSignature(
            parameters: [SequenceType(.atomic("dateTime"), .optional),
                         SequenceType(.atomic("string")),
                         SequenceType(.atomic("string"), .optional)],
            result: SequenceType(.atomic("string"), .optional)),
        "fn:format-dateTime#4": FunctionSignature(
            parameters: [SequenceType(.atomic("dateTime"), .optional),
                         SequenceType(.atomic("string")),
                         SequenceType(.atomic("string"), .optional),
                         SequenceType(.atomic("string"), .optional)],
            result: SequenceType(.atomic("string"), .optional)),
        "fn:format-dateTime#5": FunctionSignature(
            parameters: [SequenceType(.atomic("dateTime"), .optional),
                         SequenceType(.atomic("string")),
                         SequenceType(.atomic("string"), .optional),
                         SequenceType(.atomic("string"), .optional),
                         SequenceType(.atomic("string"), .optional)],
            result: SequenceType(.atomic("string"), .optional)),
        "fn:format-integer#2": FunctionSignature(
            parameters: [SequenceType(.atomic("integer"), .optional),
                         SequenceType(.atomic("string"))],
            result: SequenceType(.atomic("string"))),
        "fn:format-integer#3": FunctionSignature(
            parameters: [SequenceType(.atomic("integer"), .optional),
                         SequenceType(.atomic("string")),
                         SequenceType(.atomic("string"), .optional)],
            result: SequenceType(.atomic("string"))),
        "fn:format-number#2": FunctionSignature(
            parameters: [SequenceType(.atomic("numeric"), .optional),
                         SequenceType(.atomic("string"))],
            result: SequenceType(.atomic("string"))),
        "fn:format-number#3": FunctionSignature(
            parameters: [SequenceType(.atomic("numeric"), .optional),
                         SequenceType(.atomic("string")),
                         SequenceType(.choice([.atomic("string"), .map(key: nil, value: nil)]), .optional)],
            result: SequenceType(.atomic("string"))),
        "fn:format-time#2": FunctionSignature(
            parameters: [SequenceType(.atomic("time"), .optional),
                         SequenceType(.atomic("string"))],
            result: SequenceType(.atomic("string"), .optional)),
        "fn:format-time#3": FunctionSignature(
            parameters: [SequenceType(.atomic("time"), .optional),
                         SequenceType(.atomic("string")),
                         SequenceType(.atomic("string"), .optional)],
            result: SequenceType(.atomic("string"), .optional)),
        "fn:format-time#4": FunctionSignature(
            parameters: [SequenceType(.atomic("time"), .optional),
                         SequenceType(.atomic("string")),
                         SequenceType(.atomic("string"), .optional),
                         SequenceType(.atomic("string"), .optional)],
            result: SequenceType(.atomic("string"), .optional)),
        "fn:format-time#5": FunctionSignature(
            parameters: [SequenceType(.atomic("time"), .optional),
                         SequenceType(.atomic("string")),
                         SequenceType(.atomic("string"), .optional),
                         SequenceType(.atomic("string"), .optional),
                         SequenceType(.atomic("string"), .optional)],
            result: SequenceType(.atomic("string"), .optional)),
        "fn:function-annotations#1": FunctionSignature(
            parameters: [SequenceType(.function(.wildcard))],
            result: SequenceType(.map(key: "QName", value: SequenceType(.atomic("anyAtomicType"), .zeroOrMore)), .zeroOrMore)),
        "fn:function-arity#1": FunctionSignature(
            parameters: [SequenceType(.function(.wildcard))],
            result: SequenceType(.atomic("integer"))),
        "fn:function-lookup#2": FunctionSignature(
            parameters: [SequenceType(.atomic("QName")),
                         SequenceType(.atomic("integer"))],
            result: SequenceType(.function(.wildcard), .optional)),
        "fn:function-name#1": FunctionSignature(
            parameters: [SequenceType(.function(.wildcard))],
            result: SequenceType(.atomic("QName"), .optional)),
        "fn:generate#2": FunctionSignature(
            parameters: [SequenceType(.anyItem),
                         SequenceType(.function(.typed(parameters: [SequenceType(.anyItem), SequenceType(.atomic("integer"))], result: SequenceType(.anyItem, .optional))))],
            result: SequenceType(.anyItem, .zeroOrMore)),
        "fn:generate-id#0": FunctionSignature(
            parameters: [],
            result: SequenceType(.atomic("string"))),
        "fn:generate-id#1": FunctionSignature(
            parameters: [SequenceType(.gnode, .optional)],
            result: SequenceType(.atomic("string"))),
        "fn:graphemes#1": FunctionSignature(
            parameters: [SequenceType(.atomic("string"), .optional)],
            result: SequenceType(.atomic("string"), .zeroOrMore)),
        "fn:has-children#0": FunctionSignature(
            parameters: [],
            result: SequenceType(.atomic("boolean"))),
        "fn:has-children#1": FunctionSignature(
            parameters: [SequenceType(.gnode, .optional)],
            result: SequenceType(.atomic("boolean"))),
        "fn:hash#1": FunctionSignature(
            parameters: [SequenceType(.choice([.atomic("string"), .atomic("hexBinary"), .atomic("base64Binary")]), .optional)],
            result: SequenceType(.atomic("hexBinary"), .optional)),
        "fn:hash#2": FunctionSignature(
            parameters: [SequenceType(.choice([.atomic("string"), .atomic("hexBinary"), .atomic("base64Binary")]), .optional),
                         SequenceType(.atomic("string"), .optional)],
            result: SequenceType(.atomic("hexBinary"), .optional)),
        "fn:hash#3": FunctionSignature(
            parameters: [SequenceType(.choice([.atomic("string"), .atomic("hexBinary"), .atomic("base64Binary")]), .optional),
                         SequenceType(.atomic("string"), .optional),
                         SequenceType(.map(key: nil, value: nil), .optional)],
            result: SequenceType(.atomic("hexBinary"), .optional)),
        "fn:head#1": FunctionSignature(
            parameters: [SequenceType(.anyItem, .zeroOrMore)],
            result: SequenceType(.anyItem, .optional)),
        "fn:highest#1": FunctionSignature(
            parameters: [SequenceType(.anyItem, .zeroOrMore)],
            result: SequenceType(.anyItem, .zeroOrMore)),
        "fn:highest#2": FunctionSignature(
            parameters: [SequenceType(.anyItem, .zeroOrMore),
                         SequenceType(.atomic("string"), .optional)],
            result: SequenceType(.anyItem, .zeroOrMore)),
        "fn:highest#3": FunctionSignature(
            parameters: [SequenceType(.anyItem, .zeroOrMore),
                         SequenceType(.atomic("string"), .optional),
                         SequenceType(.function(.typed(parameters: [SequenceType(.anyItem)], result: SequenceType(.atomic("anyAtomicType"), .zeroOrMore))), .optional)],
            result: SequenceType(.anyItem, .zeroOrMore)),
        "fn:hours-from-dateTime#1": FunctionSignature(
            parameters: [SequenceType(.choice([.atomic("dateTime"), .atomic("date"), .atomic("time"), .atomic("gYear"), .atomic("gYearMonth"), .atomic("gMonth"), .atomic("gMonthDay"), .atomic("gDay")]), .optional)],
            result: SequenceType(.atomic("integer"), .optional)),
        "fn:hours-from-duration#1": FunctionSignature(
            parameters: [SequenceType(.atomic("duration"), .optional)],
            result: SequenceType(.atomic("integer"), .optional)),
        "fn:hours-from-time#1": FunctionSignature(
            parameters: [SequenceType(.atomic("time"), .optional)],
            result: SequenceType(.atomic("integer"), .optional)),
        "fn:html-doc#1": FunctionSignature(
            parameters: [SequenceType(.atomic("string"), .optional)],
            result: SequenceType(.node(.document), .optional)),
        "fn:html-doc#2": FunctionSignature(
            parameters: [SequenceType(.atomic("string"), .optional),
                         SequenceType(.map(key: nil, value: nil), .optional)],
            result: SequenceType(.node(.document), .optional)),
        "fn:id#1": FunctionSignature(
            parameters: [SequenceType(.atomic("string"), .zeroOrMore)],
            result: SequenceType(.node(.element), .zeroOrMore)),
        "fn:id#2": FunctionSignature(
            parameters: [SequenceType(.atomic("string"), .zeroOrMore),
                         SequenceType(.node(nil))],
            result: SequenceType(.node(.element), .zeroOrMore)),
        "fn:identity#1": FunctionSignature(
            parameters: [SequenceType(.anyItem, .zeroOrMore)],
            result: SequenceType(.anyItem, .zeroOrMore)),
        "fn:idref#1": FunctionSignature(
            parameters: [SequenceType(.atomic("string"), .zeroOrMore)],
            result: SequenceType(.node(nil), .zeroOrMore)),
        "fn:idref#2": FunctionSignature(
            parameters: [SequenceType(.atomic("string"), .zeroOrMore),
                         SequenceType(.node(nil))],
            result: SequenceType(.node(nil), .zeroOrMore)),
        "fn:implicit-timezone#0": FunctionSignature(
            parameters: [],
            result: SequenceType(.atomic("dayTimeDuration"))),
        "fn:in-scope-namespaces#1": FunctionSignature(
            parameters: [SequenceType(.node(.element))],
            result: SequenceType(.mapKeyed(key: .choice([.atomic("NCName"), .enumeration([""])]), value: SequenceType(.atomic("anyURI"))))),
        "fn:in-scope-prefixes#1": FunctionSignature(
            parameters: [SequenceType(.node(.element))],
            result: SequenceType(.atomic("string"), .zeroOrMore)),
        "fn:index-of#2": FunctionSignature(
            parameters: [SequenceType(.atomic("anyAtomicType"), .zeroOrMore),
                         SequenceType(.atomic("anyAtomicType"))],
            result: SequenceType(.atomic("integer"), .zeroOrMore)),
        "fn:index-of#3": FunctionSignature(
            parameters: [SequenceType(.atomic("anyAtomicType"), .zeroOrMore),
                         SequenceType(.atomic("anyAtomicType")),
                         SequenceType(.atomic("string"), .optional)],
            result: SequenceType(.atomic("integer"), .zeroOrMore)),
        "fn:index-of-substring#2": FunctionSignature(
            parameters: [SequenceType(.atomic("string"), .optional),
                         SequenceType(.atomic("string"), .optional)],
            result: SequenceType(.atomic("integer"), .zeroOrMore)),
        "fn:index-where#2": FunctionSignature(
            parameters: [SequenceType(.anyItem, .zeroOrMore),
                         SequenceType(.function(.typed(parameters: [SequenceType(.anyItem), SequenceType(.atomic("integer"))], result: SequenceType(.atomic("boolean"), .optional))))],
            result: SequenceType(.atomic("integer"), .zeroOrMore)),
        "fn:innermost#1": FunctionSignature(
            parameters: [SequenceType(.gnode, .zeroOrMore)],
            result: SequenceType(.gnode, .zeroOrMore)),
        "fn:insert-before#3": FunctionSignature(
            parameters: [SequenceType(.anyItem, .zeroOrMore),
                         SequenceType(.atomic("integer")),
                         SequenceType(.anyItem, .zeroOrMore)],
            result: SequenceType(.anyItem, .zeroOrMore)),
        "fn:insert-separator#2": FunctionSignature(
            parameters: [SequenceType(.anyItem, .zeroOrMore),
                         SequenceType(.anyItem, .zeroOrMore)],
            result: SequenceType(.anyItem, .zeroOrMore)),
        "fn:invisible-xml#0": FunctionSignature(
            parameters: [],
            result: SequenceType(.function(.typed(parameters: [SequenceType(.atomic("string"))], result: SequenceType(.anyItem))))),
        "fn:invisible-xml#1": FunctionSignature(
            parameters: [SequenceType(.choice([.atomic("string"), .namedNode(.element, QName(namespaceURI: "", localName: "ixml"))]), .optional)],
            result: SequenceType(.function(.typed(parameters: [SequenceType(.atomic("string"))], result: SequenceType(.anyItem))))),
        "fn:invisible-xml#2": FunctionSignature(
            parameters: [SequenceType(.choice([.atomic("string"), .namedNode(.element, QName(namespaceURI: "", localName: "ixml"))]), .optional),
                         SequenceType(.map(key: nil, value: nil), .optional)],
            result: SequenceType(.function(.typed(parameters: [SequenceType(.atomic("string"))], result: SequenceType(.anyItem))))),
        "fn:iri-to-uri#1": FunctionSignature(
            parameters: [SequenceType(.atomic("string"), .optional)],
            result: SequenceType(.atomic("string"))),
        "fn:is-NaN#1": FunctionSignature(
            parameters: [SequenceType(.atomic("anyAtomicType"))],
            result: SequenceType(.atomic("boolean"))),
        "fn:items-at#2": FunctionSignature(
            parameters: [SequenceType(.anyItem, .zeroOrMore),
                         SequenceType(.atomic("integer"), .zeroOrMore)],
            result: SequenceType(.anyItem, .zeroOrMore)),
        "fn:jkey#0": FunctionSignature(
            parameters: [],
            result: SequenceType(.atomic("anyAtomicType"), .optional)),
        "fn:jkey#1": FunctionSignature(
            parameters: [SequenceType(.jnode(root: false, value: nil), .optional)],
            result: SequenceType(.atomic("anyAtomicType"), .optional)),
        "fn:json-doc#1": FunctionSignature(
            parameters: [SequenceType(.atomic("string"), .optional)],
            result: SequenceType(.anyItem, .optional)),
        "fn:json-doc#2": FunctionSignature(
            parameters: [SequenceType(.atomic("string"), .optional),
                         SequenceType(.map(key: nil, value: nil), .optional)],
            result: SequenceType(.anyItem, .optional)),
        "fn:json-to-xml#1": FunctionSignature(
            parameters: [SequenceType(.atomic("string"), .optional)],
            result: SequenceType(.node(.document), .optional)),
        "fn:json-to-xml#2": FunctionSignature(
            parameters: [SequenceType(.atomic("string"), .optional),
                         SequenceType(.map(key: nil, value: nil), .optional)],
            result: SequenceType(.node(.document), .optional)),
        "fn:jtree#1": FunctionSignature(
            parameters: [SequenceType(.anyItem, .zeroOrMore)],
            result: SequenceType(.jnode(root: true, value: nil))),
        "fn:jvalue#0": FunctionSignature(
            parameters: [],
            result: SequenceType(.anyItem, .zeroOrMore)),
        "fn:jvalue#1": FunctionSignature(
            parameters: [SequenceType(.jnode(root: false, value: nil), .optional)],
            result: SequenceType(.anyItem, .zeroOrMore)),
        "fn:lang#1": FunctionSignature(
            parameters: [SequenceType(.atomic("string"), .optional)],
            result: SequenceType(.atomic("boolean"))),
        "fn:lang#2": FunctionSignature(
            parameters: [SequenceType(.atomic("string"), .optional),
                         SequenceType(.node(nil))],
            result: SequenceType(.atomic("boolean"))),
        "fn:last#0": FunctionSignature(
            parameters: [],
            result: SequenceType(.atomic("integer"))),
        "fn:load-xquery-module#1": FunctionSignature(
            parameters: [SequenceType(.atomic("string"))],
            result: SequenceType(.namedRecord(QName(namespaceURI: "http://www.w3.org/2005/xpath-functions", localName: "load-xquery-module-record")))),
        "fn:load-xquery-module#2": FunctionSignature(
            parameters: [SequenceType(.atomic("string")),
                         SequenceType(.map(key: nil, value: nil), .optional)],
            result: SequenceType(.namedRecord(QName(namespaceURI: "http://www.w3.org/2005/xpath-functions", localName: "load-xquery-module-record")))),
        "fn:local-name#0": FunctionSignature(
            parameters: [],
            result: SequenceType(.atomic("string"))),
        "fn:local-name#1": FunctionSignature(
            parameters: [SequenceType(.node(nil), .optional)],
            result: SequenceType(.atomic("string"))),
        "fn:local-name-from-QName#1": FunctionSignature(
            parameters: [SequenceType(.atomic("QName"), .optional)],
            result: SequenceType(.atomic("NCName"), .optional)),
        "fn:location#0": FunctionSignature(
            parameters: [],
            result: SequenceType(.namedRecord(QName(namespaceURI: "http://www.w3.org/2005/xpath-functions", localName: "location-record")), .optional)),
        "fn:location#1": FunctionSignature(
            parameters: [SequenceType(.node(nil), .optional)],
            result: SequenceType(.namedRecord(QName(namespaceURI: "http://www.w3.org/2005/xpath-functions", localName: "location-record")), .optional)),
        "fn:lower-case#1": FunctionSignature(
            parameters: [SequenceType(.atomic("string"), .optional)],
            result: SequenceType(.atomic("string"))),
        "fn:lowest#1": FunctionSignature(
            parameters: [SequenceType(.anyItem, .zeroOrMore)],
            result: SequenceType(.anyItem, .zeroOrMore)),
        "fn:lowest#2": FunctionSignature(
            parameters: [SequenceType(.anyItem, .zeroOrMore),
                         SequenceType(.atomic("string"), .optional)],
            result: SequenceType(.anyItem, .zeroOrMore)),
        "fn:lowest#3": FunctionSignature(
            parameters: [SequenceType(.anyItem, .zeroOrMore),
                         SequenceType(.atomic("string"), .optional),
                         SequenceType(.function(.typed(parameters: [SequenceType(.anyItem)], result: SequenceType(.atomic("anyAtomicType"), .zeroOrMore))), .optional)],
            result: SequenceType(.anyItem, .zeroOrMore)),
        "fn:map-to-element#1": FunctionSignature(
            parameters: [SequenceType(.map(key: nil, value: nil), .optional)],
            result: SequenceType(.node(.element), .optional)),
        "fn:map-to-element#2": FunctionSignature(
            parameters: [SequenceType(.map(key: nil, value: nil), .optional),
                         SequenceType(.map(key: nil, value: nil), .optional)],
            result: SequenceType(.node(.element), .optional)),
        "fn:matches#2": FunctionSignature(
            parameters: [SequenceType(.atomic("string"), .optional),
                         SequenceType(.atomic("string"))],
            result: SequenceType(.atomic("boolean"))),
        "fn:matches#3": FunctionSignature(
            parameters: [SequenceType(.atomic("string"), .optional),
                         SequenceType(.atomic("string")),
                         SequenceType(.atomic("string"), .optional)],
            result: SequenceType(.atomic("boolean"))),
        "fn:matching-segments#2": FunctionSignature(
            parameters: [SequenceType(.atomic("string"), .optional),
                         SequenceType(.atomic("string"))],
            result: SequenceType(.namedRecord(QName(namespaceURI: "http://www.w3.org/2005/xpath-functions", localName: "matching-segment-record")), .zeroOrMore)),
        "fn:matching-segments#3": FunctionSignature(
            parameters: [SequenceType(.atomic("string"), .optional),
                         SequenceType(.atomic("string")),
                         SequenceType(.atomic("string"), .optional)],
            result: SequenceType(.namedRecord(QName(namespaceURI: "http://www.w3.org/2005/xpath-functions", localName: "matching-segment-record")), .zeroOrMore)),
        "fn:max#1": FunctionSignature(
            parameters: [SequenceType(.atomic("anyAtomicType"), .zeroOrMore)],
            result: SequenceType(.atomic("anyAtomicType"), .optional)),
        "fn:max#2": FunctionSignature(
            parameters: [SequenceType(.atomic("anyAtomicType"), .zeroOrMore),
                         SequenceType(.atomic("string"), .optional)],
            result: SequenceType(.atomic("anyAtomicType"), .optional)),
        "fn:message#1": FunctionSignature(
            parameters: [SequenceType(.anyItem, .zeroOrMore)],
            result: SequenceType(.emptySequence)),
        "fn:message#2": FunctionSignature(
            parameters: [SequenceType(.anyItem, .zeroOrMore),
                         SequenceType(.atomic("string"), .optional)],
            result: SequenceType(.emptySequence)),
        "fn:min#1": FunctionSignature(
            parameters: [SequenceType(.atomic("anyAtomicType"), .zeroOrMore)],
            result: SequenceType(.atomic("anyAtomicType"), .optional)),
        "fn:min#2": FunctionSignature(
            parameters: [SequenceType(.atomic("anyAtomicType"), .zeroOrMore),
                         SequenceType(.atomic("string"), .optional)],
            result: SequenceType(.atomic("anyAtomicType"), .optional)),
        "fn:minutes-from-dateTime#1": FunctionSignature(
            parameters: [SequenceType(.choice([.atomic("dateTime"), .atomic("date"), .atomic("time"), .atomic("gYear"), .atomic("gYearMonth"), .atomic("gMonth"), .atomic("gMonthDay"), .atomic("gDay")]), .optional)],
            result: SequenceType(.atomic("integer"), .optional)),
        "fn:minutes-from-duration#1": FunctionSignature(
            parameters: [SequenceType(.atomic("duration"), .optional)],
            result: SequenceType(.atomic("integer"), .optional)),
        "fn:minutes-from-time#1": FunctionSignature(
            parameters: [SequenceType(.atomic("time"), .optional)],
            result: SequenceType(.atomic("integer"), .optional)),
        "fn:month-from-date#1": FunctionSignature(
            parameters: [SequenceType(.atomic("date"), .optional)],
            result: SequenceType(.atomic("integer"), .optional)),
        "fn:month-from-dateTime#1": FunctionSignature(
            parameters: [SequenceType(.choice([.atomic("dateTime"), .atomic("date"), .atomic("time"), .atomic("gYear"), .atomic("gYearMonth"), .atomic("gMonth"), .atomic("gMonthDay"), .atomic("gDay")]), .optional)],
            result: SequenceType(.atomic("integer"), .optional)),
        "fn:months-from-duration#1": FunctionSignature(
            parameters: [SequenceType(.atomic("duration"), .optional)],
            result: SequenceType(.atomic("integer"), .optional)),
        "fn:name#0": FunctionSignature(
            parameters: [],
            result: SequenceType(.atomic("string"))),
        "fn:name#1": FunctionSignature(
            parameters: [SequenceType(.node(nil), .optional)],
            result: SequenceType(.atomic("string"))),
        "fn:namespace-uri#0": FunctionSignature(
            parameters: [],
            result: SequenceType(.atomic("anyURI"))),
        "fn:namespace-uri#1": FunctionSignature(
            parameters: [SequenceType(.node(nil), .optional)],
            result: SequenceType(.atomic("anyURI"))),
        "fn:namespace-uri-for-prefix#2": FunctionSignature(
            parameters: [SequenceType(.choice([.atomic("NCName"), .enumeration([""])]), .optional),
                         SequenceType(.node(.element))],
            result: SequenceType(.atomic("anyURI"), .optional)),
        "fn:namespace-uri-from-QName#1": FunctionSignature(
            parameters: [SequenceType(.atomic("QName"), .optional)],
            result: SequenceType(.atomic("anyURI"), .optional)),
        "fn:nilled#0": FunctionSignature(
            parameters: [],
            result: SequenceType(.atomic("boolean"), .optional)),
        "fn:nilled#1": FunctionSignature(
            parameters: [SequenceType(.node(nil), .optional)],
            result: SequenceType(.atomic("boolean"), .optional)),
        "fn:node-name#0": FunctionSignature(
            parameters: [],
            result: SequenceType(.atomic("QName"), .optional)),
        "fn:node-name#1": FunctionSignature(
            parameters: [SequenceType(.node(nil), .optional)],
            result: SequenceType(.atomic("QName"), .optional)),
        "fn:node-type-annotation#1": FunctionSignature(
            parameters: [SequenceType(.choice([.node(.element), .node(.attribute)]))],
            result: SequenceType(.namedRecord(QName(namespaceURI: "http://www.w3.org/2005/xpath-functions", localName: "schema-type-record")))),
        "fn:normalize-space#0": FunctionSignature(
            parameters: [],
            result: SequenceType(.atomic("string"))),
        "fn:normalize-space#1": FunctionSignature(
            parameters: [SequenceType(.atomic("anyAtomicType"), .optional)],
            result: SequenceType(.atomic("string"))),
        "fn:normalize-unicode#1": FunctionSignature(
            parameters: [SequenceType(.atomic("string"), .optional)],
            result: SequenceType(.atomic("string"))),
        "fn:normalize-unicode#2": FunctionSignature(
            parameters: [SequenceType(.atomic("string"), .optional),
                         SequenceType(.atomic("string"), .optional)],
            result: SequenceType(.atomic("string"))),
        "fn:not#1": FunctionSignature(
            parameters: [SequenceType(.anyItem, .zeroOrMore)],
            result: SequenceType(.atomic("boolean"))),
        "fn:number#0": FunctionSignature(
            parameters: [],
            result: SequenceType(.atomic("double"))),
        "fn:number#1": FunctionSignature(
            parameters: [SequenceType(.atomic("anyAtomicType"), .optional)],
            result: SequenceType(.atomic("double"))),
        "fn:one-or-more#1": FunctionSignature(
            parameters: [SequenceType(.anyItem, .zeroOrMore)],
            result: SequenceType(.anyItem, .oneOrMore)),
        "fn:op#1": FunctionSignature(
            parameters: [SequenceType(.atomic("string"))],
            result: SequenceType(.function(.typed(parameters: [SequenceType(.anyItem, .zeroOrMore), SequenceType(.anyItem, .zeroOrMore)], result: SequenceType(.anyItem, .zeroOrMore))))),
        "fn:outermost#1": FunctionSignature(
            parameters: [SequenceType(.gnode, .zeroOrMore)],
            result: SequenceType(.gnode, .zeroOrMore)),
        "fn:pad-string#2": FunctionSignature(
            parameters: [SequenceType(.atomic("anyAtomicType"), .optional),
                         SequenceType(.atomic("integer"))],
            result: SequenceType(.atomic("string"))),
        "fn:pad-string#3": FunctionSignature(
            parameters: [SequenceType(.atomic("anyAtomicType"), .optional),
                         SequenceType(.atomic("integer")),
                         SequenceType(.map(key: nil, value: nil), .optional)],
            result: SequenceType(.atomic("string"))),
        "fn:parse-QName#1": FunctionSignature(
            parameters: [SequenceType(.atomic("string"), .optional)],
            result: SequenceType(.atomic("QName"), .optional)),
        "fn:parse-csv#1": FunctionSignature(
            parameters: [SequenceType(.atomic("string"), .optional)],
            result: SequenceType(.namedRecord(QName(namespaceURI: "http://www.w3.org/2005/xpath-functions", localName: "parsed-csv-structure-record")), .optional)),
        "fn:parse-csv#2": FunctionSignature(
            parameters: [SequenceType(.atomic("string"), .optional),
                         SequenceType(.map(key: nil, value: nil), .optional)],
            result: SequenceType(.namedRecord(QName(namespaceURI: "http://www.w3.org/2005/xpath-functions", localName: "parsed-csv-structure-record")), .optional)),
        "fn:parse-html#1": FunctionSignature(
            parameters: [SequenceType(.choice([.atomic("string"), .atomic("hexBinary"), .atomic("base64Binary")]), .optional)],
            result: SequenceType(.node(.document), .optional)),
        "fn:parse-html#2": FunctionSignature(
            parameters: [SequenceType(.choice([.atomic("string"), .atomic("hexBinary"), .atomic("base64Binary")]), .optional),
                         SequenceType(.map(key: nil, value: nil), .optional)],
            result: SequenceType(.node(.document), .optional)),
        "fn:parse-ietf-date#1": FunctionSignature(
            parameters: [SequenceType(.atomic("string"), .optional)],
            result: SequenceType(.atomic("dateTime"), .optional)),
        "fn:parse-integer#1": FunctionSignature(
            parameters: [SequenceType(.atomic("string"), .optional)],
            result: SequenceType(.atomic("integer"), .optional)),
        "fn:parse-integer#2": FunctionSignature(
            parameters: [SequenceType(.atomic("string"), .optional),
                         SequenceType(.atomic("integer"), .optional)],
            result: SequenceType(.atomic("integer"), .optional)),
        "fn:parse-json#1": FunctionSignature(
            parameters: [SequenceType(.atomic("string"), .optional)],
            result: SequenceType(.anyItem, .optional)),
        "fn:parse-json#2": FunctionSignature(
            parameters: [SequenceType(.atomic("string"), .optional),
                         SequenceType(.map(key: nil, value: nil), .optional)],
            result: SequenceType(.anyItem, .optional)),
        "fn:parse-uri#1": FunctionSignature(
            parameters: [SequenceType(.atomic("string"), .optional)],
            result: SequenceType(.namedRecord(QName(namespaceURI: "http://www.w3.org/2005/xpath-functions", localName: "uri-structure-record")), .optional)),
        "fn:parse-uri#2": FunctionSignature(
            parameters: [SequenceType(.atomic("string"), .optional),
                         SequenceType(.map(key: nil, value: nil), .optional)],
            result: SequenceType(.namedRecord(QName(namespaceURI: "http://www.w3.org/2005/xpath-functions", localName: "uri-structure-record")), .optional)),
        "fn:parse-xml#1": FunctionSignature(
            parameters: [SequenceType(.choice([.atomic("string"), .atomic("hexBinary"), .atomic("base64Binary")]), .optional)],
            result: SequenceType(.node(.document), .optional)),
        "fn:parse-xml#2": FunctionSignature(
            parameters: [SequenceType(.choice([.atomic("string"), .atomic("hexBinary"), .atomic("base64Binary")]), .optional),
                         SequenceType(.map(key: nil, value: nil), .optional)],
            result: SequenceType(.node(.document), .optional)),
        "fn:parse-xml-fragment#1": FunctionSignature(
            parameters: [SequenceType(.choice([.atomic("string"), .atomic("hexBinary"), .atomic("base64Binary")]), .optional)],
            result: SequenceType(.node(.document), .optional)),
        "fn:parse-xml-fragment#2": FunctionSignature(
            parameters: [SequenceType(.choice([.atomic("string"), .atomic("hexBinary"), .atomic("base64Binary")]), .optional),
                         SequenceType(.map(key: nil, value: nil), .optional)],
            result: SequenceType(.node(.document), .optional)),
        "fn:partial-apply#2": FunctionSignature(
            parameters: [SequenceType(.function(.wildcard)),
                         SequenceType(.map(key: "integer", value: SequenceType(.anyItem, .zeroOrMore)))],
            result: SequenceType(.function(.wildcard))),
        "fn:partition#2": FunctionSignature(
            parameters: [SequenceType(.anyItem, .zeroOrMore),
                         SequenceType(.function(.typed(parameters: [SequenceType(.anyItem, .zeroOrMore), SequenceType(.anyItem), SequenceType(.atomic("integer"))], result: SequenceType(.atomic("boolean"), .optional))))],
            result: SequenceType(.array(SequenceType(.anyItem, .zeroOrMore)), .zeroOrMore)),
        "fn:parts-of-dateTime#1": FunctionSignature(
            parameters: [SequenceType(.choice([.atomic("dateTime"), .atomic("date"), .atomic("time"), .atomic("gYear"), .atomic("gYearMonth"), .atomic("gMonth"), .atomic("gMonthDay"), .atomic("gDay")]), .optional)],
            result: SequenceType(.namedRecord(QName(namespaceURI: "http://www.w3.org/2005/xpath-functions", localName: "dateTime-record")), .optional)),
        "fn:path#0": FunctionSignature(
            parameters: [],
            result: SequenceType(.atomic("string"), .optional)),
        "fn:path#1": FunctionSignature(
            parameters: [SequenceType(.gnode, .optional)],
            result: SequenceType(.atomic("string"), .optional)),
        "fn:path#2": FunctionSignature(
            parameters: [SequenceType(.gnode, .optional),
                         SequenceType(.map(key: nil, value: nil), .optional)],
            result: SequenceType(.atomic("string"), .optional)),
        "fn:position#0": FunctionSignature(
            parameters: [],
            result: SequenceType(.atomic("integer"))),
        "fn:prefix-from-QName#1": FunctionSignature(
            parameters: [SequenceType(.atomic("QName"), .optional)],
            result: SequenceType(.atomic("NCName"), .optional)),
        "fn:random-number-generator#0": FunctionSignature(
            parameters: [],
            result: SequenceType(.namedRecord(QName(namespaceURI: "http://www.w3.org/2005/xpath-functions", localName: "random-number-generator-record")))),
        "fn:random-number-generator#1": FunctionSignature(
            parameters: [SequenceType(.atomic("anyAtomicType"), .optional)],
            result: SequenceType(.namedRecord(QName(namespaceURI: "http://www.w3.org/2005/xpath-functions", localName: "random-number-generator-record")))),
        "fn:regex#1": FunctionSignature(
            parameters: [SequenceType(.atomic("string"))],
            result: SequenceType(.namedRecord(QName(namespaceURI: "http://www.w3.org/2005/xpath-functions", localName: "compiled-regex-record")))),
        "fn:regex#2": FunctionSignature(
            parameters: [SequenceType(.atomic("string")),
                         SequenceType(.atomic("string"), .optional)],
            result: SequenceType(.namedRecord(QName(namespaceURI: "http://www.w3.org/2005/xpath-functions", localName: "compiled-regex-record")))),
        "fn:remove#2": FunctionSignature(
            parameters: [SequenceType(.anyItem, .zeroOrMore),
                         SequenceType(.atomic("integer"), .zeroOrMore)],
            result: SequenceType(.anyItem, .zeroOrMore)),
        "fn:replace#2": FunctionSignature(
            parameters: [SequenceType(.atomic("string"), .optional),
                         SequenceType(.atomic("string"))],
            result: SequenceType(.atomic("string"))),
        "fn:replace#3": FunctionSignature(
            parameters: [SequenceType(.atomic("string"), .optional),
                         SequenceType(.atomic("string")),
                         SequenceType(.choice([.atomic("string"), .function(.typed(parameters: [SequenceType(.atomic("untypedAtomic")), SequenceType(.mapKeyed(key: .choice([.atomic("integer"), .atomic("string")]), value: SequenceType(.atomic("untypedAtomic"))))], result: SequenceType(.anyItem, .optional)))]), .optional)],
            result: SequenceType(.atomic("string"))),
        "fn:replace#4": FunctionSignature(
            parameters: [SequenceType(.atomic("string"), .optional),
                         SequenceType(.atomic("string")),
                         SequenceType(.choice([.atomic("string"), .function(.typed(parameters: [SequenceType(.atomic("untypedAtomic")), SequenceType(.mapKeyed(key: .choice([.atomic("integer"), .atomic("string")]), value: SequenceType(.atomic("untypedAtomic"))))], result: SequenceType(.anyItem, .optional)))]), .optional),
                         SequenceType(.atomic("string"), .optional)],
            result: SequenceType(.atomic("string"))),
        "fn:replicate#2": FunctionSignature(
            parameters: [SequenceType(.anyItem, .zeroOrMore),
                         SequenceType(.atomic("nonNegativeInteger"))],
            result: SequenceType(.anyItem, .zeroOrMore)),
        "fn:resolve-QName#2": FunctionSignature(
            parameters: [SequenceType(.atomic("string"), .optional),
                         SequenceType(.node(.element))],
            result: SequenceType(.atomic("QName"), .optional)),
        "fn:resolve-uri#1": FunctionSignature(
            parameters: [SequenceType(.atomic("string"), .optional)],
            result: SequenceType(.atomic("anyURI"), .optional)),
        "fn:resolve-uri#2": FunctionSignature(
            parameters: [SequenceType(.atomic("string"), .optional),
                         SequenceType(.atomic("string"), .optional)],
            result: SequenceType(.atomic("anyURI"), .optional)),
        "fn:reverse#1": FunctionSignature(
            parameters: [SequenceType(.anyItem, .zeroOrMore)],
            result: SequenceType(.anyItem, .zeroOrMore)),
        "fn:root#0": FunctionSignature(
            parameters: [],
            result: SequenceType(.gnode, .optional)),
        "fn:root#1": FunctionSignature(
            parameters: [SequenceType(.gnode, .optional)],
            result: SequenceType(.gnode, .optional)),
        "fn:round#1": FunctionSignature(
            parameters: [SequenceType(.atomic("numeric"), .optional)],
            result: SequenceType(.atomic("numeric"), .optional)),
        "fn:round#2": FunctionSignature(
            parameters: [SequenceType(.atomic("numeric"), .optional),
                         SequenceType(.atomic("integer"), .optional)],
            result: SequenceType(.atomic("numeric"), .optional)),
        "fn:round#3": FunctionSignature(
            parameters: [SequenceType(.atomic("numeric"), .optional),
                         SequenceType(.atomic("integer"), .optional),
                         SequenceType(.enumeration(["floor", "ceiling", "toward-zero", "away-from-zero", "half-to-floor", "half-to-ceiling", "half-toward-zero", "half-away-from-zero", "half-to-even"]), .optional)],
            result: SequenceType(.atomic("numeric"), .optional)),
        "fn:round-half-to-even#1": FunctionSignature(
            parameters: [SequenceType(.atomic("numeric"), .optional)],
            result: SequenceType(.atomic("numeric"), .optional)),
        "fn:round-half-to-even#2": FunctionSignature(
            parameters: [SequenceType(.atomic("numeric"), .optional),
                         SequenceType(.atomic("integer"), .optional)],
            result: SequenceType(.atomic("numeric"), .optional)),
        "fn:scan#3": FunctionSignature(
            parameters: [SequenceType(.anyItem, .zeroOrMore),
                         SequenceType(.anyItem, .zeroOrMore),
                         SequenceType(.function(.typed(parameters: [SequenceType(.anyItem, .zeroOrMore), SequenceType(.anyItem), SequenceType(.atomic("integer"))], result: SequenceType(.anyItem, .zeroOrMore))))],
            result: SequenceType(.array(SequenceType(.anyItem, .zeroOrMore)), .zeroOrMore)),
        "fn:schema-type#1": FunctionSignature(
            parameters: [SequenceType(.atomic("QName"))],
            result: SequenceType(.namedRecord(QName(namespaceURI: "http://www.w3.org/2005/xpath-functions", localName: "schema-type-record")), .optional)),
        "fn:seconds#1": FunctionSignature(
            parameters: [SequenceType(.atomic("decimal"), .optional)],
            result: SequenceType(.atomic("dayTimeDuration"), .optional)),
        "fn:seconds-from-dateTime#1": FunctionSignature(
            parameters: [SequenceType(.choice([.atomic("dateTime"), .atomic("date"), .atomic("time"), .atomic("gYear"), .atomic("gYearMonth"), .atomic("gMonth"), .atomic("gMonthDay"), .atomic("gDay")]), .optional)],
            result: SequenceType(.atomic("decimal"), .optional)),
        "fn:seconds-from-duration#1": FunctionSignature(
            parameters: [SequenceType(.atomic("duration"), .optional)],
            result: SequenceType(.atomic("decimal"), .optional)),
        "fn:seconds-from-time#1": FunctionSignature(
            parameters: [SequenceType(.atomic("time"), .optional)],
            result: SequenceType(.atomic("decimal"), .optional)),
        "fn:serialize#1": FunctionSignature(
            parameters: [SequenceType(.anyItem, .zeroOrMore)],
            result: SequenceType(.atomic("string"))),
        "fn:serialize#2": FunctionSignature(
            parameters: [SequenceType(.anyItem, .zeroOrMore),
                         SequenceType(.choice([.namedNode(.element, QName(namespaceURI: "http://www.w3.org/2010/xslt-xquery-serialization", localName: "serialization-parameters")), .map(key: nil, value: nil)]), .optional)],
            result: SequenceType(.atomic("string"))),
        "fn:siblings#0": FunctionSignature(
            parameters: [],
            result: SequenceType(.gnode, .zeroOrMore)),
        "fn:siblings#1": FunctionSignature(
            parameters: [SequenceType(.gnode, .optional)],
            result: SequenceType(.gnode, .zeroOrMore)),
        "fn:slice#1": FunctionSignature(
            parameters: [SequenceType(.anyItem, .zeroOrMore)],
            result: SequenceType(.anyItem, .zeroOrMore)),
        "fn:slice#2": FunctionSignature(
            parameters: [SequenceType(.anyItem, .zeroOrMore),
                         SequenceType(.atomic("integer"), .optional)],
            result: SequenceType(.anyItem, .zeroOrMore)),
        "fn:slice#3": FunctionSignature(
            parameters: [SequenceType(.anyItem, .zeroOrMore),
                         SequenceType(.atomic("integer"), .optional),
                         SequenceType(.atomic("integer"), .optional)],
            result: SequenceType(.anyItem, .zeroOrMore)),
        "fn:slice#4": FunctionSignature(
            parameters: [SequenceType(.anyItem, .zeroOrMore),
                         SequenceType(.atomic("integer"), .optional),
                         SequenceType(.atomic("integer"), .optional),
                         SequenceType(.atomic("integer"), .optional)],
            result: SequenceType(.anyItem, .zeroOrMore)),
        "fn:some#1": FunctionSignature(
            parameters: [SequenceType(.anyItem, .zeroOrMore)],
            result: SequenceType(.atomic("boolean"))),
        "fn:some#2": FunctionSignature(
            parameters: [SequenceType(.anyItem, .zeroOrMore),
                         SequenceType(.function(.typed(parameters: [SequenceType(.anyItem), SequenceType(.atomic("integer"))], result: SequenceType(.atomic("boolean"), .optional))), .optional)],
            result: SequenceType(.atomic("boolean"))),
        "fn:sort#1": FunctionSignature(
            parameters: [SequenceType(.anyItem, .zeroOrMore)],
            result: SequenceType(.anyItem, .zeroOrMore)),
        "fn:sort#2": FunctionSignature(
            parameters: [SequenceType(.anyItem, .zeroOrMore),
                         SequenceType(.atomic("string"), .optional)],
            result: SequenceType(.anyItem, .zeroOrMore)),
        "fn:sort#3": FunctionSignature(
            parameters: [SequenceType(.anyItem, .zeroOrMore),
                         SequenceType(.atomic("string"), .optional),
                         SequenceType(.function(.typed(parameters: [SequenceType(.anyItem)], result: SequenceType(.atomic("anyAtomicType"), .zeroOrMore))), .optional)],
            result: SequenceType(.anyItem, .zeroOrMore)),
        "fn:sort-by#2": FunctionSignature(
            parameters: [SequenceType(.anyItem, .zeroOrMore),
                         SequenceType(.namedRecord(QName(namespaceURI: "http://www.w3.org/2005/xpath-functions", localName: "sort-key-record")), .zeroOrMore)],
            result: SequenceType(.anyItem, .zeroOrMore)),
        "fn:sort-with#2": FunctionSignature(
            parameters: [SequenceType(.anyItem, .zeroOrMore),
                         SequenceType(.function(.typed(parameters: [SequenceType(.anyItem), SequenceType(.anyItem)], result: SequenceType(.atomic("integer")))), .oneOrMore)],
            result: SequenceType(.anyItem, .zeroOrMore)),
        "fn:starts-with#2": FunctionSignature(
            parameters: [SequenceType(.atomic("string"), .optional),
                         SequenceType(.atomic("string"), .optional)],
            result: SequenceType(.atomic("boolean"))),
        "fn:starts-with#3": FunctionSignature(
            parameters: [SequenceType(.atomic("string"), .optional),
                         SequenceType(.atomic("string"), .optional),
                         SequenceType(.atomic("string"), .optional)],
            result: SequenceType(.atomic("boolean"))),
        "fn:starts-with-subsequence#2": FunctionSignature(
            parameters: [SequenceType(.anyItem, .zeroOrMore),
                         SequenceType(.anyItem, .zeroOrMore)],
            result: SequenceType(.atomic("boolean"))),
        "fn:starts-with-subsequence#3": FunctionSignature(
            parameters: [SequenceType(.anyItem, .zeroOrMore),
                         SequenceType(.anyItem, .zeroOrMore),
                         SequenceType(.function(.typed(parameters: [SequenceType(.anyItem), SequenceType(.anyItem)], result: SequenceType(.atomic("boolean"), .optional))), .optional)],
            result: SequenceType(.atomic("boolean"))),
        "fn:static-base-uri#0": FunctionSignature(
            parameters: [],
            result: SequenceType(.atomic("anyURI"), .optional)),
        "fn:string#0": FunctionSignature(
            parameters: [],
            result: SequenceType(.atomic("string"))),
        "fn:string#1": FunctionSignature(
            parameters: [SequenceType(.anyItem, .optional)],
            result: SequenceType(.atomic("string"))),
        "fn:string-join#1": FunctionSignature(
            parameters: [SequenceType(.atomic("anyAtomicType"), .zeroOrMore)],
            result: SequenceType(.atomic("string"))),
        "fn:string-join#2": FunctionSignature(
            parameters: [SequenceType(.atomic("anyAtomicType"), .zeroOrMore),
                         SequenceType(.atomic("string"), .optional)],
            result: SequenceType(.atomic("string"))),
        "fn:string-length#0": FunctionSignature(
            parameters: [],
            result: SequenceType(.atomic("integer"))),
        "fn:string-length#1": FunctionSignature(
            parameters: [SequenceType(.atomic("anyAtomicType"), .optional)],
            result: SequenceType(.atomic("integer"))),
        "fn:string-to-codepoints#1": FunctionSignature(
            parameters: [SequenceType(.atomic("string"), .optional)],
            result: SequenceType(.atomic("integer"), .zeroOrMore)),
        "fn:subsequence#2": FunctionSignature(
            parameters: [SequenceType(.anyItem, .zeroOrMore),
                         SequenceType(.atomic("numeric"))],
            result: SequenceType(.anyItem, .zeroOrMore)),
        "fn:subsequence#3": FunctionSignature(
            parameters: [SequenceType(.anyItem, .zeroOrMore),
                         SequenceType(.atomic("numeric")),
                         SequenceType(.atomic("numeric"), .optional)],
            result: SequenceType(.anyItem, .zeroOrMore)),
        "fn:substring#2": FunctionSignature(
            parameters: [SequenceType(.atomic("string"), .optional),
                         SequenceType(.atomic("numeric"))],
            result: SequenceType(.atomic("string"))),
        "fn:substring#3": FunctionSignature(
            parameters: [SequenceType(.atomic("string"), .optional),
                         SequenceType(.atomic("numeric")),
                         SequenceType(.atomic("numeric"), .optional)],
            result: SequenceType(.atomic("string"))),
        "fn:substring-after#2": FunctionSignature(
            parameters: [SequenceType(.atomic("string"), .optional),
                         SequenceType(.atomic("string"), .optional)],
            result: SequenceType(.atomic("string"))),
        "fn:substring-after#3": FunctionSignature(
            parameters: [SequenceType(.atomic("string"), .optional),
                         SequenceType(.atomic("string"), .optional),
                         SequenceType(.atomic("string"), .optional)],
            result: SequenceType(.atomic("string"))),
        "fn:substring-after-last#2": FunctionSignature(
            parameters: [SequenceType(.atomic("string"), .optional),
                         SequenceType(.atomic("string"), .optional)],
            result: SequenceType(.atomic("string"))),
        "fn:substring-after-last#3": FunctionSignature(
            parameters: [SequenceType(.atomic("string"), .optional),
                         SequenceType(.atomic("string"), .optional),
                         SequenceType(.atomic("string"), .optional)],
            result: SequenceType(.atomic("string"))),
        "fn:substring-before#2": FunctionSignature(
            parameters: [SequenceType(.atomic("string"), .optional),
                         SequenceType(.atomic("string"), .optional)],
            result: SequenceType(.atomic("string"))),
        "fn:substring-before#3": FunctionSignature(
            parameters: [SequenceType(.atomic("string"), .optional),
                         SequenceType(.atomic("string"), .optional),
                         SequenceType(.atomic("string"), .optional)],
            result: SequenceType(.atomic("string"))),
        "fn:substring-before-last#2": FunctionSignature(
            parameters: [SequenceType(.atomic("string"), .optional),
                         SequenceType(.atomic("string"), .optional)],
            result: SequenceType(.atomic("string"))),
        "fn:substring-before-last#3": FunctionSignature(
            parameters: [SequenceType(.atomic("string"), .optional),
                         SequenceType(.atomic("string"), .optional),
                         SequenceType(.atomic("string"), .optional)],
            result: SequenceType(.atomic("string"))),
        "fn:sum#1": FunctionSignature(
            parameters: [SequenceType(.atomic("anyAtomicType"), .zeroOrMore)],
            result: SequenceType(.atomic("anyAtomicType"), .optional)),
        "fn:sum#2": FunctionSignature(
            parameters: [SequenceType(.atomic("anyAtomicType"), .zeroOrMore),
                         SequenceType(.atomic("anyAtomicType"), .optional)],
            result: SequenceType(.atomic("anyAtomicType"), .optional)),
        "fn:system-properties#0": FunctionSignature(
            parameters: [],
            result: SequenceType(.map(key: "QName", value: SequenceType(.atomic("anyAtomicType"))))),
        "fn:tail#1": FunctionSignature(
            parameters: [SequenceType(.anyItem, .zeroOrMore)],
            result: SequenceType(.anyItem, .zeroOrMore)),
        "fn:take-while#2": FunctionSignature(
            parameters: [SequenceType(.anyItem, .zeroOrMore),
                         SequenceType(.function(.typed(parameters: [SequenceType(.anyItem), SequenceType(.atomic("integer"))], result: SequenceType(.atomic("boolean"), .optional))))],
            result: SequenceType(.anyItem, .zeroOrMore)),
        "fn:timezone-from-date#1": FunctionSignature(
            parameters: [SequenceType(.atomic("date"), .optional)],
            result: SequenceType(.atomic("dayTimeDuration"), .optional)),
        "fn:timezone-from-dateTime#1": FunctionSignature(
            parameters: [SequenceType(.choice([.atomic("dateTime"), .atomic("date"), .atomic("time"), .atomic("gYear"), .atomic("gYearMonth"), .atomic("gMonth"), .atomic("gMonthDay"), .atomic("gDay")]), .optional)],
            result: SequenceType(.atomic("dayTimeDuration"), .optional)),
        "fn:timezone-from-time#1": FunctionSignature(
            parameters: [SequenceType(.atomic("time"), .optional)],
            result: SequenceType(.atomic("dayTimeDuration"), .optional)),
        "fn:tokenize#1": FunctionSignature(
            parameters: [SequenceType(.atomic("string"), .optional)],
            result: SequenceType(.atomic("string"), .zeroOrMore)),
        "fn:tokenize#2": FunctionSignature(
            parameters: [SequenceType(.atomic("string"), .optional),
                         SequenceType(.atomic("string"), .optional)],
            result: SequenceType(.atomic("string"), .zeroOrMore)),
        "fn:tokenize#3": FunctionSignature(
            parameters: [SequenceType(.atomic("string"), .optional),
                         SequenceType(.atomic("string"), .optional),
                         SequenceType(.atomic("string"), .optional)],
            result: SequenceType(.atomic("string"), .zeroOrMore)),
        "fn:trace#1": FunctionSignature(
            parameters: [SequenceType(.anyItem, .zeroOrMore)],
            result: SequenceType(.anyItem, .zeroOrMore)),
        "fn:trace#2": FunctionSignature(
            parameters: [SequenceType(.anyItem, .zeroOrMore),
                         SequenceType(.atomic("string"), .optional)],
            result: SequenceType(.anyItem, .zeroOrMore)),
        "fn:transform#1": FunctionSignature(
            parameters: [SequenceType(.map(key: nil, value: nil))],
            result: SequenceType(.map(key: nil, value: nil))),
        "fn:transitive-closure#2": FunctionSignature(
            parameters: [SequenceType(.gnode, .optional),
                         SequenceType(.function(.typed(parameters: [SequenceType(.gnode)], result: SequenceType(.gnode, .zeroOrMore))))],
            result: SequenceType(.gnode, .zeroOrMore)),
        "fn:translate#3": FunctionSignature(
            parameters: [SequenceType(.atomic("string"), .optional),
                         SequenceType(.atomic("string")),
                         SequenceType(.atomic("string"))],
            result: SequenceType(.atomic("string"))),
        "fn:trim-space#0": FunctionSignature(
            parameters: [],
            result: SequenceType(.atomic("string"))),
        "fn:trim-space#1": FunctionSignature(
            parameters: [SequenceType(.atomic("anyAtomicType"), .optional)],
            result: SequenceType(.atomic("string"))),
        "fn:trim-space#2": FunctionSignature(
            parameters: [SequenceType(.atomic("anyAtomicType"), .optional),
                         SequenceType(.map(key: nil, value: nil), .optional)],
            result: SequenceType(.atomic("string"))),
        "fn:true#0": FunctionSignature(
            parameters: [],
            result: SequenceType(.atomic("boolean"))),
        "fn:trunk#1": FunctionSignature(
            parameters: [SequenceType(.anyItem, .zeroOrMore)],
            result: SequenceType(.anyItem, .zeroOrMore)),
        "fn:type-of#1": FunctionSignature(
            parameters: [SequenceType(.anyItem, .zeroOrMore)],
            result: SequenceType(.atomic("string"))),
        "fn:unix-dateTime#0": FunctionSignature(
            parameters: [],
            result: SequenceType(.atomic("dateTimeStamp"))),
        "fn:unix-dateTime#1": FunctionSignature(
            parameters: [SequenceType(.atomic("integer"), .optional)],
            result: SequenceType(.atomic("dateTimeStamp"))),
        "fn:unordered#1": FunctionSignature(
            parameters: [SequenceType(.anyItem, .zeroOrMore)],
            result: SequenceType(.anyItem, .zeroOrMore)),
        "fn:unparsed-binary#1": FunctionSignature(
            parameters: [SequenceType(.atomic("string"), .optional)],
            result: SequenceType(.atomic("base64Binary"), .optional)),
        "fn:unparsed-text#1": FunctionSignature(
            parameters: [SequenceType(.atomic("string"), .optional)],
            result: SequenceType(.atomic("string"), .optional)),
        "fn:unparsed-text#2": FunctionSignature(
            parameters: [SequenceType(.atomic("string"), .optional),
                         SequenceType(.choice([.atomic("string"), .map(key: nil, value: nil)]), .optional)],
            result: SequenceType(.atomic("string"), .optional)),
        "fn:unparsed-text-available#1": FunctionSignature(
            parameters: [SequenceType(.atomic("string"), .optional)],
            result: SequenceType(.atomic("boolean"))),
        "fn:unparsed-text-available#2": FunctionSignature(
            parameters: [SequenceType(.atomic("string"), .optional),
                         SequenceType(.choice([.atomic("string"), .map(key: nil, value: nil)]), .optional)],
            result: SequenceType(.atomic("boolean"))),
        "fn:unparsed-text-lines#1": FunctionSignature(
            parameters: [SequenceType(.atomic("string"), .optional)],
            result: SequenceType(.atomic("string"), .zeroOrMore)),
        "fn:unparsed-text-lines#2": FunctionSignature(
            parameters: [SequenceType(.atomic("string"), .optional),
                         SequenceType(.choice([.atomic("string"), .map(key: nil, value: nil)]), .optional)],
            result: SequenceType(.atomic("string"), .zeroOrMore)),
        "fn:update#2": FunctionSignature(
            parameters: [SequenceType(.choice([.gnode, .map(key: nil, value: nil), .array(nil)])),
                         SequenceType(.function(.typed(parameters: [SequenceType(.gnode)], result: SequenceType(.gnode, .zeroOrMore))))],
            result: SequenceType(.choice([.gnode, .map(key: nil, value: nil), .array(nil)]))),
        "fn:update#3": FunctionSignature(
            parameters: [SequenceType(.choice([.gnode, .map(key: nil, value: nil), .array(nil)])),
                         SequenceType(.function(.typed(parameters: [SequenceType(.gnode)], result: SequenceType(.gnode, .zeroOrMore)))),
                         SequenceType(.mapKeyed(key: .enumeration(["value", "rename", "replace", "before", "after"]), value: SequenceType(.anyItem, .zeroOrMore)))],
            result: SequenceType(.choice([.gnode, .map(key: nil, value: nil), .array(nil)]))),
        "fn:upper-case#1": FunctionSignature(
            parameters: [SequenceType(.atomic("string"), .optional)],
            result: SequenceType(.atomic("string"))),
        "fn:uri-collection#0": FunctionSignature(
            parameters: [],
            result: SequenceType(.atomic("anyURI"), .zeroOrMore)),
        "fn:uri-collection#1": FunctionSignature(
            parameters: [SequenceType(.atomic("anyURI"), .optional)],
            result: SequenceType(.atomic("anyURI"), .zeroOrMore)),
        "fn:uri-collection#2": FunctionSignature(
            parameters: [SequenceType(.atomic("anyURI"), .optional),
                         SequenceType(.map(key: nil, value: nil), .optional)],
            result: SequenceType(.atomic("anyURI"), .zeroOrMore)),
        "fn:void#0": FunctionSignature(
            parameters: [],
            result: SequenceType(.emptySequence)),
        "fn:void#1": FunctionSignature(
            parameters: [SequenceType(.anyItem, .zeroOrMore)],
            result: SequenceType(.emptySequence)),
        "fn:while-do#3": FunctionSignature(
            parameters: [SequenceType(.anyItem, .zeroOrMore),
                         SequenceType(.function(.typed(parameters: [SequenceType(.anyItem, .zeroOrMore), SequenceType(.atomic("integer"))], result: SequenceType(.atomic("boolean"), .optional)))),
                         SequenceType(.function(.typed(parameters: [SequenceType(.anyItem, .zeroOrMore), SequenceType(.atomic("integer"))], result: SequenceType(.anyItem, .zeroOrMore))))],
            result: SequenceType(.anyItem, .zeroOrMore)),
        "fn:xml-to-json#1": FunctionSignature(
            parameters: [SequenceType(.node(nil), .optional)],
            result: SequenceType(.atomic("string"), .optional)),
        "fn:xml-to-json#2": FunctionSignature(
            parameters: [SequenceType(.node(nil), .optional),
                         SequenceType(.map(key: nil, value: nil), .optional)],
            result: SequenceType(.atomic("string"), .optional)),
        "fn:xsd-validator#0": FunctionSignature(
            parameters: [],
            result: SequenceType(.function(.typed(parameters: [SequenceType(.choice([.node(.document), .node(.element), .node(.attribute)]), .optional)], result: SequenceType(.namedRecord(QName(namespaceURI: "http://www.w3.org/2005/xpath-functions", localName: "validation-result-record")), .optional))))),
        "fn:xsd-validator#1": FunctionSignature(
            parameters: [SequenceType(.map(key: nil, value: nil), .optional)],
            result: SequenceType(.function(.typed(parameters: [SequenceType(.choice([.node(.document), .node(.element), .node(.attribute)]), .optional)], result: SequenceType(.namedRecord(QName(namespaceURI: "http://www.w3.org/2005/xpath-functions", localName: "validation-result-record")), .optional))))),
        "fn:year-from-date#1": FunctionSignature(
            parameters: [SequenceType(.atomic("date"), .optional)],
            result: SequenceType(.atomic("integer"), .optional)),
        "fn:year-from-dateTime#1": FunctionSignature(
            parameters: [SequenceType(.choice([.atomic("dateTime"), .atomic("date"), .atomic("time"), .atomic("gYear"), .atomic("gYearMonth"), .atomic("gMonth"), .atomic("gMonthDay"), .atomic("gDay")]), .optional)],
            result: SequenceType(.atomic("integer"), .optional)),
        "fn:years-from-duration#1": FunctionSignature(
            parameters: [SequenceType(.atomic("duration"), .optional)],
            result: SequenceType(.atomic("integer"), .optional)),
        "fn:zero-or-one#1": FunctionSignature(
            parameters: [SequenceType(.anyItem, .zeroOrMore)],
            result: SequenceType(.anyItem, .optional)),
        "map:build#1": FunctionSignature(
            parameters: [SequenceType(.anyItem, .zeroOrMore)],
            result: SequenceType(.map(key: nil, value: nil))),
        "map:build#2": FunctionSignature(
            parameters: [SequenceType(.anyItem, .zeroOrMore),
                         SequenceType(.function(.typed(parameters: [SequenceType(.anyItem), SequenceType(.atomic("integer"))], result: SequenceType(.atomic("anyAtomicType"), .zeroOrMore))), .optional)],
            result: SequenceType(.map(key: nil, value: nil))),
        "map:build#3": FunctionSignature(
            parameters: [SequenceType(.anyItem, .zeroOrMore),
                         SequenceType(.function(.typed(parameters: [SequenceType(.anyItem), SequenceType(.atomic("integer"))], result: SequenceType(.atomic("anyAtomicType"), .zeroOrMore))), .optional),
                         SequenceType(.function(.typed(parameters: [SequenceType(.anyItem), SequenceType(.atomic("integer"))], result: SequenceType(.anyItem, .zeroOrMore))), .optional)],
            result: SequenceType(.map(key: nil, value: nil))),
        "map:build#4": FunctionSignature(
            parameters: [SequenceType(.anyItem, .zeroOrMore),
                         SequenceType(.function(.typed(parameters: [SequenceType(.anyItem), SequenceType(.atomic("integer"))], result: SequenceType(.atomic("anyAtomicType"), .zeroOrMore))), .optional),
                         SequenceType(.function(.typed(parameters: [SequenceType(.anyItem), SequenceType(.atomic("integer"))], result: SequenceType(.anyItem, .zeroOrMore))), .optional),
                         SequenceType(.map(key: nil, value: nil), .optional)],
            result: SequenceType(.map(key: nil, value: nil))),
        "map:contains#2": FunctionSignature(
            parameters: [SequenceType(.map(key: nil, value: nil)),
                         SequenceType(.atomic("anyAtomicType"))],
            result: SequenceType(.atomic("boolean"))),
        "map:empty#1": FunctionSignature(
            parameters: [SequenceType(.map(key: nil, value: nil))],
            result: SequenceType(.atomic("boolean"))),
        "map:entries#1": FunctionSignature(
            parameters: [SequenceType(.map(key: nil, value: nil))],
            result: SequenceType(.map(key: nil, value: nil), .zeroOrMore)),
        "map:entry#2": FunctionSignature(
            parameters: [SequenceType(.atomic("anyAtomicType")),
                         SequenceType(.anyItem, .zeroOrMore)],
            result: SequenceType(.map(key: nil, value: nil))),
        "map:filter#2": FunctionSignature(
            parameters: [SequenceType(.map(key: nil, value: nil)),
                         SequenceType(.function(.typed(parameters: [SequenceType(.atomic("anyAtomicType")), SequenceType(.anyItem, .zeroOrMore), SequenceType(.atomic("integer"))], result: SequenceType(.atomic("boolean"), .optional))))],
            result: SequenceType(.map(key: nil, value: nil))),
        "map:find#2": FunctionSignature(
            parameters: [SequenceType(.anyItem, .zeroOrMore),
                         SequenceType(.atomic("anyAtomicType"))],
            result: SequenceType(.array(nil))),
        "map:for-each#2": FunctionSignature(
            parameters: [SequenceType(.map(key: nil, value: nil)),
                         SequenceType(.function(.typed(parameters: [SequenceType(.atomic("anyAtomicType")), SequenceType(.anyItem, .zeroOrMore), SequenceType(.atomic("integer"))], result: SequenceType(.anyItem, .zeroOrMore))))],
            result: SequenceType(.anyItem, .zeroOrMore)),
        "map:get#2": FunctionSignature(
            parameters: [SequenceType(.map(key: nil, value: nil)),
                         SequenceType(.atomic("anyAtomicType"))],
            result: SequenceType(.anyItem, .zeroOrMore)),
        "map:get#3": FunctionSignature(
            parameters: [SequenceType(.map(key: nil, value: nil)),
                         SequenceType(.atomic("anyAtomicType")),
                         SequenceType(.anyItem, .zeroOrMore)],
            result: SequenceType(.anyItem, .zeroOrMore)),
        "map:items#1": FunctionSignature(
            parameters: [SequenceType(.map(key: nil, value: nil))],
            result: SequenceType(.anyItem, .zeroOrMore)),
        "map:keys#1": FunctionSignature(
            parameters: [SequenceType(.map(key: nil, value: nil))],
            result: SequenceType(.atomic("anyAtomicType"), .zeroOrMore)),
        "map:merge#1": FunctionSignature(
            parameters: [SequenceType(.map(key: nil, value: nil), .zeroOrMore)],
            result: SequenceType(.map(key: nil, value: nil))),
        "map:merge#2": FunctionSignature(
            parameters: [SequenceType(.map(key: nil, value: nil), .zeroOrMore),
                         SequenceType(.map(key: nil, value: nil), .optional)],
            result: SequenceType(.map(key: nil, value: nil))),
        "map:put#3": FunctionSignature(
            parameters: [SequenceType(.map(key: nil, value: nil)),
                         SequenceType(.atomic("anyAtomicType")),
                         SequenceType(.anyItem, .zeroOrMore)],
            result: SequenceType(.map(key: nil, value: nil))),
        "map:remove#2": FunctionSignature(
            parameters: [SequenceType(.map(key: nil, value: nil)),
                         SequenceType(.atomic("anyAtomicType"), .zeroOrMore)],
            result: SequenceType(.map(key: nil, value: nil))),
        "map:size#1": FunctionSignature(
            parameters: [SequenceType(.map(key: nil, value: nil))],
            result: SequenceType(.atomic("integer"))),
        "math:acos#1": FunctionSignature(
            parameters: [SequenceType(.atomic("double"), .optional)],
            result: SequenceType(.atomic("double"), .optional)),
        "math:asin#1": FunctionSignature(
            parameters: [SequenceType(.atomic("double"), .optional)],
            result: SequenceType(.atomic("double"), .optional)),
        "math:atan#1": FunctionSignature(
            parameters: [SequenceType(.atomic("double"), .optional)],
            result: SequenceType(.atomic("double"), .optional)),
        "math:atan2#2": FunctionSignature(
            parameters: [SequenceType(.atomic("double")),
                         SequenceType(.atomic("double"))],
            result: SequenceType(.atomic("double"))),
        "math:cos#1": FunctionSignature(
            parameters: [SequenceType(.atomic("double"), .optional)],
            result: SequenceType(.atomic("double"), .optional)),
        "math:cosh#1": FunctionSignature(
            parameters: [SequenceType(.atomic("double"), .optional)],
            result: SequenceType(.atomic("double"), .optional)),
        "math:e#0": FunctionSignature(
            parameters: [],
            result: SequenceType(.atomic("double"))),
        "math:exp#1": FunctionSignature(
            parameters: [SequenceType(.atomic("double"), .optional)],
            result: SequenceType(.atomic("double"), .optional)),
        "math:exp10#1": FunctionSignature(
            parameters: [SequenceType(.atomic("double"), .optional)],
            result: SequenceType(.atomic("double"), .optional)),
        "math:log#1": FunctionSignature(
            parameters: [SequenceType(.atomic("double"), .optional)],
            result: SequenceType(.atomic("double"), .optional)),
        "math:log10#1": FunctionSignature(
            parameters: [SequenceType(.atomic("double"), .optional)],
            result: SequenceType(.atomic("double"), .optional)),
        "math:pi#0": FunctionSignature(
            parameters: [],
            result: SequenceType(.atomic("double"))),
        "math:pow#2": FunctionSignature(
            parameters: [SequenceType(.atomic("double"), .optional),
                         SequenceType(.atomic("numeric"))],
            result: SequenceType(.atomic("double"), .optional)),
        "math:sin#1": FunctionSignature(
            parameters: [SequenceType(.atomic("double"), .optional)],
            result: SequenceType(.atomic("double"), .optional)),
        "math:sinh#1": FunctionSignature(
            parameters: [SequenceType(.atomic("double"), .optional)],
            result: SequenceType(.atomic("double"), .optional)),
        "math:sqrt#1": FunctionSignature(
            parameters: [SequenceType(.atomic("double"), .optional)],
            result: SequenceType(.atomic("double"), .optional)),
        "math:tan#1": FunctionSignature(
            parameters: [SequenceType(.atomic("double"), .optional)],
            result: SequenceType(.atomic("double"), .optional)),
        "math:tanh#1": FunctionSignature(
            parameters: [SequenceType(.atomic("double"), .optional)],
            result: SequenceType(.atomic("double"), .optional)),
        "xs:ENTITIES#0": FunctionSignature(
            parameters: [],
            result: SequenceType(.atomic("ENTITY"), .zeroOrMore)),
        "xs:ENTITIES#1": FunctionSignature(
            parameters: [SequenceType(.atomic("string"), .optional)],
            result: SequenceType(.atomic("ENTITY"), .zeroOrMore)),
        "xs:ENTITY#0": FunctionSignature(
            parameters: [],
            result: SequenceType(.atomic("ENTITY"), .optional)),
        "xs:ENTITY#1": FunctionSignature(
            parameters: [SequenceType(.atomic("anyAtomicType"), .optional)],
            result: SequenceType(.atomic("ENTITY"), .optional)),
        "xs:ID#0": FunctionSignature(
            parameters: [],
            result: SequenceType(.atomic("ID"), .optional)),
        "xs:ID#1": FunctionSignature(
            parameters: [SequenceType(.atomic("anyAtomicType"), .optional)],
            result: SequenceType(.atomic("ID"), .optional)),
        "xs:IDREF#0": FunctionSignature(
            parameters: [],
            result: SequenceType(.atomic("IDREF"), .optional)),
        "xs:IDREF#1": FunctionSignature(
            parameters: [SequenceType(.atomic("anyAtomicType"), .optional)],
            result: SequenceType(.atomic("IDREF"), .optional)),
        "xs:IDREFS#0": FunctionSignature(
            parameters: [],
            result: SequenceType(.atomic("IDREF"), .zeroOrMore)),
        "xs:IDREFS#1": FunctionSignature(
            parameters: [SequenceType(.atomic("string"), .optional)],
            result: SequenceType(.atomic("IDREF"), .zeroOrMore)),
        "xs:NCName#0": FunctionSignature(
            parameters: [],
            result: SequenceType(.atomic("NCName"), .optional)),
        "xs:NCName#1": FunctionSignature(
            parameters: [SequenceType(.atomic("anyAtomicType"), .optional)],
            result: SequenceType(.atomic("NCName"), .optional)),
        "xs:NMTOKEN#0": FunctionSignature(
            parameters: [],
            result: SequenceType(.atomic("NMTOKEN"), .optional)),
        "xs:NMTOKEN#1": FunctionSignature(
            parameters: [SequenceType(.atomic("anyAtomicType"), .optional)],
            result: SequenceType(.atomic("NMTOKEN"), .optional)),
        "xs:NMTOKENS#0": FunctionSignature(
            parameters: [],
            result: SequenceType(.atomic("NMTOKEN"), .zeroOrMore)),
        "xs:NMTOKENS#1": FunctionSignature(
            parameters: [SequenceType(.atomic("string"), .optional)],
            result: SequenceType(.atomic("NMTOKEN"), .zeroOrMore)),
        "xs:Name#0": FunctionSignature(
            parameters: [],
            result: SequenceType(.atomic("Name"), .optional)),
        "xs:Name#1": FunctionSignature(
            parameters: [SequenceType(.atomic("anyAtomicType"), .optional)],
            result: SequenceType(.atomic("Name"), .optional)),
        "xs:QName#0": FunctionSignature(
            parameters: [],
            result: SequenceType(.atomic("QName"), .optional)),
        "xs:QName#1": FunctionSignature(
            parameters: [SequenceType(.atomic("anyAtomicType"), .optional)],
            result: SequenceType(.atomic("QName"), .optional)),
        "xs:anyURI#0": FunctionSignature(
            parameters: [],
            result: SequenceType(.atomic("anyURI"), .optional)),
        "xs:anyURI#1": FunctionSignature(
            parameters: [SequenceType(.atomic("anyAtomicType"), .optional)],
            result: SequenceType(.atomic("anyURI"), .optional)),
        "xs:base64Binary#0": FunctionSignature(
            parameters: [],
            result: SequenceType(.atomic("base64Binary"), .optional)),
        "xs:base64Binary#1": FunctionSignature(
            parameters: [SequenceType(.atomic("anyAtomicType"), .optional)],
            result: SequenceType(.atomic("base64Binary"), .optional)),
        "xs:boolean#0": FunctionSignature(
            parameters: [],
            result: SequenceType(.atomic("boolean"), .optional)),
        "xs:boolean#1": FunctionSignature(
            parameters: [SequenceType(.atomic("anyAtomicType"), .optional)],
            result: SequenceType(.atomic("boolean"), .optional)),
        "xs:byte#0": FunctionSignature(
            parameters: [],
            result: SequenceType(.atomic("byte"), .optional)),
        "xs:byte#1": FunctionSignature(
            parameters: [SequenceType(.atomic("anyAtomicType"), .optional)],
            result: SequenceType(.atomic("byte"), .optional)),
        "xs:date#0": FunctionSignature(
            parameters: [],
            result: SequenceType(.atomic("date"), .optional)),
        "xs:date#1": FunctionSignature(
            parameters: [SequenceType(.atomic("anyAtomicType"), .optional)],
            result: SequenceType(.atomic("date"), .optional)),
        "xs:dateTime#0": FunctionSignature(
            parameters: [],
            result: SequenceType(.atomic("dateTime"), .optional)),
        "xs:dateTime#1": FunctionSignature(
            parameters: [SequenceType(.atomic("anyAtomicType"), .optional)],
            result: SequenceType(.atomic("dateTime"), .optional)),
        "xs:dateTimeStamp#0": FunctionSignature(
            parameters: [],
            result: SequenceType(.atomic("dateTimeStamp"), .optional)),
        "xs:dateTimeStamp#1": FunctionSignature(
            parameters: [SequenceType(.atomic("anyAtomicType"), .optional)],
            result: SequenceType(.atomic("dateTimeStamp"), .optional)),
        "xs:dayTimeDuration#0": FunctionSignature(
            parameters: [],
            result: SequenceType(.atomic("dayTimeDuration"), .optional)),
        "xs:dayTimeDuration#1": FunctionSignature(
            parameters: [SequenceType(.atomic("anyAtomicType"), .optional)],
            result: SequenceType(.atomic("dayTimeDuration"), .optional)),
        "xs:decimal#0": FunctionSignature(
            parameters: [],
            result: SequenceType(.atomic("decimal"), .optional)),
        "xs:decimal#1": FunctionSignature(
            parameters: [SequenceType(.atomic("anyAtomicType"), .optional)],
            result: SequenceType(.atomic("decimal"), .optional)),
        "xs:double#0": FunctionSignature(
            parameters: [],
            result: SequenceType(.atomic("double"), .optional)),
        "xs:double#1": FunctionSignature(
            parameters: [SequenceType(.atomic("anyAtomicType"), .optional)],
            result: SequenceType(.atomic("double"), .optional)),
        "xs:duration#0": FunctionSignature(
            parameters: [],
            result: SequenceType(.atomic("duration"), .optional)),
        "xs:duration#1": FunctionSignature(
            parameters: [SequenceType(.atomic("anyAtomicType"), .optional)],
            result: SequenceType(.atomic("duration"), .optional)),
        "xs:error#0": FunctionSignature(
            parameters: [],
            result: SequenceType(.atomic("error"), .optional)),
        "xs:error#1": FunctionSignature(
            parameters: [SequenceType(.atomic("anyAtomicType"), .optional)],
            result: SequenceType(.atomic("error"), .optional)),
        "xs:float#0": FunctionSignature(
            parameters: [],
            result: SequenceType(.atomic("float"), .optional)),
        "xs:float#1": FunctionSignature(
            parameters: [SequenceType(.atomic("anyAtomicType"), .optional)],
            result: SequenceType(.atomic("float"), .optional)),
        "xs:gDay#0": FunctionSignature(
            parameters: [],
            result: SequenceType(.atomic("gDay"), .optional)),
        "xs:gDay#1": FunctionSignature(
            parameters: [SequenceType(.atomic("anyAtomicType"), .optional)],
            result: SequenceType(.atomic("gDay"), .optional)),
        "xs:gMonth#0": FunctionSignature(
            parameters: [],
            result: SequenceType(.atomic("gMonth"), .optional)),
        "xs:gMonth#1": FunctionSignature(
            parameters: [SequenceType(.atomic("anyAtomicType"), .optional)],
            result: SequenceType(.atomic("gMonth"), .optional)),
        "xs:gMonthDay#0": FunctionSignature(
            parameters: [],
            result: SequenceType(.atomic("gMonthDay"), .optional)),
        "xs:gMonthDay#1": FunctionSignature(
            parameters: [SequenceType(.atomic("anyAtomicType"), .optional)],
            result: SequenceType(.atomic("gMonthDay"), .optional)),
        "xs:gYear#0": FunctionSignature(
            parameters: [],
            result: SequenceType(.atomic("gYear"), .optional)),
        "xs:gYear#1": FunctionSignature(
            parameters: [SequenceType(.atomic("anyAtomicType"), .optional)],
            result: SequenceType(.atomic("gYear"), .optional)),
        "xs:gYearMonth#0": FunctionSignature(
            parameters: [],
            result: SequenceType(.atomic("gYearMonth"), .optional)),
        "xs:gYearMonth#1": FunctionSignature(
            parameters: [SequenceType(.atomic("anyAtomicType"), .optional)],
            result: SequenceType(.atomic("gYearMonth"), .optional)),
        "xs:hexBinary#0": FunctionSignature(
            parameters: [],
            result: SequenceType(.atomic("hexBinary"), .optional)),
        "xs:hexBinary#1": FunctionSignature(
            parameters: [SequenceType(.atomic("anyAtomicType"), .optional)],
            result: SequenceType(.atomic("hexBinary"), .optional)),
        "xs:int#0": FunctionSignature(
            parameters: [],
            result: SequenceType(.atomic("int"), .optional)),
        "xs:int#1": FunctionSignature(
            parameters: [SequenceType(.atomic("anyAtomicType"), .optional)],
            result: SequenceType(.atomic("int"), .optional)),
        "xs:integer#0": FunctionSignature(
            parameters: [],
            result: SequenceType(.atomic("integer"), .optional)),
        "xs:integer#1": FunctionSignature(
            parameters: [SequenceType(.atomic("anyAtomicType"), .optional)],
            result: SequenceType(.atomic("integer"), .optional)),
        "xs:language#0": FunctionSignature(
            parameters: [],
            result: SequenceType(.atomic("language"), .optional)),
        "xs:language#1": FunctionSignature(
            parameters: [SequenceType(.atomic("anyAtomicType"), .optional)],
            result: SequenceType(.atomic("language"), .optional)),
        "xs:long#0": FunctionSignature(
            parameters: [],
            result: SequenceType(.atomic("long"), .optional)),
        "xs:long#1": FunctionSignature(
            parameters: [SequenceType(.atomic("anyAtomicType"), .optional)],
            result: SequenceType(.atomic("long"), .optional)),
        "xs:negativeInteger#0": FunctionSignature(
            parameters: [],
            result: SequenceType(.atomic("negativeInteger"), .optional)),
        "xs:negativeInteger#1": FunctionSignature(
            parameters: [SequenceType(.atomic("anyAtomicType"), .optional)],
            result: SequenceType(.atomic("negativeInteger"), .optional)),
        "xs:nonNegativeInteger#0": FunctionSignature(
            parameters: [],
            result: SequenceType(.atomic("nonNegativeInteger"), .optional)),
        "xs:nonNegativeInteger#1": FunctionSignature(
            parameters: [SequenceType(.atomic("anyAtomicType"), .optional)],
            result: SequenceType(.atomic("nonNegativeInteger"), .optional)),
        "xs:nonPositiveInteger#0": FunctionSignature(
            parameters: [],
            result: SequenceType(.atomic("nonPositiveInteger"), .optional)),
        "xs:nonPositiveInteger#1": FunctionSignature(
            parameters: [SequenceType(.atomic("anyAtomicType"), .optional)],
            result: SequenceType(.atomic("nonPositiveInteger"), .optional)),
        "xs:normalizedString#0": FunctionSignature(
            parameters: [],
            result: SequenceType(.atomic("normalizedString"), .optional)),
        "xs:normalizedString#1": FunctionSignature(
            parameters: [SequenceType(.atomic("anyAtomicType"), .optional)],
            result: SequenceType(.atomic("normalizedString"), .optional)),
        "xs:numeric#0": FunctionSignature(
            parameters: [],
            result: SequenceType(.atomic("numeric"), .optional)),
        "xs:numeric#1": FunctionSignature(
            parameters: [SequenceType(.atomic("anyAtomicType"), .optional)],
            result: SequenceType(.atomic("numeric"), .optional)),
        "xs:positiveInteger#0": FunctionSignature(
            parameters: [],
            result: SequenceType(.atomic("positiveInteger"), .optional)),
        "xs:positiveInteger#1": FunctionSignature(
            parameters: [SequenceType(.atomic("anyAtomicType"), .optional)],
            result: SequenceType(.atomic("positiveInteger"), .optional)),
        "xs:short#0": FunctionSignature(
            parameters: [],
            result: SequenceType(.atomic("short"), .optional)),
        "xs:short#1": FunctionSignature(
            parameters: [SequenceType(.atomic("anyAtomicType"), .optional)],
            result: SequenceType(.atomic("short"), .optional)),
        "xs:string#0": FunctionSignature(
            parameters: [],
            result: SequenceType(.atomic("string"), .optional)),
        "xs:string#1": FunctionSignature(
            parameters: [SequenceType(.atomic("anyAtomicType"), .optional)],
            result: SequenceType(.atomic("string"), .optional)),
        "xs:time#0": FunctionSignature(
            parameters: [],
            result: SequenceType(.atomic("time"), .optional)),
        "xs:time#1": FunctionSignature(
            parameters: [SequenceType(.atomic("anyAtomicType"), .optional)],
            result: SequenceType(.atomic("time"), .optional)),
        "xs:token#0": FunctionSignature(
            parameters: [],
            result: SequenceType(.atomic("token"), .optional)),
        "xs:token#1": FunctionSignature(
            parameters: [SequenceType(.atomic("anyAtomicType"), .optional)],
            result: SequenceType(.atomic("token"), .optional)),
        "xs:unsignedByte#0": FunctionSignature(
            parameters: [],
            result: SequenceType(.atomic("unsignedByte"), .optional)),
        "xs:unsignedByte#1": FunctionSignature(
            parameters: [SequenceType(.atomic("anyAtomicType"), .optional)],
            result: SequenceType(.atomic("unsignedByte"), .optional)),
        "xs:unsignedInt#0": FunctionSignature(
            parameters: [],
            result: SequenceType(.atomic("unsignedInt"), .optional)),
        "xs:unsignedInt#1": FunctionSignature(
            parameters: [SequenceType(.atomic("anyAtomicType"), .optional)],
            result: SequenceType(.atomic("unsignedInt"), .optional)),
        "xs:unsignedLong#0": FunctionSignature(
            parameters: [],
            result: SequenceType(.atomic("unsignedLong"), .optional)),
        "xs:unsignedLong#1": FunctionSignature(
            parameters: [SequenceType(.atomic("anyAtomicType"), .optional)],
            result: SequenceType(.atomic("unsignedLong"), .optional)),
        "xs:unsignedShort#0": FunctionSignature(
            parameters: [],
            result: SequenceType(.atomic("unsignedShort"), .optional)),
        "xs:unsignedShort#1": FunctionSignature(
            parameters: [SequenceType(.atomic("anyAtomicType"), .optional)],
            result: SequenceType(.atomic("unsignedShort"), .optional)),
        "xs:untypedAtomic#0": FunctionSignature(
            parameters: [],
            result: SequenceType(.atomic("untypedAtomic"), .optional)),
        "xs:untypedAtomic#1": FunctionSignature(
            parameters: [SequenceType(.atomic("anyAtomicType"), .optional)],
            result: SequenceType(.atomic("untypedAtomic"), .optional)),
        "xs:yearMonthDuration#0": FunctionSignature(
            parameters: [],
            result: SequenceType(.atomic("yearMonthDuration"), .optional)),
        "xs:yearMonthDuration#1": FunctionSignature(
            parameters: [SequenceType(.atomic("anyAtomicType"), .optional)],
            result: SequenceType(.atomic("yearMonthDuration"), .optional)),
    ]

    /// The keys the catalogue declares that `table' leaves out, each with
    /// why: a key in neither is one the catalogue does not declare.
    public static let leftOut: [String: String] = [:
    ]

    /// Functions admitting any arity above a minimum, every parameter
    /// of one type (F&O 4.0's `T ...': fn:concat), keyed by `prefix:localName`.
    public static let variadic: [String: VariadicSignature] = [
        "fn:concat": VariadicSignature(minimumArity: 0,
                              parameter: SequenceType(.atomic("anyAtomicType"), .zeroOrMore),
                              result: SequenceType(.atomic("string"))),
    ]

    /// The signature for NAME (`prefix:localName`) at ARITY,
    /// synthesising the variadic case. Absent means no signature
    /// this table carries; `leftOut` says which are declared.
    public static func signature(_ name: String, arity: Int)
        -> FunctionSignature? {
        if let exact = table["\(name)#\(arity)"] { return exact }
        guard let rule = variadic[name], arity >= rule.minimumArity else {
            return nil
        }
        return FunctionSignature(
            parameters: Array(repeating: rule.parameter, count: arity),
            result: rule.result)
    }
}
