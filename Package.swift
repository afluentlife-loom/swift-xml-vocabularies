// swift-tools-version: 5.9
//
// swift-xml-vocabularies — Swift kernel for the XDM / XPath 3.1 stack.
//
// The Swift side of the Hybrid: a small hand-written kernel (this
// package) plus large surfaces GENERATED from the Common Lisp engine
// (cl-xml-vocabularies), which remains the single source of semantics
// and the differential oracle.
//
// This package deliberately has NO build-time dependency on the Lisp
// project. Generated Swift is committed like any other source; the
// generator is a development-time step, never an SPM build plugin.
// `swift build` must work for anyone with only a Swift toolchain.

import PackageDescription

// Strict concurrency, on every target, permanently.
//
// The engine was audited against it on 2026-08-16 and brought to
// ZERO diagnostics: no shared mutable global state, and the one
// per-run cache that had been living in the compiled stylesheet
// (`Pattern.PatternMemo`) moved to the run that owns it. The point of
// keeping the setting is that neither can come back silently — a new
// `static var`, or a cache parked on a compiled artefact, is a
// warning at the moment it is written rather than a race found later
// by a user with two threads.
//
// Swift 6.4 found 13 more (a `static let` of a type never declared
// Sendable, two closures captured unchecked), and 8 ordinary warnings;
// cl plan-0243 brought them back to zero. A warning is only seen when its
// file is compiled, so `tools/warnings-check.sh` builds cold and fails on
// any warning from Sources/ or Tests/ — run it before landing.
//
// The TEST targets carry it too (cl plan-0301), set once after the
// package below so a new test target cannot be left out: a test that
// shares state across threads is where a race is most likely written,
// and one was (SuppliedEntityTests' loader, a captured var appended to
// from a @Sendable closure). Warnings stay warnings here (decision 450);
// the check is what fails.
//
// An UPCOMING FEATURE rather than `unsafeFlags`, deliberately:
// unsafe flags are rejected outright when a package is consumed as a
// dependency, so a setting written that way would have made this
// package unusable by the app that is the reason for the audit.
let strictConcurrency: [SwiftSetting] = [
    .enableUpcomingFeature("StrictConcurrency")
]

