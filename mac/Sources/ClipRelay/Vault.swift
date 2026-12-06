import CryptoKit
import Foundation

/// The key shared with paired devices, and the encryption that uses it.
///
/// AES-256-GCM: each message has a fresh random nonce, and anything changed on the way fails to open. The key
/// is kept in a file only this user can read. Not the Keychain, because an app signed on this Mac alone (not by
/// a developer account) would ask for the Keychain password after every rebuild.
final class Vault {
    private let lock = NSLock()
    private var key: SymmetricKey
    private let file: URL

    init() {
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ClipRelay", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        file = folder.appendingPathComponent("pairing.key")
        if let data = try? Data(contentsOf: file), data.count == 32 {
            key = SymmetricKey(data: data)
        } else {
            key = SymmetricKey(size: .bits256)
            save()
        }
    }

    /// A new key. Every paired device has to pair again.
    func reset() {
        lock.lock(); key = SymmetricKey(size: .bits256); lock.unlock()
        save()
    }

    private func save() {
        let data = lock.withLock { key.withUnsafeBytes { Data($0) } }
        FileManager.default.createFile(atPath: file.path, contents: data, attributes: [.posixPermissions: 0o600])
    }

    /// The raw key, sent to a device during code pairing, sealed under the secret only it shares with us.
    var keyData: Data { lock.withLock { key.withUnsafeBytes { Data($0) } } }

    /// For the pairing code: base64url, no padding.
    var keyText: String {
        lock.withLock { key.withUnsafeBytes { Data($0) } }.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    /// Nonce (12 bytes), then the ciphertext, then the tag (16 bytes).
    func seal(_ plain: Data) -> Data? {
        let k = lock.withLock { key }
        return try? AES.GCM.seal(plain, using: k).combined
    }

    func open(_ sealed: Data) -> Data? {
        let k = lock.withLock { key }
        guard let box = try? AES.GCM.SealedBox(combined: sealed) else { return nil }
        return try? AES.GCM.open(box, using: k)
    }
}
