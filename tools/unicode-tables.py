"""tools/unicode-tables.py VERSION SCOPE CACHE SHA-DATA SHA-EXCLUSIONS SHA-BLOCKS

Writes, on stdout, the table set for one Unicode version, from that
version's pinned UnicodeData.txt, CompositionExclusions.txt and Blocks.txt
in CACHE (named <file>-<version>.txt). Run by tools/unicode-tables.sh,
which verifies the hashes first; they are passed in only so the generated
file can name what it was made from.

Two formats, one set of facts, chosen by SCOPE:
  default  a Swift source file (`enum UnicodeTables_<v>: UnicodeTableSet`),
           compiled into the engine: the version a run gets when it asks
           for none, so it needs no resource bundle to be found.
  bundled  a binary resource (see `encode_data` for the layout), loaded
           lazily by `UnicodeDatabase.forVersion` the first time a run
           asks for that version. About a tenth of the Swift literal's
           size, and nothing for the compiler to type-check.

The output is a pure function of the three files: no dates, no paths, no
dictionary order, so two runs give the same bytes (the drift guard checks
both that and that the checked-in file equals a regeneration).

What is emitted is the SOURCE FACTS, not derivations: per-code-point
general category runs, the block ranges, nonzero canonical combining
classes, the decomposition mappings as listed (Hangul syllables are
algorithmic and not listed), and the composition exclusions as listed.
The full composition exclusion set (UAX #15 §5: adding singletons and
non-starter decompositions) is derived in Swift, beside the code that
reads it.
"""
import sys

CATEGORIES = ["Lu", "Ll", "Lt", "Lm", "Lo", "Mn", "Mc", "Me", "Nd", "Nl", "No",
              "Pc", "Pd", "Ps", "Pe", "Pi", "Pf", "Po", "Zs", "Zl", "Zp",
              "Sm", "Sc", "Sk", "So", "Cc", "Cf", "Cs", "Co", "Cn"]
MAX = 0x10FFFF


def read(cache, name, version):
    with open(f"{cache}/{name}-{version}.txt", encoding="utf-8") as f:
        return f.read().splitlines()


def unicode_data(lines):
    category = {}          # code -> category, for listed code points
    ranges = []            # (lo, hi, category) for <..., First>/<..., Last>
    ccc = {}
    decomposition = {}     # code -> (compat, [scalars])
    first = None
    for line in lines:
        if not line.strip():
            continue
        fields = line.split(";")
        code, name, gc = int(fields[0], 16), fields[1], fields[2]
        if name.endswith(", First>"):
            first = code
            continue
        if name.endswith(", Last>"):
            ranges.append((first, code, gc))
            first = None
            continue
        category[code] = gc
        if int(fields[3]):
            ccc[code] = int(fields[3])
        if fields[5]:
            parts = fields[5].split()
            compat = parts[0].startswith("<")
            if compat:
                parts = parts[1:]
            decomposition[code] = (compat, [int(p, 16) for p in parts])
    return category, ranges, ccc, decomposition


def category_runs(category, ranges):
    by_range = sorted(ranges)
    runs = []
    last = None
    r = 0
    code = 0
    while code <= MAX:
        if r < len(by_range) and by_range[r][0] == code:
            lo, hi, gc = by_range[r]
            r += 1
            if gc != last:
                runs.append((lo, gc))
                last = gc
            code = hi + 1
            continue
        gc = category.get(code, "Cn")
        if gc != last:
            runs.append((code, gc))
            last = gc
        code += 1
    return runs


def exclusions(lines):
    out = []
    for line in lines:
        body = line.split("#", 1)[0].strip()
        if not body:
            continue
        if ".." in body:
            lo, hi = body.split("..")
            out.extend(range(int(lo, 16), int(hi, 16) + 1))
        else:
            out.append(int(body, 16))
    return sorted(set(out))


