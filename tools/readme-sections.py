#!/usr/bin/env python3
"""tools/readme-sections.py — two of README.md's sections, written from what
the package itself says (cl plan-0655; decision 1105):

  * REFUSED (between `<!-- refused -->' and `<!-- /refused -->'): the XSLT
    elements the compiler does not implement — the rows of its declared table
    (Sources/XPath/SystemProperties.swift, XSLTElements.defined, which
    Compiler.swift's door and fn:element-available read) whose role is nil —
    each with what Sources/XSLT/Compiler.swift does with it.
  * CONFORMANCE (between `<!-- conformance -->' and `<!-- /conformance -->'):
    the numbers a `swift test' run prints, read from its log, each corpus
    named by the export file whose case count it reports (the engine
    revision from Tests/export-manifest.json).

    python3 -I tools/readme-sections.py refused              # rewrite REFUSED
    python3 -I tools/readme-sections.py conformance LOG [SWIFT-VERSION]
    python3 -I tools/readme-sections.py check [LOG [SWIFT-VERSION]]   # exit 1 when stale

XSLTTests/ReadmeSectionsTests holds REFUSED to the table on every `swift
test'. Python's standard library only.
"""
import json
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
TABLE = "Sources/XPath/SystemProperties.swift"
COMPILER = "Sources/XSLT/Compiler.swift"
EXPORTS = [
    # (export file, its rows' label)
    ("Tests/XPathTests/Resources/qt3-cases.json", "XPath 3.1, QT3 hand-picked subset vs the Lisp engine"),
    ("Tests/XPathTests/Resources/qt3-regex-cases.json", "XPath 3.1, QT3 regex subset vs the Lisp engine"),
    ("Tests/XPathTests/Resources/qt3-universe.json", "XPath 3.1, QT3 universe (every case the Lisp engine passes on the XPath route)"),
    ("Tests/qt4-universe.json", "XPath 4.0, qt4tests universe (every case the Lisp engine passes)"),
    ("Tests/qt4-outside-universe.json", "XPath 4.0, qt4tests cases the Lisp engine fails or skips"),
]


def text(path):
    return open(os.path.join(ROOT, path), encoding="utf-8").read()


def n(v):
    return "{:,}".format(v)


def refused():
    table = text(TABLE)
    body = table[table.index("public static let defined"):]
    body = body[: body.index("\n    ]")]
    nil = re.findall(r'"([a-z-]+)": nil', body)
    compiler = text(COMPILER)
    by_name = set()
    for m in re.finditer(r"case ((?:\"[a-z-]+\"(?:, )?)+):\s*\n\s*throw XSLTError\.unsupportedInstruction", compiler):
        by_name |= set(re.findall(r'"([a-z-]+)"', m.group(1)))
    read_past = {"import-schema"} if re.search(r'case "import-schema":[\s\S]{0,3000}?read past', compiler) else set()
    refused = [x for x in nil if x in by_name]
    past = [x for x in nil if x in read_past]
    other = [x for x in nil if x not in by_name and x not in read_past]
    lines = ["The compiler's declared table (`XSLTElements`, which `fn:element-available` reads) marks %d XSLT 3.0 elements not implemented:" % len(nil), ""]
    if refused:
        lines.append("- refused by name, a static error naming the element: %s (packages: this compiler runs one self-contained package);" % ", ".join("`xsl:%s`" % x for x in refused))
    if past:
        lines.append("- read past with a warning, XTSE1650 under strict conformance: %s (the processor is not schema-aware);" % ", ".join("`xsl:%s`" % x for x in past))
    if other:
        lines.append("- not implemented: %s." % ", ".join("`xsl:%s`" % x for x in other))
    lines.append("")
    lines.append("Every other element the table names is compiled. A streamable mode runs, but over a built tree.")
    return "\n".join(lines)


def blocks(log):
    """The corpus reports a run prints: {exported: {attempted, passed, failed, unsupported IR, collation}}."""
    out = {}
    for b in re.split(r"\n=+ QT3 \(evaluator \+ fn: library\) =+\n", log)[1:]:
        f = dict((k.strip(), int(v)) for k, v in re.findall(r"^  ([a-zA-Z ()-]+?)\s*:\s*(\d+)\s*$", b, re.M))
        if "exported cases" in f:
            out.setdefault(f["exported cases"], f)
        c = re.search(r"unsupported collation[^:]*:\s*(\d+)", b)
        if c and "exported cases" in f:
            out[f["exported cases"]]["collation"] = int(c.group(1))
        # XCTest's output can cut a line of the report (another test's line
        # written into it); attempted is passed + failed in every whole one
        if "exported cases" in f and "passed" in f and "failed" in f:
            out[f["exported cases"]].setdefault("attempted", f["passed"] + f["failed"])
    return out


