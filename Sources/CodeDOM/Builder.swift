// Builder.swift — parse nodes to lexical forms to code-DOM nodes.
//
// The twin of the engine's src/code-dom/builder.lisp: LEX (a parse node
// as a lexical form) and FORM-TO-DOM with its BUILD-*-CHILDREN. Function
// names follow the CL ones so the two read side by side; where the CL
// side relies on a CL behaviour (NIL is a symbol AND the empty list,
// SYM-EQ compares names case-insensitively, a dotted tail splices), the
// port reproduces the behaviour rather than the intent.

struct Builder {
    let source: ParsedSource

    // MARK: lexical forms (LEX)

    private func pnodeText(_ pn: PNode) -> String { source.slice(pn.start, pn.end) }

    private func significant(_ pn: PNode) -> [PNode] { pn.children.filter { !$0.isComment } }

    private func register(_ object: LObj, _ pn: PNode) -> LObj {
        switch object {
        case .cons(let c): c.pn = pn
        case .sym(let s): s.pn = pn
        case .text(let t): t.pn = pn
        default: break
        }
        return object
    }

    private func lexToken(_ pn: PNode) -> LObj {
        let name = pn.name ?? ""
        let text = Array(source.text[pn.start..<pn.end])
        if name == "NIL" {
            switch pn.package {
            case .none: return .null
            case .named(let p) where p == "CL" || p == "COMMON-LISP": return .null
            default: break
            }
        }
        if pn.package == .none, !text.contains("|"), !text.contains("\\"),
           LispNumbers.isNumericToken(text) {
            // (values (safe-read text)): a token that does not read is NIL
            return LispNumbers.readDecimal(text) ?? .null
        }
        return register(.sym(LSym(name)), pn)
    }

    private func isDottedToken(_ pn: PNode) -> Bool {
        pn.kind == .token && pn.package == .none && pn.name == "." && pnodeText(pn) == "."
    }

    /// LEX-ELEMENTS: a list's elements, honouring a consing dot.
    private func lexElements(_ pns: [PNode]) -> LObj {
        var items: [LObj] = []
        var tail: LObj = .null
        var i = 0
        while i < pns.count {
            let pn = pns[i]
            if isDottedToken(pn) && i + 1 < pns.count && !items.isEmpty {
                let x = lex(pns[i + 1])
                tail = (x.isCons && Self.markerKind(x.car) != nil) ? .tail(LTail(x)) : x
                break
            }
            items.append(lex(pn))
            i += 1
        }
        return LObj.list(items, tail: tail)
    }

    private func lexChar(_ pn: PNode) -> LObj {
        if let name = pn.name {
            let scalars = Array(name.unicodeScalars)
            if scalars.count == 1 { return .char(scalars[0]) }
            if let c = LispChars.nameChar(name) { return .char(c) }
        }
        return register(.text(LText(pnodeText(pn))), pn)
    }

    private func lexDispatch(_ pn: PNode) -> LObj {
        let name = pn.name ?? ""
        if let last = name.unicodeScalars.last, "XBOR*".unicodeScalars.contains(last),
           pn.children.isEmpty, let v = LispNumbers.readDispatch(name: name, text: pnodeText(pn)) {
            return v
        }
        return register(.text(LText(pnodeText(pn))), pn)
    }

    private func marked(_ kind: MarkerKind, _ name: String, _ operands: [LObj], _ pn: PNode) -> LObj {
        register(.cons(LCons(.sym(LSym(name, marker: kind)), LObj.list(operands))), pn)
    }

