// Encrypted backups: the whole library, sealed with a key derived from a
// passphrase the teacher chooses. Same envelope as the web app's backups
// (src/backup.ts): PBKDF2-SHA256 → AES-256-GCM, base64 in a small JSON file.
//
//   { "format": "dashcards-backup", "version": 2,
//     "kdf": { "name": "PBKDF2", "hash": "SHA-256", "iterations": 310000, "salt": "…" },
//     "iv": "…", "data": "…" }       // data = ciphertext followed by the 16-byte tag
//
// Version 2 holds this app's library. Version 3 (BackupArchive.swift) holds the
// library and the scan and slide files beside it, streamed in sealed chunks.
// Unencrypted library files (older backups, and plain backups without files)
// still open without a passphrase.

import CommonCrypto
import CryptoKit
import Foundation

public enum BackupError: LocalizedError, Equatable {
    case wrongPassphrase
    case notABackup
    case tooShort
    case damaged

    public var errorDescription: String? {
        switch self {
        case .wrongPassphrase: "That passphrase doesn't open this backup."
        case .notABackup: "That file isn't a DashCards backup."
        case .tooShort: "Use at least 8 characters."
        case .damaged: "This backup is damaged or incomplete, so it can't be restored."
        }
    }
}

public enum Backup {
    public static let iterations = 310_000

    private struct Envelope: Codable {
        struct KDF: Codable { var name = "PBKDF2"; var hash = "SHA-256"; var iterations: Int; var salt: String }
        var format = "dashcards-backup"
        var version = 2
        var kdf: KDF
        var iv: String
        var data: String
    }

    private struct Payload: Codable {
        var app = "dashcards-apple"
        var savedAt: Date
        var library: Data
    }

    /// Seal the library with a passphrase (at least 8 characters).
    public static func seal(_ library: Library, passphrase: String, iterations: Int = iterations) throws -> Data {
        guard passphrase.count >= 8 else { throw BackupError.tooShort }
        var salt = Data(count: 16)
        salt.withUnsafeMutableBytes { _ = SecRandomCopyBytes(kSecRandomDefault, 16, $0.baseAddress!) }
        let key = try deriveKey(passphrase, salt: salt, iterations: iterations)
        let payload = try JSONEncoder().encode(Payload(savedAt: Date(), library: library.encoded()))
        let box = try AES.GCM.seal(payload, using: key)
        let env = Envelope(kdf: .init(iterations: iterations, salt: salt.base64EncodedString()),
                           iv: Data(box.nonce).base64EncodedString(),
                           data: (box.ciphertext + box.tag).base64EncodedString())
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try enc.encode(env)
    }

    /// Does this file need a passphrase?
    public static func isEncrypted(_ data: Data) -> Bool {
        if let (h, _) = v3Header(data.prefix(64 << 10)) { return h.encrypted }
        return (try? JSONDecoder().decode(Envelope.self, from: data))?.format == "dashcards-backup"
    }

    /// Open a backup's library: encrypted (needs the passphrase) or an older unencrypted library file.
    /// For version 3 files on disk, `read(at:passphrase:)` streams and brings the files too.
    public static func open(_ data: Data, passphrase: String?) throws -> Library {
        if let lib = try openV3(data, passphrase: passphrase) { return lib }
        guard let env = try? JSONDecoder().decode(Envelope.self, from: data), env.format == "dashcards-backup" else {
            if let lib = try? Library.decode(data) { return lib }
            throw BackupError.notABackup
        }
        guard env.version == 2 else { throw BackupError.notABackup } // version 1 is the web app's own data
        guard let passphrase else { throw BackupError.wrongPassphrase }
        guard let salt = Data(base64Encoded: env.kdf.salt), let iv = Data(base64Encoded: env.iv),
              let sealed = Data(base64Encoded: env.data), sealed.count > 16 else { throw BackupError.notABackup }
        let key = try deriveKey(passphrase, salt: salt, iterations: env.kdf.iterations)
        let box = try AES.GCM.SealedBox(nonce: AES.GCM.Nonce(data: iv), ciphertext: sealed.dropLast(16), tag: sealed.suffix(16))
        guard let plain = try? AES.GCM.open(box, using: key) else { throw BackupError.wrongPassphrase }
        guard let payload = try? JSONDecoder().decode(Payload.self, from: plain) else { throw BackupError.notABackup }
        return try Library.decode(payload.library)
    }

    static func deriveKey(_ passphrase: String, salt: Data, iterations: Int) throws -> SymmetricKey {
        let pass = Array(passphrase.utf8)
        var out = [UInt8](repeating: 0, count: 32)
        let status = salt.withUnsafeBytes { s in
            CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), pass.map { Int8(bitPattern: $0) }, pass.count,
                                 s.bindMemory(to: UInt8.self).baseAddress, salt.count,
                                 CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), UInt32(iterations), &out, out.count)
        }
        guard status == kCCSuccess else { throw BackupError.notABackup }
        return SymmetricKey(data: out)
    }
}

extension Library {
    /// Bring in a backup alongside what's here: the newer version of each record wins, then clashing cards are fixed.
    @discardableResult
    public mutating func importBackup(_ other: Library) -> (records: Int, cardChanges: [CardChange]) {
        let n = merge(other.changes(for: manifest()))
        return (n, fixCardClashes())
    }
}
