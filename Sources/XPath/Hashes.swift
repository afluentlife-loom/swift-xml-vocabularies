import Foundation

/// fn:hash's five algorithms (spec:fn-40#func-hash “fn:hash”: "Conforming implementations
/// must support … MD5 … SHA-1 … SHA-256 … BLAKE3 … CRC-32"), written out so
/// the package needs no platform crypto library (it builds for Android too).
/// Each answers the digest's octets; CRC-32 its 32-bit value big-endian.
enum Hashes {
    static func md5(_ message: [UInt8]) -> [UInt8] {
        let s: [UInt32] = [7, 12, 17, 22, 7, 12, 17, 22, 7, 12, 17, 22, 7, 12, 17, 22,
                           5, 9, 14, 20, 5, 9, 14, 20, 5, 9, 14, 20, 5, 9, 14, 20,
                           4, 11, 16, 23, 4, 11, 16, 23, 4, 11, 16, 23, 4, 11, 16, 23,
                           6, 10, 15, 21, 6, 10, 15, 21, 6, 10, 15, 21, 6, 10, 15, 21]
        let k: [UInt32] = (0..<64).map { UInt32(truncatingIfNeeded: Int64(abs(sin(Double($0 + 1))) * 4294967296.0)) }
        var (a0, b0, c0, d0): (UInt32, UInt32, UInt32, UInt32) = (0x67452301, 0xefcdab89, 0x98badcfe, 0x10325476)
        var m = message
        let bits = UInt64(message.count) * 8
        m.append(0x80)
        while m.count % 64 != 56 { m.append(0) }
        for i in 0..<8 { m.append(UInt8(truncatingIfNeeded: bits >> (8 * UInt64(i)))) }
        for chunk in stride(from: 0, to: m.count, by: 64) {
            var w = [UInt32](repeating: 0, count: 16)
            for i in 0..<16 {
                let j = chunk + 4 * i
                let b0 = UInt32(m[j]), b1 = UInt32(m[j + 1]), b2 = UInt32(m[j + 2]), b3 = UInt32(m[j + 3])
                w[i] = b0 | (b1 << 8) | (b2 << 16) | (b3 << 24)
            }
            var (a, b, c, d) = (a0, b0, c0, d0)
            for i in 0..<64 {
                var f: UInt32
                var g: Int
                switch i {
                case 0..<16: f = (b & c) | (~b & d); g = i
                case 16..<32: f = (d & b) | (~d & c); g = (5 * i + 1) % 16
                case 32..<48: f = b ^ c ^ d; g = (3 * i + 5) % 16
                default: f = c ^ (b | ~d); g = (7 * i) % 16
                }
                f = f &+ a &+ k[i] &+ w[g]
                a = d; d = c; c = b
                b = b &+ ((f << s[i]) | (f >> (32 - s[i])))
            }
            a0 = a0 &+ a; b0 = b0 &+ b; c0 = c0 &+ c; d0 = d0 &+ d
        }
        return [a0, b0, c0, d0].flatMap { v in (0..<4).map { UInt8(truncatingIfNeeded: v >> (8 * UInt32($0))) } }
    }

    static func padded64BigEndian(_ message: [UInt8]) -> [UInt8] {
        var m = message
        let bits = UInt64(message.count) * 8
        m.append(0x80)
        while m.count % 64 != 56 { m.append(0) }
        for i in (0..<8).reversed() { m.append(UInt8(truncatingIfNeeded: bits >> (8 * UInt64(i)))) }
        return m
    }

    static func bigEndianWords(_ m: [UInt8], _ chunk: Int) -> [UInt32] {
        (0..<16).map { i in
            let j = chunk + 4 * i
            let b0 = UInt32(m[j]), b1 = UInt32(m[j + 1]), b2 = UInt32(m[j + 2]), b3 = UInt32(m[j + 3])
            return (b0 << 24) | (b1 << 16) | (b2 << 8) | b3
        }
    }

    static func octets(_ words: [UInt32]) -> [UInt8] {
        words.flatMap { v in (0..<4).reversed().map { UInt8(truncatingIfNeeded: v >> (8 * UInt32($0))) } }
    }

    static func rotl(_ x: UInt32, _ n: UInt32) -> UInt32 { (x << n) | (x >> (32 - n)) }
    static func rotr(_ x: UInt32, _ n: UInt32) -> UInt32 { (x >> n) | (x << (32 - n)) }