    func lex(_ pn: PNode) -> LObj {
        let operands = { significant(pn).map(lex) }
        switch pn.kind {
        case .list:
            let items = lexElements(significant(pn))
            return items.isNull ? .null : register(items, pn)
        case .token: return lexToken(pn)
        case .string: return .string(pn.text ?? "")
        case .char: return lexChar(pn)
        case .quote: return register(.cons(LCons(.sym(LSym("QUOTE")), LObj.list(operands()))), pn)
        case .function: return register(.cons(LCons(.sym(LSym("FUNCTION")), LObj.list(operands()))), pn)
        case .backquote: return marked(.backquote, "BACKQUOTE", operands(), pn)
        case .unquote: return marked(.unquote, "UNQUOTE", operands(), pn)
        case .unquoteSplicing: return marked(.unquoteSplicing, "UNQUOTE-SPLICING", operands(), pn)
        case .readEval: return marked(.readEval, "READ-EVAL", operands(), pn)
        case .vector: return marked(.vector, "VECTOR", operands(), pn)
        case .feature:
            // the feature expression is an attribute, the form a child
            return marked(.feature, "FEATURE", Array(significant(pn).dropFirst()).map(lex), pn)
        case .label:
            if let form = significant(pn).first { return lex(form) }
            return register(.text(LText(pnodeText(pn))), pn)
        case .dispatch: return lexDispatch(pn)
        default: return register(.text(LText(pnodeText(pn))), pn)
        }
    }

    // MARK: lexical predicates

    static func markerKind(_ x: LObj) -> MarkerKind? {
        if case .sym(let s) = x { return s.marker }
        return nil
    }

    /// LEX-CONSTRUCT-P: ,x ,@x `x #(…) #.x #+f x — a list whose car is a marker.
    static func isLexConstruct(_ x: LObj) -> Bool { x.isCons && markerKind(x.car) != nil }

    /// LEX-NODE: the parse node lexical object X came from.
    static func lexNode(_ x: LObj) -> PNode? {
        switch x {
        case .cons(let c): return c.pn
        case .sym(let s): return s.pn
        case .text(let t): return t.pn
        default: return nil
        }
    }

    /// LEX-KEYWORD-P: as written, for a lexical token (the port has no live symbols).
    static func isLexKeyword(_ x: LObj) -> Bool {
        if case .sym(let s) = x, let pn = s.pn { return pn.package == .keyword }
        return false
    }

    /// SYM-EQ: both symbols, names STRING-EQUAL. NAME is given upcased.
    static func symEq(_ a: LObj, _ name: String) -> Bool { symbolKey(a) == name }

    /// A symbol's name CHAR-UPCASEd (STRING-EQUAL's key); nil for a non-symbol.
    static func symbolKey(_ x: LObj) -> String? {
        switch x {
        case .null: return "NIL"
        case .sym(let s): return s.key
        default: return nil
        }
    }

    static func stringDowncase(_ s: String) -> String {
        var out = String.UnicodeScalarView()
        for c in s.unicodeScalars { out.append(LispChars.charDowncase(c)) }
        return String(out)
    }

    static let definingForms: Set<String> = [
        "DEFUN", "DEFMACRO", "DEFGENERIC", "DEFMETHOD", "DEFCLASS", "DEFSTRUCT",
        "DEFPACKAGE", "DEFPARAMETER", "DEFVAR", "DEFCONSTANT", "DEFTYPE",
        "DEFCONDITION", "DEFINE-CONDITION", "DEFINE-COMPILER-MACRO",
        "DEFINE-METHOD-COMBINATION", "DEFINE-MODIFY-MACRO",
        "DEFINE-SETF-EXPANDER", "DEFINE-SYMBOL-MACRO", "DEFINE-RECORD"]

    static let specialOperators: Set<String> = [
        "LET", "LET*", "FLET", "LABELS", "BLOCK", "TAGBODY", "PROGN",
        "COND", "CASE", "ECASE", "TYPECASE", "ETYPECASE",
        "IF", "WHEN", "UNLESS", "AND", "OR",
        "LOOP", "DO", "DO*", "DOLIST", "DOTIMES",
        "HANDLER-CASE", "HANDLER-BIND", "RESTART-CASE",
        "UNWIND-PROTECT", "PROG1", "PROG2", "MULTIPLE-VALUE-BIND",
        "DESTRUCTURING-BIND", "WITH-SLOTS", "WITH-ACCESSORS", "LAMBDA"]

