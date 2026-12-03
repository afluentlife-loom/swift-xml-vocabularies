import Foundation
import XDM

/// spec:fn-40#csv-functions “Functions on CSV Data” (plan-0051 S3): fn:parse-csv and
/// fn:csv-to-xml, ported from the CL engine's src/fn/fn40-csv.lisp (cl
/// 98ae45c8), whose scanner it keeps; fn:csv-to-arrays, which that file
/// carries from the draft of 15 September, is not in the 13 October draft
/// and is not offered. The text is read once into rows of strings.
extension Functions40 {
    static let csvRows: [Row] = [
        // spec:fn-40#func-parse-csv “fn:parse-csv”($value as xs:string?, $options as map(*)? :=
        // {}) as fn:parsed-csv-structure-record?
        fn("parse-csv", 1...2) { args, env in
            let o = try CSV40.options(args.count > 1 ? args[1] : [], CSV40.tableOptions, "fn:parse-csv")
            guard let v = args[0].first else { _ = try CSV40.table("", o); return [] }
            return [try CSV40.record(v.stringValue, o, env.functions)]
        },
        // spec:fn-40#func-csv-to-xml “fn:csv-to-xml”($value as xs:string?, $options as map(*)? :=
        // {}) as document-node(fn:csv)?
        fn("csv-to-xml", 1...2) { args, _ in
            let o = try CSV40.options(args.count > 1 ? args[1] : [], CSV40.tableOptions, "fn:csv-to-xml")
            guard let v = args[0].first else { _ = try CSV40.table("", o); return [] }
            let (columns, rows) = try CSV40.table(v.stringValue, o)
            return [.node(CSV40.document(columns, rows))]
        },
    ].flatMap { $0 }
}

enum CSV40 {
    static let scannerOptions = ["separator", "quote-character", "comment-marker", "trim-whitespace"]
    static let tableOptions = scannerOptions + ["header", "select-columns", "trim-rows"]

    /// The options map, after spec:fn-40#options “Options”'s check: "If an option is present
    /// whose key is not described in the specification, then a type error
    /// [err:XPTY0004] must be raised unless … the key is a value of type
    /// xs:QName with a non-absent namespace."
    static func options(_ given: XDMSequence, _ described: [String], _ who: String) throws -> XDMMap {
        guard let first = given.first else { return XDMMap() }
        guard given.count == 1, case .map(let m) = first else { throw XDMError(.XPTY0004, "\(who): the options are not a map") }
        try Functions40.checkDescribed(m, described, who)
        return m
    }

    /// An option's one item, nil when absent or empty; more than one item
    /// fails the option's declared type (XPTY0004).
    static func option(_ m: XDMMap, _ name: String) throws -> Item? {
        guard let v = m.get(.string(name)), !v.isEmpty else { return nil }
        guard v.count == 1 else { throw XDMError(.XPTY0004, "the \(name) option is one item, not \(v.count)") }
        return v[0]
    }

    /// "An instance of xs:string whose length is exactly one"; "A dynamic
    /// error [err:FOCV0002] occurs if the value of any of the options
    /// separator, quote-character, or comment-marker is U+000A (NEWLINE), or
    /// is not a single character".
    static func character(_ m: XDMMap, _ name: String, _ fallback: Character?) throws -> Character? {
        guard let v = try option(m, name) else { return fallback }
        guard case .atomic(let a) = v, case .string(let s) = a.primitive else {
            throw XDMError(.XPTY0004, "the \(name) option must be an xs:string")
        }
        guard s.unicodeScalars.count == 1, let c = s.first, c != "\n" else {
            throw XDMError(ErrorCode("FOCV0002"), "the \(name) option must be a single character other than a newline, not \"\(s)\"")
        }
        return c
    }

    static func boolean(_ m: XDMMap, _ name: String) throws -> Bool {
        guard let v = try option(m, name) else { return false }
        guard case .atomic(let a) = v, case .boolean(let b) = a.primitive else {
            throw XDMError(.XPTY0004, "the \(name) option must be an xs:boolean")
        }
        return b
    }

    struct Syntax {
        let separator: Character
        let quote: Character
        let comment: Character?
        let trim: Bool
    }