    static func sha1(_ message: [UInt8]) -> [UInt8] {
        var h: [UInt32] = [0x67452301, 0xEFCDAB89, 0x98BADCFE, 0x10325476, 0xC3D2E1F0]
        let m = padded64BigEndian(message)
        for chunk in stride(from: 0, to: m.count, by: 64) {
            var w = bigEndianWords(m, chunk)
            for i in 16..<80 { w.append(rotl(w[i - 3] ^ w[i - 8] ^ w[i - 14] ^ w[i - 16], 1)) }
            var (a, b, c, d, e) = (h[0], h[1], h[2], h[3], h[4])
            for i in 0..<80 {
                let (f, k): (UInt32, UInt32)
                switch i {
                case 0..<20: (f, k) = ((b & c) | (~b & d), 0x5A827999)
                case 20..<40: (f, k) = (b ^ c ^ d, 0x6ED9EBA1)
                case 40..<60: (f, k) = ((b & c) | (b & d) | (c & d), 0x8F1BBCDC)
                default: (f, k) = (b ^ c ^ d, 0xCA62C1D6)
                }
                let t = rotl(a, 5) &+ f &+ e &+ k &+ w[i]
                e = d; d = c; c = rotl(b, 30); b = a; a = t
            }
            h[0] = h[0] &+ a; h[1] = h[1] &+ b; h[2] = h[2] &+ c; h[3] = h[3] &+ d; h[4] = h[4] &+ e
        }
        return octets(h)
    }

    static let sha256K: [UInt32] = [
        0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
        0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
        0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
        0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
        0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
        0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
        0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
        0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
    ]

    static func sha256(_ message: [UInt8]) -> [UInt8] {
        var h: [UInt32] = [0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19]
        let m = padded64BigEndian(message)
        for chunk in stride(from: 0, to: m.count, by: 64) {
            var w = bigEndianWords(m, chunk)
            for i in 16..<64 {
                let s0 = rotr(w[i - 15], 7) ^ rotr(w[i - 15], 18) ^ (w[i - 15] >> 3)
                let s1 = rotr(w[i - 2], 17) ^ rotr(w[i - 2], 19) ^ (w[i - 2] >> 10)
                w.append(w[i - 16] &+ s0 &+ w[i - 7] &+ s1)
            }
            var (a, b, c, d, e, f, g, hh) = (h[0], h[1], h[2], h[3], h[4], h[5], h[6], h[7])
            for i in 0..<64 {
                let s1 = rotr(e, 6) ^ rotr(e, 11) ^ rotr(e, 25)
                let ch = (e & f) ^ (~e & g)
                let t1 = hh &+ s1 &+ ch &+ sha256K[i] &+ w[i]
                let s0 = rotr(a, 2) ^ rotr(a, 13) ^ rotr(a, 22)
                let maj = (a & b) ^ (a & c) ^ (b & c)
                let t2 = s0 &+ maj
                hh = g; g = f; f = e; e = d &+ t1; d = c; c = b; b = a; a = t1 &+ t2
            }
            h[0] = h[0] &+ a; h[1] = h[1] &+ b; h[2] = h[2] &+ c; h[3] = h[3] &+ d
            h[4] = h[4] &+ e; h[5] = h[5] &+ f; h[6] = h[6] &+ g; h[7] = h[7] &+ hh
        }
        return octets(h)
    }

    /// CRC-32 (IEEE 802.3, the reflected polynomial 0xEDB88320), "a 4-octet
    /// xs:hexBinary value representing this integer in big-endian order".
    static func crc32(_ message: [UInt8]) -> [UInt8] {
        var crc: UInt32 = 0xFFFF_FFFF
        for byte in message {
            crc ^= UInt32(byte)
            for _ in 0..<8 { crc = (crc >> 1) ^ (crc & 1 == 0 ? 0 : 0xEDB8_8320) }
        }
        return octets([~crc])
    }

    // MARK: BLAKE3 (the reference algorithm, 32-octet output)

    static let blake3IV: [UInt32] = [0x6A09E667, 0xBB67AE85, 0x3C6EF372, 0xA54FF53A,
                                     0x510E527F, 0x9B05688C, 0x1F83D9AB, 0x5BE0CD19]
    static let blake3Permutation = [2, 6, 3, 10, 7, 0, 4, 13, 1, 11, 12, 5, 9, 14, 15, 8]
    static let chunkStart: UInt32 = 1, chunkEnd: UInt32 = 2, parent: UInt32 = 4, root: UInt32 = 8

