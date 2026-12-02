import Foundation

/// SELECTING the Unicode version: the processor setting behind
/// `XPathEnvironment.unicode` and `Transformer.unicode` (David,
/// 2026-10-22: ship the versions the W3C suites ask for, beside the
/// default).
///
/// The default (`UnicodeDatabase.shipped`) is compiled in. Every other
/// version is one bundled resource, `Resources/Unicode/ucd-<version>.bin`,
/// written by tools/unicode-tables.sh from that version's row of
/// tools/unicode-pins.tsv and decoded the first time a run asks for it —
/// so a version no run uses costs its file's bytes and nothing else, and
/// adding one is a pinned row and a regeneration, with no Swift to change.
/// The versions shipped are what the bundle holds; asking for any other is
/// refused by name (`UnicodeVersionUnavailable`), never answered from a
/// near version.
extension UnicodeDatabase {
    /// The database for `version`: the default, or a bundled version,
    /// loaded once per process.
    public static func forVersion(_ version: UnicodeVersion) throws -> UnicodeDatabase {
        if version == shipped.version { return shipped }
        return try bundled.database(version)
    }

    /// The database for a version written as the catalogues write it:
    /// `6.0` is 6.0.0.
    public static func forVersion(_ text: String) throws -> UnicodeDatabase {
        guard let version = UnicodeVersion(parsing: text) else {
            throw UnicodeVersionUnavailable(requested: text, available: availableVersions)
        }
        return try forVersion(version)
    }

    /// Every version a run may ask for, ascending: the default and the
    /// bundled resources.
    public static var availableVersions: [UnicodeVersion] {
        Set(bundled.versions + [shipped.version]).sorted()
    }

    private static let bundled = BundledUnicodeDatabases()
}

/// A Unicode version this package does not ship. The settings that take a
/// version refuse it rather than answer from another version's tables.
public struct UnicodeVersionUnavailable: Error, CustomStringConvertible {
    public let requested: String
    public let available: [UnicodeVersion]
    public var description: String {
        "Unicode \(requested) is not shipped (available: "
            + available.map(\.description).joined(separator: ", ") + ")"
    }
}

extension UnicodeVersion {
    /// `6`, `6.0` or `6.0.0`; nil for anything else.
    public init?(parsing text: String) {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
        guard (1...3).contains(parts.count), parts.allSatisfy({ ($0 ?? -1) >= 0 }) else { return nil }
        let numbers = parts.compactMap { $0 } + Array(repeating: 0, count: 3 - parts.count)
        self.init(numbers[0], numbers[1], numbers[2])
    }
}

/// The bundled versions, decoded on first use and kept for the process: a
/// decoded database is immutable, so every run may share it.
final class BundledUnicodeDatabases: @unchecked Sendable {
    private let lock = NSLock()
    private var loaded: [UnicodeVersion: UnicodeDatabase] = [:]

    /// What the bundle holds, by file name. Paths, not URLs: swift-corelibs
    /// Foundation (Linux, Android) answers `urls(forResourcesWithExtension:)`
    /// with `[NSURL]?` where Darwin's answers `[URL]?`, and `paths` is one
    /// type on both (plan-0011 S1).
    let versions: [UnicodeVersion] = Bundle.module.paths(forResourcesOfType: "bin",
                                                         inDirectory: "Unicode")
        .compactMap { path in
            let name = URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
            return name.hasPrefix("ucd-") ? UnicodeVersion(parsing: String(name.dropFirst(4))) : nil
        }

    func database(_ version: UnicodeVersion) throws -> UnicodeDatabase {
        lock.lock()
        defer { lock.unlock() }
        if let database = loaded[version] { return database }
        guard versions.contains(version),
              let url = Bundle.module.url(forResource: "ucd-\(version)", withExtension: "bin",
                                          subdirectory: "Unicode")
        else {
            throw UnicodeVersionUnavailable(requested: version.description,
                                            available: UnicodeDatabase.availableVersions)
        }
        let tables = try UnicodeTableData(decoding: Array(try Data(contentsOf: url)))
        guard tables.version == version else {
            throw UnicodeTableData.Malformed(description: "\(url.lastPathComponent) holds Unicode \(tables.version)")
        }
        let database = UnicodeDatabase(tables)
        loaded[version] = database
        return database
    }
}
