import XCTest
import Foundation
import XDM
@testable import XPath
import XQuery
import XQueryParser

/// fn:load-xquery-module from a thread with an iOS app's main-thread stack
/// (cl plan-0387). The loader compiled the library module on its CALLER's
/// stack, and the generated reader's descent over a short module takes
/// more than 1 MB in a debug build (the QT3 universe's: 171 KB to 2.4 MB):
/// the iPad's QT3 runs, evaluating on XCTest's main thread (1008 KB there,
/// 8 MB on macOS), died with "Thread stack size exceeded" in the reader. The
/// module is now read on the parser's stack whatever thread calls.
final class LoadXQueryModuleStackTests: XCTestCase {

    static let library = """
    module namespace m = "urn:plan-0154";
    declare variable $m:v := (1 to 3) ! (if (. mod 2 = 0)
        then string-join(for $i in 1 to . return string(($i * 2 + 1) idiv 1), ',') else ());
    declare function m:f($x as xs:integer) as xs:integer { ($x + 1) * 2 };
    """

    /// The answer, evaluated on a thread whose stack is STACK bytes.
    static func load(onStack stack: Int) -> String {
        final class Answer: @unchecked Sendable { var text = "" }
        let answer = Answer()
        let done = DispatchSemaphore(value: 0)
        let thread = Thread {
            do {
                var context = XQueryStaticContext()
                context.moduleTexts = { uri, _ in
                    uri == "urn:plan-0154" ? [XQueryModuleText(text: library, baseURI: nil)] : []
                }
                var env = XPathEnvironment()
                env.xqueryModuleLoader = XQueryModule.moduleLoader(context)
                let ir = try XPathParser.parse(
                    "load-xquery-module('urn:plan-0154') ! (map:size(?functions), map:size(?variables))")
                answer.text = try XPathEvaluator.eval(ir, env).map(\.stringValue)
                    .joined(separator: " ")
            } catch {
                answer.text = "error: \(error)"
            }
            done.signal()
        }
        thread.stackSize = stack
        thread.start()
        done.wait()
        return answer.text
    }

    func testALibraryModuleLoadsFromAThreadWithAOneMegabyteStack() {
        XCTAssertEqual(Self.load(onStack: 1 << 20), "1 1")
    }

    /// A parser's stack the system will not create (the address space has
    /// no room for its 512 MB) is ReadError "internal" at once — where
    /// until cl plan-0387 the reader waited for ever for a Thread that never
    /// started, as the XSLT deep stack did on the iPad.
    func testAParserStackThatCannotBeMadeIsAnErrorNotAWait() {
        final class Outcome: @unchecked Sendable { var error: Error? }
        let outcome = Outcome()
        let go = DispatchSemaphore(value: 0)
        let done = DispatchSemaphore(value: 0)
        Thread.detachNewThread {
            go.wait()
            do { _ = try XQueryReader.read("1", mode: .xpath) } catch { outcome.error = error }
            done.signal()
        }
        var regions: [(vm_address_t, vm_size_t)] = []
        regions.reserveCapacity(4096)
        for size in [1 << 40, 1 << 36, 1 << 32, XQueryReader.stackSize] {
            while regions.count < regions.capacity {
                var address: vm_address_t = 0
                guard vm_allocate(mach_task_self_, &address, vm_size_t(size), VM_FLAGS_ANYWHERE) == KERN_SUCCESS
                else { break }
                regions.append((address, vm_size_t(size)))
            }
        }
        go.signal()
        let ended = done.wait(timeout: .now() + 30)
        for (address, size) in regions { vm_deallocate(mach_task_self_, address, size) }
        XCTAssertEqual(ended, .success, "reading on a parser's stack that cannot be made did not end in 30 s")
        XCTAssertEqual((outcome.error as? ReadError)?.code, "internal", "\(String(describing: outcome.error))")
    }
}
