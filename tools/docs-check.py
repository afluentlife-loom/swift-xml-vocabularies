#!/usr/bin/env python3
"""tools/docs-check.py — do the documents hold together? (cl plan-0716, decision
1226; the Rust port's crates/xml/tests/docs.rs is its model.) It reads text and
needs no Swift, Lisp or network. Python's standard library only.

    python3 -I tools/docs-check.py            # exit 1, every problem listed
    python3 -I tools/docs-check.py selftest   # each judge on a planted fault

  README     README.md has the sections a reader of other projects looks for
            , in its order, and a
             table of contents that is its sections.
  EXAMPLE    the README's example is the code of Tests/XSLTTests/
             ReadmeExampleTests.swift, line for line, which runs it.
  LINKS      every relative link of README.md, CONTRIBUTING.md and docs/ names
             a file that is published, and a heading or id that is in it.
  INDEX      docs/README.md links every file of docs/ that is published.
  TECHNIQUES every section of a docs/techniques/ page has its id above it and
             its three parts, names files and identifiers that exist, and is
             cited by its key, id and heading from one of those files; every
             page is in the index.

XDMTests/DocsCheckTests runs it on `swift test' where there is a python3.
"""
import os
import re
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SECTIONS = ["Table of Contents", "Background", "Install", "Usage", "Conformance, measured", "Performance, measured",
            "How it is made", "Not supported", "Documentation", "Maintainers", "Contributing", "License"]
PARTS = ["### Prior art", "### Where it is", "### Measured"]


def text(path):
    with open(os.path.join(ROOT, path), encoding="utf-8") as f:
        return f.read()


def prose(page):
    """PAGE's lines with fenced blocks and comments blanked."""
    out, fenced = [], False
    for line in page.split("\n"):
        if line.startswith("```"):
            fenced = not fenced
            out.append("")
        else:
            out.append("" if fenced else re.sub(r"<!--.*?-->", "", line))
    return out


def slug(heading):
    """The anchor the hosting service gives HEADING."""
    h = re.sub(r"\[([^\]]*)\]\([^)]*\)", r"\1", heading)
    return re.sub(r"[^\w\- ]", "", h.lower()).replace(" ", "-")


def anchors(page):
    lines = prose(page)
    got = {m.group(1) for line in lines for m in re.finditer(r'<a id="([^"]+)">', line)}
    for line in lines:
        m = re.match(r"#+ (.*)", line)
        if m:
            got.add(slug(m.group(1).strip()))
    return got


def links(page):
    joined = "\n".join(prose(page))
    joined = re.sub(r"`[^`\n]*`", "", joined)
    return re.findall(r"\]\(([^)\s]+)\)", joined) + re.findall(r"(?m)^\[[^\]]+\]: (\S+)", joined)


def readme_problems(page):
    heads = [m.group(1) for line in prose(page) for m in [re.match(r"## (.*)", line)] if m]
    out = [] if page.startswith("# ") else ["README.md: the first line is no title"]
    if heads != SECTIONS:
        out.append(f"README.md: its sections are {heads}, not {SECTIONS}")
    m = re.search(r"(?ms)^## Table of Contents\n(.*?)^## ", page)
    listed = re.findall(r"(?m)^- \[([^\]]+)\]\(#([^)]+)\)", m.group(1)) if m else []
    want = [(h, slug(h)) for h in heads if h != "Table of Contents"]
    if listed != want:
        out.append(f"README.md: its table of contents lists {listed}, not {want}")
    return out


def example_problems(page, test):
    """The lines of PAGE's block that imports XSLT that TEST does not have, their
    comments apart."""
    blocks = re.findall(r"(?ms)^```swift\n(.*?)^```", page)
    block = next((b for b in blocks if "import XSLT" in b), None)
    if block is None:
        return ["README.md: no example that imports XSLT"]
    have = {line.strip() for line in test.split("\n")}
    lines = [re.sub(r"\s+// .*$", "", line).strip() for line in block.split("\n")]
    return [f"README.md: the example's line is not in its test: {line}" for line in lines if line and line not in have]


def link_problems(path, page, published, read):
    """PAGE at PATH; PUBLISHED the paths that are, READ a path's text."""
    out = []
    for link in links(page):
        if re.match(r"[a-z]+:", link):
            continue
        target, _, anchor = link.partition("#")
        full = os.path.normpath(os.path.join(os.path.dirname(path), target)) if target else path
        if full not in published and not any(p.startswith(full.rstrip("/") + "/") for p in published):
            out.append(f"{path}: {link}: no such published file")
        elif anchor and full.endswith(".md") and anchor not in anchors(page if not target else read(full)):
            out.append(f"{path}: {link}: no such heading or id")
    return out


def names(code, word):
    return re.search(r"(?<![\w])" + re.escape(word) + r"(?![\w])", code) is not None


def technique_problems(path, page, read):
    """What PAGE, a techniques page at PATH, lacks; READ answers a file's text,
    or None for no such file."""
    out, seen = [], set()
    name = os.path.basename(path)[:-3]
    lines = prose(page)
    for i, line in enumerate(lines):
        if line.startswith("## ") and not (i and lines[i - 1].startswith('<a id="')):
            out.append(f"{path}: {line}: no id above it")
    for section in "\n".join(lines).split('\n<a id="')[1:]:
        ident = section.split('"')[0]
        at = f"{path}#{ident}"
        if ident in seen:
            out.append(f"{at}: the id twice")
        seen.add(ident)
        heading = section.split("\n")[1].lstrip("#").strip() if "\n" in section else ""
        out += [f"{at}: no {part}" for part in PARTS if f"\n{part}\n" not in section]
        place = section.partition("\n### Where it is\n")[2].split("\n### ")[0]
        rows = [re.findall(r"`([^`]+)`", row) for row in place.split("\n") if row.startswith("- `")]
        if not rows:
            out.append(f"{at}: names no file")
        # the scheme apart from its key, so this file cites nothing itself
        cited = "spec" + f":doc-swift-{name}#{ident} (implements) “{heading}”"
        for row in rows:
            code = read(row[0])
            if code is None:
                out.append(f"{at}: no file {row[0]}")
            else:
                out += [f"{at}: {row[0]} does not name {w}" for w in row[1:] if not names(code, w)]
        if rows and not any(cited in (read(row[0]) or "") for row in rows):
            out.append(f"{at}: none of its files has {cited}")
    return out


