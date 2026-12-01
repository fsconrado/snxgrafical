import XCTest
@testable import SNXMac

final class ProfileRepositoryTests: XCTestCase {
    func testSaveAndLoadProfilesRoundTrip() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("SNXMacTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let fileURL = tempDir.appendingPathComponent("profiles.json")
        let repo = ProfileRepository(fileURL: fileURL)

        XCTAssertEqual(try repo.loadProfiles(), [])

        let p1 = VPNProfile(
            name: "Trabalho",
            serverAddress: "vpn.empresa.com.br",
            port: 443,
            username: "fabiano",
            authMethod: .auto,
            transport: .ipsec,
            certificatePath: "/Users/fabiano/certs/work.p12",
            healthCheckHost: "10.0.0.1"
        )
        let p2 = VPNProfile(
            name: "Homologação",
            serverAddress: "vpn-hml.empresa.com.br",
            port: 8443,
            username: "fabiano.hml",
            authMethod: .passwordWithOTP,
            transport: .ssl
        )

        try repo.saveProfiles([p1, p2])
        let loaded = try repo.loadProfiles()

        XCTAssertEqual(loaded.count, 2)
        XCTAssertEqual(loaded[0].name, "Trabalho")
        XCTAssertEqual(loaded[0].certificatePath, "/Users/fabiano/certs/work.p12")
        XCTAssertEqual(loaded[1].port, 8443)
        XCTAssertEqual(loaded[1].authMethod, .passwordWithOTP)
    }
}
