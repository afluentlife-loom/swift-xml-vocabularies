import Foundation

/// Type annotations — schema-aware slice 1, the REPRESENTATION only.
///
/// The XDM gives every element and attribute a type annotation; an
/// unvalidated document's are `xs:untyped` / `xs:untypedAtomic`, and
/// that is what every node in every backend answers today. The
/// scaffold and the piece table can additionally CARRY annotations —
/// one lazily-allocated Int32 column parallel to the name ids,
/// pointing into an interned type table beside the name table (the
/// same low-entropy bet: thousands of nodes, a handful of distinct
/// types). Nothing in the evaluator consumes annotations yet; the
/// accessor exists so that when typed `data()` and `instance of`
/// arrive, every backend already answers uniformly.
///
/// The mirror of the CL side's `type-annotation` generic +
/// `annotate-slice-node` / `annotate-piece-node` (src/dom/scaffold.lisp,
/// piece.lisp) — same lazy column, same sentinel, same defaults.

public enum XSD {
    public static let namespace = "http://www.w3.org/2001/XMLSchema"
    public static let untyped = QName(namespaceURI: namespace,
                                      localName: "untyped", prefix: "xs")
    public static let untypedAtomic = QName(namespaceURI: namespace,
                                            localName: "untypedAtomic", prefix: "xs")
}

extension XDMNode {
    /// The XDM annotation of an unvalidated node of this kind —
    /// the default every backend without a type column answers.
    public var typeAnnotation: QName? {
        defaultTypeAnnotation(for: nodeKind)
    }
}

func defaultTypeAnnotation(for kind: NodeKind) -> QName? {
    switch kind {
    case .element: return XSD.untyped
    case .attribute, .text: return XSD.untypedAtomic
    default: return nil
    }
}

// MARK: - The scaffold's column

extension ScaffoldDocument {
    /// Stamp a record with a type, allocating the column on first
    /// use. The validator's write port; nothing else writes here.
    public func annotate(_ index: Int, type: QName) {
        if typeIds == nil {
            typeIds = [Int32](repeating: 0, count: kind.count)
        }
        typeIds![index] = internTypeName(type)
    }

    func internTypeName(_ type: QName) -> Int32 {
        if let known = typeNameIds[type] { return known }
        typeNames.append(type)
        let id = Int32(typeNames.count - 1)
        typeNameIds[type] = id
        return id
    }
}

extension SliceNode {
    public var typeAnnotation: QName? {
        if let ids = document.typeIds {
            let id = ids[index]
            if id > 0 { return document.typeNames[Int(id)] }
        }
        return defaultTypeAnnotation(for: nodeKind)
    }
}

// MARK: - The piece table's column

extension PieceDocument {
    /// As the scaffold's, but records GROW after the column exists —
    /// the writer extends, the reader bounds-checks.
    public func annotate(_ index: Int, type: QName) {
        if typeIds == nil {
            typeIds = [Int32](repeating: 0, count: kinds.count)
        } else if typeIds!.count < kinds.count {
            typeIds!.append(contentsOf:
                [Int32](repeating: 0, count: kinds.count - typeIds!.count))
        }
        typeIds![index] = internTypeName(type)
    }

    func internTypeName(_ type: QName) -> Int32 {
        if let known = typeNameIds[type] { return known }
        typeNames.append(type)
        let id = Int32(typeNames.count - 1)
        typeNameIds[type] = id
        return id
    }
}

extension PieceNode {
    public var typeAnnotation: QName? {
        if let ids = document.typeIds, index < ids.count {
            let id = ids[index]
            if id > 0 { return document.typeNames[Int(id)] }
        }
        return defaultTypeAnnotation(for: nodeKind)
    }
}