    /// "An error is raised if the same character is used in multiple roles
    /// [err:FOCV0002]" (spec:fn-40#csv-delimiters “CSV separator and quoting”).
    static func syntax(_ m: XDMMap) throws -> Syntax {
        let separator = try character(m, "separator", ",")!
        let quote = try character(m, "quote-character", "\"")!
        let comment = try character(m, "comment-marker", nil)
        if separator == quote || comment == separator || comment == quote {
            throw XDMError(ErrorCode("FOCV0002"), "the same character is used in more than one role")
        }
        return Syntax(separator: separator, quote: quote, comment: comment, trim: try boolean(m, "trim-whitespace"))
    }

    // MARK: - The scanner

    /// "the character sequences U+000D (CARRIAGE RETURN), or U+000D (CARRIAGE
    /// RETURN) followed by U+000A (NEWLINE), are converted to a single U+000A
    /// (NEWLINE) character" — quoted or not. Worked in scalars, since Swift
    /// reads CR LF as one Character.
    static func normalized(_ text: String) -> [Unicode.Scalar] {
        var out: [Unicode.Scalar] = []
        let s = Array(text.unicodeScalars)
        var i = 0
        while i < s.count {
            if s[i] == "\r" {
                out.append("\n")
                i += i + 1 < s.count && s[i + 1] == "\n" ? 2 : 1
            } else {
                out.append(s[i]); i += 1
            }
        }
        return out
    }

    static func scalar(_ c: Character?) -> Unicode.Scalar? { c?.unicodeScalars.first }

    struct Scanner {
        let t: [Unicode.Scalar]
        let separator: Unicode.Scalar, quote: Unicode.Scalar, comment: Unicode.Scalar?
        let trim: Bool

        /// The quoted field at START: "If a field is to contain the quote
        /// character, the character must be escaped by doubling it"; anything
        /// but a separator, newline or the end after the closing quote is
        /// FOCV0001.
        func quoted(_ start: Int) throws -> (String, Int) {
            var out = String.UnicodeScalarView()
            var i = start + 1
            while true {
                guard i < t.count else {
                    throw XDMError(ErrorCode("FOCV0001"), "CSV: a quoted field that begins at character \(start + 1) is not closed")
                }
                if t[i] != quote { out.append(t[i]); i += 1 }
                else if i + 1 < t.count, t[i + 1] == quote { out.append(quote); i += 2 }
                else { i += 1; break }
            }
            guard i >= t.count || t[i] == separator || t[i] == "\n" else {
                throw XDMError(ErrorCode("FOCV0001"), "CSV: a character follows the closing quote of a field at character \(i + 1)")
            }
            return (String(out), i)
        }

        /// The unquoted field at START; a quote inside it is FOCV0001;
        /// trimmed under trim-whitespace.
        func unquoted(_ start: Int) throws -> (String, Int) {
            var end = start
            while end < t.count, t[end] != separator, t[end] != "\n" { end += 1 }
            if let bad = t[start..<end].firstIndex(of: quote) {
                throw XDMError(ErrorCode("FOCV0001"), "CSV: a quote character at character \(bad + 1) is inside an unquoted field")
            }
            var field = String(String.UnicodeScalarView(t[start..<end]))
            if trim { field = field.trimmingCharacters(in: CharacterSet(charactersIn: " \t\r")) }
            return (field, end)
        }

        /// Under trim-whitespace a quote that only spaces and tabs precede
        /// begins the field.
        func fieldStart(_ start: Int) -> Int {
            guard trim else { return start }
            var i = start
            while i < t.count, t[i] == " " || t[i] == "\t" { i += 1 }
            return i < t.count && t[i] == quote ? i : start
        }

        /// The row at START: (fields, next, terminated); "A blank row is
        /// represented as the empty array".
        func row(_ start: Int) throws -> ([String], Int, Bool) {
            var fields: [String] = [], i = start, wasQuoted = false
            while true {
                let at = fieldStart(i)
                let (content, next): (String, Int)
                if at < t.count, t[at] == quote { wasQuoted = true; (content, next) = try quoted(at) }
                else { (content, next) = try unquoted(i) }
                fields.append(content)
                i = next
                if i >= t.count { break }
                if t[i] == "\n" { i += 1; break }
                i += 1
            }
            let blank = fields.count == 1 && !wasQuoted && fields[0].isEmpty
            return (blank ? [] : fields, i, i > 0 && i <= t.count && t[i - 1] == "\n")
        }
    }

