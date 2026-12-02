import XCTest
import Foundation
import XQueryParser
#if canImport(CryptoKit)
import CryptoKit
#endif

/// plan-0042 S1: the committed exports and the supplements this port
/// carries are FROZEN (David, 2026-10-29: the ports may be independent of
/// CL validation for their supplements "to the extent that these are
/// frozen and any change should trigger a more general enquiry").
/// Tests/frozen-exports.json pins each file's SHA-256, the corpus digest
/// it carries or was derived from, and, for a supplement, the SHA-256 of
/// each export it was written against. Any difference FAILS here, naming
/// the file and both digests. Nothing regenerates a frozen file or its
/// pin: a red here is the start of an enquiry, not a pin to update.
final class FrozenExportTests: XCTestCase {
    static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    static let manifest = root.appendingPathComponent("Tests/frozen-exports.json")

    struct Entry: Decodable {
        struct Source: Decodable { let path: String; let sha256: String }
        let path: String
        let kind: String
        let sha256: String
        let corpus: String?
        let derivedFrom: [Source]?
        let optional: Bool?
        /// A DIRECTORY's files (plan-0046 S3), each path relative to the
        /// entry's: every file pinned, none added, none missing. `sha256' is
        /// then the tree digest (Self.treeDigest).
        let tree: [Source]?
        /// The scripts in this repository that wrote the file (plan-0046 S3),
        /// each pinned to its source's SHA-256: a changed generator is an
        /// enquiry too, before anything is regenerated with it.
        let generatedBy: [Source]?
        /// The row of the vendored export manifest (Tests/export-manifest.json)
        /// this file was copied from (plan-0065 S6), byte for byte: no row
        /// carries a patch (plan-0071 S1, plan-0065's on FunctionTable gone).
        let exportPath: String?
        /// The export files this one was generated from (plan-0094 S2): each
        /// a manifest path and the SHA-256 the file was written from, which
        /// the file itself names (FunctionSignatures40's banner names its
        /// draft's) and the vendored manifest's row of that path must equal.
        let derivedFromExport: [Source]?

        init(path: String, kind: String, sha256: String, corpus: String?, derivedFrom: [Source]?,
             optional: Bool?, tree: [Source]? = nil, generatedBy: [Source]? = nil,
             exportPath: String? = nil, derivedFromExport: [Source]? = nil) {
            self.path = path
            self.kind = kind
            self.sha256 = sha256
            self.corpus = corpus
            self.derivedFrom = derivedFrom
            self.optional = optional
            self.tree = tree
            self.generatedBy = generatedBy
            self.exportPath = exportPath
            self.derivedFromExport = derivedFromExport
        }

        enum CodingKeys: String, CodingKey {
            case path, kind, sha256, corpus, optional, tree
            case derivedFrom = "derived-from"
            case generatedBy = "generated-by"
            case exportPath = "export-path"
            case derivedFromExport = "derived-from-export"
        }
    }

    struct Manifest: Decodable { let files: [Entry] }

    /// The SHA-256 of a file, in lower-case hex.
    static func sha256(_ url: URL) throws -> String {
        #if canImport(CryptoKit)
        let digest = SHA256.hash(data: try Data(contentsOf: url, options: .mappedIfSafe))
        return digest.map { String(format: "%02x", $0) }.joined()
        #else
        throw XCTSkip("no CryptoKit on this platform")
        #endif
    }

    /// The corpus digest an export names in its head (`"corpus":"…"`), or
    /// nil when it names none. qt4-xpath-oracle.json names its corpus as an
    /// object (`"corpus":{"name":…,"commit":…,"digest":…}`): that is
    /// NAME-COMMIT12, the corpus cache's own name for it (plan-0046 S1).
    static func corpusField(_ url: URL) throws -> String? {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let head = String(decoding: handle.readData(ofLength: 4096), as: UTF8.self)
        func string(_ key: String, in text: Substring) -> String? {
            guard let k = text.range(of: "\"\(key)\":\"") else { return nil }
            let rest = text[k.upperBound...]
            return rest.firstIndex(of: "\"").map { String(rest[..<$0]) }
        }
        if let key = head.range(of: #""corpus":{"#) {
            let rest = head[key.upperBound...]
            let object = rest[..<(rest.firstIndex(of: "}") ?? rest.endIndex)]
            guard let name = string("name", in: object), let commit = string("commit", in: object) else { return nil }
            return "\(name)-\(commit.prefix(12))"
        }
        return string("corpus", in: head[...])
    }

