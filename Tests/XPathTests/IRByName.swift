@testable import XPath
import XDM

/// Building IR by NAME, for tests written before function identity was
/// interned.
///
/// The IR carries a `FunctionID` now: a call is resolved when the
/// expression is parsed, and there is no name left in the tree to
/// resolve later. These tests construct IR directly rather than
/// parsing it, so they need the same resolution the parser performs —
/// against `FunctionSpace.builtins`, which is the space every one of
/// them was implicitly written against.
///
/// It is deliberately a TEST helper and not a convenience on `XPathIR`:
/// a by-name constructor in the library would be a second front door
/// to resolution, and the point of the arc is that there is one.
/// `fatalError` rather than a thrown error because a test that names a
/// function which does not exist has a bug in the test.
extension XPathIR {

    static func call(_ namespaceURI: String, _ localName: String,
                     _ arguments: [XPathIR]) -> XPathIR {
        .functionCall(id(namespaceURI, localName, arguments.count), arguments: arguments)
    }

    static func fnCall(_ localName: String, _ arguments: [XPathIR]) -> XPathIR {
        call(fnNamespace, localName, arguments)
    }

    static func reference(_ namespaceURI: String, _ localName: String,
                          arity: Int) -> XPathIR {
        .namedFunctionRef(id(namespaceURI, localName, arity), arity: arity)
    }

    static func id(_ namespaceURI: String, _ localName: String, _ arity: Int) -> FunctionID {
        guard let id = FunctionSpace.builtins.resolve(namespace: namespaceURI,
                                                      localName: localName, arity: arity)
        else {
            fatalError("no function \(namespaceURI)#\(localName)#\(arity) in the built-in "
                       + "space — the test names a function this engine does not have")
        }
        return id
    }
}
