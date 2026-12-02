#!/usr/bin/env python3
"""Extract named W3C XSLT 3.0 test cases into a generated Swift table.

    python3 -I tools/extract-w3c-xslt-cases.py SUITE_ROOT > \
        Tests/XSLTTests/W3CPinnedCases.generated.swift

SUITE_ROOT is a checkout of https://github.com/w3c/xslt30-test. The cases
are the ones a change in this package is pinned against, without the full
survey (which needs the CL-generated corpus export and several GB): their
stylesheets (with every module they import or include), environment
source, static and non-static parameters, entry point and expected result,
read from the catalog rather than transcribed.

The W3C XSLT 3.0 test suite is distributed under the W3C Test Suite
licence; the generated file carries the upstream commit.
"""
import os
import re
import subprocess
import sys
import xml.etree.ElementTree as ET

NS = {"t": "http://www.w3.org/2012/10/xslt-test-catalog"}

# test-set file (relative to the suite root) -> case names, or None for
# every case of the set an XSLT 3.0 processor is asked to run (a case whose
# only spec dependency is XSLT 1.0 or 2.0 alone, or which needs an
# optional feature, is left out)
CASES = {
    "tests/insn/copy/_copy-test-set.xml": [f"copy-06{n:02d}" for n in range(12, 28)],
    "tests/attr/shadow/_shadow-test-set.xml": [f"shadow-00{n}" for n in range(1, 9)],
    "tests/attr/use-when/_use-when-test-set.xml": None,
    "tests/attr/static/_static-test-set.xml": None,
    # the survey residue of the three light queues (swift-l4): the cases
    # among the 24 that went pass -> not-pass whose catalogue result this
    # table can judge (an assert, assert-xml or error on the principal
    # result, the source inline or one file)
    "tests/misc/forwards/_forwards-test-set.xml": ["forwards-008", "forwards-103"],
    "tests/fn/extension-functions/_extension-functions-test-set.xml":
        ["extension-functions-0103", "extension-functions-0104"],
    "tests/insn/lre/_lre-test-set.xml": ["lre-020"],
    "tests/type/maps/_maps-test-set.xml": [f"maps-901{c}" for c in "abcde"],
    "tests/attr/xpath-default-namespace/_xpath-default-namespace-test-set.xml":
        ["xpath-default-namespace-0401"],
}


def applies(case):
    """True when an XSLT 3.0 processor without optional features runs CASE."""
    deps = case.find("t:dependencies", NS)
    if deps is None:
        return True
    for dep in deps:
        tag = dep.tag.split("}")[1]
        satisfied = dep.get("satisfied", "true") == "true"
        if tag == "spec":
            versions = dep.get("value").split()
            if satisfied and not any(v.endswith("+") or v == "XSLT30" for v in versions):
                return False
        elif tag == "feature" and satisfied:
            return False
    return True


def swift_string(text):
    if '"""#' in text:
        raise SystemExit("a raw string delimiter inside the text")
    return '#"""\n' + text + '\n"""#'


def modules(root, path, seen):
    """PATH and every module it imports or includes, relative to ROOT."""
    # a module that does not exist is the point of some cases (a use-when
    # that excludes its xsl:include): it is left out, and the case's
    # resolver refuses it
    if path in seen or not os.path.exists(os.path.join(root, path)):
        return
    seen.add(path)
    text = open(os.path.join(root, path), encoding="utf-8").read()
    for href in re.findall(r'<[\w.-]+:(?:import|include)\s[^>]*?\bhref="([^"{]+)"', text):
        modules(root, os.path.normpath(os.path.join(os.path.dirname(path), href)), seen)


