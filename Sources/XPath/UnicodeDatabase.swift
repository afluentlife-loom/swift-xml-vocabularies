/// A Unicode version, as the Character Database numbers its releases.
public struct UnicodeVersion: Hashable, Comparable, Sendable, CustomStringConvertible {
    public let major: Int
    public let minor: Int
    public let update: Int

    public init(_ major: Int, _ minor: Int, _ update: Int) {
        self.major = major
        self.minor = minor
        self.update = update
    }

    public var description: String { "\(major).\(minor).\(update)" }

    public static func < (a: UnicodeVersion, b: UnicodeVersion) -> Bool {
        (a.major, a.minor, a.update) < (b.major, b.minor, b.update)
    }
}

/// One version's tables, as tools/unicode-tables.py writes them: the
/// source facts of UnicodeData.txt, CompositionExclusions.txt and
/// Blocks.txt, and nothing derived. The generated `enum` of the DEFAULT
/// version conforms; nothing else should (every other version is a
/// bundled resource, decoded into `UnicodeTableData`).
protocol UnicodeTableSet {
    static var version: UnicodeVersion { get }
    /// SHA-256 of UnicodeData.txt, CompositionExclusions.txt, Blocks.txt.
    static var sourceHashes: [String] { get }
    static var categoryNames: [String] { get }
    static var categoryRunStarts: [UInt32] { get }
    static var categoryRunIDs: [UInt8] { get }
    static var blockStarts: [UInt32] { get }
    static var blockEnds: [UInt32] { get }
    static var blockNames: [String] { get }
    static var combiningClassCodes: [UInt32] { get }
    static var combiningClassValues: [UInt8] { get }
    static var decompositionCodes: [UInt32] { get }
    static var decompositionEntries: [UInt32] { get }
    static var decompositionData: [UInt32] { get }
    static var compositionExclusions: [UInt32] { get }
}

/// One version's tables as values: what a compiled `UnicodeTableSet`
/// holds, and what a bundled resource decodes to — so the two formats
/// meet in ONE type, and `UnicodeDatabase` reads only this.
struct UnicodeTableData: Equatable, Sendable {
    var version: UnicodeVersion
    var sourceHashes: [String]
    var categoryNames: [String]
    var categoryRunStarts: [UInt32]
    var categoryRunIDs: [UInt8]
    var blockStarts: [UInt32]
    var blockEnds: [UInt32]
    var blockNames: [String]
    var combiningClassCodes: [UInt32]
    var combiningClassValues: [UInt8]
    var decompositionCodes: [UInt32]
    /// offset << 8 | length into `decompositionData`, bit 31 set for a
    /// compatibility mapping.
    var decompositionEntries: [UInt32]
    var decompositionData: [UInt32]
    var compositionExclusions: [UInt32]

    init<T: UnicodeTableSet>(_ tables: T.Type) {
        version = T.version
        sourceHashes = T.sourceHashes
        categoryNames = T.categoryNames
        categoryRunStarts = T.categoryRunStarts
        categoryRunIDs = T.categoryRunIDs
        blockStarts = T.blockStarts
        blockEnds = T.blockEnds
        blockNames = T.blockNames
        combiningClassCodes = T.combiningClassCodes
        combiningClassValues = T.combiningClassValues
        decompositionCodes = T.decompositionCodes
        decompositionEntries = T.decompositionEntries
        decompositionData = T.decompositionData
        compositionExclusions = T.compositionExclusions
    }

    struct Malformed: Error, CustomStringConvertible {
        let description: String
    }