    static func isDefiningForm(_ form: LObj) -> Bool {
        guard form.isCons, markerKind(form.car) == nil, let key = symbolKey(form.car),
              definingForms.contains(key) else { return false }
        return !form.isDotted
    }

    static func operatorTag(_ op: LObj) -> String {
        let s = stringDowncase(op.symbolName ?? "")
        switch s {
        case "let*": return "let-star"
        case "do*": return "do-star"
        default: return s
        }
    }

    static func formTag(_ form: LObj) -> String {
        guard form.isCons else { return atomTag(form) }
        let car = form.car
        if let k = markerKind(car) { return k.rawValue }
        if !car.isSymbol { return "list" }
        if form.isDotted { return "list" }
        if isLexKeyword(car) { return "call" }
        if isDefiningForm(form) { return stringDowncase(car.symbolName!) }
        if let key = symbolKey(car), specialOperators.contains(key) { return operatorTag(car) }
        if symEq(car, "QUOTE") { return "quote" }
        if symEq(car, "FUNCTION") { return "function-ref" }
        return "call"
    }

    static func atomTag(_ atom: LObj) -> String {
        if atom.isSymbol && isLexKeyword(atom) { return "keyword" }
        switch atom {
        case .null, .sym: return "symbol"
        case .number(.integer, _): return "integer"
        case .number(.float, _): return "float"
        case .number(.ratio, _): return "ratio"
        case .string: return "string"
        case .char: return "character"
        default: return "atom"
        }
    }

    /// WRITTEN-PACKAGE: the package a token named as written, or nil.
    static func writtenPackage(_ x: LObj) -> String? { lexNode(x)?.package.string }

    func definitionName(_ name: LObj) -> String {
        if name.isSymbol { return name.symbolName! }
        if Self.isLexConstruct(name) { return keyText(name) }
        if name.isCons, Self.symEq(name.car, "SETF"), name.cdr.isCons, name.cdr.car.isSymbol,
           name.cdr.cdr.isNull {
            return "(SETF \(name.cdr.car.symbolName!))"
        }
        if name.isCons, name.car.isSymbol { return name.car.symbolName! }
        return name.prettyPrinc
    }

    /// KEY-TEXT: X as text for an attribute, as written where it can be.
    func keyText(_ x: LObj) -> String {
        if Self.isLexConstruct(x), let pn = Self.lexNode(x) { return pnodeText(pn) }
        if x.isCons { return x.elements.map(keyText).joined(separator: " ") }
        if case .sym(let s) = x, let pn = s.pn {
            switch pn.package {
            case .keyword: return ":" + s.name
            case .uninterned: return "#:" + s.name
            case .named(let p): return p + (pn.internalP ? "::" : ":") + s.name
            case .none: return s.name
            }
        }
        if case .text(let t) = x { return t.text }
        if case .tail(let t) = x { return keyText(t.form) }
        if case .sym(let s) = x { return "#:" + s.name }   // PRIN1 of an uninterned symbol
        return x.prin1
    }

    func lexName(_ x: LObj) -> String { x.isSymbol ? x.symbolName! : keyText(x) }

    /// ITEMS: what a builder walks where a LIST stands.
    static func items(_ x: LObj) -> [LObj] { isLexConstruct(x) ? [x] : x.elements }

    // MARK: FORM-TO-DOM

    private func node(_ kind: CodeNode.Kind, _ tag: String, source: LObj? = nil) -> CodeNode {
        let n = CodeNode(kind, tag)
        if let s = source, !s.isNull { n.origin = Self.lexNode(s) }
        return n
    }

    private func note(_ n: CodeNode, _ object: LObj) -> CodeNode {
        n.noted = Self.lexNode(object)
        return n
    }

