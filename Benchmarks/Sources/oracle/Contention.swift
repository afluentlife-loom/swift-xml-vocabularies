import Foundation
import XDM
import XPath

/// Sustained load for a PROFILER to sample (MODE=contention).
///
/// The question this exists to answer: when eight threads query ONE
/// shared document, what are they actually waiting on? The 8-thread
/// numbers say shared 1.1x against separate 6.3x, and reasoning about
/// the cause has been wrong once already — so this runs the two cases
/// long enough that a profile can name the contended thing instead of
/// inferring it.
///
///   CASE=shared    every thread queries the SAME sealed document
///   CASE=separate  every thread queries its OWN document (the control)
///   SECONDS        how long to keep the load up (default 12)
func runContention() throws {
    let path = ProcessInfo.processInfo.environment["SOURCE"]!
    let which = ProcessInfo.processInfo.environment["CASE"] ?? "shared"
    let seconds = Double(ProcessInfo.processInfo.environment["SECONDS"] ?? "12")!
    let bytes = [UInt8](try Data(contentsOf: URL(fileURLWithPath: path)))
    let w = "http://schemas.openxmlformats.org/wordprocessingml/2006/main"
    let ir = try XPathParser.parse("count(//w:p)", namespaces: ["w": w])
    let threads = 8

    // The DOCUMENTS are held for the run — nodes borrow them.
    var owned: [ScaffoldDocument] = []
    let roots: [SliceNode]
    if which == "separate" {
        for _ in 0..<threads { owned.append(try ScaffoldLoader.load(bytes: bytes)) }
        roots = owned.map(\.root)
    } else {
        let document = try ScaffoldLoader.load(bytes: bytes)
        owned.append(document)
        let sealed = document.seal()
        roots = Array(repeating: sealed.root, count: threads)
    }
    defer { _ = owned.count }

    print("CASE=\(which), \(threads) threads, \(seconds)s — profile now")
    let deadline = ProcessInfo.processInfo.systemUptime + seconds
    var rounds = 0
    while ProcessInfo.processInfo.systemUptime < deadline {
        DispatchQueue.concurrentPerform(iterations: threads) { k in
            _ = try? XPathEvaluator.eval(ir, XPathEnvironment(contextItem: .node(roots[k])))
        }
        rounds += 1
    }
    print("rounds: \(rounds)")
}
