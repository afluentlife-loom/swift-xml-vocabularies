import Foundation
import XDM

/// fn:transform (F&O 3.1 §16.3.2): "Invokes a transformation using a
/// dynamically-loaded XSLT stylesheet." Declared and not implemented
/// until plan-0028 S2 (114 QT3 universe cases).
///
/// The PROCESSOR is the host's. Everything the function means — the
/// option map, the invocation, the delivery of each result — is an XSLT
/// processor's business, and the one this package has is the XSLT
/// module, which depends on this one. So the call goes to
/// `XPathEnvironment.transformer` (the XSLT module installs
/// `FnTransform.transform` in every stylesheet's environment, and the
/// QT3 harness in its own), as fn:serialize's markup goes to
/// `serializer`. With none installed the answer is the REC's for exactly
/// this: FOXT0001, no suitable XSLT processor is available.
extension FunctionLibrary {

    static let transformFunctions: [FunctionEntry] = [
        FunctionEntry(localName: "transform", minArity: 1, maxArity: 1) { args, env in
            guard args[0].count == 1, case .map(let options) = args[0][0] else {
                throw XDMError(.XPTY0004, "fn:transform: $options must be a single map(*)")
            }
            guard let transformer = env.transformer else {
                throw XDMError(.FOXT0001, "fn:transform: no XSLT processor is installed "
                               + "(XPathEnvironment.transformer)")
            }
            return [.map(try transformer(options, env))]
        },
    ]
}
