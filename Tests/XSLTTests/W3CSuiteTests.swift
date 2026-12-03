import XCTest
@testable import XSLT
@testable import XPath
@testable import XDM

/// The W3C XSLT 3.0 suite, run against the CL engine's answers.
///
/// This is a SURVEY, not a gate, and the distinction is deliberate.
/// The hand-written corpus (`XSLTCorpusTests`) is the gate: every case
/// in it must agree, and it fails on a single disagreement. This one
/// covers ground the implementation has not reached yet, so most cases
/// refuse — and what it is for is telling you WHICH instructions the
/// refusals are about, which is the next phase's priority list read
/// off real conformance material rather than guessed at.
///
/// Its ratchet is the pass count: measured once, asserted not to go
/// backwards. That is the weakest assertion that still catches a
/// regression, and it is the honest one for a corpus where "expected
/// failures" is most of the corpus.
final class W3CSuiteTests: XCTestCase {

    /// Raise it when the number rises; never lower it to make a run
    /// pass.
    /// The floor, measured 2026-08-14 with xsl:try and
    /// fn:system-property landed on the honest cap-30 export: 1,575
    /// byte-identical + 60 equivalent of 2,224 attempted, refusals
    /// 211 → 194. The single new FAILURE is the honest one: this
    /// engine names itself, and a case that prints xsl:vendor cannot
    /// match an expectation recorded from the other engine.
    /// +1 from argument placeholders (XPath 3.1 §3.1.5.1): the 20 parse refusals
    /// they converted mostly sat in the xml-to-json set, which
    /// refuses one layer deeper — the list showing what was behind
    /// the item it just lost.
    /// 1636 → 1789 on 2026-09-11 (xsl:mode, xsl:accumulator, a
    /// standalone xsl:package as a root, xsl:initial-template
    /// invocation for source-less cases): measured 1663 byte-identical
    /// + 68 equivalent + 58 static refusals of 2305 attempted. The one
    /// case that went the other way, initial-mode-002, is the export's:
    /// it drops the catalogue's initial mode (`inimode`, expecting
    /// XTDE0045), and the port now fires the `#all` rule in the unnamed
    /// mode as §6.6.2 says — as the CL engine itself does when asked
    /// directly. Note also that the export's expected column is the CL
    /// engine as of 2026-08-18; five accumulator cases counted as
    /// disagreements here are byte-identical to the CURRENT CL engine.
    /// 1789 → 1790 (fn:sort, array:sort, fn:min/max/avg, function
    /// bodies returning values): 1664 + 68 + 58 of 2305. Five
    /// collations cases now run and disagree with the export while the
    /// W3C catalogue's assert-xml agrees with this side's first
    /// column; expression-0909 is decimal division precision (38
    /// digits here, 30 in the export, both permitted).
    /// 1790 → 1784 on 2026-09-12 with [xsl:]default-collation. This is
    /// the export's column being WRONG on exactly this feature, not a
    /// regression: the export was emitted from engine 328a3f1
    /// (2026-08-18), before the CL engine read the attribute at all
    /// (2026-09-02), so its expected outputs are codepoint everywhere.
    /// The seven cases that turned — collations-0103, -0104, -0111,
    /// -0112, -0113, -0114, -0115 — were read against the W3C
    /// catalogue's own .out files and assert-xml, and every one equals
    /// this side's output now (0103/0104 grouping under a case-blind
    /// default; the rest with their default-collation column equal to
    /// the explicit one).
    ///
    /// 1784 → 1630 on 2026-09-12: THE EXPORT WAS REGENERATED, from CL
    /// engine 686c4b3 (the export now names its engine; the banner
    /// prints it). Same Swift build, both exports surveyed side by side:
    /// every case that moved, moved because the ORACLE did. 1448 pass +
    /// 81 equivalent + 101 static of 3856 attempted — the attempted set
    /// grew by 1551 because the CL errored on 2204 cases in the old
    /// export and on 856 now (1176 were `xsl:source-document is not a
    /// recognized XSLT element`), and most of what it now answers, this
    /// side refuses. Of the 329 cases that left the floor, each joined
    /// to the CL's own W3C verdict: 194 the CL now passes (the port
    /// matched an answer the CL has since corrected), 92 are ONE port
    /// gap (the XML declaration's `encoding` from xsl:output —
    /// us-ascii in the three regex sets, iso-8859-1 in format-date),
    /// 44 left the export (the dependency filter now skips them), 21
    /// the old CL was wrong on too. THREE are CL regressions the port
    /// was right about — tunnel-0111 and tunnel-0205 (`foo1 and bar1`
    /// expected, now `bar1 and bar2`) and whitespace-025 (`'test''test'`
    /// expected, now `'test'' test '`) — named here so nobody fixes the
    /// port toward them. The other direction is not clean either: 35 of
    /// the 175 cases that joined the floor agree with a CL answer that
    /// fails its W3C assertion (embedded-stylesheet ×10,
    /// json-to-xml-typed ×6, param-0403/0601/0602 …). This survey
    /// measures agreement with the CL, not conformance; the CL gate
    /// reads the assertions.
    ///
    /// 1630 → 1661 on 2026-09-12: xsl:source-document, and an export
    /// that INVOKES each case the way the catalog does (CL 7380a62: the
    /// driver's own XSLT30-CASE-TRANSFORM; the export records
    /// initialTemplate / initialMode, emitted from 69aa90e). The old
    /// export ran no initial template, so for nearly every streaming
    /// case "expected" was the built-in templates copying the
    /// stylesheet's text, and cases elsewhere "passed" by agreeing with
    /// that. Measured 1461 pass + 171 equivalent + 29 static of 3757.
    /// Refusals naming xsl:source-document went 1048 → 0; the streaming
    /// families (si-, sf-, sx-, su-, source-document, streamable) went
    /// from 15 good answers to 230. Also new: fn:copy-of and
    /// fn:document-uri, the harness's `documents` resolver (the suite's
    /// files), and the generated sources regenerated from 69aa90e.
    /// THE STATIC BUCKET WAS UNSOUND and is corrected here: an XPST0017
    /// naming a STANDARD function (unprefixed, fn/math/map/array, or an
    /// xs constructor) is a port gap, not a conforming refusal. Once
    /// xsl:source-document compiled, 644 stylesheets reached copy-of and
    /// then 365 reached xs:NMTOKENS, and each was being counted beside a
    /// pass; the count would have read ~2600. The 29 left are foreign
    /// prefixes and user schema types. xs:NMTOKENS (365) heads the
    /// refusal list; the port's type kernel has no list types.
    ///
    /// 1661 → 1999 on 2026-09-12: the constructor functions for the
    /// three built-in XSD LIST types (F&O 3.1 §18.3), which the
    /// streaming sets use as `DIMENSIONS!xs:NMTOKENS(.)!xs:decimal(.)`.
    /// It was a TABLE gap: the CL has answered xs:NMTOKENS for a while,
    /// but tools/emit-swift.lisp built its xs: rows from the ATOMIC type
    /// spine, and a list type is not atomic — so the table this port
    /// uses as its static context had no row (CL side fixed in the same
    /// arc). Measured 1799 + 171 + 29 of 3757. The diff is clean: 338
    /// refused → pass, 4 refused → fail, NOTHING lost; sx- 153, sf- 121,
    /// si- 64. The four that now run and disagree — sf-max-035,
    /// sf-min-035, si-attribute-048, si-attribute-057 — are measurements
    /// the port did not have before, not regressions.
    ///
    /// 1999 → 2095 on 2026-09-12: the XPST0017 bucket's first two
    /// groups — fn:outermost (78 cases), innermost, has-children,
    /// node-name, nilled, in-scope-prefixes, namespace-uri-for-prefix,
    /// the QName family (QName, resolve-QName, and the three
    /// accessors) and fn:dateTime. All 312 of that bucket were probed
    /// and attributed first: 25 functions, each with a row in the
    /// emitted table and no implementation here. Measured 1891 + 175 +
    /// 29 of 3757; the diff is clean — 92 refused → pass, 14 refused →
    /// fail, 4 refused → equiv, nothing lost. The 14 now run and
    /// disagree on the NEXT gap (attribute-1301 wants the namespace of
    /// an attribute built by xsl:attribute/@namespace; nodetest-018 is
    /// schema-aware), which is information the port did not have.
    /// fn:outermost exposed a CL bug on the way: both it and
    /// fn:innermost returned INPUT order where F&O §13.8/§13.9 require
    /// document order (CL fix in the same arc). Three places where this
    /// side follows the REC and the CL does not — fn:dateTime's
    /// FORG0008, fn:QName's FOCA0002 for a non-QName, and
    /// fn:resolve-QName's FONS0004 — are filed as CL findings, not
    /// copied. What is left of the bucket: format-date 44, snapshot 37,
    /// available-system-properties 26, json-to-xml 24,
    /// current-output-uri 11, function-available 11.
    ///
    /// Oracle refreshed to CL `e49b625` on 2026-09-13 (fn:dateTime's
    /// FORG0008, fn:QName's and fn:resolve-QName's FOCA0002/FONS0004).
    /// The number did not move and NOT ONE CASE changed outcome: the
    /// XSLT30TS material in this export does not exercise those edges —
    /// the nine cases that do are QT3's, and they are in the CL gate.
    ///
    /// THE EXPORT IS NOT BYTE-REPRODUCIBLE, which a diff across two
    /// emits has to allow for: six cases embed run-specific identity —
    /// fn:generate-id values (si-fork-801, streamable-007,
    /// streamable-022, root-0502) and printed CL objects (maps-017's
    /// hash table, si-attribute-057's function item). Two emits of the
    /// SAME engine disagree on those six, and this side can never match
    /// them, so they are the noise floor of every oracle comparison.
    /// 2095 -> 2096 on 2026-09-13, and the SIZE OF THAT MOVE IS THE
    /// FINDING.
    ///
    /// The second-largest refusal bucket was 181 cases of "static error
    /// XTSE0740" — a stylesheet function whose name is in no namespace.
    /// It was an OVER-REFUSAL: both doors reading `xsl:function/@name`
    /// decided that by scanning for a `:`, and the XSLT30TS writes its
    /// functions as `Q{f}text`, a URIQualifiedName with no colon and a
    /// perfectly good namespace. Fixed at the shared helper; XTSE0740
    /// has left the refusal list entirely.
    ///
    /// **One case converted.** `function/function-0121`, refused ->
    /// pass, and the per-case diff shows NOTHING else moved in either
    /// direction. The other 180 stylesheets now compile past the
    /// declaration and refuse one layer deeper: `parse: XPST0003`
    /// went 32 -> 213, all of it `namespace::` — THE NAMESPACE AXIS IS
    /// NOT IN THIS PARSER. `NodeKind.namespace` exists in the XDM, so
    /// what is missing is the axis and its in-scope enumeration.
    ///
    /// ▶ **A refusal count measures the FIRST blocker, not the distance
    /// to a pass.** This list is ordered by first-blocker frequency, so
    /// a bucket's size is an upper bound on what sits behind it and
    /// never a forecast of the gain. 181 was one stylesheet-level
    /// refusal shared by 181 cases; behind it stood a second one shared
    /// by 180 of them. Read the next bucket the same way.
    /// 2096 -> 2259 on 2026-09-14 (+163): THE NAMESPACE AXIS,
    /// which is
    /// what the EQName fix above had uncovered. 158 refused -> pass,
    /// 15 refused -> fail, ZERO regressions over the 4,711 cases both
    /// dumps name. `parse: XPST0003` has left the list; XPST0017 rose
    /// 198 -> 223 because those stylesheets now run far enough to
    /// reach functions this side has not implemented.
    ///
    /// The axis is deprecated as of XPath 2.0 and implementation-
    /// defined outside 1.0 compatibility mode — declining it means
    /// raising err:XPST0010, not parsing it and returning nothing.
    /// This side supports it for the reason the REC itself gives:
    /// "required in some languages that use XPath, including XSLT".
    ///
    /// The 15 refused -> fail are not a regression: a refusal became
    /// an ANSWER, and the answer disagrees. They were invisible while
    /// the stylesheet would not compile, and they are the honest next
    /// thing to read.
    /// 2259 -> 2263 on 2026-09-14: `element(NAME)` / `attribute(NAME)`
    /// CONSTRAIN THE NAME.
    /// Exactly the four predicted — si-try-003/009 and
    /// sx-instance-of-003/009 — fail -> pass, zero regressions.
    ///
    /// The name was parsed and DISCARDED at BOTH doors: the sequence
    /// type parser and the path step parser each skipped a kind test's
    /// parentheses with a depth counter, so `instance of element(zzz)`
    /// was true for any element and `child::element(b)` selected every
    /// element child. Four survey cases named it; the silent hole
    /// under every declared `as="element(foo)"` was the larger half.
    /// 2263 -> 2318 on 2026-09-14 (+55): A SEQUENCE CONSTRUCTOR'S RESULT
    /// IS A SEQUENCE unless its container is on XSLT 3.0 §5.7's closed
    /// list. The
    /// port built a TREE by default — for xsl:function, accumulator
    /// rules, and variables/params carrying `as` — and recognised a
    /// sequence for one body shape. That fix exposed a second gap, §5.7.2
    /// step 2 (adjacent text nodes merge before the separator), fixed in
    /// the same change.
    ///
    /// Per-case, against the 2263 baseline: 40 fail -> pass, 7 fail ->
    /// equiv, 6 refused -> pass, 1 equiv -> pass, 1 refused -> equiv.
    ///
    /// **FOUR pass -> fail, each checked individually, and in every one
    /// the PORT IS RIGHT AND THE ORACLE IS WRONG** — the suite's own
    /// assertion is what says so:
    ///
    ///   cvt-030           "TVT as result of function: must be a text node"
    ///                      — the CL wraps it in a document
    ///   si-value-of-009   /out = '352430480528346384'
    ///   si-value-of-047   /out = "4.956.584.954.9516.4716.47"
    ///   si-attribute-009  /out/@a = '352430480528346384'
    ///                      — the CL separates the adjacent text nodes
    ///                        with spaces; its tree path merges them, its
    ///                        STREAMED path does not
    ///
    /// These leave the floor while the oracle is wrong; they come back
    /// when the CL is fixed and the export regenerated. They are not
    /// regressions and must not be read as one.
    ///
    /// Two refused -> fail. si-iterate-134 is RIGHT (its assertion,
    /// `@count="4070"`, holds; the byte diff is map-iteration order).
    /// **maps-001 moved from an honest refusal to a WRONG ANSWER**, `[,]`:
    /// its `as="map(*)*"` variable is now correctly two maps, and each
    /// then reaches xsl:apply-templates, which emits nothing for a
    /// non-node item — a separate pre-existing defect, tracked
    /// as its own item rather than re-hidden by
    /// reverting a REC-correct change.
    ///
    /// Saxon HE 13.0 arbitrated the function cells where the port and
    /// the CL disagree, and sided with the REC reading on all of them.
    /// 2318 -> 2314 on 2026-10-15: TWELVE REFUSALS THAT WERE THE BUG.
    /// From f044ffc a stylesheet function called in a match pattern or
    /// an attribute value template was refused with XPST0017, and the
    /// catch arm above credited each refusal as a conforming static error
    /// the oracle does not make. 978f305 made them compile.
    ///
    /// Per case, every one of the 4,813 compared against main 42aeeca
    /// (DUMP_OUTCOMES; kind counts equal to both summaries), 15 changed:
    /// the 12 credits leave — avt-1205 and type-0112 -> pass, copy-0612,
    /// -0616 and -0620 -> equiv, and seven -> fail: mode-0011
    /// (document('') and a namespace-sensitive copy) and copy-0613..0619
    /// (the shadow attributes _copy-namespaces / _inherit-namespaces,
    /// which the compiler does not read); namespace-0903 fail -> pass
    /// (copies carry their namespace nodes, e43de28), namespace-0801
    /// fail -> pass and bug-1801 fail -> equiv (copy-namespaces="no" and
    /// the serializer's xmlns="" fixup, f2165b2). No case that passed or
    /// was equivalent at main does neither now.
    ///
    /// The seven are honest failures that a wrong refusal was hiding,
    /// the same shape as the 15 refused -> fail above.
    static let baselinePassing = 2314
    /// The floor on an export carrying CL's verdicts (cl plan-0374): the
    /// pass count less the cases that agree with a CL failing the suite.
    /// Not measured yet — the full export needs a 24 GB image.
    static let baselinePassingCLJudged: Int? = nil