    func formToDom(_ form: LObj, _ parent: CodeNode) {
        switch form {
        case .cons:
            parent.children.append(compound(form))
        case .null, .sym:
            let keyword = Self.isLexKeyword(form)
            let n = node(.atom, keyword ? "keyword" : "symbol", source: form)
            n.set("name", form.symbolName!)
            if let p = Self.writtenPackage(form) { n.set("package", p) }
            parent.children.append(n)
        case .number(_, let printed):
            let n = node(.atom, Self.atomTag(form))
            n.set("value", printed)
            parent.children.append(n)
        case .string(let s):
            let n = node(.atom, "string")
            n.set("value", s)
            parent.children.append(n)
        case .char(let c):
            let n = node(.atom, "character")
            n.set("value", String(String.UnicodeScalarView([c])))
            parent.children.append(n)
        case .text(let t):
            let n = node(.atom, "atom", source: form)
            n.set("value", t.text)
            parent.children.append(n)
        case .tail(let t):
            formToDom(t.form, parent)
        case .bitVector(let b):
            let n = node(.atom, "atom")
            n.set("value", b)
            parent.children.append(n)
        }
    }

    private func compound(_ form: LObj) -> CodeNode {
        let tag = Self.formTag(form)
        let n = node(.form, tag, source: form)
        let car = form.car
        let defining = Self.isDefiningForm(form)
        if defining, !form.cdr.car.isNull {
            n.set("name", definitionName(form.cdr.car))
        }
        if tag == "call", car.isSymbol {
            n.set("name", car.symbolName!)
            if let p = Self.writtenPackage(car) { n.set("package", p) }
        }
        if Self.markerKind(car) == .feature, let pn = Self.lexNode(form) {
            n.set("polarity", pn.name ?? "")
            if let test = significant(pn).first { n.set("expression", pnodeText(test)) }
        }
        if !defining && tag != "call" && tag != "list" && Self.markerKind(car) == nil && car.isSymbol {
            n.set("operator", Self.stringDowncase(car.symbolName!))
        }
        buildFormChildren(n, form)
        return n
    }

    private func buildFormChildren(_ n: CodeNode, _ form: LObj) {
        let op = form.car
        if !op.isSymbol || Self.markerKind(op) != nil || Self.isLexKeyword(op) || n.tag == "list" {
            return buildGenericChildren(n, form)
        }
        func is_(_ names: String...) -> Bool { names.contains { Self.symEq(op, $0) } }
        if is_("DEFUN", "DEFMACRO") { buildDefunChildren(n, form) }
        else if is_("DEFMETHOD") { buildDefmethodChildren(n, form) }
        else if is_("DEFGENERIC") { buildDefgenericChildren(n, form) }
        else if is_("DEFCLASS") { buildDefclassChildren(n, form) }
        else if is_("DEFSTRUCT", "DEFINE-RECORD") { buildDefstructChildren(n, form) }
        else if is_("DEFPACKAGE") { form.nthcdr(2).elements.forEach { formToDom($0, n) } }
        else if is_("DEFVAR", "DEFPARAMETER", "DEFCONSTANT") { buildDefvarChildren(n, form) }
        else if is_("LET", "LET*") { buildLetChildren(n, form) }
        else if is_("COND") { buildCondChildren(n, form) }
        else if is_("CASE", "ECASE", "TYPECASE", "ETYPECASE") { buildCaseChildren(n, form) }
        else if is_("IF") { buildIfChildren(n, form) }
        else if is_("LAMBDA") { buildLambdaChildren(n, form) }
        else { buildGenericChildren(n, form) }
    }

    private func addDocstring(_ n: CodeNode, _ string: LObj) {
        guard case .string(let s) = string else { return }
        let d = node(.atom, "docstring")
        d.set("value", s)
        n.children.append(d)
    }

    private static func isDeclareForm(_ x: LObj) -> Bool {
        x.isCons && symEq(x.car, "DECLARE") && markerKind(x.car) == nil
    }

    /// The shared tail of defun and defmethod: docstring?, declare*, body.
    private func buildBody(_ n: CodeNode, _ rest: [LObj], docstringNeedsMore: Bool = true) {
        var rest = rest[...]
        if let first = rest.first, first.isString, !docstringNeedsMore || rest.count > 1 {
            addDocstring(n, first); rest = rest.dropFirst()
        }
        while let first = rest.first, Self.isDeclareForm(first) {
            formToDom(first, n); rest = rest.dropFirst()
        }
        let body = node(.form, "body")
        rest.forEach { formToDom($0, body) }
        n.children.append(body)
    }