    /// The regular files under DIRECTORY, by path relative to it, sorted.
    static func files(under directory: URL) -> [String] {
        let base = directory.standardizedFileURL.path
        guard let walk = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: [.isRegularFileKey]) else {
            return []
        }
        var out: [String] = []
        for case let url as URL in walk {
            guard (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { continue }
            let path = url.standardizedFileURL.path
            out.append(String(path.dropFirst(base.count + 1)))
        }
        return out.sorted()
    }

    /// A directory's digest: the SHA-256 of its `SHA256  PATH' lines
    /// (shasum's), sorted by path.
    static func treeDigest(_ listing: [(String, String)]) -> String {
        #if canImport(CryptoKit)
        let text = listing.sorted { $0.0 < $1.0 }.map { "\($0.1)  \($0.0)\n" }.joined()
        return SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
        #else
        return ""
        #endif
    }

    /// Every way FILE may differ from its pin, one line each.
    static func problems(_ entry: Entry, root: URL = root) throws -> [String] {
        let url = root.appendingPathComponent(entry.path)
        guard FileManager.default.fileExists(atPath: url.path) else {
            return entry.optional == true ? [] : ["\(entry.path): MISSING (pinned sha256 \(entry.sha256))"]
        }
        var out: [String] = []
        for script in entry.generatedBy ?? [] {
            let s = root.appendingPathComponent(script.path)
            guard FileManager.default.fileExists(atPath: s.path) else {
                out.append("\(entry.path): GENERATED BY \(script.path), which is MISSING (pinned sha256 \(script.sha256))")
                continue
            }
            let now = try sha256(s)
            if now != script.sha256 {
                out.append("\(entry.path): GENERATED BY \(script.path), which CHANGED: pinned sha256 \(script.sha256), actual \(now)")
            }
        }
        if let tree = entry.tree {
            let present = Set(files(under: url))
            var listing: [(String, String)] = []
            for f in tree {
                let file = "\(entry.path)/\(f.path)"
                guard present.contains(f.path) else {
                    out.append("\(file): MISSING (pinned sha256 \(f.sha256))")
                    continue
                }
                let actual = try sha256(url.appendingPathComponent(f.path))
                listing.append((f.path, actual))
                if actual != f.sha256 {
                    out.append("\(file): CONTENT CHANGED: pinned sha256 \(f.sha256), actual \(actual)")
                }
            }
            for added in present.subtracting(tree.map(\.path)).sorted() {
                let actual = try sha256(url.appendingPathComponent(added))
                out.append("\(entry.path)/\(added): ADDED, not pinned (sha256 \(actual))")
                listing.append((added, actual))
            }
            let digest = treeDigest(listing)
            if out.isEmpty && digest != entry.sha256 {
                out.append("\(entry.path): TREE CHANGED: pinned sha256 \(entry.sha256), actual \(digest)")
            }
            return out
        }
        let actual = try sha256(url)
        if actual != entry.sha256 {
            out.append("\(entry.path): CONTENT CHANGED: pinned sha256 \(entry.sha256), actual \(actual)")
        }
        if let pinned = entry.corpus, let own = try corpusField(url), own != pinned {
            out.append("\(entry.path): CORPUS CHANGED: pinned corpus \(pinned), the file names \(own)")
        }
        if let sources = entry.derivedFromExport, !sources.isEmpty {
            let head = String(decoding: try FileHandle(forReadingFrom: url).readData(ofLength: 4096), as: UTF8.self)
            for source in sources where !head.contains(source.sha256) {
                out.append("\(entry.path): DERIVED FROM the export's \(source.path) at \(source.sha256), which the file does not name")
            }
        }
        for source in entry.derivedFrom ?? [] {
            let sourceURL = root.appendingPathComponent(source.path)
            guard FileManager.default.fileExists(atPath: sourceURL.path) else {
                out.append("\(entry.path): DERIVED FROM \(source.path), which is MISSING (pinned sha256 \(source.sha256))")
                continue
            }
            let now = try sha256(sourceURL)
            if now != source.sha256 {
                out.append("\(entry.path): DERIVED FROM \(source.path), which CHANGED: pinned sha256 \(source.sha256), actual \(now)")
            }
            if let pinned = entry.corpus, let theirs = try corpusField(sourceURL), theirs != pinned {
                out.append("\(entry.path): DERIVED FROM \(source.path), whose CORPUS CHANGED: pinned \(pinned), it names \(theirs)")
            }
        }
        return out
    }

