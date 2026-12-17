import Foundation
import CryptoKit
import CommonCrypto

// 与 TypeScript 版 syncCrypto.ts 对齐：
// PBKDF2-SHA256 (210,000 轮) → AES-256-GCM
// 文件格式：{ "v":1, "iter":…, "salt":"<b64>", "iv":"<b64>", "data":"<b64>" }
// data = ciphertext ‖ 16-byte GCM tag

private let defaultIterations = 210_000
private let keyLength = 32 // 256-bit

private struct Envelope: Codable {
    let v: Int
    let iter: Int
    let salt: String
    let iv: String
    let data: String
}

public struct SyncDecryptError: Error {}

/// 加密明文，返回 JSON 信封字符串
public func encryptText(_ plaintext: String, passphrase: String) throws -> String {
    var saltBytes = [UInt8](repeating: 0, count: 16)
    var ivBytes   = [UInt8](repeating: 0, count: 12)
    guard SecRandomCopyBytes(kSecRandomDefault, saltBytes.count, &saltBytes) == errSecSuccess,
          SecRandomCopyBytes(kSecRandomDefault, ivBytes.count,   &ivBytes)   == errSecSuccess
    else { throw SyncDecryptError() }

    let salt = Data(saltBytes)
    let iv   = Data(ivBytes)
    let key  = try deriveKey(passphrase: passphrase, salt: salt, iterations: defaultIterations)
    let nonce   = try AES.GCM.Nonce(data: iv)
    let sealed  = try AES.GCM.seal(Data(plaintext.utf8), using: key, nonce: nonce)

    var ciphertextAndTag = Data(sealed.ciphertext)
    ciphertextAndTag.append(contentsOf: sealed.tag)

    let envelope = Envelope(
        v: 1, iter: defaultIterations,
        salt: salt.base64EncodedString(),
        iv:   iv.base64EncodedString(),
        data: ciphertextAndTag.base64EncodedString()
    )
    return String(data: try JSONEncoder().encode(envelope), encoding: .utf8)!
}

/// 解密 JSON 信封；口令错误或文件损坏时抛 SyncDecryptError
public func decryptText(_ envelopeString: String, passphrase: String) throws -> String {
    guard let envelopeData = envelopeString.data(using: .utf8),
          let env = try? JSONDecoder().decode(Envelope.self, from: envelopeData),
          let saltData          = Data(base64Encoded: env.salt),
          let ivData            = Data(base64Encoded: env.iv),
          let ciphertextAndTag  = Data(base64Encoded: env.data),
          ciphertextAndTag.count >= 16
    else { throw SyncDecryptError() }

    let ciphertext = ciphertextAndTag.dropLast(16)
    let tag        = ciphertextAndTag.suffix(16)
    let iterations = env.iter > 0 ? env.iter : defaultIterations

    do {
        let key      = try deriveKey(passphrase: passphrase, salt: saltData, iterations: iterations)
        let nonce    = try AES.GCM.Nonce(data: ivData)
        let sealedBox = try AES.GCM.SealedBox(nonce: nonce, ciphertext: ciphertext, tag: tag)
        let plainData = try AES.GCM.open(sealedBox, using: key)
        guard let plaintext = String(data: plainData, encoding: .utf8) else { throw SyncDecryptError() }
        return plaintext
    } catch is SyncDecryptError { throw SyncDecryptError() }
      catch { throw SyncDecryptError() }
}

// MARK: - PBKDF2

private func deriveKey(passphrase: String, salt: Data, iterations: Int) throws -> SymmetricKey {
    guard let passphraseData = passphrase.data(using: .utf8) else { throw SyncDecryptError() }
    var keyBytes = [UInt8](repeating: 0, count: keyLength)
    let status = salt.withUnsafeBytes { saltPtr in
        passphraseData.withUnsafeBytes { pwPtr in
            CCKeyDerivationPBKDF(
                CCPBKDFAlgorithm(kCCPBKDF2),
                pwPtr.baseAddress?.assumingMemoryBound(to: Int8.self), passphraseData.count,
                saltPtr.baseAddress?.assumingMemoryBound(to: UInt8.self), salt.count,
                CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
                UInt32(iterations),
                &keyBytes, keyLength
            )
        }
    }
    guard status == kCCSuccess else { throw SyncDecryptError() }
    return SymmetricKey(data: Data(keyBytes))
}
