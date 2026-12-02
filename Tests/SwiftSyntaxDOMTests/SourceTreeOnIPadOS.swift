#if os(iOS)
import Foundation
import XCTest

/// cl plan-0238: a test that reads the package's source tree by #filePath
/// runs on iPadOS only where the tree is reachable — an iPad SIMULATOR,
/// whose test process reads the Mac's disk — and skips, with what it reads
/// and why, on a device, which cannot. `ios/test-on-ipad.sh model` is the
/// simulator run with the tree moved away, so the skips are seen there.
enum SourceTree {
    static func require(_ url: URL, _ what: String) throws {
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw XCTSkip("iPadOS: \(what) — read from the package's source tree, which a device cannot reach")
        }
    }
}
#endif