    struct Corpus: Decodable {
        let maxCasesPerSet: Int
        /// The CL commit the expected column was measured on, and
        /// whether its src/ had uncommitted changes. Absent from exports
        /// older than 2026-09-12 — which is how one engine three weeks
        /// and 790 commits old was read as current.
        let engine: String?
        let engineDirty: Bool?
        let stylesheets: [String: String]
        let sources: [String: String]
        /// stylesheet key → (href as written → module text): the
        /// transitive xsl:include/import closure the export carries
        /// so the harness can supply a resolver. 99 refusals were
        /// "needs a module resolver" for want of exactly this.
        let modules: [String: [String: String]]?
        let cases: [Case]

        struct Case: Decodable {
            let name: String
            let set: String
            let stylesheet: String
            let source: String?
            /// The catalog's stylesheet parameters, carried as their
            /// SELECT EXPRESSIONS — this side evaluates them with its
            /// own XPath engine, so sequences and types survive the
            /// wire. 111 refusals were XTDE0700 because the export
            /// dropped these; worse, non-required parameterised cases
            /// silently computed DIFFERENT answers than the CL
            /// expected, which was recorded with parameters applied.
            let params: [Param]?
            /// The catalog's entry point, as the CL driver passed it to
            /// the transform that produced `expected`: an initial
            /// template, an initial mode. Absent from exports before
            /// 2026-09-12, whose expected column ran neither, so every
            /// initial-template case expected the built-in templates
            /// copying the stylesheet's own text.
            let initialTemplate: String?
            let initialMode: String?
            /// The catalogue's principal module is EMBEDDED in this
            /// document (XSLT 3.0 §3.13), the element with this id; the
            /// stylesheet key is `PATH#ID`, its text the whole document.
            let embeddedStylesheetId: String?
            /// The catalog's `<initial-function>` (XSLT 3.0 §2.3.4): its
            /// name as `Q{uri}local` and its arguments' SELECT expressions.
            /// No export carries it yet (2026-10-21: the CL emitter drops
            /// it, though its driver invoked it to produce `expected`).
            let initialFunction: InitialFunction?
            let expected: String?
            /// The CL engine errored on this case. Frequently CORRECT —
            /// the suite is full of cases asserting an error code — so
            /// these are counted separately rather than treated as
            /// material Swift must reproduce.
            let error: String?
            /// The CL engine's OWN verdict on the case against the W3C
            /// suite (cl docs/xslt30-verdicts.tsv: OK, FAIL, ERR, SKIP, N/A,
            /// OPT), written by cl plan-0374's emitter (decision 620). The
            /// `expected` column is CL's answer, so agreeing with it where CL
            /// FAILS the suite (FAIL or ERR) is not a pass: such a case is
            /// counted in its own column, `CL-FAIL`. Absent from earlier
            /// exports, which are counted as before.
            let clVerdict: String?
        }

        struct InitialFunction: Decodable {
            let name: String
            let params: [String]
        }

        struct Param: Decodable {
            let name: String
            let select: String
            /// `static="yes"` parameters govern use-when and shadow
            /// attributes at COMPILE time, and are passed to the
            /// compiler (`staticParameters:`). This compiler does not
            /// implement use-when, so use-when matrices are still
            /// honestly wrong; shadow attributes and static variables
            /// read them.
            let `static`: Bool
        }
    }

