import Foundation
import XDM

/// Parse the same document N times and let the process report its peak
/// resident size. If documents are freed, peak is flat in N.
func runLeakProbe() throws {
    let path = ProcessInfo.processInfo.environment["SOURCE"]!
    let n = Int(ProcessInfo.processInfo.environment["N"] ?? "1")!
    let bytes = [UInt8](try Data(contentsOf: URL(fileURLWithPath: path)))
    for _ in 0..<n {
        let document = try ScaffoldLoader.load(bytes: bytes)
        // Touch nodes so wrappers exist, as any real use would.
        _ = document.root.children.count
        _ = document.root.stringValue.count
    }
    print("parsed \(n) documents of \(bytes.count / 1024) KB")
}