    static func loadManifest() throws -> Manifest {
        try JSONDecoder().decode(Manifest.self, from: Data(contentsOf: manifest))
    }

    // MARK: - The export's own manifest (plan-0065 S6)

    /// The CL export's export-manifest.json (cl plan-0054 S4), vendored.
    static let exportManifest = root.appendingPathComponent("Tests/export-manifest.json")

    struct ExportManifest: Decodable {
        struct Engine: Decodable { let revision: String; let short: String; let dirty: Bool }
        struct Row: Decodable { let path: String; let sha256: String; let bytes: Int; let kind: String }
        let format: String
        let engine: Engine
        let files: [Row]
    }

    /// Every way a frozen row with an "export-path" disagrees with the
    /// manifest's row of that path, one line each.
    static func manifestProblems(_ entries: [Entry], _ manifest: ExportManifest, root: URL = root) throws -> [String] {
        let rows = Dictionary(manifest.files.map { ($0.path, $0) }, uniquingKeysWith: { a, _ in a })
        var out: [String] = []
        for entry in entries {
            guard let path = entry.exportPath else { continue }
            guard let row = rows[path] else {
                out.append("\(entry.path): EXPORT ROW \(path) is not in the manifest")
                continue
            }
            if row.sha256 != entry.sha256 {
                out.append("\(entry.path): the manifest's \(path) is \(row.sha256), pinned \(entry.sha256)")
            }
        }
        for entry in entries {
            for source in entry.derivedFromExport ?? [] {
                guard let row = rows[source.path] else {
                    out.append("\(entry.path): DERIVED FROM the export's \(source.path), which the manifest does not carry")
                    continue
                }
                if row.sha256 != source.sha256 {
                    out.append("\(entry.path): DERIVED FROM the manifest's \(source.path) at \(row.sha256), pinned \(source.sha256)")
                }
            }
        }
        return out
    }

    /// The manifest problems known and named, each until the CL export
    /// changes (plan-0094 S2). The F&O 4.0 draft FunctionSignatures40 is
    /// written from was no file of the 750c870b export, and this list named
    /// it until the 9ab8fc91 export carried it (cl plan-0096 S2b): the line
    /// went at plan-0100 S1, and the row is held to the manifest's digest by
    /// path like any other. cl plan-0320 S2 (the re-pin to cl 798983a4)
    /// holds the qt4tests universe and its oracle at f685a747's: the new
    /// export's are the qt4tests pin 69636709 (cl plan-0228), whose new
    /// cases trap this kernel (fn-insert-before-008: Int.min as the
    /// position; the test process dies) and whose oracle this port's XPath
    /// 4.0 mode reads 60 rows of otherwise than the CL reader. Taking that
    /// corpus is cl plan-0320 R4; these two lines went with it at cl
    /// plan-0333 S2 (the re-pin to cl 6552562a), once the position
    /// arithmetic stopped trapping and XPath40ModeTests booked the 60.
    static let awaitingExport: [String] = []

