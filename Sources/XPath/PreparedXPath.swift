import XDM

/// THE seam that chooses how an `XPathIR` runs
/// (docs/xpath-closure-compiler.md). Both strategies stay: the
/// interpreter is the compiler's oracle and its fallback.
public enum XPathStrategy: String, Sendable, CaseIterable {
    /// `XPathEvaluator.eval` over the IR, every evaluation.
    case interpret
    /// `XPathCompiler`: one walk now, composed closures after.
    case compile

    /// What a caller gets without choosing: the compiler. Changed
    /// here, it changes for every caller of `prepared(in:)`.
    public static let standard: XPathStrategy = .compile
}

/// An expression made ready to evaluate, by one strategy.
///
/// Not `Sendable`, like the IR it is built from: hold one per thread,
/// or prepare one per thread from the same IR.
public struct PreparedXPath {
    public let strategy: XPathStrategy
    /// Node, fallback and fold counts; all zero but `nodes` for the
    /// interpreter, which compiles nothing.
    public let report: XPathCompileReport
    let run: XPathClosure

    public func evaluate(_ env: XPathEnvironment) throws -> XDMSequence {
        // a run's trees are kept for the run (`NodeArena`; cl plan-0364)
        guard env.nodeArena == nil else { return try run(env) }
        var run = env
        run.nodeArena = NodeArena()
        return try self.run(run)
    }

    /// The interpreter's closure for a subtree — what `.interpret`
    /// prepares and what the compiler's fallback holds.
    static func interpreted(_ ir: XPathIR) -> XPathClosure {
        { env in try XPathEvaluator.eval(ir, env) }
    }
}

extension XPathIR {
    /// Prepare this expression by `strategy`.
    ///
    /// - Parameter space: the function space it was PARSED against;
    ///   the compiler binds calls to its rows, and evaluation must then
    ///   use an environment whose `functions` extends it.
    public func prepared(_ strategy: XPathStrategy = .standard,
                         in space: FunctionSpace = .builtins) -> PreparedXPath {
        switch strategy {
        case .interpret:
            var report = XPathCompileReport()
            report.nodes = nodeCount
            return PreparedXPath(strategy: .interpret, report: report,
                                 run: PreparedXPath.interpreted(self))
        case .compile:
            var compiler = XPathCompiler(space: space)
            let node = compiler.compile(self)
            var report = compiler.report
            report.constant = node.constant != nil
            return PreparedXPath(strategy: .compile, report: report, run: node.run)
        }
    }
}
