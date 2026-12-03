import Foundation
import XDM

/// The node accessors, the QName family, and fn:dateTime.
///
/// Every one of these had a row in the emitted table and no
/// implementation, so the W3C survey refused 114 cases with "declared
/// and not implemented" — `fn:outermost` alone was 78, called by the
/// streaming sets on a selection they then process.
///
/// Each expectation was measured against the CL engine first. Three
/// places where this follows the SPEC and the CL does not (filed as
/// CL-side findings, not copied): fn:dateTime raises FORG0008 when the
/// two timezones differ, fn:QName raises FOCA0002 for a lexical form
/// that is not a QName, and fn:resolve-QName raises FONS0004 for a
/// prefix with no binding.
extension FunctionLibrary {

    /// The in-scope namespace bindings of an element — its namespace
    /// nodes' names and values, from the one owner, so these functions
    /// and the namespace axis cannot disagree. (This read only a
    /// TreeNode's, so a scaffold or piece element had just `xml`.)
    static func namespaceBindings(of node: any XDMNode) -> [String: String] {
        NamespaceAxis.bindings(of: node)
    }

    /// NODE's ancestors, innermost first.
    private static func ancestors(of node: any XDMNode) -> [any XDMNode] {
        var out: [any XDMNode] = []
        var current = node.parent
        while let up = current {
            out.append(up)
            current = up.parent
        }
        return out
    }

    private static func nodes(_ sequence: XDMSequence,
                              _ function: String) throws -> [any XDMNode] {
        try sequence.map { item in
            guard case .node(let node) = item else {
                throw XDMError(.XPTY0004, "\(function) takes nodes, not \(item)")
            }
            return node
        }
    }

    /// The node argument of a one-node accessor: the argument when
    /// given, else the context item. An absent context item is
    /// XPDY0002; a non-node context item is XPTY0004.
    private static func nodeArgument(_ args: [XDMSequence], _ env: XPathEnvironment,
                                    _ function: String) throws -> (any XDMNode)? {
        let item: Item?
        if let first = args.first {
            // An explicitly empty argument gives an empty RESULT for
            // every function here, which is why this is optional rather
            // than an error.
            guard let only = first.first else { return nil }
            item = only
        } else {
            guard let context = env.contextItem else {
                throw XDMError(.XPDY0002, "\(function) with no context item")
            }
            item = context
        }
        guard case .node(let node)? = item else {
            throw XDMError(.XPTY0004, "\(function) requires a node")
        }
        return node
    }

    private static func qNameArgument(_ sequence: XDMSequence,
                                      _ function: String) throws -> QName? {
        guard let atom = sequence.first else { return nil }
        guard case .atomic(let value) = atom, case .qName(let name) = value.primitive else {
            throw XDMError(.XPTY0004, "\(function) requires an xs:QName")
        }
        return name
    }

    /// `prefix:local` or `local`, split and checked as a lexical QName.
    /// Returns nil when the form is not one (two colons, an empty part,
    /// a part that is not an NCName).
    static func lexicalQNameParts(_ text: String) -> (prefix: String?, local: String)? {
        let pieces = text.split(separator: ":", omittingEmptySubsequences: false)
        switch pieces.count {
        case 1:
            guard isNCName(String(pieces[0])) else { return nil }
            return (nil, String(pieces[0]))
        case 2:
            let prefix = String(pieces[0]), local = String(pieces[1])
            guard isNCName(prefix), isNCName(local) else { return nil }
            return (prefix, local)
        default:
            return nil
        }
    }

    /// An NCName, by XML's Name characters (XMLNameChars): it had been
    /// checked loosely, so fn:QName took "@person" and "<person>"
    /// (ExpandedQNameConstructFunc008/010: FOCA0002; plan-0026 S4).
    static func isNCName(_ text: String) -> Bool {
        XMLNameChars.isNCName(text)
    }