    /// The rows all three functions read (spec:fn-40#csv-comments “Comments”): a row whose first
    /// character is the comment marker discarded through "the next newline
    /// (whether quoted or not)"; "No blank row occurs after the final
    /// newline".
    static func rows(_ value: String, _ m: XDMMap) throws -> [[String]] {
        let sx = try syntax(m)
        let t = normalized(value)
        let scanner = Scanner(t: t, separator: scalar(sx.separator)!, quote: scalar(sx.quote)!,
                              comment: scalar(sx.comment), trim: sx.trim)
        var rows: [[String]] = []
        var i = 0
        while i < t.count {
            if let c = scanner.comment, t[i] == c {
                var j = i
                while j < t.count, t[j] != "\n" { j += 1 }
                i = min(t.count, j + 1)
                continue
            }
            let (fields, next, terminated) = try scanner.row(i)
            if !fields.isEmpty || terminated { rows.append(fields) }
            i = next
        }
        return rows
    }

    static func array(_ fields: [String]) -> Item {
        .array(XDMArray(fields.map { [.atomic(.string($0))] }))
    }

    // MARK: - spec:fn-40#func-parse-csv “fn:parse-csv” the table

    enum Header { case none, firstRow, supplied([String]) }

    /// "The value must either be a single boolean, or a sequence of zero or
    /// more strings."
    static func header(_ m: XDMMap) throws -> Header {
        guard let v = m.get(.string("header")), !v.isEmpty else { return .none }
        if v.count == 1, case .atomic(let a) = v[0], case .boolean(let b) = a.primitive { return b ? .firstRow : .none }
        var names: [String] = []
        for item in v {
            guard case .atomic(let a) = item, case .string(let s) = a.primitive else {
                throw XDMError(.XPTY0004, "the header option must be one xs:boolean or a sequence of xs:string")
            }
            names.append(s)
        }
        return .supplied(names)
    }

    /// "A sequence of integers indicating which columns to include and in
    /// which order".
    static func selectColumns(_ m: XDMMap) throws -> [Int]? {
        guard let v = m.get(.string("select-columns")), !v.isEmpty else { return nil }
        return try v.map { item in
            guard case .atomic(let a) = item, case .number(.integer(let n)) = a.primitive,
                  let i = n.intValue, i > 0 else {
                throw XDMError(.XPTY0004, "the select-columns option must be a sequence of xs:positiveInteger")
            }
            return i
        }
    }

