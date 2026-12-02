#!/usr/bin/env python3
"""plan-0133: the function signatures XSLT declares for its own fn: functions,
as XSLT 3.0 (the REC, cl specs/retrieved/xslt-rec30.html) writes them, and for
the two XSLT 4.0 adds that this package's function space carries
(apply-templates, map-for-key; cl specs/drafts/xslt-40-20261028.html): each
`<div class="proto">'. A function F&O 3.1 declares (json-to-xml,
xml-to-json) and the map: and op: prototypes XSLT repeats are F&O's to
declare and are left out. A parameter's default (`:= …') is dropped, its
arities written out.

    python3 tools/xslt-signatures.py CL-TREE > Sources/XPath/XSLTSignatures.generated.swift
"""
import hashlib, html, re, sys
cl = sys.argv[1]
SOURCES = [('xslt-30', cl + '/specs/retrieved/xslt-rec30.html', None),
           ('xslt-40', cl + '/specs/drafts/xslt-40-20261028.html', {'apply-templates', 'map-for-key'})]
FO31 = {'json-to-xml', 'xml-to-json'}
rows, seen, digests = [], set(), []
for source, path, only in SOURCES:
    data = open(path, 'rb').read(); digests.append((source, path.split('/specs/')[1], hashlib.sha256(data).hexdigest()))
    for m in re.finditer(r'<div class="proto">(.*?)</div>', data.decode('utf-8'), re.S):
        t = re.sub(r'\s+', ' ', html.unescape(re.sub(r'<[^>]+>', '', m.group(1)))).strip()
        p = re.match(r'fn:([\w-]+)\((.*)\) as (.+)$', t)
        if not p: continue
        local, params, result = p.group(1), p.group(2).strip(), p.group(3).strip()
        if local in FO31 or (only is not None and local not in only): continue
        parts, depth, cur = [], 0, ''
        for c in params:
            depth += c == '('; depth -= c == ')'
            if c == ',' and depth == 0: parts.append(cur); cur = ''
            else: cur += c
        if cur.strip(): parts.append(cur)
        decl = []
        for q in parts:
            q = q.strip(); d = re.match(r'\$[\w-]+ as (.+?)(\s*:=.*)?$', q)
            decl.append((d.group(1).strip(), d.group(2) is not None))
        required = next((i for i, (_, has) in enumerate(decl) if has), len(decl))
        for arity in range(required, len(decl) + 1):
            if (local, arity) in seen: continue
            seen.add((local, arity))
            rows.append((source, local, arity, result, [ty for ty, _ in decl[:arity]]))
def sw(s): return '"' + s.replace('\\', '\\\\').replace('"', '\\"') + '"'
print('// The function signatures XSLT declares for its own fn: functions.')
print('//')
print('// GENERATED — DO NOT EDIT. tools/xslt-signatures.py over cl-xml-vocabularies')
for source, path, digest in digests:
    print('//   %s  %s  sha256 %s' % (source, path, digest))
print('//   %d rows' % len(rows))
print('//')
print('// (source, local name, arity, result type, parameter types), the sequence')
print('// types as the specification writes them.')
print()
print('extension DeclaredSignatures {')
print('    static let xsltRows: [XSLTRow] = [')
for source, local, arity, result, params in sorted(rows, key=lambda r: (r[1], r[2])):
    print('        XSLTRow(%s, %s, %d, %s, [%s]),' % (sw(source), sw(local), arity, sw(result), ', '.join(sw(p) for p in params)))
print('    ]')
print('}')