    static let nodeAndQNameFunctions: [FunctionEntry] = [
        // F&O §13.9: "every node ... that has no ancestor that is
        // itself a member of the input sequence; the nodes are returned
        // in document order with duplicates eliminated", equivalent to
        // `$nodes[not(ancestor::node() intersect $nodes)]/.`.
        FunctionEntry(localName: "outermost", minArity: 1, maxArity: 1) { args, _ in
            // spec:fn-40#func-outermost “fn:outermost”: "Generalized to work with JNodes
            // as well as XNodes" (plan-0053)
            if JNodeCoercion.holdsJNode(args[0]) { return try Functions40.gnodeOutermost(args[0], innermost: false) }
            let input = try nodes(args[0], "fn:outermost")
            let members = Set(input.map { ObjectIdentifier($0) })
            return input
                .filter { node in
                    !ancestors(of: node).contains { members.contains(ObjectIdentifier($0)) }
                }
                .inDocumentOrder()
                .map { .node($0) }
        },
        // F&O 3.1 §13.8, the mirror: every node that is not an ancestor of
        // another member, `$nodes except $nodes/ancestor::node()`. An
        // ATTRIBUTE is not a descendant of its element but the element
        // IS its ancestor, which is why both walk the ancestor axis
        // (F&O 3.1 §13.9's note).
        FunctionEntry(localName: "innermost", minArity: 1, maxArity: 1) { args, _ in
            // spec:fn-40#func-innermost “fn:innermost”: "Generalized to work with JNodes
            // as well as XNodes" (plan-0053)
            if JNodeCoercion.holdsJNode(args[0]) { return try Functions40.gnodeOutermost(args[0], innermost: true) }
            let input = try nodes(args[0], "fn:innermost")
            var ancestorsOfInput = Set<ObjectIdentifier>()
            for node in input {
                for up in ancestors(of: node) { ancestorsOfInput.insert(ObjectIdentifier(up)) }
            }
            return input
                .filter { !ancestorsOfInput.contains(ObjectIdentifier($0)) }
                .inDocumentOrder()
                .map { .node($0) }
        },
        // F&O 3.1 §13.7 fn:has-children: whether the node has any children.
        // An attribute and a comment have none.
        FunctionEntry(localName: "has-children", minArity: 0, maxArity: 1) { args, env in
            // spec:fn-40#func-has-children “fn:has-children”: "Generalized to work with
            // JNodes as well as XNodes" (plan-0053)
            if let j = Functions40.jnodeFocus(args, env) { return [.atomic(.boolean(!j.children.isEmpty))] }
            guard let node = try nodeArgument(args, env, "fn:has-children") else { return [] }
            return [.atomic(.boolean(!node.children.isEmpty))]
        },
        // F&O 3.1 §2.1 fn:node-name: the name of a node that has one —
        // element, attribute, processing instruction, namespace. A
        // document, text or comment node has none, and the result is
        // then the empty sequence rather than an error.
        FunctionEntry(localName: "node-name", minArity: 0, maxArity: 1) { args, env in
            guard let node = try nodeArgument(args, env, "fn:node-name"),
                  let name = node.nodeName else { return [] }
            return [.atomic(.qName(name))]
        },
        // F&O 3.1 §2.2 fn:nilled: the nilled property. This processor is not
        // schema-aware, so an element is never nilled — xsi:nil on an
        // unvalidated element does not make it so (measured: the CL
        // answers false for `<e xsi:nil="true"/>` too). Any other node
        // kind gives the empty sequence.
        FunctionEntry(localName: "nilled", minArity: 0, maxArity: 1) { args, env in
            guard let node = try nodeArgument(args, env, "fn:nilled") else { return [] }
            guard node.nodeKind == .element else { return [] }
            return [.atomic(.boolean(false))]
        },
        // F&O 3.1 §10.2.6 fn:in-scope-prefixes: the prefixes of the element's
        // in-scope namespaces. The default namespace is the
        // zero-length-string prefix, and `xml` is always there.
        FunctionEntry(localName: "in-scope-prefixes", minArity: 1, maxArity: 1) { args, _ in
            guard let node = args[0].first else { return [] }
            guard case .node(let element) = node, element.nodeKind == .element else {
                throw XDMError(.XPTY0004, "fn:in-scope-prefixes requires an element")
            }
            return namespaceBindings(of: element).keys.sorted().map { .atomic(.string($0)) }
        },
        // F&O 3.1 §10.2.5 fn:namespace-uri-for-prefix: the URI the element
        // binds that prefix to, or the empty sequence. A zero-length
        // prefix asks for the default namespace.
        FunctionEntry(localName: "namespace-uri-for-prefix", minArity: 2, maxArity: 2) { args, _ in
            let prefix = args[0].first.flatMap { item -> String? in
                if case .atomic(let value) = item { return value.lexicalForm }
                return nil
            } ?? ""
            guard case .node(let element)? = args[1].first, element.nodeKind == .element else {
                throw XDMError(.XPTY0004, "fn:namespace-uri-for-prefix requires an element")
            }
            guard let uri = namespaceBindings(of: element)[prefix], !uri.isEmpty else { return [] }
            return [.atomic(.anyURI(uri))]
        },
        // F&O 3.1 §10.1.2 fn:QName. "The prefix (or absence of a prefix) in
        // $paramQName is retained"; a zero-length or absent URI is no
        // namespace. FOCA0002 when the lexical form is not a QName, and
        // when a prefix is given with no namespace URI — a prefix
        // cannot be bound to nothing.
        FunctionEntry(localName: "QName", minArity: 2, maxArity: 2) { args, _ in
            let uri = args[0].first.flatMap { item -> String? in
                if case .atomic(let value) = item { return value.lexicalForm }
                return nil
            } ?? ""
            guard case .atomic(let second)? = args[1].first else {
                throw XDMError(.XPTY0004, "fn:QName requires a string")
            }
            let lexical = second.lexicalForm
            guard let parts = lexicalQNameParts(lexical) else {
                throw XDMError(.FOCA0002,
                               "fn:QName: \"\(lexical)\" is not the lexical form of an xs:QName")
            }
            if parts.prefix != nil, uri.isEmpty {
                throw XDMError(.FOCA0002,
                               "fn:QName: \"\(lexical)\" has a prefix but the namespace URI is empty")
            }
            return [.atomic(.qName(QName(namespaceURI: uri, localName: parts.local,
                                         prefix: parts.prefix ?? "")))]
        },
        // F&O 3.1 §10.1.1 fn:resolve-QName: resolve a lexical QName against an
        // element's in-scope namespaces. FONS0004 when the prefix has
        // no binding; an unprefixed name takes the DEFAULT namespace.
        FunctionEntry(localName: "resolve-QName", minArity: 2, maxArity: 2) { args, _ in
            guard let first = args[0].first else { return [] }
            guard case .atomic(let value) = first else {
                throw XDMError(.XPTY0004, "fn:resolve-QName requires a string")
            }
            guard case .node(let element)? = args[1].first, element.nodeKind == .element else {
                throw XDMError(.XPTY0004, "fn:resolve-QName requires an element")
            }
            let lexical = value.lexicalForm
            guard let parts = lexicalQNameParts(lexical) else {
                throw XDMError(.FOCA0002,
                               "fn:resolve-QName: \"\(lexical)\" is not the lexical form of an xs:QName")
            }
            let bindings = namespaceBindings(of: element)
            let uri: String
            if let prefix = parts.prefix {
                // A PREFIX with no binding is FONS0004.
                guard let bound = bindings[prefix] else {
                    throw XDMError(.FONS0004,
                                   "fn:resolve-QName: no namespace is bound to the prefix "
                                       + "\"\(prefix)\" on this element")
                }
                uri = bound
            } else {
                // No prefix: the DEFAULT namespace, and "absent" when
                // the element declares none — not an error. F&O 3.1 §10.1.1
                // reserves FONS0004 for an unbound prefix.
                uri = bindings[""] ?? ""
            }
            return [.atomic(.qName(QName(namespaceURI: uri, localName: parts.local,
                                         prefix: parts.prefix ?? "")))]
        },
        FunctionEntry(localName: "local-name-from-QName", minArity: 1, maxArity: 1) { args, _ in
            guard let name = try qNameArgument(args[0], "fn:local-name-from-QName") else { return [] }
            return [.atomic(.derived(.string(name.localName), type: "NCName"))]
        },
        FunctionEntry(localName: "namespace-uri-from-QName", minArity: 1, maxArity: 1) { args, _ in
            guard let name = try qNameArgument(args[0], "fn:namespace-uri-from-QName") else { return [] }
            return [.atomic(.anyURI(name.namespaceURI))]
        },
        // The prefix, or the EMPTY SEQUENCE when the name has none —
        // not a zero-length string.
        FunctionEntry(localName: "prefix-from-QName", minArity: 1, maxArity: 1) { args, _ in
            guard let name = try qNameArgument(args[0], "fn:prefix-from-QName") else { return [] }
            guard !name.prefix.isEmpty else { return [] }
            return [.atomic(.derived(.string(name.prefix), type: "NCName"))]
        },
        // F&O 3.1 §9.3.1 fn:dateTime. "If neither argument has a timezone, the
        // result has no timezone. If exactly one of the arguments has a
        // timezone, or if both arguments have the same timezone, the
        // result has this timezone", and FORG0008 when the two differ.
        FunctionEntry(localName: "dateTime", minArity: 2, maxArity: 2) { args, _ in
            guard var left = args[0].first, var right = args[1].first else { return [] }
            // The function conversion rules cast an xs:untypedAtomic
            // argument to the parameter's type (F&O 3.1 §9.3.1's xs:date?
            // and xs:time?): `dateTime(../@date, time)` (merge-002,
            // plan-0028 S3)
            if case .atomic(.untypedAtomic) = left, let cast = try Constructors.construct("date", [left]).first {
                left = cast
            }
            if case .atomic(.untypedAtomic) = right, let cast = try Constructors.construct("time", [right]).first {
                right = cast
            }
            guard case .atomic(let dateValue) = left, case .date(let date) = dateValue.primitive,
                  case .atomic(let timeValue) = right, case .time(let time) = timeValue.primitive
            else {
                throw XDMError(.XPTY0004, "fn:dateTime takes an xs:date and an xs:time")
            }
            let timezone: TimezoneOffset?
            switch (date.timezone, time.timezone) {
            case (nil, nil): timezone = nil
            case (let only?, nil), (nil, let only?): timezone = only
            case (let a?, let b?):
                guard a == b else {
                    // ErrorCode by literal, not `.FORG0008`: the
                    // generated SpecCodes carry what the CL engine
                    // DECLARES, and it neither declares nor raises this
                    // one (its own spec-cohesion data records F&O 3.1 §9.3.1 as
                    // the raise site). Filed as a CL finding; the code
                    // the REC names is raised here regardless.
                    throw XDMError(ErrorCode("FORG0008"),
                                   "fn:dateTime: the date and the time have different timezones")
                }
                timezone = a
            }
            return [.atomic(.dateTime(XSDDateTime(year: date.year, month: date.month,
                                                  day: date.day, hour: time.hour,
                                                  minute: time.minute, second: time.second,
                                                  timezone: timezone)))]
        },
    ]
}
