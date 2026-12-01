import Foundation

struct EnvironmentStatus: Equatable, Sendable {
    let snxctlPath: String?
    let snxRsPath: String?
    let isDaemonRunning: Bool
    let versionString: String?
    let checkedPaths: [String]

    var isReady: Bool {
        snxctlPath != nil && isDaemonRunning
    }
}

struct BackendStatusSnapshot: Equatable, Sendable {
    let isConnected: Bool
    let assignedIP: String?
    let interfaceName: String?
    let rawOutput: String
}

protocol VPNBackendProtocol: Sendable {
    func checkEnvironment() async -> EnvironmentStatus
    func inspectGateway(server: String, port: Int, ignoreServerCert: Bool, caCertPath: String?) async throws -> GatewayInfo
    func connect(
        profile: VPNProfile,
        secret: String?,
        onLog: @escaping @Sendable (LogEntry) -> Void,
        onMFARequested: @escaping @Sendable (String) async -> String?
    ) async throws -> ActiveSessionInfo
    func disconnect() async throws
    func fetchStatus() async -> BackendStatusSnapshot
}