let package = Package(
    name: "swift-xml-vocabularies",
    platforms: [
        .macOS(.v13),
        .iOS(.v16),
    ],
    products: [
        .library(name: "XDM", targets: ["XDM"]),
        .library(name: "XPath", targets: ["XPath"]),
        .library(name: "XSLT", targets: ["XSLT"]),
        .library(name: "RelaxNG", targets: ["RelaxNG"]),
        .library(name: "Schematron", targets: ["Schematron"]),
        .library(name: "CodeDOM", targets: ["CodeDOM"]),
        .library(name: "SwiftSyntaxDOM", targets: ["SwiftSyntaxDOM"]),
        .executable(name: "swift-syntax-xml", targets: ["swift-syntax-xml"]),
        .executable(name: "xpd", targets: ["xpd"]),
        .library(name: "XQueryParser", targets: ["XQueryParser"]),
        .library(name: "XQuery", targets: ["XQuery"]),
    ],
    // swift-syntax for the Swift code DOM ONLY (SwiftSyntaxDOM). Pinned to
    // the toolchain's minor: a swift-syntax from another release parses
    // the newer language badly (603 = Swift 6.3). No other target links it.
    dependencies: [
        .package(url: "https://github.com/swiftlang/swift-syntax.git",
                 .upToNextMinor(from: "603.0.0")),
        // XPath regular expressions, ported from heddle (the CL engine's):
        // the engine fn:matches, fn:replace, fn:tokenize and
        // xsl:analyze-string run on. Its PUBLIC repository, under the
        // project's declared public place (cl decisions 1189, 1196 and
        // 1197; tools/fresh-snapshot.allow's one row for it). A development
        // checkout mirrors this address to the source it builds from (a
        // SwiftPM mirror, .swiftpm/configuration/mirrors.json), so
        // Package.resolved names this address either way.
        .package(url: "https://github.com/afluentlife-loom/swift-heddle", from: "0.3.1"),
    ],
    targets: [
        // The hand-written kernel: values, names, numbers, nodes,
        // sequences, atomization, and the error ABI.
        .target(name: "XDM", swiftSettings: strictConcurrency),

        // The IR and its evaluator. Depends on XDMGenerated for the
        // engine's declared IR vocabulary, which IRCoverage is checked
        // against.
        //
        // Its one resource directory is the Unicode versions beside the
        // compiled-in default (tools/unicode-pins.tsv, docs/UNICODE.md),
        // each loaded the first time a run selects it.
        .target(name: "XPath", dependencies: ["XDM", "XDMGenerated",
                                              .product(name: "Heddle", package: "swift-heddle")],
                resources: [.copy("Resources/Unicode")],
                swiftSettings: strictConcurrency),

        // Emitted from the CL engine's declared data by
        // tools/emit-swift.lisp. Its own TARGET, not merely its own
        // folder, so the hand-written/emitted boundary is
        // compiler-enforced and the ratio is readable off the build
        // graph.
        //
        // One generated file lives in XDM instead: SpecCodes, because
        // the kernel's own guards throw those codes and a downstream
        // target would be a dependency cycle.
        .target(name: "XDMGenerated", dependencies: ["XDM"],
                swiftSettings: strictConcurrency),

        // XSLT 3.0. Sits ON the XPath target rather than beside it:
        // every expression in a stylesheet is XPath, and the point of
        // building this second is that none of it is re-derived here.
        .target(name: "XSLT", dependencies: ["XPath", "XDM"],
                swiftSettings: strictConcurrency),

        // RELAX NG (OASIS 2001-12-03), XML and compact syntax: a port of the
        // CL engine's src/relaxng — RELAX NG §4 simplification and §7 restrictions,
        // validation by derivatives, XSD datatypes answered by THIS
        // package's XPath (one XSD implementation per side).
        .target(name: "RelaxNG", dependencies: ["XPath", "XDM"],
                swiftSettings: strictConcurrency),

        // ISO Schematron: the CL engine's three stage stylesheets
        // (include → expand → compile), carried VERBATIM as resources and
        // run by this package's XSLT. Everything Schematron means lives in
        // the stylesheets; the Swift is only the driver. Provenance and the
        // engine commit: Sources/Schematron/Resources/PROVENANCE.md.
        .target(name: "Schematron", dependencies: ["XSLT", "XPath", "XDM"],
                exclude: ["Resources/PROVENANCE.md"],
                resources: [.copy("Resources/include.xsl"),
                            .copy("Resources/expand.xsl"),
                            .copy("Resources/compile.xsl"),
                            .copy("Resources/deltas.xml")],
                swiftSettings: strictConcurrency),

        // Common Lisp source (.lisp, .asd) read as the engine's code DOM,
        // READ-ONLY: a lexical reader that evaluates nothing, checked file
        // for file against the CL code-dom (Tests/CodeDOMTests). One public
        // door, CodeDocument.read; everything behind it is internal.
        .target(name: "CodeDOM", dependencies: ["XDM", "XPath"],
                swiftSettings: strictConcurrency),

        // Swift source read as a code DOM: a navigator over swift-syntax's
        // lossless tree (one more XDMNode backend), its canonical XML, and
        // SwiftSyntaxEditor — CodeEditor's surface over Swift. The
        // StructureEditor protocol both editors conform to lives in XDM's
        // neighbour CodeDOM, so this target depends on it; CodeDOM does
        // not depend on swift-syntax.
        .target(name: "SwiftSyntaxDOM",
                dependencies: ["XDM", "XPath", "CodeDOM",
                               .product(name: "SwiftSyntax", package: "swift-syntax"),
                               .product(name: "SwiftParser", package: "swift-syntax")],
                swiftSettings: strictConcurrency),
        // The canonical XML of a Swift file on stdout: what the CL side's
        // swift-dom reads (src/swift-dom), since the Lisp image has no
        // Swift parser of its own.
        .executableTarget(name: "swift-syntax-xml", dependencies: ["SwiftSyntaxDOM"],
                          swiftSettings: strictConcurrency),
        // XQuery 3.1 and XPath 3.1 text to the CL engine's IR, by a parser
        // GENERATED from the CL engine's grammar JSON (plan-0036): the
        // generated tables (Grammar*.generated.swift, by
        // xquery-grammar-gen from tools/xquery-grammar), peg.lisp's
        // interpreter, notes.lisp's notes and actions.lisp's actions, and
        // the exporter's IR->JSON, so a parse is held to the export node
        // by node. Depends on XDM alone, for QueryTextChars, the one owner
        // of what query text may hold raw, which XPath's hand-written
        // parser asks too (cl plan-0338): the IR it builds is the CL
        // engine's, not this package's XPathIR.
        .target(name: "XQueryParser", dependencies: ["XDM"], swiftSettings: strictConcurrency),
        // The generator (plan-0036 D1): a development-time step whose
        // output is committed, never a build plugin.
        .executableTarget(name: "xquery-grammar-gen", dependencies: ["XQueryParser"],
                          swiftSettings: strictConcurrency),
        // The parity run over an export (plan-0036): `swift run -c release
        // xquery-parity xquery|xpath|time FILE`. No product, like
        // xpath-closure-bench.
        .executableTarget(name: "xquery-parity", dependencies: ["XQueryParser"],
                          swiftSettings: strictConcurrency),
        // XQuery 3.1 evaluation (plan-0038): a query read by XQueryParser,
        // its CL IR decoded into XPathIR, the XQuery forms (FLWOR,
        // constructors, typeswitch, switch, try/catch) behind XPathIR's one
        // extension case, the prolog's declared functions as tier-2 rows of
        // a FunctionSpace, its variables lazy.
        .target(name: "XQuery", dependencies: ["XQueryParser", "XPath", "XDM", "XDMGenerated"],
                swiftSettings: strictConcurrency),
        // A query's text run and its result printed: `swift run xquery-run
        // QUERY` (plan-0038; a debugging aid, no product).
        .executableTarget(name: "xquery-run", dependencies: ["XQuery", "XQueryParser", "XPath", "XDM", "XSLT"],
                          swiftSettings: strictConcurrency),
        // The canonical piece document's parity-matrix leg (cl-xml-vocabularies
        // docs/canonical-piece-document.xhtml): write canonical bytes from a
        // scaffold parse, read them back and serialise.
        .executableTarget(name: "xpd", dependencies: ["XDM", "XSLT"],
                          swiftSettings: strictConcurrency),
        // The closure compiler against the interpreter (plan-0004 S4,
        // docs/xpath-closure-compiler.md): `swift run -c release
        // xpath-closure-bench`. Here rather than in Benchmarks/, which
        // needs Saxon; no product, so no consumer sees it.
        .executableTarget(name: "xpath-closure-bench", dependencies: ["XPath", "XDM"],
                          swiftSettings: strictConcurrency),

        // The canonical piece document's ten vectors, with the CL
        // engine's bytes for each (Resources/canonical-piece/PROVENANCE.md).
        .testTarget(name: "XDMTests", dependencies: ["XDM"],
                    exclude: ["Resources/canonical-piece/PROVENANCE.md"],
                    resources: [.copy("Resources/canonical-piece")]),
        // Round trip over this package's own Sources, XPath over a sample,
        // edits + undo + refusals, and the differential against the CL
        // swift-dom's edit script results (Resources/swift-dom-sample, by
        // tools/swift-dom-oracle.sh — development time only).
        .testTarget(name: "SwiftSyntaxDOMTests",
                    dependencies: ["SwiftSyntaxDOM", "CodeDOM", "XPath", "XDM"],
                    resources: [.copy("Resources/swift-dom-sample")]),
        // The differential over a committed sample of Lisp files written
        // for it and their CL oracle XML (Resources/code-dom-sample, by
        // tools/code-dom-oracle.sh — development time only).
        .testTarget(name: "CodeDOMTests", dependencies: ["CodeDOM", "XPath", "XDM"],
                    resources: [.copy("Resources/code-dom-sample")]),
        .testTarget(name: "XPathTests",
                    dependencies: ["XPath", "XDM", "XDMGenerated", "XSLT", "XQueryParser", "XQuery"],
                    // plan-0042 S0: the 21 MB XQuery export is read from the
                    // source tree by path, not copied into the bundle
                    exclude: ["Resources/qt3-xquery-cases.json"],
                    resources: [.copy("Resources/qt3-cases.json"),
                                .copy("Resources/qt3-universe.json"),
                                .copy("Resources/qt3-universe-modules.json"),
                                .copy("Resources/qt3-regex-cases.json")]),
        // James Clark's spec suite and jing-trang's compact suite, compared
        // row by row with the CL engine's verdicts (Resources/*-oracle.tsv,
        // by tools/relaxng-oracle.sh — development time only).
        .testTarget(name: "RelaxNGTests", dependencies: ["RelaxNG", "XPath", "XDM"],
                    resources: [.copy("Resources/spectest.xml"),
                                .copy("Resources/compacttest.xml"),
                                .copy("Resources/spectest-oracle.tsv"),
                                .copy("Resources/compacttest-oracle.tsv"),
                                .copy("Resources/COPYING.jing-trang")]),
        .testTarget(name: "SchematronTests", dependencies: ["Schematron", "XSLT", "XPath", "XDM"],
                    resources: [.copy("Resources/conformance"),
                                .copy("Resources/cases-2025"),
                                .copy("Resources/oracle"),
                                .copy("Resources/README-conformance.md")]),
        .testTarget(name: "XDMGeneratedTests", dependencies: ["XDMGenerated", "XDM"]),
        // plan-0036: the generated grammar against its JSON (round trip,
        // staleness, the notes), and the parse against the CL engine's IR
        // (a committed XQuery sample; the whole export when
        // QT3_XQUERY_CASES names it; the committed XPath universe). Read
        // from the source tree by path, as the generator reads them.
        // cl plan-0238: the 0.5 MB sample is bundled for iPadOS, which
        // reads it from the bundle; the two oracles stay source-tree only.
        .testTarget(name: "XQueryParserTests", dependencies: ["XQueryParser", "XDM"],
                    exclude: ["Resources/qt3-xpath-oracle.json", "Resources/qt4-xpath-oracle.json"],
                    resources: [.copy("Resources/xquery-sample.json")]),
        // Phase B of docs/function-space-brief.md: the laws the
        // function space must satisfy, written from phase A's spec
        // alone. Most are `XCTSkip`ped until phase D builds it; the
        // laws over API that does not exist yet are behind
        // `#if FUNCTION_SPACE`, since no skip helps a file that will
        // not compile. While building, phase D runs
        //   swift test -Xswiftc -DFUNCTION_SPACE
        // and when the space lands, uncomments the setting below so the
        // flag stops being something to remember.
        .testTarget(name: "FunctionSpaceTests",
                    dependencies: ["XSLT", "XPath", "XDM", "XDMGenerated"],
                    // Read from the source tree by path, not from a
                    // bundle: the suite compares against it and the
                    // recording script writes it, and a bundled copy
                    // would be the one nobody updates. Excluded rather
                    // than left unhandled so the build stays quiet.
                    //
                    // cl plan-0238: also BUNDLED, with XPathTests' QT3
                    // export and XSLTTests' corpus by symlink, for iPadOS
                    // only — a device cannot reach the tree. macOS still
                    // reads all three by path.
                    resources: [.copy("Resources/equivalence-baseline.tsv"),
                                .copy("Resources/qt3-cases.json"),
                                .copy("Resources/xslt-cases.json")]
                    // , swiftSettings: [.define("FUNCTION_SPACE")]
                    ),
        .testTarget(name: "XSLTTests",
                    dependencies: ["XSLT", "XPath", "XDM"],
                    // Only the hand-written corpus is a bundled
                    // resource. The W3C export is ~76MB and generated;
                    // it is read from the source tree by path and the
                    // survey skips when it is absent. Declaring a
                    // resource that may not exist fails the BUILD, so
                    // this is not a preference.
                    // The scene frame contract's golden frames (cl plan-0238).
                    exclude: ["Resources/scene-frames/PROVENANCE.md"],
                    resources: [.copy("Resources/xslt-cases.json"),
                                .copy("Resources/scene-frames"),
                                .copy("Resources/unicode-dependencies.tsv")]),
    ]
)

// Strict concurrency on every test target as well (see the note at
// `strictConcurrency`).
for target in package.targets where target.type == .test {
    target.swiftSettings = (target.swiftSettings ?? []) + strictConcurrency
}
