// Binary operator precedence, for a precedence-climbing parser.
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

//  The CL grammar expresses precedence STRUCTURALLY, as a chain
//  of nonterminals. A hand-written parser wants the same facts as
//  a TABLE, so climbing can be a loop rather than sixteen mutually
//  recursive functions. The two parsers are written twice; the
//  facts about spelling, binding power and associativity are
//  declared once and emitted here.

public struct BinaryOperator: Sendable {
    public let spelling: String
    /// The IR head this operator builds.
    public let head: String
    /// Higher binds tighter.
    public let power: Int
    public let isLeftAssociative: Bool
}

public enum OperatorTable {
    public static let binary: [BinaryOperator] = [
        BinaryOperator(spelling: "or", head: "or", power: 1, isLeftAssociative: true),
        BinaryOperator(spelling: "and", head: "and", power: 2, isLeftAssociative: true),
        BinaryOperator(spelling: "=", head: "general-eq", power: 3, isLeftAssociative: true),
        BinaryOperator(spelling: "!=", head: "general-ne", power: 3, isLeftAssociative: true),
        BinaryOperator(spelling: "<", head: "general-lt", power: 3, isLeftAssociative: true),
        BinaryOperator(spelling: "<=", head: "general-le", power: 3, isLeftAssociative: true),
        BinaryOperator(spelling: ">", head: "general-gt", power: 3, isLeftAssociative: true),
        BinaryOperator(spelling: ">=", head: "general-ge", power: 3, isLeftAssociative: true),
        BinaryOperator(spelling: "eq", head: "eq", power: 3, isLeftAssociative: true),
        BinaryOperator(spelling: "ne", head: "ne", power: 3, isLeftAssociative: true),
        BinaryOperator(spelling: "lt", head: "lt", power: 3, isLeftAssociative: true),
        BinaryOperator(spelling: "le", head: "le", power: 3, isLeftAssociative: true),
        BinaryOperator(spelling: "gt", head: "gt", power: 3, isLeftAssociative: true),
        BinaryOperator(spelling: "ge", head: "ge", power: 3, isLeftAssociative: true),
        BinaryOperator(spelling: "is", head: "is", power: 3, isLeftAssociative: true),
        BinaryOperator(spelling: "<<", head: "precedes", power: 3, isLeftAssociative: true),
        BinaryOperator(spelling: ">>", head: "follows", power: 3, isLeftAssociative: true),
        BinaryOperator(spelling: "||", head: "concat", power: 4, isLeftAssociative: true),
        BinaryOperator(spelling: "to", head: "to", power: 5, isLeftAssociative: true),
        BinaryOperator(spelling: "+", head: "add", power: 6, isLeftAssociative: true),
        BinaryOperator(spelling: "-", head: "subtract", power: 6, isLeftAssociative: true),
        BinaryOperator(spelling: "*", head: "multiply", power: 7, isLeftAssociative: true),
        BinaryOperator(spelling: "div", head: "divide", power: 7, isLeftAssociative: true),
        BinaryOperator(spelling: "idiv", head: "idiv", power: 7, isLeftAssociative: true),
        BinaryOperator(spelling: "mod", head: "mod", power: 7, isLeftAssociative: true),
        BinaryOperator(spelling: "union", head: "union", power: 8, isLeftAssociative: true),
        BinaryOperator(spelling: "|", head: "union", power: 8, isLeftAssociative: true),
        BinaryOperator(spelling: "intersect", head: "intersect", power: 9, isLeftAssociative: true),
        BinaryOperator(spelling: "except", head: "except", power: 9, isLeftAssociative: true),
        BinaryOperator(spelling: "=>", head: "arrow", power: 14, isLeftAssociative: true),
        BinaryOperator(spelling: "!", head: "simple-map", power: 16, isLeftAssociative: true),
    ]

    /// Spelled with TWO keywords, so they cannot be lexed as
    /// single operator tokens. Postfix, and their right operand
    /// is a sequence type rather than an expression — which is
    /// why they are not in the binary table: a climbing loop
    /// would try to parse the type as an expression.
    public static let typeOperators: [(head: String, first: String, second: String)] = [
        (head: "instance-of", first: "instance", second: "of"),
        (head: "treat-as", first: "treat", second: "as"),
        (head: "castable-as", first: "castable", second: "as"),
        (head: "cast-as", first: "cast", second: "as"),
    ]

    /// Binding power of the prefix operators, tighter than every
    /// binary operator above.
    public static let unaryPower = 15

    public static func binaryOperator(for spelling: String) -> BinaryOperator? {
        binaryBySpelling[spelling]
    }

    private static let binaryBySpelling: [String: BinaryOperator] =
        Dictionary(uniqueKeysWithValues: binary.map { ($0.spelling, $0) })
}
