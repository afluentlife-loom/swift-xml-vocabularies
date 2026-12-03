import Foundation
import XDM

/// fn:collection and fn:uri-collection (F&O 3.1 §14.6.3-4), over the
/// collections the host makes available (`XPathEnvironment.collections`).
/// Declared and not implemented until plan-0019 S3 (41 QT3 cases).
extension FunctionLibrary {

    static let collectionFunctions: [FunctionEntry] = [
        FunctionEntry(localName: "collection", minArity: 0, maxArity: 1) { args, env in
            try collection(args, env)
        },
        FunctionEntry(localName: "uri-collection", minArity: 0, maxArity: 1) { args, env in
            // The URIs of the collection's resources: a document's
            // document-uri (the items without one contribute none).
            try collection(args, env).compactMap { item -> Item? in
                guard case .node(let node) = item, let tree = node as? TreeNode,
                      let uri = tree.documentURI else { return nil }
                return .atomic(.anyURI(uri))
            }
        },
    ]

    /// The collection ARGS name: absent or () is the default collection;
    /// otherwise the URI resolved against the static base URI (or as
    /// written, when it cannot be resolved). FODC0002 when there is none.
    static func collection(_ args: [XDMSequence], _ env: XPathEnvironment) throws -> XDMSequence {
        guard let atom = try args.first?.singletonAtomic() else {
            guard let items = env.collections[""] else {
                throw XDMError(.FODC0002, "there is no default collection")
            }
            return items
        }
        let reference = Item.atomic(atom).stringValue
        let absolute = resolveURI(reference, against: env.staticBaseURI) ?? reference
        guard let items = env.collections[absolute] ?? env.collections[reference] else {
            throw XDMError(.FODC0002, "there is no collection \(reference)")
        }
        return items
    }
}
