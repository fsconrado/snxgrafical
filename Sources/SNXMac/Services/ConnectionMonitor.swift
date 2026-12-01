import Foundation
import Network

enum MonitorCheckResult: Equatable, Sendable {
    case healthy(assignedIP: String?, interfaceName: String?, latencyMs: Int?)
    case degraded(assignedIP: String?, interfaceName: String?, reason: String)
    case disconnected(reason: String)
}

final class ConnectionMonitor: @unchecked Sendable {
    private let interfaceInspector: NetworkInterfaceInspecting
    private let isMockModeProvider: @Sendable () -> Bool

    init(
        interfaceInspector: NetworkInterfaceInspecting = NetworkInterfaceInspector(),
        isMockModeProvider: @escaping @Sendable () -> Bool = { false }
    ) {
        self.interfaceInspector = interfaceInspector
        self.isMockModeProvider = isMockModeProvider
    }

    /// Executa a verificação em 3 camadas:
    /// 1) Estado reportado pelo daemon (snxctl status)
    /// 2) Interface utunX ativa no kernel via getifaddrs (no modo real)
    /// 3) Health check TCP leve opcional para healthCheckHost
    func evaluate(
        backend: VPNBackendProtocol,
        session: ActiveSessionInfo,
        profile: VPNProfile?
    ) async -> MonitorCheckResult {
        // Camada 1: Daemon
        let status = await backend.fetchStatus()
        guard status.isConnected else {
            return .disconnected(reason: "O daemon snx-rs reportou túnel desconectado.")
        }

        let resolvedIP = status.assignedIP ?? session.assignedIP
        let resolvedIface = status.interfaceName ?? session.interfaceName

        // Camada 2: Kernel getifaddrs (ignora quando estiver em modo simulação)
        if !isMockModeProvider() {
            if let ifaceInfo = interfaceInspector.inspectInterface(named: resolvedIface, expectedIP: resolvedIP) {
                if !ifaceInfo.isUpAndRunning {
                    return .disconnected(reason: "Interface \(ifaceInfo.name) não está ativa (UP/RUNNING).")
                }
            } else if resolvedIface != nil || resolvedIP != nil {
                return .disconnected(reason: "Interface de túnel (\(resolvedIface ?? "utun")) ausente no kernel.")
            }
        }

        // Camada 3: Health check TCP opcional
        if let host = profile?.healthCheckHost?.trimmingCharacters(in: .whitespacesAndNewlines),
           !host.isEmpty {
            let port = profile?.healthCheckPort ?? 443
            if isMockModeProvider() {
                return .healthy(assignedIP: resolvedIP, interfaceName: resolvedIface, latencyMs: 15)
            }
            if let latency = await tcpProbe(host: host, port: port, timeoutSeconds: 3.0) {
                return .healthy(assignedIP: resolvedIP, interfaceName: resolvedIface, latencyMs: latency)
            } else {
                return .degraded(
                    assignedIP: resolvedIP,
                    interfaceName: resolvedIface,
                    reason: "Túnel ativo, mas host interno \(host):\(port) inacessível"
                )
            }
        }

        return .healthy(assignedIP: resolvedIP, interfaceName: resolvedIface, latencyMs: session.latencyMs)
    }

    private func tcpProbe(host: String, port: Int, timeoutSeconds: TimeInterval) async -> Int? {
        guard let nwPort = NWEndpoint.Port(rawValue: UInt16(clamping: port)) else {
            return nil
        }

        let start = Date()
        let connection = NWConnection(host: NWEndpoint.Host(host), port: nwPort, using: .tcp)

        return await withCheckedContinuation { continuation in
            let lock = NSLock()
            var finished = false

            let finish: @Sendable (Int?) -> Void = { value in
                lock.lock()
                defer { lock.unlock() }
                guard !finished else { return }
                finished = true
                connection.cancel()
                continuation.resume(returning: value)
            }

            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    let ms = Int(Date().timeIntervalSince(start) * 1000)
                    finish(max(ms, 1))
                case .failed, .cancelled:
                    finish(nil)
                default:
                    break
                }
            }

            connection.start(queue: DispatchQueue.global(qos: .utility))

            DispatchQueue.global().asyncAfter(deadline: .now() + timeoutSeconds) {
                finish(nil)
            }
        }
    }
}
