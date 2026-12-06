import Foundation
import Security

// MARK: - Build 1.2: Local LAN HTTPS via X.509 Name-Constrained Local Root CA
// Generates a Mac-local Root CA mathematically restricted via RFC 5280 Name Constraints
// to `.local` and private RFC 1918 LAN IPs — iOS/macOS/Android refuse to trust it for
// any public domain (e.g. google.com, github.com).

public struct LocalLANHTTPSBundle: Equatable, Sendable {
    public let caCertPEMPath: URL
    public let serverP12Path: URL
    public let mobileConfigPath: URL
    public let hostnameLocal: String
    public let lanIP: String
    public let caFingerprintSHA256: String
}

public enum LocalLANHTTPSManager {
    public static var tlsDir: URL {
        PilotSecretStore.appSupportDir.appendingPathComponent("tls", isDirectory: true)
    }

    public static var caCertURL: URL { tlsDir.appendingPathComponent("earshot-local-ca.pem") }
    public static var caKeyURL: URL { tlsDir.appendingPathComponent("earshot-local-ca.key") }
    public static var serverCertURL: URL { tlsDir.appendingPathComponent("earshot-lan-server.pem") }
    public static var serverKeyURL: URL { tlsDir.appendingPathComponent("earshot-lan-server.key") }
    public static var serverP12URL: URL { tlsDir.appendingPathComponent("earshot-lan-server.p12") }
    public static var mobileConfigURL: URL { tlsDir.appendingPathComponent("earshot-lan-ca.mobileconfig") }
    public static let p12Password = "earshot-local-tls"

    /// Ensures a Name-Constrained Local Root CA, LAN server certificate, PKCS#12 bundle,
    /// and iOS `.mobileconfig` profile exist in `directory` (defaults to `tlsDir`).
    public static func ensureCertificates(
        in directory: URL = tlsDir,
        hostnameLocal: String? = nil,
        lanIP: String? = nil
    ) throws -> LocalLANHTTPSBundle {
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)

        let rawHost = (hostnameLocal?.isEmpty == false)
            ? hostnameLocal!
            : ProcessInfo.processInfo.hostName
        let cleanHost = rawHost.hasSuffix(".local") ? rawHost : "\(rawHost.split(separator: ".").first ?? "earshot").local"
        let ip = (lanIP?.isEmpty == false) ? lanIP! : (NetworkAddressHelper.localWiFiIPv4() ?? "127.0.0.1")

        let caKey = directory.appendingPathComponent("earshot-local-ca.key")
        let caCert = directory.appendingPathComponent("earshot-local-ca.pem")
        let srvKey = directory.appendingPathComponent("earshot-lan-server.key")
        let srvCSR = directory.appendingPathComponent("earshot-lan-server.csr")
        let srvCert = directory.appendingPathComponent("earshot-lan-server.pem")
        let srvP12 = directory.appendingPathComponent("earshot-lan-server.p12")
        let caConf = directory.appendingPathComponent("ca.cnf")
        let srvConf = directory.appendingPathComponent("server.cnf")
        let mobileCfg = directory.appendingPathComponent("earshot-lan-ca.mobileconfig")

