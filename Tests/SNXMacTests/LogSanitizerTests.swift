import XCTest
@testable import SNXMac

final class LogSanitizerTests: XCTestCase {
    func testSanitizeReplacesMultipleSecrets() {
        let raw = "Authenticating user fabiano with password SuperSecret123! and otp 998877"
        let sanitized = LogSanitizer.sanitize(raw, secrets: ["SuperSecret123!", "998877"])

        XCTAssertFalse(sanitized.contains("SuperSecret123!"))
        XCTAssertFalse(sanitized.contains("998877"))
        XCTAssertEqual(
            sanitized,
            "Authenticating user fabiano with password \(LogSanitizer.mask) and otp \(LogSanitizer.mask)"
        )
    }

    func testSanitizeIgnoresEmptySecrets() {
        let raw = "Connecting to vpn.empresa.com"
        let sanitized = LogSanitizer.sanitize(raw, secrets: ["", ""])
        XCTAssertEqual(sanitized, raw)
    }
}