    /// The `bundled` format tools/unicode-tables.py writes (its
    /// `encode_data` states the layout): unsigned LEB128 varints, strings
    /// as length + UTF-8, ascending lists delta-coded.
    init(decoding bytes: [UInt8]) throws {
        var r = Reader(bytes: bytes)
        try r.literal("XVUCD1\n")
        version = UnicodeVersion(Int(try r.varint()), Int(try r.varint()), Int(try r.varint()))
        sourceHashes = [try r.string(), try r.string(), try r.string()]
        var names: [String] = []
        for _ in 0..<Int(try r.varint()) { names.append(try r.string()) }
        categoryNames = names
        categoryRunStarts = try r.ascending()
        categoryRunIDs = try r.raw(categoryRunStarts.count)
        guard categoryRunStarts.first == 0, categoryRunIDs.allSatisfy({ Int($0) < names.count })
        else { throw r.fail("category runs") }
        var starts: [UInt32] = [], ends: [UInt32] = []
        names = []
        var previous: UInt32 = 0
        for _ in 0..<Int(try r.varint()) {
            let start = previous + (try r.varint())
            starts.append(start)
            ends.append(start + (try r.varint()))
            names.append(try r.string())
            previous = start
        }
        (blockStarts, blockEnds, blockNames) = (starts, ends, names)
        combiningClassCodes = try r.ascending()
        combiningClassValues = try r.raw(combiningClassCodes.count)
        decompositionCodes = try r.ascending()
        var shapes: [UInt32] = []
        for _ in decompositionCodes { shapes.append(try r.varint()) }
        var entries: [UInt32] = [], data: [UInt32] = []
        for shape in shapes {
            let length = shape >> 1
            guard length < 256, data.count < 1 << 23 else { throw r.fail("decomposition shape") }
            entries.append(UInt32(data.count) << 8 | length | (shape & 1 == 1 ? 0x8000_0000 : 0))
            for _ in 0..<length { data.append(try r.varint()) }
        }
        (decompositionEntries, decompositionData) = (entries, data)
        compositionExclusions = try r.ascending()
        try r.literal("END")
        guard r.at == bytes.count else { throw r.fail("trailing bytes") }
    }

    private struct Reader {
        let bytes: [UInt8]
        var at = 0

        func fail(_ what: String) -> Malformed {
            Malformed(description: "Unicode table data: \(what) at byte \(at)")
        }

        mutating func literal(_ text: String) throws {
            let expected = Array(text.utf8)
            guard at + expected.count <= bytes.count, Array(bytes[at..<(at + expected.count)]) == expected
            else { throw fail("expected \(text.debugDescription)") }
            at += expected.count
        }

        mutating func varint() throws -> UInt32 {
            var value: UInt64 = 0, shift: UInt64 = 0
            while true {
                guard at < bytes.count, shift < 35 else { throw fail("truncated varint") }
                let byte = bytes[at]
                at += 1
                value |= UInt64(byte & 0x7F) << shift
                if byte & 0x80 == 0 { break }
                shift += 7
            }
            guard value <= UInt64(UInt32.max) else { throw fail("varint out of range") }
            return UInt32(value)
        }

        mutating func raw(_ count: Int) throws -> [UInt8] {
            guard at + count <= bytes.count else { throw fail("truncated bytes") }
            defer { at += count }
            return Array(bytes[at..<(at + count)])
        }

        mutating func string() throws -> String {
            let utf8 = try raw(Int(try varint()))
            let text = String(decoding: utf8, as: UTF8.self)
            guard Array(text.utf8) == utf8 else { throw fail("bad UTF-8") }
            return text
        }

        mutating func ascending() throws -> [UInt32] {
            let count = Int(try varint())
            var values: [UInt32] = []
            values.reserveCapacity(count)
            var previous: UInt32 = 0
            for _ in 0..<count {
                let (next, overflow) = previous.addingReportingOverflow(try varint())
                guard !overflow else { throw fail("ascending list overflows") }
                values.append(next)
                previous = next
            }
            return values
        }
    }
}

/// The Unicode Character Database the engine answers from — THE SEAM for
/// the Unicode version (David, 2026-10-22: pin one version, "but don't
/// close the door to backwards compatibility").
///
/// The version is implementation-defined wherever the specs reach Unicode
/// (F&O 3.1 §5.4.6 for fn:normalize-unicode; F&O 3.1 §5.6.1 and XSD 1.1
/// Part 2 Appendix G for the regex categories and blocks), so it is a
/// value here, not a constant: a run reads it from its environment
/// (`XPathEnvironment.unicode`), and the default is `shipped`. A table
/// set exists per row of tools/unicode-pins.tsv: the default compiled in
/// (`UnicodeTables_<version>`), every other version a bundled resource
/// that `forVersion` loads on first use (UnicodeVersions.swift). Another
/// version is a new pinned row and a regenerated set, not a change here.
///
/// A class rather than a struct so the environment, which is copied at
/// every change of focus, carries one reference and not fourteen arrays.
public final class UnicodeDatabase: Sendable {