def main():
    root = sys.argv[1]
    try:
        commit = subprocess.run(["git", "-C", root, "rev-parse", "HEAD"],
                                capture_output=True, text=True).stdout.strip()
    except OSError:
        commit = ""
    commit = commit or os.path.basename(os.path.normpath(root))
    stylesheets = set()
    rows = []
    for set_file, names in CASES.items():
        tree = ET.parse(os.path.join(root, set_file))
        set_dir = os.path.dirname(set_file)
        environments = {e.get("name"): e for e in tree.getroot().findall("t:environment", NS)}
        for case in tree.getroot().findall("t:test-case", NS):
            name = case.get("name")
            if (names is not None and name not in names) or (names is None and not applies(case)):
                continue
            test = case.find("t:test", NS)
            sheet = os.path.normpath(os.path.join(set_dir, test.find("t:stylesheet", NS).get("file")))
            modules(root, sheet, stylesheets)
            # a catalog param's `as` types the value the driver supplies
            # (static-013c: select="111" as="xs:string"); an atomic `as`
            # is folded into the select as a cast, anything else refused
            params = []
            for p in test.findall("t:param", NS):
                select = p.get("select")
                if p.get("as"):
                    if not re.fullmatch(r"xs:[\w-]+\??", p.get("as")):
                        raise SystemExit(f"{name}: param as={p.get('as')} is not an atomic type")
                    select = f"({select}) cast as {p.get('as')}"
                params.append((p.get("name"), select, p.get("static") == "yes"))
            initial = test.find("t:initial-template", NS)
            source = None
            env = case.find("t:environment", NS)
            if env is not None:
                env = environments.get(env.get("ref"), env)
                src = env.find("t:source", NS)
                content = env.find("t:source/t:content", NS)
                if content is not None:
                    source = content.text
                elif src is not None and src.get("file"):
                    source = open(os.path.join(root, set_dir, src.get("file")), encoding="utf-8").read()
            result = case.find("t:result", NS)
            asserts = [a.text for a in result.iter(f"{{{NS['t']}}}assert")]
            assert_xml = [a.text for a in result.iter(f"{{{NS['t']}}}assert-xml")]
            string_values = [a.text or "" for a in result.iter(f"{{{NS['t']}}}assert-string-value")]
            errors = [e.get("code") for e in result.iter(f"{{{NS['t']}}}error")]
            # any-of: the case passes on any one outcome named (an error
            # code, or the assertions); otherwise every assertion holds
            any_of = len(result) == 1 and result[0].tag.endswith("}any-of")
            rows.append((name, sheet, params, initial.get("name") if initial is not None else None,
                         source, asserts, assert_xml[0] if assert_xml else None,
                         string_values[0] if string_values else None, errors, any_of))

    out = ["// GENERATED by tools/extract-w3c-xslt-cases.py from the W3C XSLT 3.0",
           f"// test suite (https://github.com/w3c/xslt30-test, {commit}). Do not edit.",
           "", "enum W3CPinnedCases {", f'    static let suiteCommit = "{commit}"', "",
           "    struct Case {", "        let name: String", "        let stylesheet: String",
           "        /// (name, select, static)",
           "        let params: [(String, String, Bool)]", "        let initialTemplate: String?",
           "        let source: String?", "        let asserts: [String]",
           "        let assertXML: String?", "        let assertStringValue: String?",
           "        /// the error codes the case accepts (any one of them)",
           "        let errors: [String]",
           "        /// true when an error OR the assertions pass the case (any-of)",
           "        let anyOf: Bool", "    }", "",
           "    static let stylesheets: [String: String] = ["]
    for path in sorted(stylesheets):
        text = open(os.path.join(root, path), encoding="utf-8").read()
        out.append(f'        "{path[len("tests/"):]}": {swift_string(text)},')
    out += ["    ]", "", "    static let cases: [Case] = ["]
    for name, sheet, params, initial, source, asserts, assert_xml, string_value, errors, any_of in rows:
        p = ", ".join(f'("{n}", {swift_string(s)}, {"true" if st else "false"})'
                      for n, s, st in params)
        out.append(f'        Case(name: "{name}", stylesheet: "{sheet[len("tests/"):]}",')
        out.append(f"             params: [{p}],")
        out.append(f'             initialTemplate: {chr(34) + initial + chr(34) if initial else "nil"},')
        out.append(f"             source: {swift_string(source) if source else 'nil'},")
        out.append("             asserts: [" + ", ".join(swift_string(a) for a in asserts) + "],")
        out.append(f"             assertXML: {swift_string(assert_xml) if assert_xml else 'nil'},")
        out.append(f"             assertStringValue: {swift_string(string_value) if string_value is not None else 'nil'},")
        out.append("             errors: [" + ", ".join(f'"{e}"' for e in errors) + f"], anyOf: {'true' if any_of else 'false'}),")
    out += ["    ]", "}", ""]
    sys.stdout.write("\n".join(out))


if __name__ == "__main__":
    main()
