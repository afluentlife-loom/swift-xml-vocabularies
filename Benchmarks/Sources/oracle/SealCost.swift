import Foundation
import XDM
import XPath

/// What sealing a document for concurrent reading costs, and what it
/// then buys — measured rather than asserted (MODE=seal).
func runSealCost() throws {
    let path = ProcessInfo.processInfo.environment["SOURCE"]!
    let bytes = [UInt8](try Data(contentsOf: URL(fileURLWithPath: path)))
    let w = "http://schemas.openxmlformats.org/wordprocessingml/2006/main"

    func time(_ label: String, _ iterations: Int, _ body: () throws -> Void) rethrows {
        try body()
        let start = ProcessInfo.processInfo.systemUptime
        for _ in 0..<iterations { try body() }
        print(String(format: "  %-34@ %8.1f ms", label as NSString,
                     (ProcessInfo.processInfo.systemUptime - start) * 1000 / Double(iterations)))
    }

    print("\n===== seal cost (level 2) =====")
    try time("parse only", 5) { _ = try ScaffoldLoader.load(bytes: bytes) }
    try time("parse + seal", 5) {
        _ = try ScaffoldLoader.load(bytes: bytes).seal()
    }

    // A full traversal allocates the same wrappers lazily — so on a
    // document that is going to be read whole, sealing is not extra
    // work, only earlier work. This measures that claim.
    let ir = try XPathParser.parse("count(//w:p)", namespaces: ["w": w])
    let coldDocument = try ScaffoldLoader.load(bytes: bytes)
    let cold = coldDocument.root
    try time("first query, unsealed", 1) {
        _ = try XPathEvaluator.eval(ir, XPathEnvironment(contextItem: .node(cold)))
    }
    let sealedDocument = try ScaffoldLoader.load(bytes: bytes)
    let sealed = sealedDocument.seal()
    try time("first query, sealed", 1) {
        _ = try XPathEvaluator.eval(ir, XPathEnvironment(contextItem: .node(sealed.root)))
    }
    try time("repeat query, sealed", 5) {
        _ = try XPathEvaluator.eval(ir, XPathEnvironment(contextItem: .node(sealed.root)))
    }

    // N threads over ONE sealed document — the property, timed against
    // the same work done serially.
    let threads = 8
    let serialStart = ProcessInfo.processInfo.systemUptime
    for _ in 0..<threads {
        _ = try XPathEvaluator.eval(ir, XPathEnvironment(contextItem: .node(sealed.root)))
    }
    let serial = (ProcessInfo.processInfo.systemUptime - serialStart) * 1000
    let parallelStart = ProcessInfo.processInfo.systemUptime
    DispatchQueue.concurrentPerform(iterations: threads) { _ in
        _ = try? XPathEvaluator.eval(ir, XPathEnvironment(contextItem: .node(sealed.root)))
    }
    let parallel = (ProcessInfo.processInfo.systemUptime - parallelStart) * 1000
    print(String(format: "  %d queries serial %.1f ms vs concurrent %.1f ms  (%.1fx)",
                 threads, serial, parallel, serial / max(parallel, 0.0001)))

    // CONTROL: the same query, same thread count, but each thread on
    // its OWN document. If this scales and the shared one does not,
    // the limit is not the allocator in general — it is contention on
    // state the threads SHARE, i.e. the reference counts of the very
    // wrapper objects the seal pre-populates.
    var ownDocuments: [ScaffoldDocument] = []
    for _ in 0..<threads { ownDocuments.append(try ScaffoldLoader.load(bytes: bytes)) }
    let own = ownDocuments.map(\.root)
    let ownSerialStart = ProcessInfo.processInfo.systemUptime
    for k in 0..<threads {
        _ = try XPathEvaluator.eval(ir, XPathEnvironment(contextItem: .node(own[k])))
    }
    let ownSerial = (ProcessInfo.processInfo.systemUptime - ownSerialStart) * 1000
    let ownParallelStart = ProcessInfo.processInfo.systemUptime
    DispatchQueue.concurrentPerform(iterations: threads) { k in
        _ = try? XPathEvaluator.eval(ir, XPathEnvironment(contextItem: .node(own[k])))
    }
    let ownParallel = (ProcessInfo.processInfo.systemUptime - ownParallelStart) * 1000
    print(String(format: "  %d queries, SEPARATE docs: serial %.1f ms vs concurrent %.1f ms  (%.1fx)",
                 threads, ownSerial, ownParallel, ownSerial / max(ownParallel, 0.0001)))
}
