import CryptoKit
import Foundation

/// AES-256-GCM with a key derived from the pairing code (HKDF-SHA256). Matches the Android side.
enum BridgeCrypto {
    static func normalize(_ code: String) -> String {
        String(code.uppercased().filter { $0.isLetter || $0.isNumber })
    }

    static func key(from code: String) -> SymmetricKey {
        HKDF<SHA256>.deriveKey(
            inputKeyMaterial: SymmetricKey(data: Data(normalize(code).utf8)),
            salt: Data("PhoneBridge-v1".utf8),
            info: Data("session".utf8),
            outputByteCount: 32
        )
    }

    static func seal(_ data: Data, key: SymmetricKey) -> Data? {
        try? AES.GCM.seal(data, using: key).combined
    }

    static func open(_ data: Data, key: SymmetricKey) -> Data? {
        guard let box = try? AES.GCM.SealedBox(combined: data) else { return nil }
        return try? AES.GCM.open(box, using: key)
    }

    /// 12 characters from a 32-letter alphabet (60 bits), shown as XXXX-XXXX-XXXX.
    static func newCode() -> String {
        let alphabet = Array("ABCDEFGHJKLMNPQRSTUVWXYZ23456789")
        let chars = (0..<12).map { _ in alphabet.randomElement()! }
        return stride(from: 0, to: 12, by: 4).map { String(chars[$0..<$0 + 4]) }.joined(separator: "-")
    }
}
