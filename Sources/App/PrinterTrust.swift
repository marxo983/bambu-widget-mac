import Foundation
import Network
import Security
import CryptoKit

/// Decide si el certificado TLS que presenta la impresora es de fiar.
///
/// 1. Lo normal: el certificado está firmado por Bambu Lab y su nombre es el
///    número de serie esperado.
/// 2. Si eso falla, se acepta únicamente el mismo certificado que se vio la
///    primera vez que la conexión funcionó (huella recordada).
/// 3. La primera vez, sin huella previa, se acepta y se recuerda.
final class PrinterTrust {
    enum Basis: String {
        case authority
        case pinned
        case firstUse
    }

    private let expectedSerial: String
    private let pinnedFingerprint: String?
    private let lock = NSLock()
    private var storedCommonName: String?
    private var storedFingerprint: String?
    private var storedBasis: Basis?
    private var storedRejection: String?

    private static let anchors: [SecCertificate] = BambuCA.certificates()

    init(expectedSerial: String, pinnedFingerprint: String?) {
        self.expectedSerial = expectedSerial
        self.pinnedFingerprint = pinnedFingerprint
    }

    /// Nombre del certificado: en las impresoras Bambu es el número de serie.
    var commonName: String? {
        lock.lock(); defer { lock.unlock() }
        return storedCommonName
    }

    var fingerprint: String? {
        lock.lock(); defer { lock.unlock() }
        return storedFingerprint
    }

    var basis: Basis? {
        lock.lock(); defer { lock.unlock() }
        return storedBasis
    }

    /// Motivo por el que se rechazó el certificado, si pasó.
    var rejection: String? {
        lock.lock(); defer { lock.unlock() }
        return storedRejection
    }

    func makeTLSOptions(queue: DispatchQueue) -> NWProtocolTLS.Options {
        let options = NWProtocolTLS.Options()
        let security = options.securityProtocolOptions
        // Las impresoras hablan TLS 1.2; algunos firmwares se cuelgan si se les ofrece 1.3.
        sec_protocol_options_set_min_tls_protocol_version(security, .TLSv12)
        sec_protocol_options_set_max_tls_protocol_version(security, .TLSv12)
        if !expectedSerial.isEmpty {
            sec_protocol_options_set_tls_server_name(security, expectedSerial)
        }
        sec_protocol_options_set_verify_block(security, { _, secTrust, complete in
            let trust = sec_trust_copy_ref(secTrust).takeRetainedValue()
            complete(self.evaluate(trust))
        }, queue)
        return options
    }

    private func evaluate(_ trust: SecTrust) -> Bool {
        guard let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate], let leaf = chain.first else {
            record(name: nil, fingerprint: nil, basis: nil, rejection: "La impresora no presentó un certificado")
            return false
        }

        let der = SecCertificateCopyData(leaf) as Data
        let fingerprint = SHA256.hash(data: der).map { String(format: "%02x", $0) }.joined()
        var cfName: CFString?
        SecCertificateCopyCommonName(leaf, &cfName)
        let name = cfName as String?

        SecTrustSetPolicies(trust, SecPolicyCreateBasicX509())
        SecTrustSetAnchorCertificates(trust, PrinterTrust.anchors as CFArray)
        SecTrustSetAnchorCertificatesOnly(trust, true)
        SecTrustSetNetworkFetchAllowed(trust, false)
        var error: CFError?
        let signedByBambu = SecTrustEvaluateWithError(trust, &error)

        var nameMatches = expectedSerial.isEmpty
        if let name = name, name.caseInsensitiveCompare(expectedSerial) == .orderedSame {
            nameMatches = true
        }

        if signedByBambu && nameMatches {
            record(name: name, fingerprint: fingerprint, basis: .authority, rejection: nil)
            return true
        }
        if let pinned = pinnedFingerprint {
            if pinned == fingerprint {
                record(name: name, fingerprint: fingerprint, basis: .pinned, rejection: nil)
                return true
            }
            record(name: name, fingerprint: fingerprint, basis: nil,
                   rejection: "El equipo que responde en esa dirección no es la impresora que conectaste")
            return false
        }
        record(name: name, fingerprint: fingerprint, basis: .firstUse, rejection: nil)
        return true
    }

    private func record(name: String?, fingerprint: String?, basis: Basis?, rejection: String?) {
        lock.lock()
        storedCommonName = name
        storedFingerprint = fingerprint
        storedBasis = basis
        storedRejection = rejection
        lock.unlock()
    }

    /// Un número de serie de Bambu: solo letras y números, de 10 a 24 caracteres.
    static func looksLikeSerial(_ text: String) -> Bool {
        guard text.count >= 10, text.count <= 24 else { return false }
        return text.unicodeScalars.allSatisfy { CharacterSet.alphanumerics.contains($0) && $0.isASCII }
    }
}
