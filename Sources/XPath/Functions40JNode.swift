import Foundation
import XDM

/// spec:fn-40#functions-on-jnodes “Functions on JNodes” (plan-0053): fn:jtree, fn:jkey and
/// fn:jvalue, ported from the CL engine's src/fn/fn40.lisp (cl 98ae45c8).
/// fn:jposition, which that file carries from earlier drafts, is not in the
/// 13 October draft and is not offered. builtins40 only: fn:jtree is the
/// one function that constructs a JNode, so an XPath 3.1 evaluation never
/// holds one.
extension Functions40 {
    /// $input as jnode()?: one JNode or none. spec:fn-40#func-jkey “fn:jkey”: "If the
    /// context value is not an instance of the sequence type jnode()?, type
    /// error [err:XPTY0004]".
    static func jnodeArgument(_ args: [XDMSequence], _ env: XPathEnvironment, _ who: String) throws -> XDMJNode? {
        let value: XDMSequence
        if args.isEmpty {
            guard let item = env.contextItem else {
                if let v = env.contextValue { value = v } else {
                    throw XDMError(.XPDY0002, "fn:\(who): the context value is absent")
                }
                return try single(value, who)
            }
            value = [item]
        } else {
            value = args[0]
        }
        return try single(value, who)
    }

    private static func single(_ value: XDMSequence, _ who: String) throws -> XDMJNode? {
        guard let first = value.first else { return nil }
        guard value.count == 1, case .jnode(let j) = first else {
            throw XDMError(.XPTY0004, "fn:\(who): $input is jnode()?")
        }
        return j
    }

    static let jnodeRows: [Row] = [
        // spec:fn-40#func-jtree “fn:jtree”: "it returns a root JNode whose ·jvalue·
        // property is $input, and whose ·jparent· and ·jkey· properties are
        // absent" — a new JNode on every call, as the CL engine does (the
        // draft allows reuse)
        fn("jtree", 1) { args, _ in [.jnode(XDMJNode.root(args[0]))] },
        // spec:fn-40#func-jkey “fn:jkey”: "If $input is a root JNode (one in which the
        // ·jkey· property is absent), the function returns the empty
        // sequence. Otherwise, the function returns the ·jkey· property of
        // $input"
        fn("jkey", 0...1) { args, env in
            guard let j = try jnodeArgument(args, env, "jkey"), let key = j.key else { return [] }
            return [.atomic(key)]
        },
        // spec:fn-40#func-jvalue “fn:jvalue”: "If $input is the empty sequence, the function
        // returns the empty sequence. Otherwise, the function returns the
        // ·jvalue· property of $input"
        fn("jvalue", 0...1) { args, env in
            try jnodeArgument(args, env, "jvalue")?.value ?? []
        },
    ].flatMap { $0 }
}

// MARK: - The node functions over JNodes

extension Functions40 {
    /// The single JNode a node function's argument (or, with none, the
    /// context value) is, if it is one.
    static func jnodeFocus(_ args: [XDMSequence], _ env: XPathEnvironment) -> XDMJNode? {
        let value: XDMSequence = args.isEmpty ? (env.contextItem.map { [$0] } ?? env.contextValue ?? []) : args[0]
        guard value.count == 1, case .jnode(let j) = value[0] else { return nil }
        return j
    }

