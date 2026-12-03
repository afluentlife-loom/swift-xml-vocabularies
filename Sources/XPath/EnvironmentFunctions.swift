import Foundation
import XDM

/// fn:environment-variable, fn:available-environment-variables (F&O 3.1
/// §14.6.8-9) and fn:default-language (F&O 3.1 §15.8), from the dynamic context
/// (`XPathEnvironment.environmentVariables`, `.defaultLanguage`).
/// Declared and not implemented until plan-0019 S3 (23 QT3 cases).
extension FunctionLibrary {

    static let environmentFunctions: [FunctionEntry] = [
        FunctionEntry(localName: "environment-variable", minArity: 1, maxArity: 1) { args, env in
            // $name as xs:string: exactly one string (XPTY0004 for (),
            // a number, a boolean).
            guard args[0].count == 1, let atom = try args[0].singletonAtomic() else {
                throw XDMError(.XPTY0004, "fn:environment-variable takes one xs:string")
            }
            let name: String
            switch atom.primitive {
            case .string(let s), .untypedAtomic(let s), .anyURI(let s): name = s
            default: throw XDMError(.XPTY0004, "fn:environment-variable takes an xs:string")
            }
            return env.environmentVariables[name].map { [.atomic(.string($0))] } ?? []
        },
        FunctionEntry(localName: "available-environment-variables", minArity: 0, maxArity: 0) { _, env in
            env.environmentVariables.keys.sorted().map { .atomic(.string($0)) }
        },
        FunctionEntry(localName: "default-language", minArity: 0, maxArity: 0) { _, env in
            [.atomic(.derived(.string(env.defaultLanguage), type: "language"))]
        },
    ]
}