    /// Read from the SOURCE TREE, not the test bundle.
    ///
    /// The export is ~140MB — generated, not committed, and regenerated
    /// with `tools/emit-xslt30-corpus.lisp` (a full emit needs
    /// `--dynamic-space-size 24576`; it refuses below that). A bundled resource would
    /// have to be committed, because SwiftPM fails the build when a
    /// declared resource is missing rather than skipping it.
    ///
    /// `XSLT30_CORPUS=<path>` surveys another export instead — two
    /// exports side by side from one build, which is how an export
    /// regeneration is read (2026-09-12) without swapping the file
    /// under a run that is still decoding it.
    static func corpusURL() -> URL {
        if let path = ProcessInfo.processInfo.environment["XSLT30_CORPUS"] {
            return URL(fileURLWithPath: path)
        }
        return URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .appendingPathComponent("Resources/xslt30-cases.json")
    }

    /// Documents for fn:doc and xsl:source-document: the suite's own
    /// files, read from disk. The export's keys are already absolute
    /// paths in this checkout, and the streaming sets' inputs run to
    /// megabytes, so carrying them in the JSON would double its size to
    /// hold what the filesystem already holds. A file that is not UTF-8
    /// is read as Latin-1, since a handful of suite files are.
    static func suiteDocument(_ uri: String) throws -> String {
        let path = uri.hasPrefix("file://") ? String(uri.dropFirst(7)) : uri
        guard path.hasPrefix("/") else {
            throw XDMError(.FODC0002, "not a local suite path: \(uri)")
        }
        if let text = try? String(contentsOfFile: path, encoding: .utf8) { return text }
        return try String(contentsOfFile: path, encoding: .isoLatin1)
    }

    /// Text resources for fn:unparsed-text and its siblings: the suite's
    /// own files, read by the engine's file loader (bytes, no external
    /// encoding, `.xml` as application/xml), so F&O 3.1 §14.6.5's encoding order is
    /// the engine's and not the harness's. The export's references resolve
    /// against stylesheet keys that are absolute PATHS, so a bare absolute
    /// path is taken as the file URI it names. Without this the
    /// unparsed-text sets answered FOUT1170 for every resource.
    static let suiteTextResource: TextResource.Loader = { uri in
        try TextResource.fileLoader(uri.hasPrefix("/") ? URL(fileURLWithPath: uri).absoluteString : uri)
    }

    static func loadCorpus() throws -> Corpus? {
        let url = corpusURL()
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return try JSONDecoder().decode(Corpus.self, from: Data(contentsOf: url))
    }

    func testSurveyAgainstTheOracle() throws {
        guard let corpus = try Self.loadCorpus() else {
            throw XCTSkip("xslt30-cases.json not present — run tools/emit-xslt30-corpus.lisp")
        }

        var passed = 0, equivalent = 0, failed = 0, refused = 0, oracleErrored = 0
        // agreement with a CL that fails the suite (plan-0153, cl plan-0374)
        var clFailAgreed = 0
        var refusalReasons: [String: Int] = [:]
        var failuresBySet: [String: Int] = [:]
        var staticallyRefused = 0
        var arbitratedCount = 0
        var sampleFailures: [String] = []
        // DUMP_OUTCOMES=1 prints one line per case, so two runs can be
        // diffed. This is how the pattern memo's one changed case was
        // found: the totals moved by one and nothing else said which
        // case it was. EVERY case gets a line — the dump used to cover
        // only the cases that ran, so a case moving between a refusal,
        // a static error and the oracle's own error was invisible to
        // the diff, which is exactly the movement an export regeneration
        // produces (2026-09-12).
        //
        // DUMP_OUTCOMES=<path> (anything with a `/`) writes the lines to a
        // file the harness owns, as well as to stdout — see OutcomeDump.
        //
        // SURVEY_RESUME=1 (with a path) continues a record a dead process
        // left: cases it holds are not run again, and the one the process
        // died in is recorded as `aborted` (OutcomeDump.resume).
        // tools/xslt30-survey.sh is the driver that does this until the
        // record is whole (plan-0028 H1).
        let environment = ProcessInfo.processInfo.environment
        let outcomes = OutcomeDump(environment["DUMP_OUTCOMES"],
                                   resume: environment["SURVEY_RESUME"] != nil)
        let dumping = outcomes != nil
        // SURVEY_ACTUAL_DIR=<dir>: each disagreement's two outputs, as
        // <set>__<name>.mine and .cl, for reading a bucket.
        let actualDirectory = environment["SURVEY_ACTUAL_DIR"]
        func dump(_ outcome: String, _ testCase: Corpus.Case, _ detail: String = "") {
            outcomes?.write("OUTCOME \(outcome) \(testCase.set)/\(testCase.name)"
                            + (detail.isEmpty ? "" : " | \(OutcomeDump.oneLine(detail))"),
                            after: "\(testCase.set)/\(testCase.name)")
        }

        for testCase in corpus.cases {
            if let outcomes {
                let label = "\(testCase.set)/\(testCase.name)"
                if outcomes.recorded.contains(label) { continue }
                outcomes.begin(label)
            }
            guard let expected = testCase.expected else {
                oracleErrored += 1
                dump("cl-error", testCase, String((testCase.error ?? "").prefix(60)))
                continue
            }
            guard let stylesheet = corpus.stylesheets[testCase.stylesheet] else {
                refused += 1
                refusalReasons["stylesheet text missing", default: 0] += 1
                dump("refused", testCase, "stylesheet text missing")
                continue
            }
            // An ARBITRATED case whose answer is the one the spec requires
            // is credited beside a pass, whatever the oracle recorded;
            // one that answers anything else is judged as any other case.
            if let arbitration = Self.arbitrated["\(testCase.set)/\(testCase.name)"],
               Self.satisfies(arbitration.verdict, testCase, stylesheet: stylesheet, in: corpus) {
                arbitratedCount += 1
                dump("arbitrated", testCase)
                continue
            }

            do {
                let actual = try Self.run(testCase, stylesheet: stylesheet, in: corpus)
                let clFails = ["FAIL", "ERR"].contains(testCase.clVerdict ?? "")
                if dumping {
                    if clFails && (actual == expected || XSLTCorpusTests.sameTree(actual, expected)) {
                        dump("cl-fail", testCase, testCase.clVerdict ?? "")
                    } else if actual == expected {
                        dump("pass", testCase)
                    } else if XSLTCorpusTests.sameTree(actual, expected) {
                        dump("equiv", testCase)
                    } else {
                        dump("fail", testCase, Self.firstDifference(actual, expected))
                        if let actualDirectory {
                            let stem = actualDirectory + "/\(testCase.set)__\(testCase.name)"
                            try? actual.write(toFile: stem + ".mine", atomically: false, encoding: .utf8)
                            try? expected.write(toFile: stem + ".cl", atomically: false, encoding: .utf8)
                        }
                    }
                }
                if clFails && (actual == expected || XSLTCorpusTests.sameTree(actual, expected)) {
                    clFailAgreed += 1
                } else if actual == expected {
                    passed += 1
                } else if XSLTCorpusTests.sameTree(actual, expected) {
                    equivalent += 1
                } else {
                    failed += 1
                    failuresBySet[testCase.set, default: 0] += 1
                    if sampleFailures.count < 15 {
                        sampleFailures.append("""
                            \(testCase.set)/\(testCase.name)
                                  mine: \(actual.prefix(90).debugDescription)
                                  CL:   \(expected.prefix(90).debugDescription)
                            """)
                    }
                }
            } catch let error as ParseDiagnostic
                        where (error.code.value == "XPST0017"
                               || error.code.value == "XPST0081")
                            && !Self.namesAStandardFunction(error) {
                // ITS OWN BUCKET: a stylesheet this engine refuses at
                // COMPILE for naming a function that is not in its
                // static context.
                //
                // XSLT 3.0 §3.9.1 makes that a static error outside
                // XSLT 1.0 behaviour, which this engine does not have,
                // so refusing is the conforming answer — while the CL
                // engine, which the "expected" column comes from,
                // defers XPST0017 to evaluation and therefore produces
                // output for stylesheets a conforming processor would
                // reject. Counting these as ordinary refusals scored
                // this side down for being right.
                //
                // Two populations land here, and both are known:
                // extension functions in foreign namespaces
                // (`saxon:`, `not-saxon:`), and calls guarded by
                // `use-when` — which this engine does not implement, so
                // the guarded call is compiled instead of being deleted
                // before compilation as XSLT 3.0 §3.13 requires. The
                // second is a real gap, the review's finding C-1
                // (docs/function-space-review.md), and is
                // named here rather than hidden in a number.
                //
                // A THIRD population was landing here and is now kept
                // out: a function the SPECIFICATION defines that this
                // port lacks. The code is the same, XPST0017, but it is
                // a gap and not conformance. It surfaced when
                // xsl:source-document started compiling (2026-09-12):
                // 644 streaming stylesheets reached `copy-of(…)`, which
                // the port does not have, and this arm counted every one
                // beside a pass. `namesAStandardFunction` sends those to
                // the refusal tally, named.
                staticallyRefused += 1
                refusalReasons["static error \(error.code.value) (§3.9.1; "
                               + "the oracle defers it)", default: 0] += 1
                dump("static", testCase, error.code.value)
            } catch {
                refused += 1
                refusalReasons[Self.reasonKey(error), default: 0] += 1
                // the key, then the message: a bare code (XPST0017) is
                // not a cause, the function or name it reports is
                dump("refused", testCase, String(Self.reasonKey(error).prefix(80))
                     + " ‖ " + String("\(error)".prefix(160)))
            }
        }
        // EXACTLY ONCE (plan-0028 H1): the record holds one row per case
        // in the corpus, whatever this process or an earlier one it
        // resumed did. A row short or a row twice fails here, not in a
        // diff read later.
        if let outcomes {
            outcomes.end()
            XCTAssertEqual(outcomes.duplicates, [], "a case recorded twice")
            XCTAssertEqual(outcomes.recorded.count, corpus.cases.count,
                           "the outcome record is not one row per case")
        }

        let attempted = passed + equivalent + failed + refused + clFailAgreed
        print("""

            ============ W3C XSLT 3.0 suite vs the CL engine ============
              oracle engine   : \(corpus.engine ?? "UNSTAMPED (pre-2026-09-12 export)")\(corpus.engineDirty == true ? " (DIRTY src/)" : "")
              cases in corpus : \(corpus.cases.count)   (cap \(corpus.maxCasesPerSet)/set)
              CL errored      : \(oracleErrored)   (not material for this side)
              attempted       : \(attempted)
                passed        : \(passed)
                equivalent    : \(equivalent)
                failed        : \(failed)
                CL-FAIL       : \(clFailAgreed)   (agrees with CL where CL fails
                                the suite — not a pass; clVerdict FAIL or ERR)
                refused       : \(refused)
                static errors : \(staticallyRefused)   (conforming refusals the
                                oracle does not make — see the catch arm)
                arbitrated    : \(arbitratedCount)   (the spec's answer where the
                                oracle's is wrong — see `arbitrated`)
            =============================================================
            """)

        print("  top refusal reasons — the next phase's priority list:")
        for (reason, count) in refusalReasons.sorted(by: { $0.value > $1.value }).prefix(20) {
            print(String(format: "    %5d  %@", count, reason))
        }
        if !failuresBySet.isEmpty {
            print("  disagreements by set:")
            for (set, count) in failuresBySet.sorted(by: { $0.value > $1.value }).prefix(15) {
                print(String(format: "    %5d  %@", count, set))
            }
            print("  sample disagreements:")
            for line in sampleFailures { print("    \(line)") }
        }

        // The only assertion: the pass count does not go backwards.
        // The ratchet counts a CONFORMING REFUSAL beside a pass.
        //
        // It used to be `passed + equivalent`, which was right while
        // both engines answered every stylesheet. Resolving function
        // names at compile time made this side refuse stylesheets the
        // oracle still runs — correctly, per §3.9.1 — and the ratchet
        // read that as a regression of 142 cases. A count that scores
        // conformance down for conforming is measuring the wrong
        // thing; the number to watch is that this side keeps producing
        // a defensible answer, whether the answer is output or a
        // refusal the specification requires.
        //
        // plan-0153 (cl plan-0374, decision 620): agreement with a CL that
        // FAILS the suite is not a pass. baselinePassing was measured on an
        // export without CL's verdicts, where such agreement counted; an
        // export that carries them is held to baselinePassingCLJudged, which
        // is unmeasured until a full export with verdicts is surveyed — until
        // then that run prints its numbers and asserts no floor.
        let carriesVerdicts = corpus.cases.contains { $0.clVerdict != nil }
        if let floor = carriesVerdicts ? Self.baselinePassingCLJudged : Self.baselinePassing {
            XCTAssertGreaterThanOrEqual(
                passed + equivalent + staticallyRefused + arbitratedCount, floor,
                "the suite pass count regressed — was \(floor)")
        } else {
            print("  no floor: the export carries CL's verdicts and baselinePassingCLJudged is not measured yet")
        }
    }

