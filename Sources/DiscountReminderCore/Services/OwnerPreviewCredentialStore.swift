import CryptoKit
import Darwin
import Foundation

/// Persists the optional maintainer GitHub token for the hidden Owner Preview Channel.
/// Supports `WISHPAL_PREVIEW_TOKEN` environment override first, falling back to an
/// AES-GCM encrypted `0600` file bound to the current macOS user + machine so ad-hoc
/// signed preview auto-updates never trigger repeated Keychain ACL password prompts.
public final class OwnerPreviewCredentialStore: @unchecked Sendable {
    public static let envVarName = "WISHPAL_PREVIEW_TOKEN"

    private let fileURLProvider: () -> URL
    private let environmentProvider: () -> [String: String]

    public init(
        fileURL: URL? = nil,
        environmentProvider: @escaping () -> [String: String] = { ProcessInfo.processInfo.environment }
    ) {
        if let fileURL {
            self.fileURLProvider = { fileURL }
        } else {
            self.fileURLProvider = { AppDataPaths.ownerPreviewCredentialURL }
        }
        self.environmentProvider = environmentProvider
    }

    public func hasSavedToken() -> Bool {
        if let env = environmentToken(), !env.isEmpty {
            return true
        }
        return FileManager.default.fileExists(atPath: fileURLProvider().path)
    }

    public func loadToken() -> String? {
        if let env = environmentToken(), !env.isEmpty {
            return env
        }
        let url = fileURLProvider()
        guard let combined = try? Data(contentsOf: url), !combined.isEmpty else {
            return nil
        }
        do {
            let box = try AES.GCM.SealedBox(combined: combined)
            let plaintext = try AES.GCM.open(box, using: deriveMachineUserKey())
            let token = String(data: plaintext, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return (token?.isEmpty == false) ? token : nil
        } catch {
            return nil
        }
    }

    public func saveToken(_ token: String) throws {
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let plaintext = trimmed.data(using: .utf8) else {
            clearToken()
            return
        }
        let sealed = try AES.GCM.seal(plaintext, using: deriveMachineUserKey())
        guard let combined = sealed.combined else {
            throw NSError(
                domain: "OwnerPreviewCredentialStore",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "Failed to seal preview credential."]
            )
        }
        let url = fileURLProvider()
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try combined.write(to: url, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    public func clearToken() {
        try? FileManager.default.removeItem(at: fileURLProvider())
    }

    private func environmentToken() -> String? {
        guard let raw = environmentProvider()[Self.envVarName] else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private func deriveMachineUserKey() -> SymmetricKey {
        var hostUUID = [UInt8](repeating: 0, count: 16)
        var ts = timespec(tv_sec: 1, tv_nsec: 0)
        let hostPart: String
        if gethostuuid(&hostUUID, &ts) == 0 {
            hostPart = hostUUID.map { String(format: "%02x", $0) }.joined()
        } else {
            hostPart = ProcessInfo.processInfo.hostName
        }
        let ikmString = "\(hostPart):\(NSUserName()):\(NSHomeDirectory())"
        let ikm = SymmetricKey(data: Data(ikmString.utf8))
        let salt = Data("WishPal.OwnerPreview.v1".utf8)
        let info = Data("owner-preview-token".utf8)
        return HKDF<SHA256>.deriveKey(inputKeyMaterial: ikm, salt: salt, info: info, outputByteCount: 32)
    }
}
