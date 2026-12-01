import XCTest
@testable import SNXMac

final class SnxConfigGeneratorTests: XCTestCase {
    func testGenerateConfigAndSet0600Permissions() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("SNXMacConfigTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let profile = VPNProfile(
            name: "Empresa",
            serverAddress: "vpn.empresa.com",
            port: 443,
            username: "fabiano",
            authMethod: .password,
            transport: .ipsec,
            ikeVersion: .v2,
            certificatePath: "/tmp/cert.p12",
            caCertPath: "/tmp/ca.pem",
            ignoreServerCert: true,
            ikePersist: true
        )

        let url = try SnxConfigGenerator.writeConfig(for: profile, directory: tempDir)
        let content = try String(contentsOf: url, encoding: .utf8)

        XCTAssertTrue(content.contains("server-name=vpn.empresa.com"))
        XCTAssertTrue(content.contains("user-name=fabiano"))
        XCTAssertTrue(content.contains("login-type=vpn"))
        XCTAssertTrue(content.contains("cert-type=pkcs12"))
        XCTAssertTrue(content.contains("cert-path=/tmp/cert.p12"))
        XCTAssertTrue(content.contains("ca-cert=/tmp/ca.pem"))
        XCTAssertTrue(content.contains("ignore-server-cert=true"))
        XCTAssertTrue(content.contains("tunnel-type=ipsec"))
        XCTAssertTrue(content.contains("ike-version=2"))
        XCTAssertTrue(content.contains("ike-persist=true"))
        XCTAssertFalse(content.contains("password"))

        let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
        let permissions = (attrs[.posixPermissions] as? NSNumber)?.intValue
        XCTAssertEqual(permissions, 0o600)
    }
}