    /// THE DEFAULT, and the only line in the engine that names a version:
    /// Unicode 15.1.0, the version the CL engine pins
    /// (tools/fn40-unicode-tables.sh) so both sides answer alike. Compiled
    /// in, so a run that asks for no version needs no resource bundle.
    public static let shipped = UnicodeDatabase(UnicodeTables_15_1_0.self)

    public let version: UnicodeVersion
    /// What the tables were generated from (UnicodeData, CompositionExclusions, Blocks).
    let sourceHashes: [String]

    private let categoryNames: [String]
    private let categoryRunStarts: [UInt32]
    private let categoryRunIDs: [UInt8]
    private let blockStarts: [UInt32]
    private let blockEnds: [UInt32]
    private let blockNames: [String]
    private let combiningClassCodes: [UInt32]
    private let combiningClassValues: [UInt8]
    private let decompositionCodes: [UInt32]
    private let decompositionEntries: [UInt32]
    private let decompositionData: [UInt32]
    /// CompositionExclusions.txt as listed (the full exclusion set adds the
    /// derivable rows: see `composites`).
    let listedExclusions: Set<UInt32>
    /// first << 32 | second -> the primary composite (UAX #15 §3: a
    /// canonical decomposition of two, not excluded).
    private let composites: [UInt64: UInt32]
    /// The second characters of the canonical two-character mappings of
    /// characters not in CompositionExclusions.txt (F&O 3.1 §5.4.6's first
    /// kind of composing character).
    private let composingSeconds: Set<UInt32>
    /// Blocks.txt names compared loosely (UAX #44 LM3), to their indices:
    /// more than one where a file names a block twice (3.1.0's three
    /// Private Use ranges and two Specials).
    private let blockIndex: [String: [Int]]

    convenience init<T: UnicodeTableSet>(_ tables: T.Type) {
        self.init(UnicodeTableData(tables))
    }

    init(_ tables: UnicodeTableData) {
        version = tables.version
        sourceHashes = tables.sourceHashes
        categoryNames = tables.categoryNames
        categoryRunStarts = tables.categoryRunStarts
        categoryRunIDs = tables.categoryRunIDs
        blockStarts = tables.blockStarts
        blockEnds = tables.blockEnds
        blockNames = tables.blockNames
        combiningClassCodes = tables.combiningClassCodes
        combiningClassValues = tables.combiningClassValues
        decompositionCodes = tables.decompositionCodes
        decompositionEntries = tables.decompositionEntries
        decompositionData = tables.decompositionData
        listedExclusions = Set(tables.compositionExclusions)

        // UAX #15 §5 (Full Composition Exclusion): the listed exclusions,
        // the singletons, and the non-starter decompositions — the last two
        // derived here from UnicodeData rather than read from
        // DerivedNormalizationProps, so the table set stays source facts.
        var composites: [UInt64: UInt32] = [:]
        var composingSeconds: Set<UInt32> = []
        let ccc = Dictionary(uniqueKeysWithValues: zip(tables.combiningClassCodes, tables.combiningClassValues))
        for (index, code) in tables.decompositionCodes.enumerated() {
            let entry = tables.decompositionEntries[index]
            guard entry & 0x8000_0000 == 0, entry & 0xFF == 2 else { continue }
            let offset = Int((entry & 0x7FFF_FFFF) >> 8)
            let first = tables.decompositionData[offset], second = tables.decompositionData[offset + 1]
            if !listedExclusions.contains(code) { composingSeconds.insert(second) }
            if listedExclusions.contains(code) || (ccc[code] ?? 0) != 0 || (ccc[first] ?? 0) != 0 {
                continue
            }
            composites[UInt64(first) << 32 | UInt64(second)] = code
        }
        self.composites = composites
        self.composingSeconds = composingSeconds
        var blockIndex: [String: [Int]] = [:]
        for (index, name) in tables.blockNames.enumerated() {
            blockIndex[Self.looseName(name), default: []].append(index)
        }
        self.blockIndex = blockIndex
    }

    // MARK: - General categories

    /// The two-letter general category of `code` (Cn for an unassigned one).
    public func generalCategory(_ code: UInt32) -> String {
        categoryNames[Int(categoryRunIDs[Self.run(containing: code, in: categoryRunStarts)])]
    }