    // MARK: - Arbitrated disagreements

    /// What the spec requires of a case: an error code, the catalogue's own
    /// assertion (XPath over the serialized result, parsed), or a pattern
    /// its serialization must match (the catalogue's serialization-matches).
    enum Verdict {
        case error(String)
        case assertion(String)
        case serializationMatches(String)
        /// The W3C catalogue's own `<assert-xml file="…"/>`: the file, beside
        /// the case's stylesheet, equal as a tree to the result.
        case catalogueFile(String)
    }

    struct Arbitration {
        let verdict: Verdict
        /// what the oracle (the CL engine's export) recorded instead
        let oracle: String
        /// the sentence that makes the verdict the right answer
        let sentence: String
    }

    /// ARBITRATED DISAGREEMENTS with the oracle: cases where the CL
    /// engine's recorded answer is wrong and the spec's sentence (with the
    /// W3C catalogue, which agrees in every row) says what is right. A case
    /// here is credited only while this port gives the verdict's answer;
    /// it leaves the table when the export is regenerated from a CL engine
    /// that agrees. The swift-l4 residue (2026-10-17): of the 24 cases the
    /// three light queues moved from pass to not-pass, these 19 were an
    /// old pass by accident — the port and the oracle wrong alike. Two
    /// more (2026-10-19, #19 L2) are parameter type errors the oracle ran past.
    static let arbitrated: [String: Arbitration] = {
        let xtse0805 = "[ERR XTSE0805] It is a static error if an attribute on a literal result "
            + "element is in the XSLT namespace, unless it is one of the attributes explicitly "
            + "defined in this specification."
        let xtde1400 = "[ERR XTDE1400] It is a dynamic error if the argument does not evaluate "
            + "to a string that is a valid EQName, or if the value is a lexical QName with a "
            + "prefix for which no namespace declaration is present in the static context."
        let xpst0017 = "[ERR XPST0017] It is a static error if the expanded QName and number of "
            + "arguments in a static function call do not match the name and arity of a function "
            + "signature in the static context."
        let tvt = "§5.6.2: A text node in the stylesheet is treated as a text value template if "
            + "(a) it is part of a sequence constructor or a child of an xsl:text instruction, "
            + "(b) there is an ancestor element with an [xsl:]expand-text attribute, and (c) on "
            + "the innermost ancestor element that has such an attribute, the value of the "
            + "attribute is yes."
        let excluded = "§3.13.1: If the xsl:package, xsl:stylesheet or xsl:transform element "
            + "itself is effectively excluded, the effect is to exclude all the children of the "
            + "xsl:stylesheet or xsl:transform element, but not the xsl:stylesheet or "
            + "xsl:transform element or its attributes. (The export runs the catalogue's "
            + "role=\"secondary\" use-when.xsl, whose xsl:transform has use-when=\"false()\", "
            + "as the principal stylesheet: built-in templates alone apply.)"
        let builtIn = #"^<\?xml[^>]*\?>[^<]*From the main stylesheet[^<]*\sa1\s+a2\s+b1\s+b2\s*$"#
        // map:new was withdrawn from F&O 3.1; the case passes it in a shadow attribute
        let mapNew = "map:new is not a function in F&O 3.1 (\"tests the proper disappearance of "
            + "map:new\"). " + xpst0017
        // #19 L2: the port now converts a supplied value to the xsl:param's
        // `as`; the CL engine's export ran these without the conversion
        let xtte0590 = "§9.3: the supplied value of the parameter is converted to the required "
            + "type using the function conversion rules. [ERR XTTE0590] It is a type error if "
            + "the conversion of the supplied value of a parameter to its required type fails."
        var table: [String: Arbitration] = [
            "shadow/shadow-001": Arbitration(
                verdict: .assertion("/out = '3'"), oracle: "<out/> (the shadow attribute unread)",
                sentence: "§3.13.2: The shadow attribute has a name that is the same as the name "
                    + "N prefixed with an underscore, and the value of the shadow attribute is a "
                    + "value template in which all expressions enclosed between curly braces must "
                    + "be static expressions. The value V is the result of evaluating the value "
                    + "template."),
            "xpath-default-namespace/xpath-default-namespace-0401": Arbitration(
                verdict: .assertion("/out = 'attr1 * attr1 * attr1 * '"),
                oracle: "another attr * ... (use-when unread, the later template wins)",
                sentence: "§9.7, Static Context Components for Static Expressions: Default "
                    + "element/type namespace: determined by the xpath-default-namespace "
                    + "attribute if present."),
            "si-for-each/si-for-each-005": Arbitration(
                verdict: .assertion(#"/out = "1:BOOKLIST 2:BOOKS 3:ITEM 4:TITLE 5:AUTHOR 6:PUBLISHER ""#),
                oracle: "{position()}:{name()} ... (the text value template literal)", sentence: tvt),
            "si-iterate/si-iterate-005": Arbitration(
                verdict: .assertion(#"/out = "1:BOOKLIST 2:BOOKS 3:ITEM 4:TITLE 5:AUTHOR 6:PUBLISHER ""#),
                oracle: "{position()}:{name()} ... (the text value template literal)", sentence: tvt),
            "result-document/result-document-0201": Arbitration(
                verdict: .serializationMatches(
                    #"<out xmlns:my="http://example.com"><log>Before redirect</log><log>After redirect</log></out>$"#),
                oracle: "Before redirectAfter redirect (the named text format on the principal result)",
                sentence: "§26: A named output definition is used when its name matches the format "
                    + "attribute used in an xsl:result-document element. The unnamed output "
                    + "definition is used when an xsl:result-document element omits the format "
                    + "attribute. It is also used when serializing the principal result."),
            "embedded-stylesheet/embedded-stylesheet-014": Arbitration(
                verdict: .serializationMatches(builtIn),
                oracle: "<print_a>From the included stylesheet. </print_a>... (use-when unread)",
                sentence: excluded),
            "embedded-stylesheet/embedded-stylesheet-015": Arbitration(
                verdict: .serializationMatches(builtIn),
                oracle: "<print_a>From the included stylesheet. </print_a>... (use-when unread)",
                sentence: excluded),
            "extension-functions/extension-functions-0103": Arbitration(
                verdict: .error("XTDE1400"), oracle: "<out>error</out> (use-when unread)",
                sentence: xtde1400),
            "extension-functions/extension-functions-0104": Arbitration(
                verdict: .error("XTDE1400"), oracle: "<out>error</out> (use-when unread)",
                sentence: xtde1400),
            "lre/lre-020": Arbitration(
                verdict: .error("XTSE0805"), oracle: "<out english=\"to leave\"/>",
                sentence: xtse0805),
            "use-when/use-when-0123": Arbitration(
                verdict: .error("XPDY0002"), oracle: "output (use-when unread)",
                sentence: "§9.7, Dynamic Context Components for Static Expressions: Context item, "
                    + "position, and size: Absent. [ERR XPDY0002] It is a dynamic error if "
                    + "evaluation of an expression relies on some part of the dynamic context "
                    + "that is absent."),
            "use-when/use-when-0124": Arbitration(
                verdict: .error("XPST0008"), oracle: "output (use-when unread)",
                sentence: "§9.7: In-scope variables: The static variables visible within the "
                    + "containing package whose declarations occur prior to the element "
                    + "containing the static expression. [ERR XPST0008] It is a static error if "
                    + "an expression refers to ... variable name that is not defined in the "
                    + "static context."),
            "use-when/use-when-0126": Arbitration(
                verdict: .error("XPST0017"), oracle: "output (use-when unread)",
                sentence: "§9.7: Note that stylesheet functions are not included in the context. "
                    + xpst0017),
            "variable/variable-0114": Arbitration(
                verdict: .error("XTTE0590"), oracle: "false (the string 'false' bound to as=\"xs:boolean\")",
                sentence: xtte0590),
            "variable/variable-0206": Arbitration(
                verdict: .error("XTTE0590"),
                oracle: "<d t1=\"17\" …> (an integer tunnelled to as=\"node()\")",
                sentence: xtte0590),
            // M1 (2026-10-21): the catalogue's own all-of, as one assertion
            "where-populated/coco-103": Arbitration(
                verdict: .assertion("/out/a/@count='0' and /out/b/@count='0' and "
                    + "/out/c/@count='0' and /out/d/@count='0' and /out/e/@count='0' and "
                    + "/out/f/@count='0' and /out/z/@count='1'"),
                oracle: "count=\"1\" for each of [], [[]], [()], [''], [$empty] (arrays kept)",
                sentence: "§8.4.1: deemed-empty($item) returns true if and only if $item is ... "
                    + "An array where the result of flattening the array using the "
                    + "array:flatten function is either an empty sequence, or a sequence in "
                    + "which every item is deemed empty (applying these rules recursively)."),
            "on-non-empty/on-non-empty-007": Arbitration(
                verdict: .serializationMatches(#"<out>21 23<in/></out>$"#),
                oracle: "<out>23 23<in/></out> (both read the later $x)",
                sentence: "§8.4.3: all xsl:on-non-empty instructions in the containing sequence "
                    + "constructor are evaluated, and their results are included in the result "
                    + "of the containing sequence constructor in their proper positions. §9.9: "
                    + "a local variable binding element is visible for all following siblings."),
            // equal to the catalogue's sequence-0125.out, node for node
            "sequence/sequence-0125": Arbitration(
                verdict: .assertion("every $n in /do/node[@name = ('aaa', 'bbb', 'ccc', '')] "
                    + "satisfies $n/following = '' and "
                    + "(every $n in /do/node[@name = 'att-a'] satisfies $n/following = ',a,')"),
                oracle: "following:: from @att-a omits its element's text child \"1\"",
                sentence: "XPath 3.1 §3.3.2.1: the following axis contains all nodes that are "
                    + "descendants of the root of the tree in which the context node is found, "
                    + "are not descendants of the context node, and occur after the context node "
                    + "in document order."),
            "use-when/use-when-0128": Arbitration(
                verdict: .error("FODC0002"), oracle: "output (use-when unread)",
                sentence: "§9.7, Dynamic Context Components for Static Expressions: Available "
                    + "documents: Implementation-defined (none, here). [FODC0002] Raised by "
                    + "fn:doc ... to indicate that either the supplied URI cannot be dereferenced "
                    + "to obtain a resource, or the resource that is returned is not parseable "
                    + "as XML."),
        ]
        // M2 (2026-10-21): fn:json-to-xml as F&O 3.1 §17.5.3 reads, the
        // W3C catalogue's answer in every row
        let special = "F&O 3.1 §17.5.3, escape=true: JSON escape sequences are used in the result to "
            + "represent special characters ... Such characters are represented using a "
            + "two-character escape sequence where available (for example, \\t), or a "
            + "six-character escape sequence otherwise ... Characters other than these will not "
            + "be escaped in the result, even if they were escaped in the input."
        table["json-to-xml/json-to-xml-escape-003"] = Arbitration(
            verdict: .assertion(". = 'Data with \" within it'"),
            oracle: "Data with \\\" within it (the input's escape kept)", sentence: special)
        table["json-to-xml/json-to-xml-escape-004"] = Arbitration(
            verdict: .assertion(". = 'Data with \" within it' and */@key eq 'Key \" with quote'"),
            oracle: "Data with \\\" within it, key Key \\\" with quote", sentence: special)
        table["json-to-xml/json-to-xml-escape-005"] = Arbitration(
            verdict: .assertion(". = 'Data with \\f within it' and */@escaped eq 'true'"),
            oracle: "Data with \\u000C within it, no @escaped", sentence: special)
        table["json-to-xml/json-to-xml-escape-006"] = Arbitration(
            verdict: .assertion(". = 'Data with \\f within it' and "
                + "*/@key eq 'Key \\f with special character' and */@escaped eq 'true' "
                + "and */@escaped-key eq 'true'"),
            oracle: "key Key \\u000C with special character, no @escaped / @escaped-key",
            sentence: special + " Any string element whose string value contains a backslash "
                + "character must have the attribute value escaped=\"true\".")
        table["json-to-xml/json-to-xml-duplicates-004"] = Arbitration(
            verdict: .error("FOJS0005"), oracle: "output (use-last read as parse-json's)",
            sentence: "F&O 3.1 §17.5.3 duplicates: reject, use-first, retain. An error is raised "
                + "[err:FOJS0005] if the value of $options includes an entry whose key is "
                + "defined in this specification, and whose value is not a permitted value for "
                + "that key.")
        for index in 1...6 {
            table["json-to-xml/json-to-xml-typed-00\(index)"] = Arbitration(
                verdict: .error("FOJS0004"), oracle: "false (validate=true run untyped)",
                sentence: "F&O 3.1 §17.5.3: An error is raised [err:FOJS0004] if the value of the "
                    + "validate option is true and the processor does not support schema "
                    + "validation or typed data. (The catalogue's own case depends on the "
                    + "schema_aware feature, which this processor does not claim.)")
        }
        // 001 / 002 test `instance of element(j:map, j:mapType)`: the type
        // name is in no schema this processor has, a static error raised
        // before the call it guards (N1, 2026-10-21; context-item-903).
        for index in 1...2 {
            table["json-to-xml/json-to-xml-typed-00\(index)"] = Arbitration(
                verdict: .error("XPST0008"), oracle: "false (validate=true run untyped)",
                sentence: "XPath 3.1 §2.5.5.3: If the TypeName is not defined in the "
                    + "in-scope schema types, a static error is raised [err:XPST0008]. "
                    + "(The case depends on the schema_aware feature, which this processor "
                    + "does not claim.)")
        }
        // M3 (2026-10-21): the date formatting functions as F&O 3.1 §9.8.4
        // reads, the W3C catalogue's answer in every row
        let datePicture = "F&O 3.1 §9.8.4 (the date formatting functions), as the W3C "
            + "catalogue's assertion reads it; the oracle's answer fails that assertion."
        for (name, file) in [("format-date/format-date-006", "format-date-006.out"),
                             ("format-date/format-date-007", "format-date-007.out"),
                             ("format-date/format-date-008", "format-date-008.out"),
                             ("format-date/format-date-009", "format-date-009.out"),
                             ("format-date/format-date-017", "format-date-017.out"),
                             ("format-date/format-date-018", "format-date-018.out"),
                             ("format-date-en/format-date-en-021", "format-date-en-021-alt.out"),
                             ("format-date-en/format-date-en-026", "format-date-en-026.out"),
                             ("format-date-en/format-date-en-028", "format-date-en-028.out")] {
            table[name] = Arbitration(verdict: .catalogueFile(file),
                                      oracle: "its own rendering (see the case's .out)",
                                      sentence: datePicture)
        }
        table["format-date-en/format-date-en-020"] = Arbitration(
            verdict: .catalogueFile("format-date-en-020-alt.out"),
            oracle: "TWO THOUSAND ONE", sentence: datePicture
                + " The catalogue accepts either of its two .out files; this is the -alt one.")
        table["format-date-en/format-date-en-022"] = Arbitration(
            verdict: .catalogueFile("format-date-en-022-alt.out"),
            oracle: "Two Thousand One", sentence: datePicture)
        for name in ["format-date-002a", "format-date-003a"] {
            table["format-date/\(name)"] = Arbitration(
                verdict: .assertion("every $t in //tr satisfies $t/@a eq $t/@x"),
                oracle: "rows whose @a and @x differ", sentence: datePicture)
        }
        table["format-date/format-date-013a"] = Arbitration(
            verdict: .assertion("every $t in //t satisfies $t/@a eq $t"),
            oracle: "[Y,2-*] as 85, [f,1-*] as 4", sentence: datePicture
                + " F&O 3.1 §9.8.4.4: the year is truncated to the maximum width when that is finite, "
                + "else to the digit signs of the presentation modifier as written.")
        for name in ["format-date-en-013", "format-date-en-014"] {
            table["format-date-en/\(name)"] = Arbitration(
                verdict: .assertion("every $z in //z satisfies ends-with($z, 'true')"),
                oracle: "Mon and Weds not prefixes of the catalogue's abbreviations",
                sentence: "F&O 3.1 §9.8.4.3: If FN is longer than the maximum width, then it is "
                    + "abbreviated, either by choosing a conventional abbreviation that fits "
                    + "within the maximum width ... or by removing characters from the end of FN.")
        }
        table["format-date-en/format-date-en-029"] = Arbitration(
            verdict: .serializationMatches("<z>1990AD</z>;\\s*<z>55BC</z>"), oracle: "-55BC",
            sentence: "F&O 3.1 §9.8.4.1: Y — year (absolute value).")
        table["format-date/format-date-025"] = Arbitration(
            verdict: .error("FOFD1350"), oracle: "<z/> (the [f] of an xs:date ignored)",
            sentence: "F&O 3.1 §9.8.4.1: A dynamic error is reported [err:FOFD1350] if a component "
                + "specifier within the picture refers to components that are not available in "
                + "the given type of $value.")
        // 2026-10-21: the DTD's ATTLIST IDs now read, as the catalogue
        // has them; the oracle's answers are those of an engine that read none
        for (name, out) in [("id-015", "<out>c</out>"),
                            ("id-018", "<out><g>20 18</g><g>12 19 14</g></out>"),
                            ("id-019", "<out><g>20</g><g>18 12</g><g>19 14</g></out>")] {
            table["id/\(name)"] = Arbitration(
                verdict: .serializationMatches(out + "$"),
                oracle: "id() matching nothing (the DTD's ID attributes unread)",
                sentence: "F&O 3.1 §14.5.2: the function returns ... every element node E that "
                    + "... has an attribute node whose is-id property is true and whose typed "
                    + "value is equal to V. XDM 3.1 §5.5: is-id is true for an attribute whose "
                    + "DTD-declared type is ID.")
        }
        for letter in "abcde" {
            table["maps/maps-901\(letter)"] = Arbitration(
                verdict: .error("XPST0017"), oracle: "output (the shadow attribute unread)",
                sentence: mapNew)
        }
        // N4 (2026-10-21): a result-document with no href writes the
        // principal result, under its own parameters; the oracle kept the
        // implicit (empty) result, or the unnamed definition's method
        let principal = "XSLT 3.0 §25.1: If the href attribute is omitted, or if its effective "
            + "value is a zero-length string, the output URI is the base output URI; the "
            + "attributes of xsl:result-document take precedence over the output definition."
        table["result-document/result-document-0205"] = Arbitration(
            verdict: .serializationMatches("<doc-primary>To primary tree.</doc-primary>$"),
            oracle: "an empty principal result", sentence: principal)
        for name in ["result-document-0216", "result-document-0222", "result-document-0225"] {
            table["result-document/\(name)"] = Arbitration(
                verdict: .serializationMatches("^hello$"),
                oracle: "the result serialized as xml (method=\"text\" unread)",
                sentence: principal)
        }
        // O3 (2026-10-22): the xhtml method escapes a URI attribute's
        // non-ASCII characters; the oracle wrote them as they were.
        let escapeURI = "Serialization 3.1 §6.1.13: If the escape-uri-attributes parameter has "
            + "one of the values yes, true or 1, the XHTML output method MUST apply URI escaping "
            + "to URI attribute values."
        table["output/output-0102a"] = Arbitration(
            verdict: .serializationMatches("href=\"%C2%A1\""),
            oracle: "href=\"¡\", unescaped", sentence: escapeURI)
        table["output/output-0102b"] = Arbitration(
            verdict: .serializationMatches("href=\"%C2%96\""),
            oracle: "href with the raw U+0096, unescaped", sentence: escapeURI)
        table["xsl-document/xsl-document-0601"] = Arbitration(
            verdict: .assertion("/out/comment() = ' my document 9456798 P20DT3HOld**est**att**rib**ute'"),
            oracle: "the comment with the source's own comment text inside it",
            sentence: "XSLT 3.0 §11.5: the xsl:document instruction is used to create a new "
                + "document node; the W3C catalogue's assert-xml gives this comment.")
        // U3 (2026-10-22): the blocks are the pinned Blocks.txt's; the
        // oracle's \p{IsX} sets are not the blocks (88 for Adlam, which is
        // 96 code points; 6914 for Tangut, which is 6144). The counts are
        // the same at 9.0.0 and 15.1.0: these blocks have not moved.
        let blockEscape = "XSD 1.1 Part 2 §G.4.2.3: A block escape expression denotes the set "
            + "of characters in a given Unicode block. For any Unicode block B, with normalized "
            + "block name X, the set containing all characters defined in block B can be "
            + "identified with the block escape \\p{IsX}."
        for (name, count) in [("100", 96), ("101", 14904), ("102", 112), ("103", 14888),
                              ("104", 80), ("105", 14920), ("106", 6144), ("107", 8856)] {
            table["unicode-90/unicode90-\(name)"] = Arbitration(
                verdict: .assertion("/count = \(count)"),
                oracle: "a count over sets that are not the blocks", sentence: blockEscape)
        }
        // (found on the way, 2026-10-22) xsl:strip-space reaches documents
        // doc() and document() load; the oracle kept their whitespace text
        // nodes. Each verdict is the catalogue's own assertions.
        let preprocessed = "XSLT 3.0 §4.4: The source documents to which this applies are as "
            + "follows: ... Any document containing a node that is returned by the functions "
            + "document, doc, or collection."
        let kept = "the whitespace text nodes of a doc()-loaded document kept"
        let shirt = #"/b/body = "Shirt" and /b/out/*:apply-templates/@select = "@test" and count(/b/*) = 2"#
        for name in ["0106", "0110", "0114", "0118", "0202"] {
            table["document/document-\(name)"] = Arbitration(
                verdict: .assertion(shirt), oracle: kept, sentence: preprocessed)
        }
        table["document/document-0113"] = Arbitration(
            verdict: .assertion(#"/a/body = "Shirt" and /a/body = "Tie" and /a/out/*:apply-templates/@select = "@test" "#
                                + #"and /a/body = "GoodBye" and count(/a/*) = 4"#),
            oracle: kept, sentence: preprocessed)
        table["document/document-0308"] = Arbitration(
            verdict: .assertion("count(/doc/str1[1]/node()) = 3 and count(/doc/str1[1]/text()[normalize-space(.)]) = 0 "
                                + "and count(/doc/str2[2]/node()) = 1 "
                                + #"and (every $t in //text()[matches(., '\s+')] satisfies $t/parent::str1)"#),
            oracle: kept, sentence: preprocessed)
        table["outermost/outermost-021"] = Arbitration(
            verdict: .serializationMatches("<out>11</out>$"), oracle: kept, sentence: preprocessed)
        table["outermost/outermost-022"] = Arbitration(
            verdict: .serializationMatches("<out>Pride and PrejudiceJane AustenModern Library</out>$"),
            oracle: kept, sentence: preprocessed)
        table["where-populated/coco-100"] = Arbitration(
            verdict: .serializationMatches(#"<xsl:template name="extra">Hello world!</xsl:template></xsl:stylesheet></out>$"#),
            oracle: kept, sentence: preprocessed)
        // regex-classes' self-check compares with doc()-loaded references:
        // these five categories are unchanged since Unicode 6.0, so at
        // 15.1.0 the check holds once the references are stripped
        for name in ["002", "005", "010", "021", "025"] {
            table["regex-classes/regex-classes-\(name)"] = Arbitration(
                verdict: .assertion("/true"), oracle: "the class's ranges (the references unstripped)",
                sentence: preprocessed)
        }
        // ...and these, whose categories moved after Unicode 6.0, hold at
        // the version the test-set declares (<unicode-version value="6.0"/>,
        // selected per case by UnicodeDependencies), where the oracle answers
        // at its own Unicode (cl-unicode 13). 001 and 024 (C) and 004 (Cn) do
        // not: the suite's 6.0 references leave the 66 noncharacters out of
        // the class, which UnicodeData-6.0.0.txt gives gc=Cn.
        let declared = "regex-classes' test-set declares <unicode-version value=\"6.0\"/>, and reclass.xsl "
            + "returns <true/> when the class's ranges equal its 6.0 reference"
        for name in ["003", "006", "007", "008", "009", "011", "012", "013", "014", "015", "016",
                     "017", "018", "019", "020", "022", "023", "026", "027", "028", "029", "030"] {
            table["regex-classes/regex-classes-\(name)"] = Arbitration(
                verdict: .assertion("/true"), oracle: "the class's ranges at the oracle's Unicode",
                sentence: declared)
        }
        return table
    }()

    /// Whether the port gives VERDICT's answer for the case, run the
    /// survey's own way.
    static func satisfies(_ verdict: Verdict, _ testCase: Corpus.Case,
                          stylesheet: String, in corpus: Corpus) -> Bool {
        let actual: String
        do {
            actual = try run(testCase, stylesheet: stylesheet, in: corpus)
        } catch {
            if case .error(let code) = verdict { return ShadowAttributeTests.code(of: error) == code }
            return false
        }
        switch verdict {
        case .error:
            return false
        case .assertion(let assertion):
            guard let result = try? XMLLoader.load(string: actual),
                  let value = try? XPathEvaluator.eval(try XPathParser.parse(assertion),
                                                       XPathEnvironment(contextItem: .node(result))),
                  let holds = try? value.effectiveBooleanValue() else { return false }
            return holds
        case .serializationMatches(let pattern):
            return actual.range(of: pattern, options: .regularExpression) != nil
        case .catalogueFile(let name):
            let path = URL(fileURLWithPath: testCase.stylesheet).deletingLastPathComponent()
                .appendingPathComponent(name).path
            guard let expected = try? suiteDocument(path) else { return false }
            return XSLTCorpusTests.sameTree(actual, expected)
        }
    }

    /// One case, invoked the way the export records the CL driver
    /// invoking it: its module table, parameters, entry point (initial
    /// template and mode) and documents. The survey and SurveyProbeTests
    /// both call this, so the probe cannot drift from the survey the way
    /// the CL export's copy of the driver's invocation drifted, which
    /// left a whole column measuring nothing (2026-09-12).
    static func run(_ testCase: Corpus.Case, stylesheet: String, in corpus: Corpus) throws -> String {
        // A case with no source document gets the STYLESHEET as a
        // stand-in context node. That is NOT what the oracle did: the CL
        // driver runs such a case with no context item at all (XSLT 3.0
        // §2.3.2), and this transformer always needs a node. The
        // stand-in is invisible to an entry point that never reads the
        // context, and wrong for one that does (the oracle then has
        // XPDY0002). It is a known difference, named here.
        let source = testCase.source.flatMap { corpus.sources[$0] } ?? stylesheet
        let moduleTable = corpus.modules?[testCase.stylesheet]
        let parameters = try Self.evaluateParameters(testCase.params)
        // `static="yes"` parameters are fixed at COMPILE time (§9.5):
        // shadow attributes and static variables read them while the
        // stylesheet is read. Passed at run time as well, where a static
        // declaration's compile-time value wins.
        let staticNames = Set((testCase.params ?? []).filter(\.static).map(\.name))
        let staticParameters = parameters.filter { staticNames.contains($0.key) }
        // The compiler resolves hrefs against the module's
        // own base, so the table is keyed by RESOLVED path —
        // ../lib.xsl at two depths finds two files.
        let resolver: StylesheetCompiler.ModuleResolver? = moduleTable.map { table in
            { href in
                guard let text = table[href] else {
                    throw XSLTError.unsupportedInstruction(
                        "module \(href) not in the corpus export")
                }
                return text
            }
        }
        let compiled: Stylesheet
        if let id = testCase.embeddedStylesheetId {
            // the module's base is its document's (the key without #ID)
            compiled = try StylesheetCompiler.compile(
                document: try XMLLoader.load(string: stylesheet), embeddedID: id,
                baseURI: String(testCase.stylesheet.prefix { $0 != "#" }),
                resolve: resolver, staticParameters: staticParameters)
        } else {
            compiled = try StylesheetCompiler.compile(
                source: stylesheet, baseURI: testCase.stylesheet,
                resolve: resolver, staticParameters: staticParameters)
        }
        let input = try Self.sourceDocument(testCase, text: source)
        // A source-less case whose stylesheet declares
        // xsl:initial-template is invoked BY that template
        // (§2.3.2), as the catalogue's driver invokes it; the
        // stylesheet stays the context document.
        var transformer = Transformer(compiled)
        // The case's Unicode version, as its catalogue declares it
        // (regex-classes at 6.0, unicode-90 at 9.0); otherwise the default.
        transformer.unicode = try UnicodeDependencies.database(
            suite: "xslt30-test", set: testCase.set, testCase: testCase.name)
        transformer.documents = Self.suiteDocument
        transformer.textResources = Self.suiteTextResource
        // The catalog's entry point, as the export records the CL
        // driver invoking it. Otherwise a source-less case whose
        // stylesheet declares xsl:initial-template is invoked BY
        // that template (§2.3.2).
        if let function = testCase.initialFunction {
            transformer.initialFunction = (function.name, try function.params.map {
                try XPathEvaluator.eval(try XPathParser.parse($0), XPathEnvironment(contextItem: nil))
            })
        } else if let name = testCase.initialTemplate {
            transformer.initialTemplate = name
        } else if testCase.source == nil,
                  compiled.namedTemplate("xsl:initial-template") != nil {
            transformer.initialTemplate = "xsl:initial-template"
        }
        transformer.initialMode = testCase.initialMode
        // the base output URI the CL driver ran the case with
        transformer.baseOutputURI = Self.baseOutputURIs["\(testCase.set)/\(testCase.name)"]
        // A source-less case's initial template runs with an absent focus,
        // as the CL driver ran it: the stand-in stylesheet above is not a
        // context item the catalogue supplied (context-item-006 / -014
        // expect XTTE3090 for exactly that).
        transformer.globalContextItemAbsent = testCase.source == nil
        // The principal result's own method and character map: an
        // xsl:result-document with no href may have written it (§25.1).
        // Still the method-only door, as before, so every other case
        // serializes exactly as it did.
        let result = try transformer.resultDocuments(from: input, parameters: parameters)
        // The html and xhtml methods, and cdata-section-elements, read
        // parameters the method-only door does not carry (swift-l9 O3):
        // those results go through the parameters door, with its errors.
        //
        // Every result goes through it since plan-0028 S3: the method-only
        // door dropped omit-xml-declaration, standalone, version and the
        // doctype, so a stylesheet asking for no declaration got one and
        // the case was compared against output the CL engine never wrote
        // (disable-output-escaping's doe-0180 …).
        return try Serializer.serialize(result.principal, parameters: result.serialization)
    }

    /// The case's source document, with the URI the CL driver loaded it
    /// from. The export keys a file source by its absolute PATH and carries
    /// its text; the oracle read the file, so its document had that URI as
    /// its base, and document()'s relative references resolve against a
    /// node's base URI (§20.1, since ee563b6). Without it they were
    /// XTDE1162 (document-0116, -0120, -0204). An `inline:` source (the
    /// catalogue's own content) and the stylesheet stand-in have none.
    static func sourceDocument(_ testCase: Corpus.Case, text: String) throws -> TreeNode {
        let document = try XMLLoader.load(string: text)
        if let key = testCase.source, key.hasPrefix("/") {
            document.documentURI = URL(fileURLWithPath: key).absoluteString
        }
        return document
    }

    /// The base output URI each case ran with in the CL driver
    /// (TEST-CASE-BASE-OUTPUT-URI): the catalogue's `<output file="…"/>`
    /// under the case's `<test>`, as a file URI under its test-set
    /// directory; "#absent", or no element, is none. The export does not
    /// carry it (QUESTIONS.md), so it is read from the catalogue beside the
    /// suite's files, once (plan-0028 S3: fn:current-output-uri, and every
    /// xsl:result-document href, resolve against it).
    static let baseOutputURIs: [String: String] = {
        let catalogNamespace = "http://www.w3.org/2012/10/xslt-test-catalog"
        guard let corpus = try? loadCorpus(),
              let sample = corpus.cases.first?.stylesheet,
              let marker = sample.range(of: "/tests/") else { return [:] }
        let root = String(sample[..<marker.lowerBound]) + "/"
        func children(_ node: any XDMNode, _ local: String) -> [any XDMNode] {
            node.children.filter {
                $0.nodeKind == .element && $0.nodeName?.localName == local
                    && $0.nodeName?.namespaceURI == catalogNamespace
            }
        }
        func attribute(_ node: any XDMNode, _ local: String) -> String? {
            node.attributes.first { $0.nodeName?.localName == local }?.stringValue
        }
        let sets = Set(corpus.cases.map(\.set))
        guard let catalog = try? XMLLoader.load(contentsOf: URL(fileURLWithPath: root + "catalog.xml")),
              let top = catalog.children.first(where: { $0.nodeKind == .element }) else { return [:] }
        var out: [String: String] = [:]
        for testSet in children(top, "test-set") {
            guard let name = attribute(testSet, "name"), sets.contains(name),
                  let file = attribute(testSet, "file") else { continue }
            let url = URL(fileURLWithPath: root + file)
            guard let document = try? XMLLoader.load(contentsOf: url),
                  let element = document.children.first(where: { $0.nodeKind == .element }) else { continue }
            let directory = url.deletingLastPathComponent().path + "/"
            for testCase in children(element, "test-case") {
                guard let caseName = attribute(testCase, "name"),
                      let test = children(testCase, "test").first,
                      let output = children(test, "output").first,
                      let target = attribute(output, "file"), target != "#absent" else { continue }
                out["\(name)/\(caseName)"] = "file://" + URL(fileURLWithPath: directory + target)
                    .standardized.path + (target.isEmpty || target.hasSuffix("/") ? "/" : "")
            }
        }
        return out
    }()

    /// The standard function namespaces: fn (also the default function
    /// namespace, so an unprefixed name is in it), math, map and array.
    static let standardFunctionNamespaces: [String: String] = [
        "fn": "http://www.w3.org/2005/xpath-functions",
        "math": "http://www.w3.org/2005/xpath-functions/math",
        "map": "http://www.w3.org/2005/xpath-functions/map",
        "array": "http://www.w3.org/2005/xpath-functions/array",
    ]

    /// Whether a compile-time XPST0017 or XPST0081 names a function in a
    /// STANDARD namespace. If so, the refusal is this port lacking
    /// something the specification defines, not the §3.9.1 conforming
    /// refusal the static bucket exists for. The diagnostic's `found` is
    /// the name as written, e.g. `` `copy-of#1' ``: unprefixed means the
    /// default function namespace, fn. Prefixes are the conventional
    /// ones, since the diagnostic carries no namespace context. A
    /// stylesheet that binds `fn` to a foreign URI would be misfiled
    /// here, and the suite has none.
    ///
    /// The `xs` namespace counts too. A CONSTRUCTOR function for a
    /// built-in type (XPath 3.1 §3.14.4) is standard, and xs:NMTOKENS
    /// alone was 365 of the bucket's 394 once copy-of existed: the
    /// streaming sets' `DIMENSIONS!xs:NMTOKENS(.)!xs:decimal(.)`. The
    /// types XPath gives no constructor stay out, since refusing those
    /// IS the conforming answer.
    static let typesWithoutAConstructor: Set<String> = [
        "NOTATION", "anyAtomicType", "anySimpleType", "anyType", "untyped",
    ]
    static let schemaNamespace = "http://www.w3.org/2001/XMLSchema"

    static func namesAStandardFunction(_ diagnostic: ParseDiagnostic) -> Bool {
        let written = diagnostic.found.trimmingCharacters(in: CharacterSet(charactersIn: "`'"))
        let lexical = written.split(separator: "#").first.map(String.init) ?? written
        let namespace: String
        let local: String
        if lexical.hasPrefix("Q{"), let close = lexical.firstIndex(of: "}") {
            namespace = String(lexical[lexical.index(lexical.startIndex, offsetBy: 2)..<close])
            local = String(lexical[lexical.index(after: close)...])
        } else if let colon = lexical.firstIndex(of: ":") {
            let prefix = String(lexical[..<colon])
            local = String(lexical[lexical.index(after: colon)...])
            if prefix == "xs" {
                namespace = schemaNamespace
            } else {
                namespace = standardFunctionNamespaces[prefix] ?? ""
            }
        } else {
            return true
        }
        if namespace == schemaNamespace {
            return !typesWithoutAConstructor.contains(local)
        }
        return standardFunctionNamespaces.values.contains(namespace)
    }

    /// The catalog's parameter SELECTs, evaluated with no context —
    /// the catalog convention is literals and simple constructor
    /// calls, which is exactly the engine's own territory.
    static func evaluateParameters(_ params: [Corpus.Param]?) throws
        -> [String: XDMSequence] {
        guard let params, !params.isEmpty else { return [:] }
        var out: [String: XDMSequence] = [:]
        for param in params {
            let ir = try XPathParser.parse(param.select)
            out[param.name] = try XPathEvaluator.eval(
                ir, XPathEnvironment(contextItem: nil))
        }
        return out
    }

    /// Where two outputs part, for a disagreement's row: the offset and
    /// a little of each side from just before it. Enough to bucket a
    /// failure by what differs, which a bare `fail` never was.
    /// The newline this serializer writes after the XML declaration and
    /// the CL engine does not is skipped: it parts every element result at
    /// the same offset and says nothing about the case.
    static func firstDifference(_ mine: String, _ theirs: String) -> String {
        var mine = mine
        if let close = mine.range(of: "?>\n"), mine.hasPrefix("<?xml"),
           !theirs.contains("?>\n") {
            mine.replaceSubrange(close, with: "?>")
        }
        let a = Array(mine.unicodeScalars), b = Array(theirs.unicodeScalars)
        var index = 0
        while index < a.count, index < b.count, a[index] == b[index] { index += 1 }
        func around(_ scalars: [Unicode.Scalar]) -> String {
            let from = max(0, index - 20), to = min(scalars.count, index + 40)
            var text = ""
            text.unicodeScalars.append(contentsOf: scalars[from..<to])
            return text.debugDescription
        }
        return "at \(index): mine \(around(a)) CL \(around(b))"
    }

    /// Bucket an error into something countable.
    ///
    /// The first draft stripped everything after the last ": ", which
    /// collapsed 336 refusals into "unsupported XSLT instruction" and
    /// threw away the only part that says WHAT TO BUILD NEXT. The
    /// instruction name is the whole signal; it is the noisy
    /// specimen-bearing errors (a parse diagnostic quoting the source)
    /// that need collapsing, not the useful ones.
    static func reasonKey(_ error: Error) -> String {
        if let xslt = error as? XSLTError {
            switch xslt {
            case .staticError(let code, _):
                // A static error with a real code — XTSE0740, XTSE0770
                // and the rest. Bucketed by CODE, because that is the
                // whole content: two stylesheets refused for the same
                // reason are one refusal reason.
                return "static error \(code.value)"
            case .unsupportedInstruction(let name):
                return "instruction: \(name)"
            case .unsupportedPattern:
                // Patterns are unbounded source text; the COUNT is the
                // signal, the individual patterns are not.
                return "match pattern (shape not supported)"
            case .malformedAttributeValueTemplate:
                return "malformed AVT"
            case .noSuchTemplate:
                return "no such named template"
            case .notAStylesheet:
                return "not a stylesheet"
            case .missingAttribute(let element, let attribute):
                return "missing @\(attribute) on \(element)"
            case .recursionLimit:
                // Its own bucket: a stylesheet this engine STOPPED is
                // a different fact from one it could not compile, and
                // the count is what says whether the limit is set
                // sensibly.
                return "recursion limit"
            case .terminated:
                // Not a gap: the stylesheet asked to stop. Kept in the
                // refusal tally rather than counted as a pass because
                // whether the case EXPECTED it is a question the
                // comparator answers, not this key.
                return "XTMM9000 (xsl:message terminate=yes)"
            case .deepStackUnavailable:
                return "no deep stack"
            }
        }
        if let xdm = error as? XDMError, xdm.code == .FORX0002,
           xdm.message.contains("no such Unicode property \"\"") {
            // `\p{}` — the regex-classes stylesheets build their
            // pattern from a REQUIRED stylesheet parameter that the
            // catalog supplies and this export does not carry. Not an
            // engine gap: the engine is refusing an empty character
            // class, which is right.
            return "corpus export drops the catalog's stylesheet parameters"
        }
        if let xdm = error as? XDMError, xdm.code == .XTDE0700 {
            // Mostly the corpus export again: regex-syntax passes its
            // regex as a REQUIRED catalog parameter the export drops.
            // Refusing is what the spec says to do, and sixty silent
            // wrong answers became sixty named refusals.
            return "XTDE0700 (required param the corpus export drops)"
        }
        if let xdm = error as? XDMError, xdm.code == .FODC0006 {
            // Almost all of these are a CORPUS artifact, not an engine
            // gap: the export reads the suite's latin-1 source files as
            // UTF-8 and writes `?` where a byte did not survive, which
            // lands inside attribute NAMES (`?ss="??"`) and is
            // genuinely not XML. Rejecting it is correct. Bucketed
            // apart so the count is not read as documents this engine
            // cannot parse.
            return "source is not well-formed XML (mostly a corpus export artifact)"
        }
        if let diagnostic = error as? ParseDiagnostic {
            // A standard function this port lacks: the NAME is the
            // whole signal (see namesAStandardFunction).
            if diagnostic.code.value == "XPST0017" || diagnostic.code.value == "XPST0081" {
                return "function not in this port: "
                    + diagnostic.found.trimmingCharacters(in: CharacterSet(charactersIn: "`'"))
            }
            return "parse: \(diagnostic.code.value) \(diagnostic.expected.first ?? "")"
        }
        if let xdm = error as? XDMError {
            // The CODE plus the shape of the message, not the specimen:
            // "no function fn:key with 2 arguments" is worth keeping
            // whole, an unbound variable's NAME is not.
            let text = "\(xdm)"
            if text.contains("no function") { return text }
            return xdm.code.value
        }
        return "\(type(of: error))"
    }
}

/// Where the survey's per-case record goes — the one door for it.
///
/// Under `swift test` the test process's stdout is NOT the log file: it
/// is a 16 KB pipe that swift-package drains and copies, and stderr is a
/// second pipe (lsof, 2026-10-17). So stdout and stderr have no common
/// order — an xsl:message's "hi" (attribute-0401) lands in the middle of
/// a stdout line written a hundred cases earlier — and a stdout record is
/// only as good as that relay. The survey's dump lost three windows there
/// (cases 652–811, 3454–3573, 4284–4395), EACH ONE 8 KB CHUNK (8,230 /
/// 8,286 / 8,242 bytes with the partial lines at both ends). The writer's
/// stdio buffer on a pipe is 16 KB, so a failed flush would lose 16 KB:
/// the chunks went missing in the relay, not in this process, and no
/// case did it — cases 0–900 alone, watched as below, lose nothing and
/// change nothing but fd 1's no-SIGPIPE bit (0x10000; first seen after
/// validation-0108 in that run, after data-manipulation-023 in a run of
/// 560–900 — which code sets it is not traced, and it cannot drop data).
/// (`xcrun xctest -XCTest <test> <bundle>` runs without the relay.)
///
/// So given a PATH, the record is ALSO written to a file opened here,
/// flushed per line; nothing a case does to the relay can reach it. And
/// every line checks the process's stdio — fd 1 and 2's status flags and
/// identity, stdout's error flag — and records any change against the
/// case that preceded it, which is how a case that disturbs stdout is
/// named rather than inferred from what went missing.
///
/// EXACTLY ONCE (plan-0028 H1). A row is one line, whatever its detail
/// held (an error message with a newline in it had split a row in two).
/// Before a case runs, a `BEGIN` line names it; a process that dies or
/// is killed inside a case therefore leaves a BEGIN with no OUTCOME, and
/// a resumed run (`resume`) records that case as `aborted` and runs on
/// from the next. `recorded` is every case with a row, and `duplicates`
/// any that has two — the survey asserts the first equals the corpus and
/// the second is empty.
final class OutcomeDump {
    private let file: UnsafeMutablePointer<FILE>?
    private var lastState: String
    private(set) var recorded: Set<String> = []
    private(set) var duplicates: [String] = []

    /// Nil when the setting is absent (no dump at all). With `resume`
    /// and a path, the rows already in the file are read first.
    init?(_ setting: String?, resume: Bool = false) {
        guard let setting else { return nil }
        let path = setting.contains("/") ? setting : nil
        var unfinished: String?
        if resume, let path, let text = try? String(contentsOfFile: path, encoding: .utf8) {
            for line in text.split(separator: "\n") {
                let fields = line.split(separator: " ", maxSplits: 3)
                guard fields.count >= 2 else { continue }
                if fields[0] == "BEGIN" {
                    unfinished = String(fields[1])
                } else if fields[0] == "OUTCOME", fields.count >= 3 {
                    let label = String(fields[2])
                    if !recorded.insert(label).inserted { duplicates.append(label) }
                    if label == unfinished { unfinished = nil }
                }
            }
        }
        file = path.map { fopen($0, "a") } ?? nil
        lastState = Self.stdioState()
        if let unfinished, !recorded.contains(unfinished) {
            write("OUTCOME aborted \(unfinished) | the process ended inside this case",
                  after: unfinished)
        }
    }

    deinit { if let file { fclose(file) } }

    /// A detail as part of ONE line.
    static func oneLine(_ text: String) -> String {
        String(text.map { $0.isNewline || $0 == "\t" ? " " : $0 })
    }

    /// The case about to run, flushed before it runs.
    func begin(_ label: String) {
        guard let file else { return }
        fputs("BEGIN \(label)\n", file)
        fflush(file)
    }

    /// The pass reached its last case: the driver stops resuming.
    func end() {
        guard let file else { return }
        fputs("END \(recorded.count)\n", file)
        fflush(file)
    }

    func write(_ line: String, after label: String) {
        if line.hasPrefix("OUTCOME ") {
            let name = line.split(separator: " ", maxSplits: 3)[2]
            if !recorded.insert(String(name)).inserted { duplicates.append(String(name)) }
        }
        print(line)
        guard let file else { return }
        fputs(line + "\n", file)
        let state = Self.stdioState()
        if state != lastState {
            fputs("STDIO-CHANGED after \(label): \(lastState) -> \(state)\n", file)
            lastState = state
        }
        fflush(file)
    }

    /// fd 1 and 2: status flags (O_NONBLOCK is 0x4), device:inode; and
    /// stdout's stdio error flag.
    static func stdioState() -> String {
        func describe(_ fd: Int32) -> String {
            var info = stat()
            let identity = fstat(fd, &info) == 0 ? "\(info.st_dev):\(info.st_ino)" : "closed"
            return "fd\(fd) flags=0x\(String(fcntl(fd, F_GETFL), radix: 16)) \(identity)"
        }
        return "\(describe(1)) \(describe(2)) ferror=\(ferror(stdout))"
    }
}