def blocks(lines):
    out = []
    for line in lines:
        body = line.split("#", 1)[0].strip()
        if not body:
            continue
        span, name = body.split(";")
        lo, hi = span.split("..")
        out.append((int(lo, 16), int(hi, 16), name.strip()))
    return sorted(out)


def hex_array(values, per_line=12):
    rows = []
    for i in range(0, len(values), per_line):
        rows.append("        " + ", ".join(f"0x{v:X}" for v in values[i:i + per_line]) + ",")
    return "\n".join(rows)


def dec_array(values, per_line=24):
    rows = []
    for i in range(0, len(values), per_line):
        rows.append("        " + ", ".join(str(v) for v in values[i:i + per_line]) + ",")
    return "\n".join(rows)


def varint(value):
    out = bytearray()
    while True:
        byte = value & 0x7F
        value >>= 7
        if value:
            out.append(byte | 0x80)
        else:
            out.append(byte)
            return bytes(out)


def encode_data(version, hashes, runs, block_list, ccc, decomposition, excluded):
    """The `bundled` format, read by UnicodeDatabase's `UnicodeTableData(decoding:)`.

    Every integer is an unsigned LEB128 varint; a string is its UTF-8
    length then its bytes; an ascending list is its count then each value
    less the one before (the first less zero). In order:
      "XVUCD1\n"; major, minor, update; the three source hashes;
      the category names (count, strings);
      the category runs: count, starts ascending, then one raw byte each (the name's index);
      the blocks: count, then per block its start less the previous start,
        its last code point less its start, and its name;
      the nonzero combining classes: count, codes ascending, one raw byte each;
      the decompositions: count, codes ascending, then per code
        length << 1 | compatibility, then the mapped scalars (each a varint);
      the listed composition exclusions: count, ascending;
      "END".
    """
    out = bytearray(b"XVUCD1\n")
    w = out.extend

    def string(text):
        data = text.encode("utf-8")
        w(varint(len(data)))
        w(data)

    def ascending(values):
        w(varint(len(values)))
        previous = 0
        for v in values:
            assert v >= previous
            w(varint(v - previous))
            previous = v

    for part in version.split("."):
        w(varint(int(part)))
    for h in hashes:
        string(h)
    w(varint(len(CATEGORIES)))
    for c in CATEGORIES:
        string(c)
    ascending([s for s, _ in runs])
    w(bytes(CATEGORIES.index(c) for _, c in runs))
    w(varint(len(block_list)))
    previous = 0
    for lo, hi, name in block_list:
        w(varint(lo - previous))
        w(varint(hi - lo))
        string(name)
        previous = lo
    codes = sorted(ccc)
    ascending(codes)
    w(bytes(ccc[c] for c in codes))
    decomposed = sorted(decomposition)
    ascending(decomposed)
    for code in decomposed:
        compat, scalars = decomposition[code]
        w(varint(len(scalars) << 1 | (1 if compat else 0)))
    for code in decomposed:
        for scalar in decomposition[code][1]:
            w(varint(scalar))
    ascending(excluded)
    w(b"END")
    return bytes(out)


