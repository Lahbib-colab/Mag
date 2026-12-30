import Foundation
import CryptoKit
import CommonCrypto

/// Chiffrement du plan avant l'envoi en ligne. Format identique à celui de l'éditeur web
/// (PBKDF2-SHA256 puis AES-256-GCM, « données + sceau » en base64). Testé par tools/cloud-test.
enum CloudCrypto {
    static let iterations: UInt32 = 600_000

    static func random(_ n: Int) -> Data { Data((0..<n).map { _ in UInt8.random(in: .min ... .max) }) }

    static func key(passphrase: String, salt: Data) -> SymmetricKey? {
        var out = [UInt8](repeating: 0, count: 32)
        let pass = passphrase.precomposedStringWithCanonicalMapping
        let ok = salt.withUnsafeBytes { s in
            CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), pass, pass.utf8.count,
                                 s.bindMemory(to: UInt8.self).baseAddress, salt.count,
                                 CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), iterations, &out, out.count)
        }
        return ok == kCCSuccess ? SymmetricKey(data: Data(out)) : nil
    }

    static func seal(_ plain: Data, key: SymmetricKey) throws -> (iv: String, data: String) {
        let box = try AES.GCM.seal(plain, using: key)
        return (Data(box.nonce).base64EncodedString(), (box.ciphertext + box.tag).base64EncodedString())
    }

    static func open(iv: String, data: String, key: SymmetricKey) -> Data? {
        guard let n = Data(base64Encoded: iv), let d = Data(base64Encoded: data), d.count >= 16,
              let nonce = try? AES.GCM.Nonce(data: n),
              let box = try? AES.GCM.SealedBox(nonce: nonce, ciphertext: d.dropLast(16), tag: d.suffix(16)) else { return nil }
        return try? AES.GCM.open(box, using: key)
    }
}
