// SyntaxTags.swift — what a swift-syntax node is CALLED in the Swift code
// DOM, and the attributes it carries.
//
// THE DECLARED TABLE. An element's name is a friendly tag for the kinds a
// query reaches for (`func`, `call`, `struct`, …) and the kind's own raw
// name (`codeBlockItemList`, `labeledExprList`, …) for every other kind:
// the tree is swift-syntax's, node for node — never flattened — and every
// element carries `@kind`, the raw SyntaxKind name, whatever its tag, so
// a query can be written in either vocabulary.
//
// Attributes are synthesized per kind so predicates read as they do over
// the Lisp code DOM: `//func[@name='parse']`, `//call[@callee='print']`.
// Every value is the source as written (trimmed of trivia), never
// resolved.

import SwiftSyntax

enum SyntaxTags {
    /// SyntaxKind → tag, for the kinds with a friendly name. Every tag here
    /// is an NCName, none is a raw kind name of another kind, and none is
    /// one of the names the DOM reserves (`token`, `comment`).
    static let friendly: [SyntaxKind: String] = [
        .sourceFile: "file",
        // declarations
        .functionDecl: "func",
        .initializerDecl: "init",
        .deinitializerDecl: "deinit",
        .subscriptDecl: "subscript",
        .variableDecl: "var",
        .structDecl: "struct",
        .classDecl: "class",
        .enumDecl: "enum",
        .actorDecl: "actor",
        .protocolDecl: "protocol",
        .extensionDecl: "extension",
        .typeAliasDecl: "typealias",
        .associatedTypeDecl: "associatedtype",
        .importDecl: "import",
        .enumCaseDecl: "case",
        .enumCaseElement: "case-element",
        .macroDecl: "macro",
        .operatorDecl: "operator",
        .precedenceGroupDecl: "precedencegroup",
        .ifConfigDecl: "if-config",
        // parts of declarations
        .functionSignature: "signature",
        .functionParameter: "param",
        .functionParameterList: "params",
        .returnClause: "returns",
        .genericParameter: "generic-param",
        .genericWhereClause: "where",
        .inheritanceClause: "inherits",
        .inheritedType: "inherited",
        .patternBinding: "binding",
        .initializerClause: "initializer",
        .typeAnnotation: "type-annotation",
        .accessorBlock: "accessors",
        .accessorDecl: "accessor",
        .memberBlock: "members",
        .memberBlockItem: "member-item",
        .codeBlock: "block",
        .codeBlockItem: "item",
        .attribute: "attribute",
        .attributeList: "attributes",
        .declModifier: "modifier",
        .declModifierList: "modifiers",
        // statements and control flow
        .ifExpr: "if",
        .guardStmt: "guard",
        .forStmt: "for",
        .whileStmt: "while",
        .repeatStmt: "repeat",
        .switchExpr: "switch",
        .switchCase: "switch-case",
        .doStmt: "do",
        .catchClause: "catch",
        .returnStmt: "return",
        .throwStmt: "throw",
        .breakStmt: "break",
        .continueStmt: "continue",
        .deferStmt: "defer",
        // expressions
        .functionCallExpr: "call",
        .labeledExpr: "argument",
        .labeledExprList: "arguments",
        .memberAccessExpr: "member",
        .declReferenceExpr: "ref",
        .closureExpr: "closure",
        .subscriptCallExpr: "subscript-call",
        .macroExpansionExpr: "macro-expansion",
        .macroExpansionDecl: "macro-expansion-decl",
        .tryExpr: "try",
        .awaitExpr: "await",
        .infixOperatorExpr: "infix",
        .sequenceExpr: "sequence",
        .ternaryExpr: "ternary",
        .assignmentExpr: "assignment",
        .arrayExpr: "array",
        .dictionaryExpr: "dictionary",
        .tupleExpr: "tuple",
        .stringLiteralExpr: "string",
        .integerLiteralExpr: "integer",
        .floatLiteralExpr: "float",
        .booleanLiteralExpr: "boolean",
        .nilLiteralExpr: "nil",
        .regexLiteralExpr: "regex",
        // types and patterns
        .identifierType: "type",
        .memberType: "member-type",
        .optionalType: "optional-type",
        .arrayType: "array-type",
        .dictionaryType: "dictionary-type",
        .functionType: "function-type",
        .identifierPattern: "pattern",
    ]

    /// The tag of a non-token node.
    static func tag(_ kind: SyntaxKind) -> String {
        friendly[kind] ?? rawName(kind)
    }

    /// The raw SyntaxKind name, as swift-syntax spells the case.
    static func rawName(_ kind: SyntaxKind) -> String { "\(kind)" }

    /// The token kind's case name: `keyword`, `identifier`, `leftParen`, …
    static func tokenKind(_ kind: TokenKind) -> String {
        if let label = Mirror(reflecting: kind).children.first?.label { return label }
        return "\(kind)"
    }

    /// The attributes a node of this kind carries, in order, beyond
    /// `kind`, `start` and `end`.
    static func attributes(_ node: Syntax) -> [(String, String)] {
        var out: [(String, String)] = []
        func add(_ name: String, _ value: String?) {
            if let value, !value.isEmpty { out.append((name, value)) }
        }
        if let named = node.asProtocol(NamedDeclSyntax.self) {
            add("name", named.name.text)
        }
        switch node.as(SyntaxEnum.self) {
        case .initializerDecl:
            add("name", "init")
        case .deinitializerDecl:
            add("name", "deinit")
        case .subscriptDecl:
            add("name", "subscript")
        case .variableDecl(let v):
            add("specifier", v.bindingSpecifier.text)
            let names = v.bindings.compactMap { $0.pattern.as(IdentifierPatternSyntax.self)?.identifier.text }
            add("name", names.joined(separator: " "))
        case .extensionDecl(let e):
            add("name", e.extendedType.trimmedDescription)
        case .importDecl(let i):
            add("name", i.path.trimmedDescription)
        case .functionParameter(let p):
            add("name", (p.secondName ?? p.firstName).text)
            add("label", p.firstName.text)
        case .enumCaseElement(let c):
            add("name", c.name.text)
        case .functionCallExpr(let c):
            add("callee", c.calledExpression.trimmedDescription)
        case .macroExpansionExpr(let m):
            add("name", m.macroName.text)
        case .macroExpansionDecl(let m):
            add("name", m.macroName.text)
        case .memberAccessExpr(let m):
            add("name", m.declName.baseName.text)
        case .declReferenceExpr(let r):
            add("name", r.baseName.text)
        case .labeledExpr(let a):
            add("label", a.label?.text)
        case .attribute(let a):
            add("name", a.attributeName.trimmedDescription)
        case .declModifier(let m):
            add("name", m.name.text)
        case .identifierType(let t):
            add("name", t.name.text)
        case .memberType(let t):
            add("name", t.name.text)
        case .identifierPattern(let p):
            add("name", p.identifier.text)
        case .integerLiteralExpr(let l):
            add("value", l.literal.text)
        case .floatLiteralExpr(let l):
            add("value", l.literal.text)
        case .booleanLiteralExpr(let l):
            add("value", l.literal.text)
        case .stringLiteralExpr(let s):
            // the content when it is ONE plain segment; an interpolated or
            // multi-segment literal has no single value to give
            if s.segments.count == 1, let seg = s.segments.first?.as(StringSegmentSyntax.self) {
                out.append(("value", seg.content.text))
            }
        default:
            break
        }
        return out
    }
}
