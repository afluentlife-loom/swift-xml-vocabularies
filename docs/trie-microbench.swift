// Micro-benchmark behind docs/TRIE-INTERNING.md §"What a trie buys, measured".
// Run:  swiftc -O docs/trie-microbench.swift -o /tmp/triebench && /tmp/triebench
// Not a package target on purpose: it measures lookup structures in isolation.
import Foundation

// Keys: the fn: names the Swift port implements + operators/keywords.
let fnNames = ["data","string","local-name","namespace-uri","name","node-name","count","empty","exists","head","tail","reverse","subsequence","distinct-values","index-of","insert-before","remove","sum","avg","min","max","position","last","boolean","not","true","false","concat","string-join","substring","string-length","normalize-space","upper-case","lower-case","translate","contains","starts-with","ends-with","substring-before","substring-after","matches","replace","tokenize","codepoints-to-string","string-to-codepoints","compare","codepoint-equal","abs","ceiling","floor","round","round-half-to-even","number","format-number","format-integer","format-date","format-dateTime","format-time","current-date","current-dateTime","current-time","year-from-date","month-from-date","day-from-date","doc","doc-available","root","base-uri","document-uri","lang","id","idref","generate-id","deep-equal","zero-or-one","one-or-more","exactly-one","error","trace","for-each","filter","fold-left","fold-right","for-each-pair","sort","apply","function-lookup","function-name","function-arity","parse-xml","serialize","unparsed-text","unparsed-text-lines","environment-variable","analyze-string","json-to-xml","xml-to-json","parse-json","path","has-children","innermost","outermost","or","and","div","idiv","mod","union","intersect","except","to","eq","ne","lt","le","gt","ge","is","instance","of","treat","as","castable","cast","for","let","some","every","if","then","else","return","in","satisfies"]
let n = fnNames.count

// 1. Dictionary<String, Int32>
var dict: [String: Int32] = [:]
for (i, k) in fnNames.enumerated() { dict[k] = Int32(i) }

// 2. Flat byte trie: nodes as parallel arrays, 256-wide? No — sparse: each node has sorted (byte, child) list. Use a compact DFA: transitions array [node*?]. Simplest robust: children array of 64 slots indexed by a byte class (a-z,0-9,'-','_','.',':', other).
@inline(__always) func cls(_ b: UInt8) -> Int {
    switch b {
    case 97...122: return Int(b - 97)          // a-z 0..25
    case 65...90:  return 26 + Int(b - 65)     // A-Z 26..51
    case 48...57:  return 52 + Int(b - 48)     // 0-9 52..61
    case 45: return 62  // -
    case 95: return 63  // _
    default: return -1
    }
}
var trans: [Int32] = Array(repeating: -1, count: 64)  // node 0
var accept: [Int32] = [-1]
for (i, k) in fnNames.enumerated() {
    var node = 0
    for b in k.utf8 {
        let c = cls(b); precondition(c >= 0)
        var next = trans[node*64 + c]
        if next < 0 {
            next = Int32(accept.count)
            trans.append(contentsOf: Array(repeating: -1, count: 64)); accept.append(-1)
            trans[node*64 + c] = next
        }
        node = Int(next)
    }
    accept[node] = Int32(i)
}
@inline(__always) func trieLookup(_ s: String) -> Int32 {
    var node = 0
    var s = s
    return s.withUTF8 { buf -> Int32 in
        for b in buf {
            let c = cls(b); if c < 0 { return -1 }
            let next = trans[node &* 64 &+ c]; if next < 0 { return -1 }
            node = Int(next)
        }
        return accept[node]
    }
}
// 3. Big switch (what a generated Swift table would compile to)
func switchLookup(_ s: String) -> Int32 {
    switch s {
    case "data": return 0; case "string": return 1; case "local-name": return 2; case "namespace-uri": return 3
    case "count": return 6; case "empty": return 7; case "exists": return 8; case "substring": return 29
    case "string-length": return 30; case "normalize-space": return 31; case "contains": return 35
    case "starts-with": return 36; case "matches": return 40; case "replace": return 41; case "tokenize": return 42
    case "round-half-to-even": return 52; case "format-number": return 54; case "deep-equal": return 73
    case "for-each": return 78; case "fold-left": return 80; case "div": return 100; case "idiv": return 101
    case "mod": return 102; case "instance": return 114; case "castable": return 118; case "satisfies": return 129
    default: return -1
    }
}
// 4. Perfect-ish: length + first byte bucket then memcmp (what a generated table might do)
// skip; the trie is already the "structural" alternative.

let probesHit = ["string","substring","contains","round-half-to-even","div","satisfies","count","normalize-space"]
let probesMiss = ["substrin","containz","round-half-to-evem","dov","satisfy","xount","normalize-spaces","zzzzzzzzzz"]
func bench(_ label: String, _ probes: [String], _ f: (String) -> Int32) {
    let iters = 2_000_000
    var acc: Int32 = 0
    let t0 = DispatchTime.now().uptimeNanoseconds
    for i in 0..<iters { acc &+= f(probes[i & 7]) }
    let t1 = DispatchTime.now().uptimeNanoseconds
    print(String(format: "%-28@ %6.1f ns/lookup  (acc %d)", label, Double(t1 - t0)/Double(iters), acc))
}
print("keys: \(n), trie nodes: \(accept.count), trie bytes: \(trans.count*4)")
for round in 0..<2 {
    if round == 1 { print("--- warm ---") }
    bench("Dictionary hit", probesHit) { dict[$0] ?? -1 }
    bench("Dictionary miss", probesMiss) { dict[$0] ?? -1 }
    bench("switch hit", probesHit, switchLookup)
    bench("switch miss", probesMiss, switchLookup)
    bench("byte-trie hit", probesHit, trieLookup)
    bench("byte-trie miss", probesMiss, trieLookup)
}