    private func params(_ n: CodeNode, _ list: LObj, withSource: Bool = true) {
        let p = node(.form, "params", source: withSource ? list : nil)
        Self.items(list).forEach { formToDom($0, p) }
        n.children.append(p)
    }

    private func buildDefunChildren(_ n: CodeNode, _ form: LObj) {
        params(n, form.nthcdr(2).car)
        buildBody(n, form.nthcdr(3).elements)
    }

    private func buildDefmethodChildren(_ n: CodeNode, _ form: LObj) {
        var rest = form.nthcdr(2).elements[...]
        var qualifiers: [LObj] = []
        while let first = rest.first, !first.isList { qualifiers.append(first); rest = rest.dropFirst() }
        if !qualifiers.isEmpty { n.set("qualifiers", qualifiers.map(\.princ).joined(separator: " ")) }
        if let first = rest.first, first.isList {
            params(n, first)
            rest = rest.dropFirst()
        }
        buildBody(n, Array(rest))
    }

    private func buildDefgenericChildren(_ n: CodeNode, _ form: LObj) {
        if !form.nthcdr(2).isNull, form.nthcdr(2).car.isList { params(n, form.nthcdr(2).car) }
        form.nthcdr(3).elements.forEach { formToDom($0, n) }
    }

    private func buildSlot(_ slot: LObj, _ slots: CodeNode) {
        if slot.isCons, !slot.car.isNull, slot.car.isSymbol, Self.markerKind(slot.car) == nil {
            let s = note(node(.form, "slot"), slot)
            s.set("name", slot.car.symbolName!)
            slot.cdr.elements.forEach { formToDom($0, s) }
            slots.children.append(s)
        } else if !slot.isNull, slot.isSymbol {
            let s = node(.atom, "slot", source: slot)
            s.set("name", slot.symbolName!)
            slots.children.append(s)
        } else {
            formToDom(slot, slots)
        }
    }

    private func buildDefclassChildren(_ n: CodeNode, _ form: LObj) {
        let supers = form.nthcdr(2)
        if !supers.isNull, supers.car.isList {
            n.set("superclasses", Self.items(supers.car).map(lexName).joined(separator: " "))
            let s = note(node(.form, "superclasses"), supers.car)
            Self.items(supers.car).forEach { formToDom($0, s) }
            n.children.append(s)
        }
        let slots = form.nthcdr(3)
        if !slots.isNull, slots.car.isList {
            let s = note(node(.form, "slots"), slots.car)
            Self.items(slots.car).forEach { buildSlot($0, s) }
            n.children.append(s)
        }
        form.nthcdr(4).elements.forEach { formToDom($0, n) }
    }

    private func buildDefstructChildren(_ n: CodeNode, _ form: LObj) {
        let nameAndOptions = form.cdr.car
        var rest = form.nthcdr(2).elements[...]
        if nameAndOptions.isCons, !Self.isLexConstruct(nameAndOptions) {
            let o = note(node(.form, "options"), nameAndOptions)
            nameAndOptions.cdr.elements.forEach { formToDom($0, o) }
            n.children.append(o)
        }
        if let first = rest.first, first.isString { addDocstring(n, first); rest = rest.dropFirst() }
        let slots = node(.form, "slots")
        rest.forEach { buildSlot($0, slots) }
        n.children.append(slots)
    }

    private func buildDefvarChildren(_ n: CodeNode, _ form: LObj) {
        if !form.nthcdr(2).isNull { formToDom(form.nthcdr(2).car, n) }
        if !form.nthcdr(3).isNull, form.nthcdr(3).car.isString { addDocstring(n, form.nthcdr(3).car) }
    }