        // 1. Create Name-Constrained Root CA once (valid 5 years, strictly constrained to .local + RFC 1918 + loopback)
        if !fm.fileExists(atPath: caCert.path) || !fm.fileExists(atPath: caKey.path) {
            let caConfigText = """
            [req]
            distinguished_name = dn
            x509_extensions = v3_ca
            prompt = no

            [dn]
            CN = Earshot Local CA (\(cleanHost))
            O = Earshot Local LAN Only

            [v3_ca]
            basicConstraints = critical, CA:TRUE, pathlen:0
            keyUsage = critical, keyCertSign, cRLSign
            subjectKeyIdentifier = hash
            authorityKeyIdentifier = keyid:always
            nameConstraints = critical, permitted;DNS:.local, permitted;IP:192.168.0.0/255.255.0.0, permitted;IP:10.0.0.0/255.0.0.0, permitted;IP:172.16.0.0/255.240.0.0, permitted;IP:127.0.0.1/255.255.255.255
            """
            try caConfigText.write(to: caConf, atomically: true, encoding: .utf8)
            try runOpenSSL(["ecparam", "-name", "prime256v1", "-genkey", "-noout", "-out", caKey.path])
            try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: caKey.path)
            try runOpenSSL([
                "req", "-x509", "-new", "-key", caKey.path,
                "-sha256", "-days", "1825",
                "-config", caConf.path,
                "-out", caCert.path
            ])
        }

        // 2. Create/refresh leaf server certificate for current .local hostname & LAN IP (valid 397 days per Apple TLS rules)
        let srvConfigText = """
        [req]
        distinguished_name = dn
        prompt = no

        [dn]
        CN = \(cleanHost)

        [v3_req]
        basicConstraints = CA:FALSE
        keyUsage = critical, digitalSignature, keyEncipherment
        extendedKeyUsage = serverAuth
        subjectAltName = DNS:\(cleanHost), IP:\(ip), IP:127.0.0.1
        """
        try srvConfigText.write(to: srvConf, atomically: true, encoding: .utf8)
        try runOpenSSL(["ecparam", "-name", "prime256v1", "-genkey", "-noout", "-out", srvKey.path])
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: srvKey.path)
        try runOpenSSL(["req", "-new", "-key", srvKey.path, "-config", srvConf.path, "-out", srvCSR.path])
        try runOpenSSL([
            "x509", "-req", "-in", srvCSR.path,
            "-CA", caCert.path, "-CAkey", caKey.path, "-CAcreateserial",
            "-out", srvCert.path, "-days", "397", "-sha256",
            "-extfile", srvConf.path, "-extensions", "v3_req"
        ])
        try runOpenSSL([
            "pkcs12", "-export",
            "-out", srvP12.path,
            "-inkey", srvKey.path,
            "-in", srvCert.path,
            "-certfile", caCert.path,
            "-passout", "pass:\(p12Password)"
        ])
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: srvP12.path)
        try? fm.removeItem(at: srvCSR)

        // 3. Extract Root CA SHA-256 fingerprint and generate iOS `.mobileconfig` profile
        let fpOut = try runOpenSSLOutput(["x509", "-in", caCert.path, "-noout", "-fingerprint", "-sha256"])
        let fpHex: String = {
            guard let eq = fpOut.firstIndex(of: "=") else { return "" }
            return fpOut[fpOut.index(after: eq)...]
                .replacingOccurrences(of: ":", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
        }()

        let caDER = try runOpenSSLData(["x509", "-in", caCert.path, "-outform", "DER"])
        let caBase64 = caDER.base64EncodedString(options: [.lineLength64Characters, .endLineWithLineFeed])
        let mobileConfigXML = generateMobileConfig(hostLocal: cleanHost, caDERBase64: caBase64)
        try mobileConfigXML.write(to: mobileCfg, atomically: true, encoding: .utf8)

        return LocalLANHTTPSBundle(
            caCertPEMPath: caCert,
            serverP12Path: srvP12,
            mobileConfigPath: mobileCfg,
            hostnameLocal: cleanHost,
            lanIP: ip,
            caFingerprintSHA256: fpHex
        )
    }

    public static func generateMobileConfig(hostLocal: String, caDERBase64: String) -> String {
        let rootUUID = UUID().uuidString
        let certUUID = UUID().uuidString
        return """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
          <key>PayloadContent</key>
          <array>
            <dict>
              <key>PayloadCertificateFileName</key>
              <string>earshot-local-ca.cer</string>
              <key>PayloadContent</key>
              <data>
        \(caDERBase64)
              </data>
              <key>PayloadDescription</key>
              <string>Local LAN-only certificate authority for Earshot (\(hostLocal)). Name-constrained to .local and private LAN IPs; cannot sign public websites.</string>
              <key>PayloadDisplayName</key>
              <string>Earshot Local CA (\(hostLocal))</string>
              <key>PayloadIdentifier</key>
              <string>com.nothingpilot.localca.cert</string>
              <key>PayloadType</key>
              <string>com.apple.security.root</string>
              <key>PayloadUUID</key>
              <string>\(certUUID)</string>
              <key>PayloadVersion</key>
              <integer>1</integer>
            </dict>
          </array>
          <key>PayloadDescription</key>
          <string>Enables local Wi-Fi HTTPS for Earshot on \(hostLocal). Strictly constrained to .local and RFC 1918 LAN IPs.</string>
          <key>PayloadDisplayName</key>
          <string>Earshot Local LAN HTTPS</string>
          <key>PayloadIdentifier</key>
          <string>com.nothingpilot.localca</string>
          <key>PayloadOrganization</key>
          <string>Earshot (Local Only)</string>
          <key>PayloadType</key>
          <string>Configuration</string>
          <key>PayloadUUID</key>
          <string>\(rootUUID)</string>
          <key>PayloadVersion</key>
          <integer>1</integer>
        </dict>
        </plist>
        """
    }

    /// Loads the SecIdentity from the generated PKCS#12 file for `NWProtocolTLS`.
    public static func loadServerIdentity(p12URL: URL = serverP12URL) -> SecIdentity? {
        guard let data = try? Data(contentsOf: p12URL) else { return nil }
        let options: [String: Any] = [kSecImportExportPassphrase as String: p12Password]
        var items: CFArray?
        let status = SecPKCS12Import(data as CFData, options as CFDictionary, &items)
        guard status == errSecSuccess,
              let array = items as? [[String: Any]],
              let first = array.first,
              let identity = first[kSecImportItemIdentity as String] else {
            return nil
        }
        return (identity as! SecIdentity)
    }

    private static func runOpenSSL(_ args: [String]) throws {
        _ = try runOpenSSLData(args)
    }

    private static func runOpenSSLOutput(_ args: [String]) throws -> String {
        let data = try runOpenSSLData(args)
        return String(data: data, encoding: .utf8) ?? ""
    }

    private static func runOpenSSLData(_ args: [String]) throws -> Data {
        let proc = Process()
        let out = Pipe()
        let err = Pipe()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/openssl")
        proc.arguments = args
        proc.standardOutput = out
        proc.standardError = err
        try proc.run()
        proc.waitUntilExit()
        let data = out.fileHandleForReading.readDataToEndOfFile()
        if proc.terminationStatus != 0 {
            let errText = String(data: err.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? "openssl failed"
            throw NSError(domain: "LocalLANHTTPSManager", code: Int(proc.terminationStatus), userInfo: [NSLocalizedDescriptionKey: errText])
        }
        return data
    }
}