    /// The code points whose category is `name` — a two-letter category or
    /// a one-letter major class — as sorted, disjoint ranges; nil for any
    /// other name.
    public func categoryRanges(_ name: String) -> [ClosedRange<UInt32>]? {
        let matching: (String) -> Bool
        switch name.count {
        case 1: matching = { $0.hasPrefix(name) }
        case 2: matching = { $0 == name }
        default: return nil
        }
        let wanted = Set(categoryNames.indices.filter { matching(categoryNames[$0]) }.map(UInt8.init))
        guard !wanted.isEmpty else { return nil }
        var ranges: [ClosedRange<UInt32>] = []
        for run in categoryRunStarts.indices where wanted.contains(categoryRunIDs[run]) {
            let end = run + 1 < categoryRunStarts.count ? categoryRunStarts[run + 1] - 1 : 0x10FFFF
            if let last = ranges.last, last.upperBound + 1 == categoryRunStarts[run] {
                ranges[ranges.count - 1] = last.lowerBound...end
            } else {
                ranges.append(categoryRunStarts[run]...end)
            }
        }
        return ranges
    }

    // MARK: - Blocks

    /// The Blocks.txt block `name` names, compared loosely as UAX #44 LM3
    /// compares property values (case, spaces, `-` and `_` ignored), so
    /// `BasicLatin`, `basic_latin` and `Basic Latin` are one name. Its
    /// ranges in order: one, except where the file lists a name more than
    /// once (3.1.0, as XSD 1.0 Appendix F does).
    public func block(named name: String) -> (name: String, ranges: [ClosedRange<UInt32>])? {
        guard let indices = blockIndex[Self.looseName(name)] else { return nil }
        return (blockNames[indices[0]], indices.map { blockStarts[$0]...blockEnds[$0] })
    }

    /// The block holding `code`, or nil (No_Block).
    public func block(containing code: UInt32) -> String? {
        guard let first = blockStarts.first, code >= first else { return nil }
        let index = Self.run(containing: code, in: blockStarts)
        return code <= blockEnds[index] ? blockNames[index] : nil
    }

    static func looseName(_ name: String) -> String {
        String(name.unicodeScalars.filter { $0 != " " && $0 != "-" && $0 != "_" }
            .map(Character.init)).lowercased()
    }

    // MARK: - Normalization data

    /// The canonical combining class of `code` (0 for most).
    public func combiningClass(_ code: UInt32) -> UInt8 {
        guard let index = Self.exact(code, in: combiningClassCodes) else { return 0 }
        return combiningClassValues[index]
    }

    /// The decomposition mapping UnicodeData lists for `code` — Hangul
    /// syllables are algorithmic and not listed — and whether it is a
    /// compatibility (tagged) mapping.
    public func decomposition(_ code: UInt32) -> (compatibility: Bool, scalars: ArraySlice<UInt32>)? {
        guard let index = Self.exact(code, in: decompositionCodes) else { return nil }
        let entry = decompositionEntries[index]
        let offset = Int((entry & 0x7FFF_FFFF) >> 8), length = Int(entry & 0xFF)
        return (entry & 0x8000_0000 != 0, decompositionData[offset..<(offset + length)])
    }

    /// The primary composite of `first` + `second`, if there is one.
    public func composite(_ first: UInt32, _ second: UInt32) -> UInt32? {
        composites[UInt64(first) << 32 | UInt64(second)]
    }

    /// A composing character (F&O 3.1 §5.4.6): the second character of the
    /// canonical decomposition mapping of some character not in the
    /// Composition Exclusion Table, or one of nonzero combining class.
    public func isComposing(_ code: UInt32) -> Bool {
        combiningClass(code) != 0 || composingSeconds.contains(code)
    }

    // MARK: - Search

    /// The index of the last start <= code (starts sorted, starts[0] <= code).
    private static func run(containing code: UInt32, in starts: [UInt32]) -> Int {
        var lo = 0, hi = starts.count - 1
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if starts[mid] <= code { lo = mid } else { hi = mid - 1 }
        }
        return lo
    }

    private static func exact(_ code: UInt32, in sorted: [UInt32]) -> Int? {
        var lo = 0, hi = sorted.count - 1
        while lo <= hi {
            let mid = (lo + hi) / 2
            if sorted[mid] < code { lo = mid + 1 } else if sorted[mid] > code { hi = mid - 1 } else { return mid }
        }
        return nil
    }
}
