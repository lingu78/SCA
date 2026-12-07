import CryptoKit
import Foundation

/// Bilderna krypteras med en slumpad nyckel per inlägg (AES-256-GCM).
/// Själva nyckeln sparas i postens `encryptedValues`, som CloudKit krypterar
/// end-to-end med nycklar i iCloud-nyckelringen. Bildfilerna (CKAsset) är
/// därför oläsbara för Apple även utan Avancerat dataskydd, så länge
/// `encryptedValues` fungerar i delade zoner. Det är just det prototypen testar.
enum PostCrypto {
    static let version = 1

    enum CryptoError: LocalizedError {
        case sealFailed
        case badKey

        var errorDescription: String? {
            switch self {
            case .sealFailed: return "Kunde inte kryptera bilden."
            case .badKey: return "Nyckeln i inlägget har fel längd."
            }
        }
    }

    static func newKey() -> SymmetricKey {
        SymmetricKey(size: .bits256)
    }

    static func keyData(_ key: SymmetricKey) -> Data {
        key.withUnsafeBytes { Data($0) }
    }

    static func key(from data: Data) throws -> SymmetricKey {
        guard data.count == 32 else { throw CryptoError.badKey }
        return SymmetricKey(data: data)
    }

    static func seal(_ plaintext: Data, key: SymmetricKey) throws -> Data {
        guard let combined = try AES.GCM.seal(plaintext, using: key).combined else {
            throw CryptoError.sealFailed
        }
        return combined
    }

    static func open(_ ciphertext: Data, key: SymmetricKey) throws -> Data {
        try AES.GCM.open(AES.GCM.SealedBox(combined: ciphertext), using: key)
    }
}
