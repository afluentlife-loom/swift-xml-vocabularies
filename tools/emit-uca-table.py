#!/usr/bin/env python3
"""Emit Sources/XPath/UCATable.generated.swift from a CLDR root allkeys table.

usage: tools/emit-uca-table.py PATH/TO/allkeys_CLDR.txt

The source is CLDR root (allkeys_CLDR.txt, UCA 16.0.0), the table the CL
engine's collation generator reads (cl-xml-vocabularies
src/collation/generator.lisp), restricted to the same Unicode blocks
(*unicode-blocks* there): every other codepoint takes UTS #10 §10.1.3's
implicit weights, so the two engines agree element for element. Only
single-codepoint entries are kept, as there.

Each entry is packed little-endian as
    codepoint u32, count u8, then count x (primary u16, secondary u16,
    tertiary u16, variable u8)
and the whole is one base64 string literal (a large array literal is
slow for the Swift compiler; a string is not). Deterministic: the same
source gives the same file.
"""
import base64, re, struct, sys

BLOCKS = [
    (0x0000, 0x007F), (0x0080, 0x00FF), (0x0100, 0x017F), (0x0180, 0x024F),
    (0x0250, 0x02AF), (0x02B0, 0x02FF), (0x0300, 0x036F), (0x0370, 0x03FF),
    (0x0400, 0x04FF), (0x0500, 0x052F), (0x0590, 0x05FF), (0x0600, 0x06FF),
    (0x1E00, 0x1EFF), (0x1F00, 0x1FFF), (0x2000, 0x206F), (0x2070, 0x209F),
    (0x20A0, 0x20CF), (0x2100, 0x214F), (0x2150, 0x218F), (0x2190, 0x21FF),
    (0x2200, 0x22FF), (0x3000, 0x303F), (0x3040, 0x309F), (0x30A0, 0x30FF),
    (0xFF00, 0xFFEF),
]

def in_blocks(cp):
    return any(lo <= cp <= hi for lo, hi in BLOCKS)

def main(path):
    version = None
    entries = []
    element = re.compile(r'\[([.*])([0-9A-F]{4,5})\.([0-9A-F]{4})\.([0-9A-F]{4})\]')
    for line in open(path, encoding='utf-8'):
        if line.startswith('@version'):
            version = line.split()[1]
            continue
        if not line.strip() or line[0] in '#@[':
            continue
        if ';' not in line:
            continue
        cps, rest = line.split(';', 1)
        cps = cps.split()
        if len(cps) != 1:
            continue
        cp = int(cps[0], 16)
        if not in_blocks(cp):
            continue
        elements = [(int(p, 16), int(s, 16), int(t, 16), 1 if v == '*' else 0)
                    for v, p, s, t in element.findall(rest.split('#', 1)[0])]
        entries.append((cp, elements))
    entries.sort()
    blob = bytearray()
    for cp, elements in entries:
        blob += struct.pack('<IB', cp, len(elements))
        for p, s, t, v in elements:
            blob += struct.pack('<HHHB', p, s, t, v)
    encoded = base64.b64encode(bytes(blob)).decode('ascii')
    lines = [encoded[i:i + 100] for i in range(0, len(encoded), 100)]
    out = sys.stdout
    out.write('// UCA collation elements — CLDR root, the CL engine\'s blocks.\n')
    out.write('//\n// GENERATED — DO NOT EDIT. tools/emit-uca-table.py from allkeys_CLDR.txt\n')
    out.write(f'//   UCA version : {version}\n//   entries     : {len(entries)}\n\n')
    out.write('enum UCATable {\n')
    out.write(f'    static let version = "{version}"\n')
    out.write(f'    static let entryCount = {len(entries)}\n')
    out.write('    static let packed = """\n')
    for l in lines:
        out.write('        ' + l + '\n')
    out.write('        """\n}\n')

if __name__ == '__main__':
    main(sys.argv[1])
