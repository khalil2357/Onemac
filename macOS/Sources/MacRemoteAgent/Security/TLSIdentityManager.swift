import Foundation
import Security
import CryptoKit
import Network

public enum TLSIdentityError: Error, LocalizedError {
    case generationFailed(String)
    case importFailed(OSStatus)
    case identityMissing

    public var errorDescription: String? {
        switch self {
        case .generationFailed(let msg): return "TLS identity generation failed: \(msg)"
        case .importFailed(let status): return "PKCS12 import failed with OSStatus \(status)"
        case .identityMissing: return "SecIdentity missing after import"
        }
    }
}

public final class TLSIdentityManager: @unchecked Sendable {
    public let identity: SecIdentity
    public let certificateFingerprintSHA256: String

    private init(identity: SecIdentity, fingerprint: String) {
        self.identity = identity
        self.certificateFingerprintSHA256 = fingerprint
    }

    public static func loadOrCreate(storageDirectory: URL? = nil) throws -> TLSIdentityManager {
        let dir = storageDirectory ?? FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MacRemoteAgent", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let p12URL = dir.appendingPathComponent("server_identity.p12")
        let pass = "macremote-local-p12"

        if !FileManager.default.fileExists(atPath: p12URL.path) {
            try generateSelfSignedP12(at: p12URL, passphrase: pass, dir: dir)
        }

        let p12Data = try Data(contentsOf: p12URL)
        let options: [String: Any] = [kSecImportExportPassphrase as String: pass]
        var items: CFArray?
        let status = SecPKCS12Import(p12Data as CFData, options as CFDictionary, &items)
        guard status == errSecSuccess else {
            throw TLSIdentityError.importFailed(status)
        }
        guard
            let itemArray = items as? [[String: Any]],
            let first = itemArray.first,
            let identityRef = first[kSecImportItemIdentity as String]
        else {
            throw TLSIdentityError.identityMissing
        }
        let secIdentity = identityRef as! SecIdentity

        var certRef: SecCertificate?
        SecIdentityCopyCertificate(secIdentity, &certRef)
        guard let cert = certRef else {
            throw TLSIdentityError.identityMissing
        }
        let derData = SecCertificateCopyData(cert) as Data
        let digest = SHA256.hash(data: derData)
        let fp = digest.map { String(format: "%02x", $0) }.joined()
        return TLSIdentityManager(identity: secIdentity, fingerprint: fp)
    }

    public func makeTLSParameters() -> NWProtocolTLS.Options {
        let tlsOptions = NWProtocolTLS.Options()
        let secOptions = tlsOptions.securityProtocolOptions
        if let secIdentity = sec_identity_create(identity) {
            sec_protocol_options_set_local_identity(secOptions, secIdentity)
        }
        sec_protocol_options_set_min_tls_protocol_version(secOptions, .TLSv12)
        sec_protocol_options_set_max_tls_protocol_version(secOptions, .TLSv13)
        return tlsOptions
    }

    private static func generateSelfSignedP12(at p12URL: URL, passphrase: String, dir: URL) throws {
        let keyURL = dir.appendingPathComponent("server_key.pem")
        let certURL = dir.appendingPathComponent("server_cert.pem")
        defer {
            try? FileManager.default.removeItem(at: keyURL)
            try? FileManager.default.removeItem(at: certURL)
        }

        let hostName = Host.current().localizedName ?? "MacRemote"
        let san = "DNS:localhost,DNS:\(hostName.replacingOccurrences(of: " ", with: "-")).local"

        let genResult = runProcess("/usr/bin/openssl", args: [
            "req", "-x509", "-newkey", "rsa:2048",
            "-keyout", keyURL.path,
            "-out", certURL.path,
            "-days", "1825",
            "-nodes",
            "-subj", "/CN=MacRemoteAgent",
            "-addext", "subjectAltName=\(san)"
        ])
        guard genResult.exitCode == 0 else {
            throw TLSIdentityError.generationFailed(genResult.stderr)
        }

        let p12Result = runProcess("/usr/bin/openssl", args: [
            "pkcs12", "-export",
            "-out", p12URL.path,
            "-inkey", keyURL.path,
            "-in", certURL.path,
            "-keypbe", "PBE-SHA1-3DES",
            "-certpbe", "PBE-SHA1-3DES",
            "-macalg", "sha1",
            "-passout", "pass:\(passphrase)"
        ])
        guard p12Result.exitCode == 0 else {
            throw TLSIdentityError.generationFailed(p12Result.stderr)
        }
    }

    private static func runProcess(_ path: String, args: [String]) -> (exitCode: Int32, stderr: String) {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: path)
        proc.arguments = args
        let errPipe = Pipe()
        proc.standardError = errPipe
        proc.standardOutput = FileHandle.nullDevice
        do {
            try proc.run()
            proc.waitUntilExit()
            let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
            return (proc.terminationStatus, String(data: errData, encoding: .utf8) ?? "")
        } catch {
            return (-1, error.localizedDescription)
        }
    }
}