    static func compress(_ cv: [UInt32], _ block: [UInt32], _ counter: UInt64, _ length: UInt32, _ flags: UInt32) -> [UInt32] {
        var v = cv + Array(blake3IV[0..<4]) + [UInt32(truncatingIfNeeded: counter), UInt32(truncatingIfNeeded: counter >> 32), length, flags]
        var m = block
        func g(_ a: Int, _ b: Int, _ c: Int, _ d: Int, _ x: UInt32, _ y: UInt32) {
            v[a] = v[a] &+ v[b] &+ x; v[d] = rotr(v[d] ^ v[a], 16)
            v[c] = v[c] &+ v[d]; v[b] = rotr(v[b] ^ v[c], 12)
            v[a] = v[a] &+ v[b] &+ y; v[d] = rotr(v[d] ^ v[a], 8)
            v[c] = v[c] &+ v[d]; v[b] = rotr(v[b] ^ v[c], 7)
        }
        for round in 0..<7 {
            g(0, 4, 8, 12, m[0], m[1]); g(1, 5, 9, 13, m[2], m[3])
            g(2, 6, 10, 14, m[4], m[5]); g(3, 7, 11, 15, m[6], m[7])
            g(0, 5, 10, 15, m[8], m[9]); g(1, 6, 11, 12, m[10], m[11])
            g(2, 7, 8, 13, m[12], m[13]); g(3, 4, 9, 14, m[14], m[15])
            if round < 6 { m = blake3Permutation.map { m[$0] } }
        }
        for i in 0..<8 { v[i] ^= v[i + 8]; v[i + 8] ^= cv[i] }
        return v
    }

    static func words(_ block: ArraySlice<UInt8>) -> [UInt32] {
        var padded = Array(block)
        while padded.count < 64 { padded.append(0) }
        var out: [UInt32] = []
        for i in 0..<16 {
            let b0 = UInt32(padded[4 * i]), b1 = UInt32(padded[4 * i + 1])
            let b2 = UInt32(padded[4 * i + 2]), b3 = UInt32(padded[4 * i + 3])
            out.append(b0 | (b1 << 8) | (b2 << 16) | (b3 << 24))
        }
        return out
    }

    static func blake3(_ message: [UInt8]) -> [UInt8] {
        // Each 1024-octet chunk to a chaining value; a chunk's last block
        // (or, for the only chunk, the root) carries the output flags.
        struct Output { let cv: [UInt32]; let block: [UInt32]; let counter: UInt64; let length: UInt32; let flags: UInt32 }
        func chunkOutput(_ chunk: ArraySlice<UInt8>, _ counter: UInt64) -> Output {
            var cv = blake3IV
            let blocks = stride(from: chunk.startIndex, to: max(chunk.endIndex, chunk.startIndex + 1), by: 64).map {
                chunk[$0..<min($0 + 64, chunk.endIndex)]
            }
            for (i, b) in blocks.enumerated() {
                let flags = (i == 0 ? chunkStart : 0) | (i == blocks.count - 1 ? chunkEnd : 0)
                if i == blocks.count - 1 {
                    return Output(cv: cv, block: words(b), counter: counter, length: UInt32(b.count), flags: flags)
                }
                cv = Array(compress(cv, words(b), counter, 64, flags)[0..<8])
            }
            fatalError("unreachable")
        }
        func chainingValue(_ o: Output) -> [UInt32] { Array(compress(o.cv, o.block, o.counter, o.length, o.flags)[0..<8]) }
        func parentOutput(_ left: [UInt32], _ right: [UInt32]) -> Output {
            Output(cv: blake3IV, block: left + right, counter: 0, length: 64, flags: parent)
        }
        let chunks = stride(from: 0, to: max(message.count, 1), by: 1024).map { message[$0..<min($0 + 1024, message.count)] }
        var stack: [[UInt32]] = []
        var last: Output!
        for (i, c) in chunks.enumerated() {
            let out = chunkOutput(c, UInt64(i))
            if i == chunks.count - 1 {
                last = out
            } else {
                var cv = chainingValue(out)
                var total = UInt64(i + 1)
                while total & 1 == 0 {
                    cv = chainingValue(parentOutput(stack.removeLast(), cv))
                    total >>= 1
                }
                stack.append(cv)
            }
        }
        while let left = stack.popLast() {
            last = parentOutput(left, chainingValue(last))
        }
        let root = compress(last.cv, last.block, last.counter, last.length, last.flags | Hashes.root)
        return Array(root[0..<8].flatMap { v in (0..<4).map { UInt8(truncatingIfNeeded: v >> (8 * UInt32($0))) } })
    }
}