def main():
    version, scope, cache, sha_data, sha_exclusions, sha_blocks = sys.argv[1:7]
    ident = version.replace(".", "_")
    category, ranges, ccc, decomposition = unicode_data(read(cache, "UnicodeData", version))
    runs = category_runs(category, ranges)
    excluded = exclusions(read(cache, "CompositionExclusions", version))
    block_list = blocks(read(cache, "Blocks", version))
    if scope == "bundled":
        sys.stdout.buffer.write(encode_data(version, [sha_data, sha_exclusions, sha_blocks],
                                            runs, block_list, ccc, decomposition, excluded))
        return
    assert scope == "default", f"unknown scope {scope}"

    decomposed = sorted(decomposition)
    offsets, data = [], []
    for code in decomposed:
        compat, scalars = decomposition[code]
        # the offset into `decompositionData`, its length in the low byte,
        # bit 31 set for a compatibility (tagged) mapping
        assert len(scalars) < 256 and len(data) < (1 << 23)
        offsets.append((len(data) << 8) | len(scalars) | (0x80000000 if compat else 0))
        data.extend(scalars)
    ccc_codes = sorted(ccc)
    major, minor, update = (int(p) for p in version.split("."))

    out = []
    w = out.append
    w(f"// GENERATED by tools/unicode-tables.py from the Unicode {version} Character")
    w("// Database, pinned in tools/unicode-pins.tsv. Do not edit; regenerate with")
    w("// `zsh tools/unicode-tables.sh` (docs/UNICODE.md).")
    w("//")
    w(f"//   UnicodeData-{version}.txt            sha256 {sha_data}")
    w(f"//   CompositionExclusions-{version}.txt  sha256 {sha_exclusions}")
    w(f"//   Blocks-{version}.txt                 sha256 {sha_blocks}")
    w("//")
    w("// Derived from the Unicode Character Database, Copyright © Unicode, Inc.,")
    w("// under the Unicode License v3 (https://www.unicode.org/license.txt).")
    w("")
    w(f"/// The Unicode {version} table set: one `UnicodeTableSet`, read through")
    w("/// `UnicodeDatabase`, never directly.")
    w(f"enum UnicodeTables_{ident}: UnicodeTableSet {{")
    w(f"    static let version = UnicodeVersion({major}, {minor}, {update})")
    w(f"    static let sourceHashes = [\"{sha_data}\",")
    w(f"                               \"{sha_exclusions}\",")
    w(f"                               \"{sha_blocks}\"]")
    w("")
    w("    /// The general category names, in the order of `categoryRunIDs`.")
    w("    static let categoryNames: [String] = [" + ", ".join(f'"{c}"' for c in CATEGORIES) + "]")
    w("")
    w(f"    /// Where each run of one general category starts ({len(runs)} runs).")
    w("    static let categoryRunStarts: [UInt32] = [")
    w(hex_array([s for s, _ in runs]))
    w("    ]")
    w("    static let categoryRunIDs: [UInt8] = [")
    w(dec_array([CATEGORIES.index(c) for _, c in runs]))
    w("    ]")
    w("")
    w(f"    /// Blocks.txt ({len(block_list)} blocks), by first code point.")
    w("    static let blockStarts: [UInt32] = [")
    w(hex_array([b[0] for b in block_list]))
    w("    ]")
    w("    static let blockEnds: [UInt32] = [")
    w(hex_array([b[1] for b in block_list]))
    w("    ]")
    w("    static let blockNames: [String] = [")
    for i in range(0, len(block_list), 4):
        w("        " + ", ".join(f'"{b[2]}"' for b in block_list[i:i + 4]) + ",")
    w("    ]")
    w("")
    w(f"    /// Nonzero canonical combining classes ({len(ccc_codes)} code points).")
    w("    static let combiningClassCodes: [UInt32] = [")
    w(hex_array(ccc_codes))
    w("    ]")
    w("    static let combiningClassValues: [UInt8] = [")
    w(dec_array([ccc[c] for c in ccc_codes]))
    w("    ]")
    w("")
    w(f"    /// Decomposition mappings ({len(decomposed)}): offset << 8 | length into")
    w("    /// `decompositionData`, bit 31 set for a compatibility mapping.")
    w("    static let decompositionCodes: [UInt32] = [")
    w(hex_array(decomposed))
    w("    ]")
    w("    static let decompositionEntries: [UInt32] = [")
    w(hex_array(offsets))
    w("    ]")
    w("    static let decompositionData: [UInt32] = [")
    w(hex_array(data))
    w("    ]")
    w("")
    w(f"    /// CompositionExclusions.txt as listed ({len(excluded)} code points).")
    w("    static let compositionExclusions: [UInt32] = [")
    w(hex_array(excluded))
    w("    ]")
    w("}")
    sys.stdout.write("\n".join(out) + "\n")


main()
