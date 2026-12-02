import Foundation
import XDM

/// fn:collation-key (F&O 3.1 §5.3.8): an xs:base64Binary whose order and
/// equality are the collation's — the sort key's elements, three octets
/// each, big-endian. Declared and not implemented until plan-0019 S3.
extension FunctionLibrary {

    static let collationKeyFunctions: [FunctionEntry] = [
        FunctionEntry(localName: "collation-key", minArity: 1, maxArity: 2) { args, env in
            guard args[0].count == 1, let atom = try args[0].singletonAtomic() else {
                throw XDMError(.XPTY0004, "fn:collation-key takes one xs:string")
            }
            let text: String
            switch atom.primitive {
            case .string(let s), .untypedAtomic(let s), .anyURI(let s): text = s
            default: throw XDMError(.XPTY0004, "fn:collation-key takes an xs:string")
            }
            let octets = try collation(args, at: 1, env).keyOctets(text)
            return [.atomic(.derived(.string(XSDBinary.base64Canonical(octets)), type: "base64Binary"))]
        },
    ]
}