    /// The manifest's rows this port does not carry, by decision: the Rust
    /// tables, the XQuery 4.0 grammar, the two XSLT pattern grammars and
    /// the Rust F&O 4.0 signature index. A
    /// new row in a later manifest is red here until it is carried or named.
    static let notCarried: Set<String> = [
        "generated/rust/arg_conventions.rs", "generated/rust/atomic_types.rs", "generated/rust/case_mapping.rs",
        "generated/rust/cast_matrix.rs", "generated/rust/collation.rs", "generated/rust/function_table.rs",
        "generated/rust/ir_vocabulary.rs", "generated/rust/lib.rs", "generated/rust/normalization.rs",
        "generated/rust/operator_table.rs", "generated/rust/spec_codes.rs",
        "xquery-grammar-40.json", "xslt-pattern-grammar-30.json", "xslt-pattern-grammar-40.json",
        // CL's F&O 4.0 signature index (cl plan-0096 S2b): the Rust file
        // Rust's. The Swift one is carried since plan-0109 S3 (cl plan-0096
        // Q4: with cl plan-0105's names and leftOut it loses no qt4 verdict
        // in declared40's place; plan-0100 S2 measured four lost on 9ab8fc91's)
        "generated/rust/function_signatures_40.rs",
    ]

    /// plan-0065 S6: every frozen row copied from the export is the
    /// manifest's row of its path; every manifest row is carried or named
    /// in `notCarried'; the export was clean, and the grammars name its
    /// revision.
    func testTheFrozenRowsAreTheExportManifests() throws {
        #if os(iOS)
        try SourceTree.require(Self.exportManifest, "Tests/export-manifest.json and the frozen files (a source check)")
        #endif
        let manifest = try JSONDecoder().decode(ExportManifest.self, from: Data(contentsOf: Self.exportManifest))
        XCTAssertEqual(manifest.format, "cl-export-manifest")
        XCTAssertFalse(manifest.engine.dirty)
        let entries = try Self.loadManifest().files
        let problems = try Self.manifestProblems(entries, manifest)
        XCTAssertEqual(problems, Self.awaitingExport, problems.joined(separator: "\n"))
        let carried = Set(entries.compactMap(\.exportPath))
        XCTAssertEqual(carried.count, 20)
        let read = Set(entries.flatMap { ($0.derivedFromExport ?? []).map(\.path) })
        XCTAssertEqual(Set(manifest.files.map(\.path)).subtracting(carried).subtracting(read), Self.notCarried)
        for grammar in [Grammar.xquery31, .xpath31, .xpath40] {
            XCTAssertEqual(grammar.engineRevision, manifest.engine.short, grammar.key)
        }
    }

