import Foundation
import Security

final class AdbKeyPair {
    private static let keyLengthBits = 2048
    private static let keyLengthWords = 64

    let privateKey: SecKey
    let publicKeyBytes: Data // Null-terminated ADB public key string
    let publicKeyBase64: String
    let privateKeyBase64: String

    private static var docsDir: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
    }
    private static var pubURL: URL { docsDir.appendingPathComponent("adb_key.pub") }
    private static var priURL: URL { docsDir.appendingPathComponent("adb_key.pri") }

    private init(privateKey: SecKey, publicKeyBytes: Data, publicKeyBase64: String, privateKeyBase64: String) {
        self.privateKey = privateKey
        self.publicKeyBytes = publicKeyBytes
        self.publicKeyBase64 = publicKeyBase64
        self.privateKeyBase64 = privateKeyBase64
    }

    static func loadOrGenerate() throws -> AdbKeyPair {
        if let existing = try? loadFromDisk() {
            return existing
        }
        return try generateAndSave()
    }

    static func reset() throws -> AdbKeyPair {
        try? FileManager.default.removeItem(at: pubURL)
        try? FileManager.default.removeItem(at: priURL)
        return try generateAndSave()
    }

    static func loadFromDisk() throws -> AdbKeyPair {
        let pubStr = try String(contentsOf: pubURL, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
        let priStr = try String(contentsOf: priURL, encoding: .utf8)
        let priClean = priStr
            .replacingOccurrences(of: "-----BEGIN RSA PRIVATE KEY-----", with: "")
            .replacingOccurrences(of: "-----END RSA PRIVATE KEY-----", with: "")
            .replacingOccurrences(of: "-----BEGIN PRIVATE KEY-----", with: "")
            .replacingOccurrences(of: "-----END PRIVATE KEY-----", with: "")
            .replacingOccurrences(of: "\n", with: "")
            .replacingOccurrences(of: "\r", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        guard let priData = Data(base64Encoded: priClean) else {
            throw NSError(domain: "AdbKeyPair", code: -1, userInfo: [NSLocalizedDescriptionKey: "Invalid private key base64"])
        }

        let attrs: [String: Any] = [
            kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
            kSecAttrKeyClass as String: kSecAttrKeyClassPrivate,
            kSecAttrKeySizeInBits as String: keyLengthBits
        ]
        var err: Unmanaged<CFError>?
        guard let secKey = SecKeyCreateWithData(priData as CFData, attrs as CFDictionary, &err) else {
            throw err?.takeRetainedValue() ?? NSError(domain: "AdbKeyPair", code: -2)
        }

        var pubBytes = Data(pubStr.utf8)
        pubBytes.append(0)
        return AdbKeyPair(privateKey: secKey, publicKeyBytes: pubBytes, publicKeyBase64: pubStr, privateKeyBase64: priClean)
    }

    static func saveCustom(publicKeyBase64: String, privateKeyBase64: String) throws -> AdbKeyPair {
        try publicKeyBase64.trimmingCharacters(in: .whitespacesAndNewlines).write(to: pubURL, atomically: true, encoding: .utf8)
        let pem = "-----BEGIN RSA PRIVATE KEY-----\n\(privateKeyBase64.trimmingCharacters(in: .whitespacesAndNewlines))\n-----END RSA PRIVATE KEY-----"
        try pem.write(to: priURL, atomically: true, encoding: .utf8)
        return try loadFromDisk()
    }

    static func generateAndSave() throws -> AdbKeyPair {
        let attrs: [String: Any] = [
            kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
            kSecAttrKeySizeInBits as String: keyLengthBits
        ]
        var err: Unmanaged<CFError>?
        guard let privateKey = SecKeyCreateRandomKey(attrs as CFDictionary, &err) else {
            throw err?.takeRetainedValue() ?? NSError(domain: "AdbKeyPair", code: -3)
        }
        guard let publicKey = SecKeyCopyPublicKey(privateKey),
              let pubDER = SecKeyCopyExternalRepresentation(publicKey, &err) as Data?,
              let priDER = SecKeyCopyExternalRepresentation(privateKey, &err) as Data? else {
            throw err?.takeRetainedValue() ?? NSError(domain: "AdbKeyPair", code: -4)
        }

        let (modulus, exponent) = try extractRSAPublicComponents(pkcs1Data: pubDER)
        let adbPubStruct = buildAdbPublicKeyStruct(modulus: modulus, exponent: exponent)
        let pubB64 = adbPubStruct.base64EncodedString() + " one@Aphone"
        let priB64 = priDER.base64EncodedString()

        try pubB64.write(to: pubURL, atomically: true, encoding: .utf8)
        let pem = "-----BEGIN RSA PRIVATE KEY-----\n\(priB64)\n-----END RSA PRIVATE KEY-----"
        try pem.write(to: priURL, atomically: true, encoding: .utf8)

        var pubBytes = Data(pubB64.utf8)
        pubBytes.append(0)
        return AdbKeyPair(privateKey: privateKey, publicKeyBytes: pubBytes, publicKeyBase64: pubB64, privateKeyBase64: priB64)
    }

    func signPayload(_ token: Data) throws -> Data {
        var err: Unmanaged<CFError>?
        guard let sig = SecKeyCreateSignature(
            privateKey,
            .rsaSignatureDigestPKCS1v15SHA1,
            token as CFData,
            &err
        ) as Data? else {
            throw err?.takeRetainedValue() ?? NSError(domain: "AdbKeyPair", code: -5)
        }
        return sig
    }

    // MARK: - ASN.1 PKCS#1 Public Key Parser
    private static func extractRSAPublicComponents(pkcs1Data: Data) throws -> (modulus: Data, exponent: UInt32) {
        let bytes = [UInt8](pkcs1Data)
        var idx = 0

        func readTag(_ expected: UInt8) throws -> Int {
            guard idx < bytes.count, bytes[idx] == expected else {
                throw NSError(domain: "AdbKeyPair", code: -10, userInfo: [NSLocalizedDescriptionKey: "Unexpected ASN.1 tag"])
            }
            idx += 1
            guard idx < bytes.count else { throw NSError(domain: "AdbKeyPair", code: -11) }
            let first = bytes[idx]
            idx += 1
            if first & 0x80 == 0 {
                return Int(first)
            }
            let lenCount = Int(first & 0x7F)
            var length = 0
            for _ in 0..<lenCount {
                guard idx < bytes.count else { throw NSError(domain: "AdbKeyPair", code: -12) }
                length = (length << 8) | Int(bytes[idx])
                idx += 1
            }
            return length
        }

        _ = try readTag(0x30) // SEQUENCE
        let modLen = try readTag(0x02) // INTEGER modulus
        var modBytes = Array(bytes[idx..<(idx + modLen)])
        idx += modLen
        if modBytes.first == 0x00 { modBytes.removeFirst() }

        let expLen = try readTag(0x02) // INTEGER exponent
        var expVal: UInt32 = 0
        for i in 0..<expLen {
            expVal = (expVal << 8) | UInt32(bytes[idx + i])
        }
        return (Data(modBytes), expVal)
    }

    // MARK: - ADB Montgomery Public Key Encoding (524 bytes)
    private static func buildAdbPublicKeyStruct(modulus: Data, exponent: UInt32) -> Data {
        // Convert big-endian modulus bytes into 64 little-endian UInt32 words
        var nWords = [UInt32](repeating: 0, count: keyLengthWords)
        let modBytes = [UInt8](modulus)
        let count = modBytes.count
        for i in 0..<min(count, keyLengthWords * 4) {
            let byte = modBytes[count - 1 - i]
            nWords[i / 4] |= UInt32(byte) << ((i % 4) * 8)
        }

        // n0inv = -n[0]^(-1) mod 2^32 (Newton's method mod 2^32)
        let n0 = nWords[0]
        var inv: UInt32 = 1
        for _ in 0..<5 {
            inv = inv &* (2 &- n0 &* inv)
        }
        let n0inv = 0 &- inv

        // Compute R^2 mod N where R = 2^2048 using 4096-bit shift-and-subtract
        let rrWords = modPow2(power: 4096, mod: nWords)

        var out = Data(capacity: 524)
        func appendLE(_ v: UInt32) {
            var le = v.littleEndian
            withUnsafeBytes(of: &le) { out.append(contentsOf: $0) }
        }
        appendLE(UInt32(keyLengthWords))
        appendLE(n0inv)
        for w in nWords { appendLE(w) }
        for w in rrWords { appendLE(w) }
        appendLE(exponent)
        return out
    }

    private static func modPow2(power: Int, mod: [UInt32]) -> [UInt32] {
        let words = mod.count
        var acc = [UInt32](repeating: 0, count: words)
        acc[0] = 1

        for _ in 0..<power {
            // acc = acc << 1
            var carry: UInt32 = 0
            for i in 0..<words {
                let nextCarry = acc[i] >> 31
                acc[i] = (acc[i] << 1) | carry
                carry = nextCarry
            }
            // if carry != 0 || acc >= mod -> acc -= mod
            if carry != 0 || compareWords(acc, mod) >= 0 {
                var borrow: UInt64 = 0
                for i in 0..<words {
                    let diff = UInt64(acc[i]) &- UInt64(mod[i]) &- borrow
                    acc[i] = UInt32(truncatingIfNeeded: diff)
                    borrow = (diff >> 63) & 1
                }
            }
        }
        return acc
    }

    private static func compareWords(_ a: [UInt32], _ b: [UInt32]) -> Int {
        for i in stride(from: a.count - 1, through: 0, by: -1) {
            if a[i] != b[i] { return a[i] > b[i] ? 1 : -1 }
        }
        return 0
    }
}
