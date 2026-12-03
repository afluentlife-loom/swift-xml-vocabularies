// XPathIR.swift — the compiled-expression IR.
//
// Carried across from the 2026-07-03 exploratory port (swift-port),
// whose central finding this preserves: the CL keyword-tagged-cons IR
// maps 1:1 onto a Swift `indirect enum`, so `(:tag a b)` becomes
// `.tag(a, b)` with no structural reshaping. That is the finding the
// whole generate-don't-port strategy rests on — if the IR had needed
// reshaping, an emitter would have had to encode the reshaping too.
//
// Deliberately still a STRUCTURAL mirror of the CL IR rather than an
// idiomatic Swift IR. When the emitter lands, this enum is the first
// thing it should generate rather than the last thing kept by hand.

import Foundation
import XDM

/// A compiled XPath expression.
///
/// The technique: spec:doc-swift-evaluation#expression-tree (implements) “An expression is a tree of cases”.
public indirect enum XPathIR {
    // Primary expressions (XPath 3.1 §3.1)
    case literal(String)
    case number(Double)
    case integer(Int64)
    case decimal(Decimal)
    case boolean(Bool)
    case variable(String)
    case contextItem
    case emptySequence

    /// The default collation in force where the expression was
    /// WRITTEN (XPath 3.1 §2.1.1; XSLT 3.0 §3.7.1 `[xsl:]default-
    /// collation`, the first recognised URI of the list, nearest
    /// element wins). A stamp the XSLT compiler wraps around every
    /// expression in scope, so that a function whose $collation
    /// argument is absent, and fn:default-collation() itself, answer
    /// the declared collation at evaluation — the CL engine's
    /// `(:default-collation uri ir)` head.
    case withDefaultCollation(uri: String, XPathIR)

    /// The STATIC BASE URI in force where the expression was WRITTEN
    /// (XPath 3.1 §2.1.1; XSLT 3.0 §5.1: the base URI of the containing
    /// element, its module's resolved through every `xml:base` above it).
    /// The XSLT compiler wraps an expression whose base is not its
    /// principal module's: an included module's, or one under xml:base.
    /// The CL engine's `(:static-base uri ir)`; plan-0028 S3.
    case withStaticBase(uri: String, XPathIR)

    /// XPath 1.0 COMPATIBILITY MODE for the subtree (XPath 3.1 §2.1.1):
    /// what an XSLT element with an effective version below 2.0 is
    /// evaluated in (XSLT 3.0 §3.9). It changes arithmetic (XPath 3.1 §3.5),
    /// general comparisons (XPath 3.1 §3.7.2) and the function conversion rules
    /// (XPath 3.1 §3.1.5.2). plan-0028 S3.
    case withXPath10Compatibility(XPathIR)

    // Arithmetic (XPath 3.1 §3.5)
    case add(XPathIR, XPathIR)
    case subtract(XPathIR, XPathIR)
    case multiply(XPathIR, XPathIR)
    case divide(XPathIR, XPathIR)
    case integerDivide(XPathIR, XPathIR)
    case modulo(XPathIR, XPathIR)
    case negate(XPathIR)
    /// Unary plus, `+A`. Not a no-op: XPath 3.1 appendix B.2's Unary
    /// Operators table has two rows and both are numeric, so `+"a"`
    /// is XPTY0004. The parser used to fold the `+` away, which made
    /// that check unreachable rather than merely absent — the same
    /// history the CL grammar records at its UNARY-EXPR production.
    case positive(XPathIR)

    // Value comparisons (XPath 3.1 §3.7.1) — singleton-to-singleton, strict.
    case valueEqual(XPathIR, XPathIR)
    case valueNotEqual(XPathIR, XPathIR)
    case valueLessThan(XPathIR, XPathIR)
    case valueLessOrEqual(XPathIR, XPathIR)
    case valueGreaterThan(XPathIR, XPathIR)
    case valueGreaterOrEqual(XPathIR, XPathIR)

    // General comparisons (XPath 3.1 §3.7.2) — existential over the product.
    case generalEqual(XPathIR, XPathIR)
    case generalNotEqual(XPathIR, XPathIR)
    case generalLessThan(XPathIR, XPathIR)
    case generalLessOrEqual(XPathIR, XPathIR)
    case generalGreaterThan(XPathIR, XPathIR)
    case generalGreaterOrEqual(XPathIR, XPathIR)

    // Logical (XPath 3.1 §3.8)
    case and(XPathIR, XPathIR)
    case or(XPathIR, XPathIR)

    // Conditional (XPath 3.1 §3.12)
    case `if`(XPathIR, XPathIR, XPathIR)

    // Range (XPath 3.1 §3.4.1)
    case range(XPathIR, XPathIR)

    // Sequence constructor (`,`)
    case sequence([XPathIR])

    // Binding expressions (XPath 3.1 §3.9, §3.10, §3.13)
    case `for`([Binding], XPathIR)
    case `let`([Binding], XPathIR)
    case some([Binding], XPathIR)
    case every([Binding], XPathIR)

    // Paths and steps (XPath 3.1 §3.3). Mirrors the CL IR's shape: a path is a
    // list of steps, the first of which may be `.root`, the context
    // item, or an arbitrary expression seeding the node set (so
    // `$var/foo` works with no context item).
    case path([XPathIR])
    case step(Axis, NodeTest, [XPathIR])
    case root

    /// A primary expression with postfix predicates, `E[p]`.
    case filter(XPathIR, [XPathIR])

    // Node comparisons (XPath 3.1 §3.7.3)
    case nodeIs(XPathIR, XPathIR)
    case nodePrecedes(XPathIR, XPathIR)
    case nodeFollows(XPathIR, XPathIR)

    // Sequence set operators (XPath 3.1 §3.4.2) — node sets, document order.
    case union(XPathIR, XPathIR)
    case intersect(XPathIR, XPathIR)
    case except(XPathIR, XPathIR)

    /// A function call.
    ///
    /// DIVERGENCE, recorded rather than smoothed over: the CL engine
    /// has no `:call` head — an unrecognised IR head falls through to
    /// `eval-function-call` in its `otherwise` branch. That is the
    /// open door the compilability assay flagged, and the reason its
    /// IR is not yet closed. Making the call explicit here is what a
    /// closed vocabulary looks like, and is the shape the CL side's
    /// remaining punch-list item would take.
    /// A call, to a function RESOLVED AT PARSE.
    ///
    /// The name is gone: an unknown name or a wrong arity is a
    /// `ParseDiagnostic` before this node exists, so nothing
    /// downstream has to carry a spelling in case the lookup fails
    /// later. The id is a row index into the `FunctionSpace` the
    /// expression was parsed against, and is meaningful only in an
    /// environment whose space extends it.
    case functionCall(FunctionID, arguments: [XPathIR])

    /// `?` where an argument belongs — XPath 3.1 §3.1.6. A call
    /// carrying one is not a call: it is a FUNCTION ITEM of the
    /// remaining arity, with the supplied arguments already bound
    /// (`contains(?, 'e')` is a one-argument predicate). It appears
    /// only inside an argument list, and the evaluator refuses it
    /// anywhere else rather than inventing a meaning.
    case argumentPlaceholder

    // Map and array constructors (XPath 3.1 §3.11.1, §3.11.2).
    case mapConstructor([(key: XPathIR, value: XPathIR)])
    case squareArray([XPathIR])
    /// `array { E }` — members are the ITEMS of the enclosed
    /// sequence, one member each, unlike `[E]` where the whole
    /// sequence is one member.
    case curlyArray(XPathIR)

    /// `E?K` — the lookup operator.
    case lookup(XPathIR, LookupKey)
    /// `E(args)` — a dynamic call, which for a map or array is a
    /// lookup by key or position.
    case dynamicCall(XPathIR, [XPathIR])
    /// `fn:abs#1` — a named function reference, which evaluates to a
    /// function ITEM rather than calling anything.
    /// `name#arity` as a value, resolved at parse.
    ///
    /// The arity is carried beside the id because it is what the ITEM
    /// has: for a variadic id (`fn:concat`) it is not derivable from
    /// the row, and `concat#3` and `concat#5` are items of different
    /// arity over one id.
    case namedFunctionRef(FunctionID, arity: Int)

    /// `function($a as T, …) as R { body }` — an inline function
    /// (XPath 3.1 §3.1.7), the CL engine's `(:inline-fn params result
    /// body)`. A type left out is unconstrained. Added 2026-10-26
    /// (plan-0014): 302 QT3 cases the bridge could decode everything of
    /// but this.
    case inlineFunction([InlineParameter], result: SequenceType?, body: XPathIR)

    public struct InlineParameter {
        public let name: String
        public let type: SequenceType?

        public init(name: String, type: SequenceType?) {
            self.name = name
            self.type = type
        }
    }

    /// Not Equatable, like XPathIR itself: the map-constructor case
    /// carries an array of tuples, which Swift cannot synthesise
    /// equality for. Nothing needed IR equality, so the conformance
    /// was dropped rather than hand-written.
    public enum LookupKey {
        case name(String)
        case position(Int)
        case wildcard
        case expression(XPathIR)
    }

    /// `E instance of T` (XPath 3.1 §3.14.1).
    case instanceOf(XPathIR, SequenceType)

    /// `treat as` — an ASSERTION, not a conversion: the value passes
    /// through unchanged or the expression raises XPDY0050.
    case treatAs(XPathIR, SequenceType)

    /// `cast as` — a conversion of a SINGLE atomic value.
    case castAs(XPathIR, SequenceType)

    /// `castable as` — would that conversion succeed?
    case castableAs(XPathIR, SequenceType)

    /// `A || B` (XPath 3.1 §3.6) and `A ! B` (XPath 3.1 §3.15).
    case stringConcat(XPathIR, XPathIR)
    case simpleMap(XPathIR, XPathIR)
    /// `A -> B`, spec:xpath-40#id-pipeline-operator “Pipeline operator”: B evaluated once with
    /// the whole of A as its context value (plan-0046 S6).
    case pipeline(XPathIR, XPathIR)
    /// `A but with B`, spec:xpath-40#id-with-expression “The but with
    /// Operator”: A's labeled record with B's entries, relabeled
    /// (XPathEvaluator.butWith; cl plan-0347).
    case butWith(XPathIR, XPathIR)

    /// A hole where the parser recovered.
    ///
    /// A parser meant for an editor must never fail to produce a tree:
    /// half-typed input still needs highlighting, folding and an
    /// outline. So recovery inserts one of these and carries on,
    /// leaving the rest of the expression parsed and navigable.
    ///
    /// Evaluating one is XPST0003 — the tree is for looking at, not
    /// for running, and a hole must not evaluate to anything.
    case malformed(String)

    /// An expression a HOST LANGUAGE adds to XPath: XQuery's FLWOR,
    /// constructors, typeswitch, switch, try/catch and calls to declared
    /// functions (plan-0038 D1; Rust's `Expr::Xq`). This module evaluates
    /// one without knowing what it is, so XQuery's forms live in their own
    /// target and the walkers here each learn one case rather than a dozen.
    case extensionExpression(XPathExtensionExpression)

    // Still deferred, and honestly labelled as such: paths and axis
    // steps, filters/predicates, function calls, inline functions and
    // named function refs, cast/castable/treat/instance-of, map and
    // array constructors, simple-map (`!`), string-concat (`||`),
    // arrow (`=>`), and the set operators.
    //
    // One head that did NOT exist when this IR was first written:
    // `(:xpath-1.0-compat ir)`, the XSLT backward-compatibility stamp
    // (engine, 2026-08-07). It is a compile-time wrapper that selects
    // different conversion rules for its whole subtree — worth noting
    // here because it is the first evidence that this IR drifts if
    // nothing forces it to track the engine's head set.

    /// A `for` / `let` / `some` / `every` binding, with its declared type
    /// when it has one (plan-0135): the engine's own construct, which the
    /// engine applies (`Binding.bind`) — a `let` to its whole value, a
    /// `for`, `some` or `every` to each item — where until plan-0135 a host
    /// decoder wrapped the value in a call of an inline function, and
    /// dropped a type it could not read.
    public struct Binding {
        public let name: String
        public let value: XPathIR
        public let type: SequenceType?

        public init(name: String, value: XPathIR, type: SequenceType? = nil) {
            self.name = name
            self.value = value
            self.type = type
        }
    }
}

/// What `XPathIR.extensionExpression` holds: an expression that evaluates
/// itself in the environment it is given, and says what it is made of so
/// the IR's walkers (`caseName`, `children`, `freeVariables`) stay honest.
public protocol XPathExtensionExpression: AnyObject {
    /// The form's name, as `caseName` reports it ("flwor", "element").
    var name: String { get }
    /// The direct subexpressions, in source order.
    var children: [XPathIR] { get }
    /// The variables the form references and does not bind itself.
    var freeVariables: Set<String> { get }
    func evaluate(_ env: XPathEnvironment) throws -> XDMSequence
}