    private func buildLetChildren(_ n: CodeNode, _ form: LObj) {
        let bindings = note(node(.form, "bindings"), form.cdr.car)
        if !form.cdr.isNull, form.cdr.car.isList {
            for binding in Self.items(form.cdr.car) {
                if Self.isLexConstruct(binding) {
                    formToDom(binding, bindings)
                } else if binding.isCons {
                    let b = note(node(.form, "binding"), binding)
                    b.set("name", lexName(binding.car))
                    if !binding.cdr.isNull { formToDom(binding.cdr.car, b) }
                    bindings.children.append(b)
                } else {
                    let b = node(.atom, "binding", source: binding)
                    b.set("name", lexName(binding))
                    bindings.children.append(b)
                }
            }
        }
        n.children.append(bindings)
        let body = node(.form, "body")
        form.nthcdr(2).elements.forEach { formToDom($0, body) }
        n.children.append(body)
    }

    private func buildCondChildren(_ n: CodeNode, _ form: LObj) {
        for clause in form.cdr.elements {
            if Self.isLexConstruct(clause) { formToDom(clause, n) }
            guard clause.isCons, !Self.isLexConstruct(clause) else { continue }
            let c = note(node(.form, "clause"), clause)
            let test = node(.form, "test")
            formToDom(clause.car, test)
            c.children.append(test)
            let body = node(.form, "body")
            clause.cdr.elements.forEach { formToDom($0, body) }
            c.children.append(body)
            n.children.append(c)
        }
    }

    private static func isOtherwiseKey(_ keys: LObj) -> Bool {
        guard case .sym(let s) = keys, !isLexKeyword(keys) else { return false }
        return s.name == "T" || s.name == "OTHERWISE"
    }

    private func buildCaseChildren(_ n: CodeNode, _ form: LObj) {
        if !form.cdr.isNull {
            let k = node(.form, "keyform")
            formToDom(form.cdr.car, k)
            n.children.append(k)
        }
        for clause in form.nthcdr(2).elements {
            if Self.isLexConstruct(clause) { formToDom(clause, n) }
            guard clause.isCons, !Self.isLexConstruct(clause) else { continue }
            let c = note(node(.form, "clause"), clause)
            c.set("key", Self.isOtherwiseKey(clause.car) ? "otherwise" : keyText(clause.car))
            let body = node(.form, "body")
            clause.cdr.elements.forEach { formToDom($0, body) }
            c.children.append(body)
            n.children.append(c)
        }
    }

    private func buildIfChildren(_ n: CodeNode, _ form: LObj) {
        let test = node(.form, "test")
        if !form.cdr.isNull { formToDom(form.cdr.car, test) }
        n.children.append(test)
        let then = node(.form, "then")
        if !form.nthcdr(2).isNull { formToDom(form.nthcdr(2).car, then) }
        n.children.append(then)
        if !form.nthcdr(3).isNull {
            let e = node(.form, "else")
            formToDom(form.nthcdr(3).car, e)
            n.children.append(e)
        }
    }

    private func buildLambdaChildren(_ n: CodeNode, _ form: LObj) {
        let p = node(.form, "params")
        if !form.cdr.isNull, form.cdr.car.isList { Self.items(form.cdr.car).forEach { formToDom($0, p) } }
        n.children.append(p)
        let body = node(.form, "body")
        form.nthcdr(2).elements.forEach { formToDom($0, body) }
        n.children.append(body)
    }

    private func buildGenericChildren(_ n: CodeNode, _ form: LObj) {
        (n.tag == "list" ? form : form.cdr).elements.forEach { formToDom($0, n) }
    }

    // MARK: SOURCE-TO-DOM

    /// The file element with every top-level form, not yet projected.
    func fileNode(path: String?) -> CodeNode {
        let file = CodeNode(.file, "file")
        if let path {
            file.set("name", String(path.split(separator: "/", omittingEmptySubsequences: false).last ?? ""))
            file.set("path", path)
        }
        for pn in source.forms where !pn.isComment {
            formToDom(lex(pn), file)
        }
        return file
    }
}