    /// (columns, rows) after the header, select-columns and trim-rows
    /// (spec:fn-40#func-parse-csv “fn:parse-csv”): a header row's names "leading and trailing whitespace
    /// trimmed"; select-columns rearranges every row ("If a particular row
    /// includes no field at the specified index, the empty field is
    /// included"), and a header row's names, not supplied ones; trim-rows,
    /// "ignored if select-columns is specified", makes every row as wide as
    /// the first.
    static func table(_ value: String, _ m: XDMMap) throws -> ([String], [[String]]) {
        let h = try header(m)
        let select = try selectColumns(m)
        let trimRows = try boolean(m, "trim-rows")
        let all = try rows(value, m)
        let width = trimRows && select == nil ? all.first?.count : nil
        func adjust(_ fields: [String]) -> [String] {
            if let select { return select.map { $0 <= fields.count ? fields[$0 - 1] : "" } }
            if let width { return (0..<width).map { $0 < fields.count ? fields[$0] : "" } }
            return fields
        }
        var data = all
        let columns: [String]
        switch h {
        case .none: columns = []
        case .supplied(let names): columns = names
        case .firstRow:
            columns = all.first.map { adjust($0).map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " \t\n\r")) } } ?? []
            data = Array(all.dropFirst())
        }
        return (columns, data.map(adjust))
    }

    /// The parsed-csv-structure-record (spec:fn-40#parsed-csv-structure-record “Record fn:parsed-csv-structure-record”): columns, column-index,
    /// rows and get.
    static func record(_ value: String, _ m: XDMMap, _ space: FunctionSpace) throws -> Item {
        let (columns, rows) = try table(value, m)
        // "Any string … that is non-zero-length and is not equal (using
        // codepoint collation) to any previous string … results in an entry
        // pairing that string to its 1-based position"
        var index: [(AtomicValue, XDMSequence)] = [], seen: Set<String> = []
        for (p, name) in columns.enumerated() where !name.isEmpty && seen.insert(name).inserted {
            index.append((.string(name), [Functions40.integerItem(p + 1)]))
        }
        let columnIndex = XDMMap(index)
        // "If the value is less than one, or greater than the number of rows
        // returned, the get function returns a zero-length string", and the
        // same for the column; a column name not in the index is FOCV0004.
        // The row and the column number are xs:integer since the draft of 28
        // October 2026 (cl plan-0080; xs:positiveInteger before, so 0 and -1
        // were XPTY0004) (plan-0082 S3)
        let get = XDMFunction(name: nil, arity: 2,
                              declaredSignature: FunctionSignature(
                                parameters: [SequenceType(.atomic("integer"), .one),
                                             SequenceType(.atomic("anyAtomicType"), .one)],
                                result: SequenceType(.atomic("string"), .one))) { args in
            // $r and $c converted to the field's types first, `fn($r as
            // xs:integer, $c as (xs:integer | xs:string))' (plan-0117, cl
            // plan-0112): an untyped row is cast, 1.0 relabelled, a node
            // atomized, and an untyped column cast to xs:integer, the
            // choice's first alternative
            let args = try Functions40.recordFieldArguments("parsed-csv-structure-record", "get", args, in: space)
            // an integer out of Int's range is out of range for the table: 0
            func integer(_ s: XDMSequence) -> Int? {
                guard s.count == 1, case .atomic(let a) = s[0], case .number(.integer(let n)) = a.primitive
                else { return nil }
                return n.intValue ?? 0
            }
            let column: Int?
            if args[1].count == 1, case .atomic(let a) = args[1][0], let name = ElementMap.text(a) {
                guard let p = columnIndex.get(.string(name))?.first else {
                    throw XDMError(ErrorCode("FOCV0004"), "the column name \"\(name)\" is not in the column index")
                }
                column = Int(p.stringValue)
            } else {
                column = integer(args[1])
            }
            guard let r = integer(args[0]), let c = column else {
                throw XDMError(.XPTY0004, "the get function of a parsed CSV takes an integer row number and a column")
            }
            return [.atomic(.string(r >= 1 && r <= rows.count && c >= 1 && c <= rows[r - 1].count
                                    ? rows[r - 1][c - 1] : ""))]
        }
        return .map(XDMMap([
            (.string("columns"), columns.map { .atomic(.string($0)) }),
            (.string("column-index"), [.map(columnIndex)]),
            (.string("rows"), rows.map(array)),
            (.string("get"), [.function(get)]),
        ]).labeled("parsed-csv-structure-record"))
    }

    // MARK: - spec:fn-40#func-csv-to-xml “fn:csv-to-xml” the document

    static let fnNamespace = "http://www.w3.org/2005/xpath-functions"

    /// The document spec:fn-40#func-csv-to-xml “fn:csv-to-xml”'s equivalent expression constructs: a `csv'
    /// element in the F&O namespace; `columns' when some column has a
    /// non-empty name, a `column' for each up to the last non-empty one;
    /// `rows' of `row' of `field', each with a column attribute when its
    /// column's name is non-empty. Untyped, which the draft allows.
    static func document(_ columns: [String], _ rows: [[String]]) -> TreeNode {
        func element(_ local: String) -> TreeNode { TreeNode(kind: .element, name: QName(namespaceURI: fnNamespace, localName: local)) }
        let doc = TreeNode(kind: .document)
        let csv = doc.appendChild(element("csv"))
        csv.namespaceDeclarations[""] = fnNamespace
        if let last = columns.lastIndex(where: { !$0.isEmpty }) {
            let cs = csv.appendChild(element("columns"))
            for name in columns[...last] { cs.appendChild(element("column")).appendText(name) }
        }
        let rs = csv.appendChild(element("rows"))
        for row in rows {
            let r = rs.appendChild(element("row"))
            for (k, field) in row.enumerated() {
                let f = r.appendChild(element("field"))
                if k < columns.count, !columns[k].isEmpty {
                    f.addAttribute(TreeNode(kind: .attribute, name: QName(localName: "column"), content: columns[k]))
                }
                f.appendText(field)
            }
        }
        doc.sealDocumentOrder()
        return doc
    }
}

extension Functions40 {
    /// spec:fn-40#options “Options”: "If an option is present whose key is not described in
    /// the specification, then a type error [err:XPTY0004] must be raised
    /// unless either (a) the key is recognized by the implementation, or (b)
    /// the key is a value of type xs:QName with a non-absent namespace."
    static func checkDescribed(_ m: XDMMap, _ described: [String], _ who: String) throws {
        for k in m.keys {
            switch k.primitive {
            case .string(let s) where described.contains(s): continue
            case .qName(let q) where !q.namespaceURI.isEmpty: continue
            default: throw XDMError(.XPTY0004, "\(who): \(Item.atomic(k).stringValue) is not an option of this function")
            }
        }
    }
}