    /// spec:fn-40#func-path “fn:path” for a JNode, as the CL engine's
    /// %PATH-JNODE-STEP: "If $node is a document node, or a JNode with no
    /// parent, the function returns the string "/""; otherwise one step per
    /// ancestor-or-self below the root (or below ORIGIN, "which must be an
    /// ancestor of $node", else FOPA0001). "For a JNode: Let K be the value
    /// of the jkey property": an xs:string, xs:untypedAtomic or xs:anyURI
    /// castable to xs:NCName is that NCName, any other such string "K" with
    /// its quotation marks doubled; a number its xs:string; an xs:QName
    /// #Q{uri}local; an xs:boolean true() or false(); any other type
    /// child::{xs:T("S")}.
    static func jnodePath(_ j: XDMJNode, origin: XDMJNode?) throws -> String {
        var chain: [XDMJNode] = [j]
        while let p = chain.last?.parent { chain.append(p) }
        chain.reverse()
        if let origin {
            guard let at = chain.dropLast().firstIndex(where: { $0.isSameJNode(as: origin) }) else {
                throw XDMError(ErrorCode("FOPA0001"), "fn:path: the origin is not an ancestor of the node")
            }
            return chain[(at + 1)...].map(jnodeStep).joined(separator: "/")
        }
        let p = chain.dropFirst().map { "/" + jnodeStep($0) }.joined()
        return p.isEmpty ? "/" : p
    }

    static func jnodeStep(_ j: XDMJNode) -> String {
        guard let key = j.key else { return "" }
        switch key.primitive {
        case .string(let s), .untypedAtomic(let s), .anyURI(let s):
            let collapsed = s.split(whereSeparator: { " \t\n\r".contains($0) }).joined(separator: " ")
            if XMLNameChars.isNCName(collapsed) { return collapsed }
            return "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        case .number:
            return key.lexicalForm
        case .qName(let q):
            return "#Q{\(q.namespaceURI)}\(q.localName)"
        case .boolean(let b):
            return b ? "true()" : "false()"
        default:
            return "child::{xs:\(key.xsdTypeName)(\"\(key.lexicalForm)\")}"
        }
    }

    /// spec:fn-40#func-innermost “fn:innermost” and spec:fn-40#func-outermost “fn:outermost” over GNodes:
    /// "every GNode … that is not an ancestor of another member" /
    /// "that has no ancestor that is itself a member", in document order.
    static func gnodeOutermost(_ input: XDMSequence, innermost: Bool) throws -> XDMSequence {
        let gnodes = try input.map { item -> GNode in
            guard let g = GNode(item) else { throw XDMError(.XPTY0004, "fn:\(innermost ? "innermost" : "outermost"): $nodes is node()*") }
            return g
        }
        func ancestors(_ g: GNode) -> [GNode] {
            switch g {
            case .x(let n):
                var out: [GNode] = []
                var up = n.parent
                while let p = up { out.append(.x(p)); up = p.parent }
                return out
            case .j(let j):
                var out: [GNode] = []
                var up = j.parent
                while let p = up { out.append(.j(p)); up = p.parent }
                return out
            }
        }
        let members = Set(gnodes.map(\.key))
        if innermost {
            let above = Set(gnodes.flatMap { ancestors($0).map(\.key) })
            return gnodes.filter { !above.contains($0.key) }.map(\.item).gnodesInDocumentOrder()
        }
        return gnodes.filter { !ancestors($0).contains { members.contains($0.key) } }.map(\.item).gnodesInDocumentOrder()
    }

    /// spec:fn-40#func-transitive-closure “fn:transitive-closure” from a JNode: "the set of
    /// GNodes that are reachable from $node by applying the $step function
    /// one or more times", in document order with no duplicates.
    static func gnodeTransitiveClosure(_ args: [XDMSequence]) throws -> XDMSequence {
        let step = try FunctionLibrary.requireFunction(args[1], "fn:transitive-closure")
        var seen = Set<GNode.Key>()
        var result: XDMSequence = []
        var frontier: XDMSequence = [args[0][0]]
        while !frontier.isEmpty {
            var next: XDMSequence = []
            for item in frontier {
                for reached in try call(step, [[item]], "fn:transitive-closure") {
                    guard let g = GNode(reached) else {
                        throw XDMError(.XPTY0004, "fn:transitive-closure: $step returns GNodes")
                    }
                    if seen.insert(g.key).inserted {
                        result.append(reached)
                        next.append(reached)
                    }
                }
            }
            frontier = next
        }
        return result.gnodesInDocumentOrder()
    }
}