    /// The check itself, on copies: a manifest digest that is not the pin's
    /// and a row the manifest lacks are each named; and a committed file
    /// that is the export's but for one character (plan-0065's patch, `['
    /// read `[:') is red against the manifest — this port carries no patch
    /// (plan-0071 S1).
    func testAManifestDisagreementIsNamed() throws {
        let scratch = FileManager.default.temporaryDirectory
            .appendingPathComponent("frozen-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: scratch) }
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        let exported = Data("a\n[\nb\n".utf8), ported = Data("a\n[:\nb\n".utf8)
        try exported.write(to: scratch.appendingPathComponent("x.json"))
        try exported.write(to: scratch.appendingPathComponent("t.swift"))
        let e = try Self.sha256(scratch.appendingPathComponent("x.json"))
        let entries = [
            Entry(path: "x.json", kind: "export", sha256: e, corpus: nil, derivedFrom: nil, optional: nil, exportPath: "x.json"),
            Entry(path: "t.swift", kind: "generated", sha256: e, corpus: nil, derivedFrom: nil, optional: nil,
                  exportPath: "g/t.swift"),
        ]
        func manifest(_ rows: [(String, String)]) throws -> ExportManifest {
            let json = #"{"format":"cl-export-manifest","engine":{"revision":"r","short":"r","dirty":false},"files":["#
                + rows.map { #"{"path":"\#($0.0)","sha256":"\#($0.1)","bytes":1,"kind":"k"}"# }.joined(separator: ",") + "]}"
            return try JSONDecoder().decode(ExportManifest.self, from: Data(json.utf8))
        }
        XCTAssertEqual(try Self.manifestProblems(entries, manifest([("x.json", e), ("g/t.swift", e)]), root: scratch), [])
        try ported.write(to: scratch.appendingPathComponent("t.swift"))
        let p = try Self.sha256(scratch.appendingPathComponent("t.swift"))
        XCTAssertEqual(try Self.manifestProblems(entries, manifest([("x.json", p)]), root: scratch), [
            "x.json: the manifest's x.json is \(p), pinned \(e)",
            "t.swift: EXPORT ROW g/t.swift is not in the manifest"])
        let patched = Entry(path: "t.swift", kind: "generated", sha256: p, corpus: nil, derivedFrom: nil, optional: nil,
                            exportPath: "g/t.swift")
        XCTAssertEqual(try Self.manifestProblems([patched], manifest([("g/t.swift", e)]), root: scratch), [
            "t.swift: the manifest's g/t.swift is \(e), pinned \(p)"])
        XCTAssertEqual(try Self.problems(entries[1], root: scratch), [
            "t.swift: CONTENT CHANGED: pinned sha256 \(e), actual \(p)"])
    }

    /// plan-0094 S2, the check itself on copies: a file derived from an
    /// export path is held to the manifest's row of that path and must name
    /// the digest it was written from; a manifest without the row, one with
    /// another digest, and a file naming another digest are each named.
    func testADerivedFromExportDisagreementIsNamed() throws {
        let scratch = FileManager.default.temporaryDirectory
            .appendingPathComponent("frozen-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: scratch) }
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        let draft = String(repeating: "a", count: 64), next = String(repeating: "b", count: 64)
        try Data("// GENERATED from the draft (sha256\n// \(draft)). Do not edit.\nlet x = 1\n".utf8)
            .write(to: scratch.appendingPathComponent("t.swift"))
        let t = try Self.sha256(scratch.appendingPathComponent("t.swift"))
        let entry = Entry(path: "t.swift", kind: "generated", sha256: t, corpus: nil, derivedFrom: nil,
                          optional: nil, derivedFromExport: [.init(path: "specs/d.xml", sha256: draft)])
        func manifest(_ rows: [(String, String)]) throws -> ExportManifest {
            let json = #"{"format":"cl-export-manifest","engine":{"revision":"r","short":"r","dirty":false},"files":["#
                + rows.map { #"{"path":"\#($0.0)","sha256":"\#($0.1)","bytes":1,"kind":"spec"}"# }.joined(separator: ",") + "]}"
            return try JSONDecoder().decode(ExportManifest.self, from: Data(json.utf8))
        }
        XCTAssertEqual(try Self.problems(entry, root: scratch), [])
        XCTAssertEqual(try Self.manifestProblems([entry], manifest([("specs/d.xml", draft)]), root: scratch), [])
        XCTAssertEqual(try Self.manifestProblems([entry], manifest([]), root: scratch), [
            "t.swift: DERIVED FROM the export's specs/d.xml, which the manifest does not carry"])
        XCTAssertEqual(try Self.manifestProblems([entry], manifest([("specs/d.xml", next)]), root: scratch), [
            "t.swift: DERIVED FROM the manifest's specs/d.xml at \(next), pinned \(draft)"])
        try Data("// GENERATED from the draft (sha256\n// \(next)). Do not edit.\nlet x = 1\n".utf8)
            .write(to: scratch.appendingPathComponent("t.swift"))
        let t2 = try Self.sha256(scratch.appendingPathComponent("t.swift"))
        XCTAssertEqual(try Self.problems(entry, root: scratch), [
            "t.swift: CONTENT CHANGED: pinned sha256 \(t), actual \(t2)",
            "t.swift: DERIVED FROM the export's specs/d.xml at \(draft), which the file does not name"])
    }

    func testEveryFrozenFileIsAsPinned() throws {
        #if os(iOS)
        try SourceTree.require(Self.manifest, "Tests/frozen-exports.json and the frozen files (a source check)")
        #endif
        let manifest = try Self.loadManifest()
        XCTAssertFalse(manifest.files.isEmpty)
        let problems = try manifest.files.flatMap { try Self.problems($0) }
        XCTAssertEqual(problems, [], """
            A frozen export or supplement differs from Tests/frozen-exports.json. \
            Do not update the pin: find what moved (the CL engine, the corpus, a tool) \
            and what every port that carries the file must do (plan-0042 D1).
            \(problems.joined(separator: "\n"))
            """)
    }

    /// The check itself, on copies: one changed byte in a file, in its
    /// source export, or in its corpus digest is named, with the digests.
    func testAChangedByteIsNamed() throws {
        let scratch = FileManager.default.temporaryDirectory
            .appendingPathComponent("frozen-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: scratch) }
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        let export = scratch.appendingPathComponent("e.json")
        let supplement = scratch.appendingPathComponent("s.json")
        try Data(#"{"format":"x","corpus":"c-1","cases":[]}"#.utf8).write(to: export)
        try Data(#"{"cases":{}}"#.utf8).write(to: supplement)
        let e = Entry(path: "e.json", kind: "export", sha256: try Self.sha256(export),
                      corpus: "c-1", derivedFrom: nil, optional: nil)
        let s = Entry(path: "s.json", kind: "supplement", sha256: try Self.sha256(supplement),
                      corpus: "c-1", derivedFrom: [.init(path: "e.json", sha256: e.sha256)], optional: nil)
        XCTAssertEqual(try Self.problems(e, root: scratch) + Self.problems(s, root: scratch), [])

        try Data(#"{"format":"x","corpus":"c-2","cases":[]}"#.utf8).write(to: export)
        let changed = try Self.sha256(export)
        XCTAssertEqual(try Self.problems(e, root: scratch), [
            "e.json: CONTENT CHANGED: pinned sha256 \(e.sha256), actual \(changed)",
            "e.json: CORPUS CHANGED: pinned corpus c-1, the file names c-2"])
        XCTAssertEqual(try Self.problems(s, root: scratch), [
            "s.json: DERIVED FROM e.json, which CHANGED: pinned sha256 \(e.sha256), actual \(changed)",
            "s.json: DERIVED FROM e.json, whose CORPUS CHANGED: pinned c-1, it names c-2"])
    }

    /// plan-0046 S3: a directory's file changed, added or removed, and a
    /// generating script changed, each named with the digests.
    func testAChangedTreeOrGeneratorIsNamed() throws {
        let scratch = FileManager.default.temporaryDirectory
            .appendingPathComponent("frozen-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: scratch) }
        let dir = scratch.appendingPathComponent("o")
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("sub"), withIntermediateDirectories: true)
        try Data("a\n".utf8).write(to: dir.appendingPathComponent("a.tsv"))
        try Data("b\n".utf8).write(to: dir.appendingPathComponent("sub/b.xml"))
        let script = scratch.appendingPathComponent("gen.sh")
        try Data("#!/bin/sh\n".utf8).write(to: script)
        let a = try Self.sha256(dir.appendingPathComponent("a.tsv"))
        let b = try Self.sha256(dir.appendingPathComponent("sub/b.xml"))
        let g = try Self.sha256(script)
        let e = Entry(path: "o", kind: "oracle", sha256: Self.treeDigest([("a.tsv", a), ("sub/b.xml", b)]),
                      corpus: nil, derivedFrom: nil, optional: nil,
                      tree: [.init(path: "a.tsv", sha256: a), .init(path: "sub/b.xml", sha256: b)],
                      generatedBy: [.init(path: "gen.sh", sha256: g)])
        XCTAssertEqual(try Self.problems(e, root: scratch), [])

        try Data("A\n".utf8).write(to: dir.appendingPathComponent("a.tsv"))
        let a2 = try Self.sha256(dir.appendingPathComponent("a.tsv"))
        try Data("c\n".utf8).write(to: dir.appendingPathComponent("c.tsv"))
        let c = try Self.sha256(dir.appendingPathComponent("c.tsv"))
        try FileManager.default.removeItem(at: dir.appendingPathComponent("sub/b.xml"))
        try Data("#!/bin/sh\nexit 1\n".utf8).write(to: script)
        let g2 = try Self.sha256(script)
        XCTAssertEqual(try Self.problems(e, root: scratch), [
            "o: GENERATED BY gen.sh, which CHANGED: pinned sha256 \(g), actual \(g2)",
            "o/a.tsv: CONTENT CHANGED: pinned sha256 \(a), actual \(a2)",
            "o/sub/b.xml: MISSING (pinned sha256 \(b))",
            "o/c.tsv: ADDED, not pinned (sha256 \(c))"])
    }
}
