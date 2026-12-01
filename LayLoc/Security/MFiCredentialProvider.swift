// SPDX-License-Identifier: AGPL-3.0-only
// Copyright (C) 2026 LayLoc Contributors

import Foundation

public struct MFiCredentialMetadata: Equatable, Sendable {
    public let subjectSummary: String
    public let certificateCount: Int
}

public final class MFiCredentialProvider: @unchecked Sendable {
    private enum AccountKeys {
        static let certificate = "mfi.v3.certificate.p7b"
        static let privateKey = "mfi.v3.identity.pk8"
    }

    private let vault: SecretVaultProtocol
    private let lock = NSLock()

    public init(vault: SecretVaultProtocol = KeychainVault()) {
        self.vault = vault
    }

    public func importCredentials(certificateData: Data, privateKeyData: Data) throws -> MFiCredentialMetadata {
        let signer = try LLMFiSigner(certificateData: certificateData, privateKeyData: privateKeyData)
        lock.lock()
        defer { lock.unlock() }
        try vault.save(data: certificateData, account: AccountKeys.certificate)
        try vault.save(data: privateKeyData, account: AccountKeys.privateKey)
        return MFiCredentialMetadata(
            subjectSummary: signer.leafSubjectSummary,
            certificateCount: Int(signer.certificateCount)
        )
    }

    public func loadSigner() throws -> LLMFiSigner? {
        lock.lock()
        defer { lock.unlock() }
        guard let cert = try vault.load(account: AccountKeys.certificate),
              let key = try vault.load(account: AccountKeys.privateKey) else {
            return nil
        }
        return try LLMFiSigner(certificateData: cert, privateKeyData: key)
    }

    public func currentMetadata() -> MFiCredentialMetadata? {
        guard let signer = try? loadSigner() else { return nil }
        return MFiCredentialMetadata(
            subjectSummary: signer.leafSubjectSummary,
            certificateCount: Int(signer.certificateCount)
        )
    }

    public func clearCredentials() throws {
        lock.lock()
        defer { lock.unlock() }
        try vault.delete(account: AccountKeys.certificate)
        try vault.delete(account: AccountKeys.privateKey)
    }
}