def published():
    """The tracked files that ship: tools/fresh-snapshot.exclude's left out. A
    directory with no git (an unpacked source archive) is all it holds."""
    try:
        files = subprocess.run(["git", "-C", ROOT, "ls-files"], check=True, capture_output=True, text=True).stdout.split("\n")
    except (OSError, subprocess.CalledProcessError):
        files = [os.path.relpath(os.path.join(d, f), ROOT) for d, dirs, fs in os.walk(ROOT) for f in fs if "/." not in d[len(ROOT):]]
    out = []
    if os.path.exists(os.path.join(ROOT, "tools/fresh-snapshot.exclude")):
        out = [row.split("\t")[0] for row in text("tools/fresh-snapshot.exclude").split("\n") if row and row[0] not in "#!"]
    return {f for f in files if f and not any(f == p or (p.endswith("/") and f.startswith(p)) for p in out)}


def read_or_none(path):
    try:
        return text(path)
    except OSError:
        return None


def problems():
    ship = published()
    pages = ["README.md", "CONTRIBUTING.md"] + sorted(f for f in ship if re.match(r"docs/(techniques/)?[^/]+\.md$", f))
    out = readme_problems(text("README.md")) + example_problems(text("README.md"), text("Tests/XSLTTests/ReadmeExampleTests.swift"))
    for path in pages:
        out += [f"{path}: not published"] if path not in ship else link_problems(path, text(path), ship, text)
    index = text("docs/README.md")
    linked = {os.path.normpath(os.path.join("docs", link.partition("#")[0])) for link in links(index)}
    out += [f"docs/README.md: does not link {f}" for f in sorted(ship) if re.match(r"docs/[^/]+$", f) and f != "docs/README.md" and f not in linked]
    techniques = [p for p in pages if p.startswith("docs/techniques/") and not p.endswith("/README.md")]
    table = text("docs/techniques/README.md")
    for path in techniques:
        out += technique_problems(path, text(path), read_or_none)
        if f"]({os.path.basename(path)})" not in table:
            out.append(f"{path}: not in docs/techniques/README.md")
    sections = sum(text(p).count('\n<a id="') for p in techniques)
    if sections < 15:
        out.append(f"docs/techniques/: {sections} sections, of 15 at least")
    return out, f"{len(pages)} pages, {len(techniques)} techniques pages, {sections} sections"


def selftest():
    """Each judge on a good page and on one fault at a time."""
    good = '# T\n\n<a id="a"></a>\n## A b\n\n### Prior art\n\nx\n\n### Where it is\n\n- `x.swift`: `f`\n\n### Measured\n\nx\n'
    code = {"x.swift": "/// " + "spec" + ":doc-swift-p#a (implements) “A b”.\nfunc f() {}\n"}
    judge = lambda page, files=code: technique_problems("docs/techniques/p.md", page, files.get)
    faults = [judge(good.replace(a, b)) for a, b in [("`f`", "`g`"), ("### Measured", "### Other"), ('<a id="a"></a>\n## A b', '<a id="a"></a>\n\n## A b')]]
    faults += [judge(good, {"x.swift": code["x.swift"].replace("A b”", "A c”")}), judge(good, {"x.swift": "func f() {}\n"})]
    faults += [judge(good + good[len("# T\n"):])]
    ship, pages = {"README.md", "docs/a.md"}, {"docs/a.md": "# A\n\n## One two\n"}
    ok = lambda page: link_problems("README.md", page, ship, pages.get)
    faults += [ok("[a](docs/b.md)"), ok("[a](docs/a.md#three)"), ok("[a](#none)")]
    toc = "".join(f"- [{h}](#{slug(h)})\n" for h in SECTIONS[1:])
    readme = "# R\n\n## Table of Contents\n\n" + toc + "\n" + "".join(f"## {h}\n\nx\n\n" for h in SECTIONS[1:])
    faults += [readme_problems(readme.replace("## Usage", "## Use")), readme_problems(readme.replace("- [License](#license)\n", ""))]
    example = "```swift\nimport XSLT\nlet a = f()   // 1\n```\n"
    faults += [example_problems(example, "import XSLT\n  let a = g()\n"), example_problems("no block", "")]
    clean = [example_problems(example, "import XSLT\n  let a = f()\n"), judge(good), ok("[a](docs/a.md#one-two) [b](https://example.org/)"), readme_problems(readme)]
    bad = [i for i, f in enumerate(faults) if not f] + [f"clean {i}: {c}" for i, c in enumerate(clean) if c]
    print(f"docs-check selftest: {len(faults)} planted faults found, {len(clean)} clean pages clean" if not bad else f"docs-check selftest: {bad}")
    return 1 if bad else 0


def main():
    if sys.argv[1:] == ["selftest"]:
        return selftest()
    out, what = problems()
    for line in out:
        print(line)
    print(f"docs-check: {what}, " + ("clean" if not out else f"{len(out)} problems"))
    return 1 if out else 0


if __name__ == "__main__":
    sys.exit(main())
