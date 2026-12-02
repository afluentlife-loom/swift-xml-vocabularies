#!/usr/bin/env python3
"""tools/emit-cldr-rbnf.py — CLDR's rule-based number format data, as the CL
engine reads it (cl-xml-vocabularies src/fn/rbnf.lisp over its vendored
data/cldr: rbnf/*.xml, supplemental/plurals.xml and ordinals.xml,
number-symbols.xml; CLDR 48, Unicode License V3), emitted as
Sources/XPath/CLDRRBNF.generated.swift for the Swift port (RBNF.swift).

plan-0026 S4. Rust's plan-0025 did the same from the same files
(tools/emit-cldr-rbnf.py there); nothing is downloaded. The rule texts are
kept as CLDR writes them — the port parses them, as rbnf.lisp does — and
packed one string per locale so the compiler sees a few string literals,
not a hundred thousand array elements:
  each rule set   U+001E name U+001F access ("private" or "")
  each rule       U+001D value U+001F radix ("" for 10) U+001F text
Plural rules: one string per (type, locales), "category U+001F condition"
records joined by U+001D. Number symbols: locale -> [group, digits].

usage: emit-cldr-rbnf.py CL-REPO > Sources/XPath/CLDRRBNF.generated.swift
"""
import hashlib, os, sys
import xml.etree.ElementTree as ET

repo = sys.argv[1]
cldr = os.path.join(repo, 'data/cldr')
digest = hashlib.sha256()

def read(path):
    data = open(path, 'rb').read()
    digest.update(os.path.relpath(path, cldr).encode() + b'\0' + data)
    return ET.fromstring(data)

def swift(s):
    out = ['"']
    for ch in s:
        o = ord(ch)
        if ch == '\\': out.append('\\\\')
        elif ch == '"': out.append('\\"')
        elif ch == '\n': out.append('\\n')
        elif ch == '\t': out.append('\\t')
        elif o < 0x20 or 0x7f <= o < 0xa0 or o in (0xad, 0x200b, 0x200c, 0x200d, 0x2028, 0x2029, 0xfeff):
            out.append('\\u{%x}' % o)
        else: out.append(ch)
    out.append('"')
    return ''.join(out)

locales = {}
for name in sorted(os.listdir(os.path.join(cldr, 'rbnf'))):
    if not name.endswith('.xml'): continue
    root = read(os.path.join(cldr, 'rbnf', name))
    parts = []
    for rbnf in root.findall('rbnf'):
        for grouping in rbnf.findall('rulesetGrouping'):
            for ruleset in grouping.findall('ruleset'):
                parts.append('\x1e' + ruleset.get('type', '') + '\x1f' + (ruleset.get('access') or ''))
                for rule in ruleset.findall('rbnfrule'):
                    value = rule.get('value')
                    if value is None: continue
                    parts.append('\x1d' + value + '\x1f' + (rule.get('radix') or '') + '\x1f' + (rule.text or ''))
    locales[name[:-4]] = ''.join(parts)

plurals = []
for kind, file in (('cardinal', 'plurals.xml'), ('ordinal', 'ordinals.xml')):
    root = read(os.path.join(cldr, 'supplemental', file))
    for p in root.findall('plurals'):
        for rules in p.findall('pluralRules'):
            text = '\x1d'.join(r.get('count') + '\x1f' + (r.text or '') for r in rules.findall('pluralRule'))
            plurals.append((kind, rules.get('locales'), text))

symbols = {}
root = read(os.path.join(cldr, 'number-symbols.xml'))
for l in root.findall('locale'):
    symbols[l.get('type')] = (l.get('group'), l.get('digits'))

w = sys.stdout.write
w('// CLDR rule-based number format data (CLDR 48), for RBNF.swift.\n//\n')
w('// GENERATED — DO NOT EDIT. tools/emit-cldr-rbnf.py over cl-xml-vocabularies\n')
w('// data/cldr (rbnf/*.xml, supplemental/plurals.xml, supplemental/ordinals.xml,\n')
w('// number-symbols.xml)\n//   sha256 %s\n//   %d locales\n//\n' % (digest.hexdigest(), len(locales)))
w('// The data is Unicode, Inc.\'s, under the Unicode License V3\n')
w('// (cl-xml-vocabularies data/cldr/LICENSE): Copyright © 1991-2025 Unicode, Inc.\n\n')
w('extension CLDRRBNF {\n    static let locales: [String: String] = [\n')
for k in sorted(locales): w('        %s: %s,\n' % (swift(k), swift(locales[k])))
w('    ]\n\n    static let plurals: [(type: String, locales: String, rules: String)] = [\n')
for kind, locs, text in plurals: w('        (%s, %s, %s),\n' % (swift(kind), swift(locs), swift(text)))
w('    ]\n\n    static let numberSymbols: [String: [String]] = [\n')
for k in sorted(symbols): w('        %s: [%s, %s],\n' % (swift(k), swift(symbols[k][0]), swift(symbols[k][1])))
w('    ]\n}\n')
print('%d locales, %d plural sets, %d symbol rows' % (len(locales), len(plurals), len(symbols)), file=sys.stderr)