def conformance(log, version):
    rev = json.loads(text("Tests/export-manifest.json"))["engine"]["short"]
    seen = blocks(log)
    rows = []
    for path, label in EXPORTS:
        count = len(json.loads(text(path))["cases"])
        f = seen.get(count)
        if not f:
            rows.append((label, "not run (the log reports no corpus of %s cases)" % n(count)))
            continue
        extra = []
        if f["attempted"] != count:
            extra.append("%s exported" % n(count))
        if f.get("unsupported IR"):
            extra.append("%s use IR the port defers" % n(f["unsupported IR"]))
        if f.get("collation"):
            extra.append("%s a collation it lacks" % n(f["collation"]))
        rows.append((label, "**%s / %s** attempted%s" % (n(f["passed"]), n(f["attempted"]), " (%s)" % "; ".join(extra) if extra else "")))
    xq = re.search(r"=+ QT3 XQuery cases =+\n  cases: (\d+), passed: (\d+)\n((?:  [a-z-]+: .*\n)+)", log)
    if xq:
        cats = re.findall(r"pass (\d+), fail (\d+), unsupported (\d+), collation (\d+)", xq.group(3))
        fails = sum(int(c[1]) for c in cats); uns = sum(int(c[2]) for c in cats)
        rows.append(("XQuery 3.1, QT3 cases vs the Lisp engine", "**%s / %s** (%d fail, %d unsupported)" % (n(int(xq.group(2))), n(int(xq.group(1))), fails, uns)))
    xs = re.search(r"=+ XSLT corpus vs the CL engine =+\n  cases\s*: (\d+)\n  passed\s*: (\d+)\n  both refused : (\d+)\n  equivalent \(serialization differs\) : (\d+)", log)
    if xs:
        rows.append(("XSLT 3.0, hand-written corpus vs the Lisp engine", "**%s / %s** pass, %s equivalent (serialization differs), %s refused by both" % (xs.group(2), xs.group(1), xs.group(4), xs.group(3))))
    passed = len(re.findall(r"^Test Case .* passed", log, re.M))
    failed = len(re.findall(r"^Test Case .* failed", log, re.M))
    skipped = len(re.findall(r"^Test Case .* skipped", log, re.M))
    rows.append(("Unit tests (XCTest)", "%s passed, %s failed, %s skipped" % (n(passed), n(failed), n(skipped))))
    head = "Written by `tools/readme-sections.py` from a `swift test` run%s against the Lisp engine's export at %s (`Tests/export-manifest.json`):" % (
        (" with Swift %s" % version) if version else "", rev)
    return "\n".join([head, "", "| area | status |", "|---|---|"] + ["| %s | %s |" % r for r in rows])


def splice(readme, name, body):
    b, e = "<!-- %s -->" % name, "<!-- /%s -->" % name
    i, j = readme.index(b) + len(b), readme.index(e)
    return readme[:i] + "\n" + body + "\n" + readme[j:]


def main():
    args = sys.argv[1:]
    mode = args[0] if args else "refused"
    path = os.path.join(ROOT, "README.md")
    readme = text("README.md")
    fresh = splice(readme, "refused", refused())
    if mode in ("conformance", "check") and len(args) > 1:
        fresh = splice(fresh, "conformance", conformance(open(args[1], encoding="utf-8", errors="replace").read(), args[2] if len(args) > 2 else ""))
    if mode == "check":
        if fresh != readme:
            sys.exit("readme-sections: README.md is stale (python3 -I tools/readme-sections.py refused | conformance LOG)")
        print("readme-sections: README.md's sections are the package's")
        return
    if mode not in ("refused", "conformance"):
        sys.exit(__doc__)
    if fresh != readme:
        open(path, "w", encoding="utf-8").write(fresh)
    print("readme-sections: %s written" % ("REFUSED and CONFORMANCE" if mode == "conformance" else "REFUSED"))


if __name__ == "__main__":
    main()
