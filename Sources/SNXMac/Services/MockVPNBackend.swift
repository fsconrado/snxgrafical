import Foundation

final class MockVPNBackend: VPNBackendProtocol, @unchecked Sendable {
    private let lock = NSLock()
    private var simulatedConnected = false
    private var simulatedIP: String?
    private var simulatedInterface: String?
    private var simulatedShouldRequireMFA: Bool
    private var simulatedShouldFail: Bool
    private var simulatedDelayNs: UInt64

    init(
        requireMFA: Bool = false,
        shouldFail: Bool = false,
        delayMilliseconds: UInt64 = 450
    ) {
        self.simulatedShouldRequireMFA = requireMFA
        self.simulatedShouldFail = shouldFail
        self.simulatedDelayNs = delayMilliseconds * 1_000_000
    }

    func setSimulateMFA(_ enabled: Bool) {
        lock.lock()
        simulatedShouldRequireMFA = enabled
        lock.unlock()
    }

    func setSimulateFailure(_ enabled: Bool) {
        lock.lock()
        simulatedShouldFail = enabled
        lock.unlock()
    }

    func checkEnvironment() async -> EnvironmentStatus {
        EnvironmentStatus(
            snxctlPath: "/opt/homebrew/bin/snxctl (Simulado)",
            snxRsPath: "/opt/homebrew/bin/snx-rs (Simulado)",
            isDaemonRunning: true,
            versionString: "snx-rs 2.0.0-mock",
            checkedPaths: ["/opt/homebrew/bin/snxctl"]
        )
    }

    func inspectGateway(server: String, port: Int, ignoreServerCert: Bool = false, caCertPath: String? = nil) async throws -> GatewayInfo {
        let trimmed = server.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw VPNAppError.invalidProfile(reason: "Informe o endereço do servidor.")
        }
        try await Task.sleep(nanoseconds: simulatedDelayNs)
        return GatewayInfo(
            serverAddress: trimmed,
            rawOutput: "[Simulação] Gateway \(trimmed):\(port) suporta Password, OTP/Token e IPsec/SSL (login-type: vpn).",
            detectedMethods: ["Usuário e Senha", "Token / OTP"],
            availableLoginTypes: ["vpn"],
            supportsIPsec: true,
            supportsSSL: true
        )
    }

    func connect(
        profile: VPNProfile,
        secret: String?,
        onLog: @escaping @Sendable (LogEntry) -> Void,
        onMFARequested: @escaping @Sendable (String) async -> String?
    ) async throws -> ActiveSessionInfo {
        let trimmedServer = profile.serverAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedServer.isEmpty else {
            throw VPNAppError.invalidProfile(reason: "Endereço do servidor não pode ficar vazio.")
        }

        let secrets = secret.map { [$0] } ?? []
        onLog(LogEntry(level: .info, source: "MockBackend", message: LogSanitizer.sanitize("Conectando ao gateway \(trimmedServer):\(profile.port)...", secrets: secrets)))
        try await Task.sleep(nanoseconds: simulatedDelayNs)

        lock.lock()
        let fail = simulatedShouldFail
        let needMFA = simulatedShouldRequireMFA || profile.authMethod == .passwordWithOTP
        lock.unlock()

        if fail {
            onLog(LogEntry(level: .error, source: "MockBackend", message: "Falha simulada na autenticação com o gateway."))
            throw VPNAppError.authenticationFailed(details: "Credenciais rejeitadas (modo simulação).")
        }

        if needMFA {
            onLog(LogEntry(level: .info, source: "MockBackend", message: "Gateway solicitou código Token/OTP."))
            guard let code = await onMFARequested("Digite o código Token/OTP (Simulação):") else {
                throw VPNAppError.authenticationFailed(details: "Autenticação 2FA cancelada pelo usuário.")
            }
            onLog(LogEntry(level: .info, source: "MockBackend", message: LogSanitizer.sanitize("Código OTP recebido: \(code)", secrets: [code])))
            try await Task.sleep(nanoseconds: simulatedDelayNs)
        }

        lock.lock()
        simulatedConnected = true
        simulatedIP = "10.212.134.45"
        simulatedInterface = "utun4"
        lock.unlock()

        onLog(LogEntry(level: .info, source: "MockBackend", message: "Túnel estabelecido em utun4 com IP 10.212.134.45."))

        return ActiveSessionInfo(
            profileId: profile.id,
            profileName: profile.name,
            gatewayAddress: trimmedServer,
            assignedIP: "10.212.134.45",
            interfaceName: "utun4",
            connectedAt: Date(),
            lastHealthCheckAt: Date(),
            latencyMs: 18
        )
    }

    func disconnect() async throws {
        try await Task.sleep(nanoseconds: simulatedDelayNs / 2)
        lock.lock()
        simulatedConnected = false
        simulatedIP = nil
        simulatedInterface = nil
        lock.unlock()
    }

    func fetchStatus() async -> BackendStatusSnapshot {
        lock.lock()
        defer { lock.unlock() }
        return BackendStatusSnapshot(
            isConnected: simulatedConnected,
            assignedIP: simulatedIP,
            interfaceName: simulatedInterface,
            rawOutput: simulatedConnected ? "Status: Connected\nInterface: utun4\nIP: 10.212.134.45" : "Status: Disconnected"
        )
    }
}
