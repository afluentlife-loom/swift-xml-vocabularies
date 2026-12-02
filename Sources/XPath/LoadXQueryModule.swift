import Foundation
import XDM

/// fn:load-xquery-module (F&O 3.1 §16.3.1): "Provides access to the
/// public functions and global variables of a dynamically loaded XQuery
/// library module." Declared and not implemented until plan-0038.
///
/// The PROCESSOR is the host's, as fn:transform's is (TransformFunction):
/// compiling and running a library module is an XQuery processor's
/// business, and the one this package has is the XQuery module, which
/// depends on this one. So the call goes to
/// `XPathEnvironment.xqueryModuleLoader`, which an XQuery module's run
/// installs, and a host may (the QT3 harness does, for the universe's
/// rows); with none the answer is the REC's for exactly this: FOQM0006,
/// no suitable XQuery processor is available.
extension FunctionLibrary {

    static let loadXQueryModuleFunctions: [FunctionEntry] = [
        FunctionEntry(localName: "load-xquery-module", minArity: 1, maxArity: 2) { args, env in
            let uri = try args[0].singletonAtomic().map { Item.atomic($0).stringValue } ?? ""
            var options = XDMMap()
            if args.count > 1 {
                guard args[1].count == 1, case .map(let given) = args[1][0] else {
                    throw XDMError(.XPTY0004, "fn:load-xquery-module: $options must be a single map(*)")
                }
                options = given
            }
            guard let loader = env.xqueryModuleLoader else {
                throw XDMError(.FOQM0006, "fn:load-xquery-module: no XQuery processor is installed "
                               + "(XPathEnvironment.xqueryModuleLoader)")
            }
            return [.map(try loader(uri, options, env))]
        },
    ]
}
