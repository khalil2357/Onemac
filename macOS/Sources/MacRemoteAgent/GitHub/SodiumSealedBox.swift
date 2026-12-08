import Foundation
import CryptoKit

public enum SealedBoxError: Error, LocalizedError {
    case invalidPublicKey
    case encryptionFailed

    public var errorDescription: String? {
        switch self {
        case .invalidPublicKey: return "Invalid base64 Curve25519 public key"
        case .encryptionFailed: return "Failed to encrypt repository secret"
        }
    }
}

/// Pure-Swift libsodium `crypto_box_seal` (X25519 + Blake2b-24 nonce + HSalsa20 + XSalsa20-Poly1305)
/// compatible with GitHub Actions Repository Secrets encryption.
public enum SodiumSealedBox {

    public static func sealBase64(plaintext: String, recipientPublicKeyBase64: String) throws -> String {
        guard let pubBytes = Data(base64Encoded: recipientPublicKeyBase64), pubBytes.count == 32 else {
            throw SealedBoxError.invalidPublicKey
        }
        let sealed = try seal(message: Data(plaintext.utf8), recipientPublicKey: pubBytes)
        return sealed.base64EncodedString()
    }

    public static func seal(message: Data, recipientPublicKey: Data) throws -> Data {
        guard recipientPublicKey.count == 32 else {
            throw SealedBoxError.invalidPublicKey
        }

        let epk = Curve25519.KeyAgreement.PrivateKey()
        let epkPubBytes = epk.publicKey.rawRepresentation
        let recipientKey = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: recipientPublicKey)
        let shared = try epk.sharedSecretFromKeyAgreement(with: recipientKey)
        let sharedBytes = shared.withUnsafeBytes { Data($0) }

        // 1. Subkey = HSalsa20(sharedSecret, zero16) with sigma constants
        let keyMaterial = hsalsa20(key: sharedBytes, nonce: Data(repeating: 0, count: 16))

        // 2. Nonce = Blake2b-24(ephemeralPub || recipientPub)
        var nonceInput = Data(capacity: 64)
        nonceInput.append(epkPubBytes)
        nonceInput.append(recipientPublicKey)
        let nonce = blake2b(data: nonceInput, outputLength: 24)

        // 3. XSalsa20(keyMaterial, nonce) -> subkey = HSalsa20(keyMaterial, nonce[0..<16]), streamNonce = 0(8) || nonce[16..<24]
        let subkey = hsalsa20(key: keyMaterial, nonce: Data(nonce[0..<16]))
        var streamCounterNonce = Data(repeating: 0, count: 16)
        streamCounterNonce.replaceSubrange(8..<16, with: nonce[16..<24])

        // First 32 bytes of Salsa20 keystream = Poly1305 one-time key; next bytes encrypt message
        let block0 = salsa20Block(key: subkey, counterNonce: streamCounterNonce, counter: 0)
        let polyKey = Data(block0[0..<32])

        var ciphertext = Data(capacity: message.count)
        let firstChunkLen = min(32, message.count)
        for i in 0..<firstChunkLen {
            ciphertext.append(message[i] ^ block0[32 + i])
        }

        var offset = 32
        var blockCounter: UInt64 = 1
        while offset < message.count {
            let block = salsa20Block(key: subkey, counterNonce: streamCounterNonce, counter: blockCounter)
            let take = min(64, message.count - offset)
            for i in 0..<take {
                ciphertext.append(message[offset + i] ^ block[i])
            }
            offset += take
            blockCounter += 1
        }

        // 4. Poly1305 MAC over ciphertext
        let mac = poly1305(message: ciphertext, key: polyKey)

