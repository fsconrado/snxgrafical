import XCTest
@testable import SNXMac

private final class InMemoryKeychain: KeychainServicing, @unchecked Sendable {
    private var storage: [UUID: String] = [:]

    func saveSecret(_ secret: String, for profileId: UUID) throws {
        storage[profileId] = secret
    }

    func readSecret(for profileId: UUID) throws -> String? {
        storage[profileId]
    }

    func deleteSecret(for profileId: UUID) throws {
        storage.removeValue(forKey: profileId)
    }
}

private final class InMemoryProfileRepo: ProfileRepositoryProtocol, @unchecked Sendable {
    var profiles: [VPNProfile] = []

    func loadProfiles() throws -> [VPNProfile] {
        profiles
    }

    func saveProfiles(_ profiles: [VPNProfile]) throws {
        self.profiles = profiles
    }
}

@MainActor
final class VPNStoreTests: XCTestCase {
    private func makeIsolatedDefaults() -> UserDefaults {
        let suiteName = "SNXMacTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        return defaults
    }

    func testConnectAndDisconnectTransitionsState() async {
        let repo = InMemoryProfileRepo()
        let keychain = InMemoryKeychain()
        let mock = MockVPNBackend(requireMFA: false, shouldFail: false, delayMilliseconds: 10)
        let defaults = makeIsolatedDefaults()

        let store = VPNStore(
            repository: repo,
            keychain: keychain,
            realBackend: mock,
            mockBackend: mock,
            userDefaults: defaults,
            startObservers: false
        )
        store.useMockBackend = true

        var profile = store.createNewProfile()
        profile.name = "VPN Trabalho"
        profile.serverAddress = "vpn.trabalho.com"
        profile.username = "fabiano"
        store.saveProfile(profile, secret: "MinhaSenhaSecreta!")

        await store.connect(profile: profile)

        guard case .connected(let session) = store.connectionState else {
            XCTFail("Esperado estado .connected, recebido \(store.connectionState)")
            return
        }
        XCTAssertEqual(session.assignedIP, "10.212.134.45")
        XCTAssertEqual(session.interfaceName, "utun4")

        // Garante que a senha não vazou nos logs
        let allLogs = store.formattedLogsText()
        XCTAssertFalse(allLogs.contains("MinhaSenhaSecreta!"))

        await store.disconnect()
        XCTAssertEqual(store.connectionState, .disconnected)
    }

    func testMFAConnectionFlow() async {
        let repo = InMemoryProfileRepo()
        let keychain = InMemoryKeychain()
        let mock = MockVPNBackend(requireMFA: true, shouldFail: false, delayMilliseconds: 10)
        let defaults = makeIsolatedDefaults()

        let store = VPNStore(
            repository: repo,
            keychain: keychain,
            realBackend: mock,
            mockBackend: mock,
            userDefaults: defaults,
            startObservers: false
        )
        store.useMockBackend = true

        var profile = store.createNewProfile()
        profile.serverAddress = "vpn.mfa.com"
        store.saveProfile(profile, secret: "pass")

        let connectTask = Task {
            await store.connect(profile: profile)
        }

        // Aguarda até o store entrar em .awaitingMFA
        for _ in 0..<50 {
            if case .awaitingMFA = store.connectionState { break }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }

        guard case .awaitingMFA = store.connectionState else {
            XCTFail("Esperado estado .awaitingMFA, recebido \(store.connectionState)")
            return
        }

        store.submitMFA("654321")
        await connectTask.value

        guard case .connected = store.connectionState else {
            XCTFail("Esperado estado .connected após MFA, recebido \(store.connectionState)")
            return
        }

        XCTAssertFalse(store.formattedLogsText().contains("654321"))
    }

    func testDeleteProfileRemovesSecretFromKeychain() throws {
        let repo = InMemoryProfileRepo()
        let keychain = InMemoryKeychain()
        let mock = MockVPNBackend(delayMilliseconds: 1)
        let defaults = makeIsolatedDefaults()

        let store = VPNStore(
            repository: repo,
            keychain: keychain,
            realBackend: mock,
            mockBackend: mock,
            userDefaults: defaults,
            startObservers: false
        )

        var profile = store.createNewProfile()
        profile.serverAddress = "vpn.teste.com"
        store.saveProfile(profile, secret: "segredo123")

        XCTAssertEqual(try keychain.readSecret(for: profile.id), "segredo123")

        store.deleteProfile(profile)
        XCTAssertNil(try keychain.readSecret(for: profile.id))
        XCTAssertTrue(store.profiles.isEmpty)
    }

    func testAuthenticationFailureSetsErrorState() async {
        let repo = InMemoryProfileRepo()
        let keychain = InMemoryKeychain()
        let mock = MockVPNBackend(requireMFA: false, shouldFail: true, delayMilliseconds: 10)
        let defaults = makeIsolatedDefaults()

        let store = VPNStore(
            repository: repo,
            keychain: keychain,
            realBackend: mock,
            mockBackend: mock,
            userDefaults: defaults,
            startObservers: false
        )
        store.useMockBackend = true

        var profile = store.createNewProfile()
        profile.serverAddress = "vpn.fail.com"
        store.saveProfile(profile, secret: "wrong")

        await store.connect(profile: profile)

        guard case .error(let err) = store.connectionState else {
            XCTFail("Esperado estado .error, recebido \(store.connectionState)")
            return
        }
        if case .authenticationFailed = err {
            // ok
        } else {
            XCTFail("Esperado .authenticationFailed, recebido \(err)")
        }

        store.dismissError()
        XCTAssertEqual(store.connectionState, .disconnected)
    }
}