        // Output: ephemeralPub(32) || mac(16) || ciphertext
        var result = Data(capacity: 48 + ciphertext.count)
        result.append(epkPubBytes)
        result.append(mac)
        result.append(ciphertext)
        return result
    }

    // MARK: - Salsa20 / HSalsa20

    private static let sigma: [UInt32] = [0x61707865, 0x3320646e, 0x79622d32, 0x6b206574]

    private static func loadLE32(_ data: Data, _ offset: Int) -> UInt32 {
        UInt32(data[offset])
            | (UInt32(data[offset + 1]) << 8)
            | (UInt32(data[offset + 2]) << 16)
            | (UInt32(data[offset + 3]) << 24)
    }

    private static func storeLE32(_ v: UInt32, into out: inout [UInt8], _ offset: Int) {
        out[offset] = UInt8(v & 0xff)
        out[offset + 1] = UInt8((v >> 8) & 0xff)
        out[offset + 2] = UInt8((v >> 16) & 0xff)
        out[offset + 3] = UInt8((v >> 24) & 0xff)
    }

    private static func rotl32(_ x: UInt32, _ n: UInt32) -> UInt32 {
        (x << n) | (x >> (32 - n))
    }

    private static func salsaCore(_ x: inout [UInt32]) {
        for _ in 0..<10 {
            x[4] ^= rotl32(x[0] &+ x[12], 7)
            x[8] ^= rotl32(x[4] &+ x[0], 9)
            x[12] ^= rotl32(x[8] &+ x[4], 13)
            x[0] ^= rotl32(x[12] &+ x[8], 18)

            x[9] ^= rotl32(x[5] &+ x[1], 7)
            x[13] ^= rotl32(x[9] &+ x[5], 9)
            x[1] ^= rotl32(x[13] &+ x[9], 13)
            x[5] ^= rotl32(x[1] &+ x[13], 18)

            x[14] ^= rotl32(x[10] &+ x[6], 7)
            x[2] ^= rotl32(x[14] &+ x[10], 9)
            x[6] ^= rotl32(x[2] &+ x[14], 13)
            x[10] ^= rotl32(x[6] &+ x[2], 18)

            x[3] ^= rotl32(x[15] &+ x[11], 7)
            x[7] ^= rotl32(x[3] &+ x[15], 9)
            x[11] ^= rotl32(x[7] &+ x[3], 13)
            x[15] ^= rotl32(x[11] &+ x[7], 18)

            x[1] ^= rotl32(x[0] &+ x[3], 7)
            x[2] ^= rotl32(x[1] &+ x[0], 9)
            x[3] ^= rotl32(x[2] &+ x[1], 13)
            x[0] ^= rotl32(x[3] &+ x[2], 18)

            x[6] ^= rotl32(x[5] &+ x[4], 7)
            x[7] ^= rotl32(x[6] &+ x[5], 9)
            x[4] ^= rotl32(x[7] &+ x[6], 13)
            x[5] ^= rotl32(x[4] &+ x[7], 18)

            x[11] ^= rotl32(x[10] &+ x[9], 7)
            x[8] ^= rotl32(x[11] &+ x[10], 9)
            x[9] ^= rotl32(x[8] &+ x[11], 13)
            x[10] ^= rotl32(x[9] &+ x[8], 18)

            x[12] ^= rotl32(x[15] &+ x[14], 7)
            x[13] ^= rotl32(x[12] &+ x[15], 9)
            x[14] ^= rotl32(x[13] &+ x[12], 13)
            x[15] ^= rotl32(x[14] &+ x[13], 18)
        }
    }

    private static func hsalsa20(key: Data, nonce: Data) -> Data {
        var x: [UInt32] = [
            sigma[0],
            loadLE32(key, 0), loadLE32(key, 4), loadLE32(key, 8), loadLE32(key, 12),
            sigma[1],
            loadLE32(nonce, 0), loadLE32(nonce, 4), loadLE32(nonce, 8), loadLE32(nonce, 12),
            sigma[2],
            loadLE32(key, 16), loadLE32(key, 20), loadLE32(key, 24), loadLE32(key, 28),
            sigma[3]
        ]
        salsaCore(&x)
        var out = [UInt8](repeating: 0, count: 32)
        storeLE32(x[0], into: &out, 0)
        storeLE32(x[5], into: &out, 4)
        storeLE32(x[10], into: &out, 8)
        storeLE32(x[15], into: &out, 12)
        storeLE32(x[6], into: &out, 16)
        storeLE32(x[7], into: &out, 20)
        storeLE32(x[8], into: &out, 24)
        storeLE32(x[9], into: &out, 28)
        return Data(out)
    }

    private static func salsa20Block(key: Data, counterNonce: Data, counter: UInt64) -> [UInt8] {
        var x: [UInt32] = [
            sigma[0],
            loadLE32(key, 0), loadLE32(key, 4), loadLE32(key, 8), loadLE32(key, 12),
            sigma[1],
            loadLE32(counterNonce, 8), loadLE32(counterNonce, 12),
            UInt32(counter & 0xffffffff), UInt32((counter >> 32) & 0xffffffff),
            sigma[2],
            loadLE32(key, 16), loadLE32(key, 20), loadLE32(key, 24), loadLE32(key, 28),
            sigma[3]
        ]
        let initial = x
        salsaCore(&x)
        var out = [UInt8](repeating: 0, count: 64)
        for i in 0..<16 {
            storeLE32(x[i] &+ initial[i], into: &out, i * 4)
        }
        return out
    }

    // MARK: - Poly1305

    private static func poly1305(message: Data, key: Data) -> Data {
        var r0 = loadLE32(key, 0) & 0x0fffffff
        var r1 = loadLE32(key, 4) & 0x0ffffffc
        var r2 = loadLE32(key, 8) & 0x0ffffffc
        var r3 = loadLE32(key, 12) & 0x0ffffffc

        // Convert to 26-bit limbs (RFC 8439)
        let t0 = UInt64(r0) | (UInt64(r1) << 32)
        let t1 = UInt64(r2) | (UInt64(r3) << 32)
        r0 = UInt32(t0 & 0x3ffffff)
        r1 = UInt32((t0 >> 26) & 0x3ffffff)
        r2 = UInt32(((t0 >> 52) | (t1 << 12)) & 0x3ffffff)
        r3 = UInt32((t1 >> 14) & 0x3ffffff)
        let r4 = UInt32((t1 >> 40) & 0x3ffffff)

        let s1 = UInt64(r1) * 5
        let s2 = UInt64(r2) * 5
        let s3 = UInt64(r3) * 5
        let s4 = UInt64(r4) * 5

        var h0: UInt64 = 0
        var h1: UInt64 = 0
        var h2: UInt64 = 0
        var h3: UInt64 = 0
        var h4: UInt64 = 0

        var idx = 0
        while idx < message.count {
            let blockLen = min(16, message.count - idx)
            var block = [UInt8](repeating: 0, count: 17)
            for j in 0..<blockLen {
                block[j] = message[idx + j]
            }
            block[blockLen] = 1
            let bData = Data(block)
            let lo = UInt64(loadLE32(bData, 0)) | (UInt64(loadLE32(bData, 4)) << 32)
            let hi = UInt64(loadLE32(bData, 8)) | (UInt64(loadLE32(bData, 12)) << 32)

            h0 += lo & 0x3ffffff
            h1 += (lo >> 26) & 0x3ffffff
            h2 += ((lo >> 52) | (hi << 12)) & 0x3ffffff
            h3 += (hi >> 14) & 0x3ffffff
            h4 += ((hi >> 40) & 0x3ffffff) | (UInt64(block[16]) << 24)

            let d0 = h0 * UInt64(r0) + h1 * s4 + h2 * s3 + h3 * s2 + h4 * s1
            var d1 = h0 * UInt64(r1) + h1 * UInt64(r0) + h2 * s4 + h3 * s3 + h4 * s2
            var d2 = h0 * UInt64(r2) + h1 * UInt64(r1) + h2 * UInt64(r0) + h3 * s4 + h4 * s3
            var d3 = h0 * UInt64(r3) + h1 * UInt64(r2) + h2 * UInt64(r1) + h3 * UInt64(r0) + h4 * s4
            var d4 = h0 * UInt64(r4) + h1 * UInt64(r3) + h2 * UInt64(r2) + h3 * UInt64(r1) + h4 * UInt64(r0)

            var c = d0 >> 26; h0 = d0 & 0x3ffffff; d1 += c
            c = d1 >> 26; h1 = d1 & 0x3ffffff; d2 += c
            c = d2 >> 26; h2 = d2 & 0x3ffffff; d3 += c
            c = d3 >> 26; h3 = d3 & 0x3ffffff; d4 += c
            c = d4 >> 26; h4 = d4 & 0x3ffffff; h0 += c * 5
            c = h0 >> 26; h0 &= 0x3ffffff; h1 += c

            idx += blockLen
        }

        var c = h1 >> 26; h1 &= 0x3ffffff; h2 += c
        c = h2 >> 26; h2 &= 0x3ffffff; h3 += c
        c = h3 >> 26; h3 &= 0x3ffffff; h4 += c
        c = h4 >> 26; h4 &= 0x3ffffff; h0 += c * 5
        c = h0 >> 26; h0 &= 0x3ffffff; h1 += c

        var g0 = h0 + 5
        c = g0 >> 26; g0 &= 0x3ffffff
        var g1 = h1 + c
        c = g1 >> 26; g1 &= 0x3ffffff
        var g2 = h2 + c
        c = g2 >> 26; g2 &= 0x3ffffff
        var g3 = h3 + c
        c = g3 >> 26; g3 &= 0x3ffffff
        var g4 = h4 + c &- (1 << 26)

        let mask = (g4 >> 63) &- 1
        g0 &= mask; g1 &= mask; g2 &= mask; g3 &= mask; g4 &= mask
        let nmask = ~mask
        h0 = (h0 & nmask) | g0
        h1 = (h1 & nmask) | g1
        h2 = (h2 & nmask) | g2
        h3 = (h3 & nmask) | g3
        h4 = (h4 & nmask) | g4

        var f0 = ((h0) | (h1 << 26)) & 0xffffffff
        var f1 = ((h1 >> 6) | (h2 << 20)) & 0xffffffff
        var f2 = ((h2 >> 12) | (h3 << 14)) & 0xffffffff
        var f3 = ((h3 >> 18) | (h4 << 8)) & 0xffffffff

        f0 += UInt64(loadLE32(key, 16)); f1 += (f0 >> 32) + UInt64(loadLE32(key, 20))
        f2 += (f1 >> 32) + UInt64(loadLE32(key, 24)); f3 += (f2 >> 32) + UInt64(loadLE32(key, 28))

        var out = [UInt8](repeating: 0, count: 16)
        storeLE32(UInt32(f0 & 0xffffffff), into: &out, 0)
        storeLE32(UInt32(f1 & 0xffffffff), into: &out, 4)
        storeLE32(UInt32(f2 & 0xffffffff), into: &out, 8)
        storeLE32(UInt32(f3 & 0xffffffff), into: &out, 12)
        return Data(out)
    }

    // MARK: - Blake2b (RFC 7693)

    private static let blakeIV: [UInt64] = [
        0x6a09e667f3bcc908, 0xbb67ae8584caa73b, 0x3c6ef372fe94f82b, 0xa54ff53a5f1d36f1,
        0x510e527fade682d1, 0x9b05688c2b3e6c1f, 0x1f83d9abfb41bd6b, 0x5be0cd19137e2179
    ]

    private static let blakeSigma: [[Int]] = [
        [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15],
        [14, 10, 4, 8, 9, 15, 13, 6, 1, 12, 0, 2, 11, 7, 5, 3],
        [11, 8, 12, 0, 5, 2, 15, 13, 10, 14, 3, 6, 7, 1, 9, 4],
        [7, 9, 3, 1, 13, 12, 11, 14, 2, 6, 5, 10, 4, 0, 15, 8],
        [9, 0, 5, 7, 2, 4, 10, 15, 14, 1, 11, 12, 6, 8, 3, 13],
        [2, 12, 6, 10, 0, 11, 8, 3, 4, 13, 7, 5, 15, 14, 1, 9],
        [12, 5, 1, 15, 14, 13, 4, 10, 0, 7, 6, 3, 9, 2, 8, 11],
        [13, 11, 7, 14, 12, 1, 3, 9, 5, 0, 15, 4, 8, 6, 2, 10],
        [6, 15, 14, 9, 11, 3, 0, 8, 12, 2, 13, 7, 1, 4, 10, 5],
        [10, 2, 8, 4, 7, 6, 1, 5, 15, 11, 9, 14, 3, 12, 13, 0],
        [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15],
        [14, 10, 4, 8, 9, 15, 13, 6, 1, 12, 0, 2, 11, 7, 5, 3]
    ]

    private static func rotr64(_ x: UInt64, _ n: UInt64) -> UInt64 {
        (x >> n) | (x << (64 - n))
    }

    private static func blake2b(data: Data, outputLength: Int) -> Data {
        var h = blakeIV
        h[0] ^= 0x01010000 ^ UInt64(outputLength)

        var padded = [UInt8](data)
        let blockCount = max(1, (padded.count + 127) / 128)
        let totalPadded = blockCount * 128
        if padded.count < totalPadded {
            padded.append(contentsOf: [UInt8](repeating: 0, count: totalPadded - padded.count))
        }

        var bytesCompressed: UInt64 = 0
        for b in 0..<blockCount {
            let isLast = (b == blockCount - 1)
            let chunkLen = isLast ? (data.count - b * 128) : 128
            bytesCompressed += UInt64(max(0, chunkLen))

            var m = [UInt64](repeating: 0, count: 16)
            for i in 0..<16 {
                let off = b * 128 + i * 8
                var val: UInt64 = 0
                for k in 0..<8 {
                    val |= UInt64(padded[off + k]) << (k * 8)
                }
                m[i] = val
            }

            var v = [UInt64](repeating: 0, count: 16)
            for i in 0..<8 {
                v[i] = h[i]
                v[i + 8] = blakeIV[i]
            }
            v[12] ^= bytesCompressed
            if isLast { v[14] = ~v[14] }

            func G(_ a: Int, _ b: Int, _ c: Int, _ d: Int, _ x: UInt64, _ y: UInt64) {
                v[a] = v[a] &+ v[b] &+ x; v[d] = rotr64(v[d] ^ v[a], 32)
                v[c] = v[c] &+ v[d];       v[b] = rotr64(v[b] ^ v[c], 24)
                v[a] = v[a] &+ v[b] &+ y; v[d] = rotr64(v[d] ^ v[a], 16)
                v[c] = v[c] &+ v[d];       v[b] = rotr64(v[b] ^ v[c], 63)
            }

            for r in 0..<12 {
                let s = blakeSigma[r]
                G(0, 4, 8, 12, m[s[0]], m[s[1]])
                G(1, 5, 9, 13, m[s[2]], m[s[3]])
                G(2, 6, 10, 14, m[s[4]], m[s[5]])
                G(3, 7, 11, 15, m[s[6]], m[s[7]])
                G(0, 5, 10, 15, m[s[8]], m[s[9]])
                G(1, 6, 11, 12, m[s[10]], m[s[11]])
                G(2, 7, 8, 13, m[s[12]], m[s[13]])
                G(3, 4, 9, 14, m[s[14]], m[s[15]])
            }

            for i in 0..<8 {
                h[i] ^= v[i] ^ v[i + 8]
            }
        }

        var out = Data(count: outputLength)
        for i in 0..<outputLength {
            out[i] = UInt8((h[i / 8] >> ((i % 8) * 8)) & 0xff)
        }
        return out
    }
}
