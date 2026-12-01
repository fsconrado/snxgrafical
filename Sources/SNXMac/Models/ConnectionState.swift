import Foundation

struct ActiveSessionInfo: Equatable, Sendable {
    let profileId: UUID
    let profileName: String
    let gatewayAddress: String
    let assignedIP: String?          // Ex: "10.212.134.45"
    let interfaceName: String?       // Ex: "utun4"
    let connectedAt: Date
    let lastHealthCheckAt: Date?
    let latencyMs: Int?

    func updatingHealthCheck(at date: Date, latencyMs: Int?) -> ActiveSessionInfo {
        ActiveSessionInfo(
            profileId: profileId,
            profileName: profileName,
            gatewayAddress: gatewayAddress,
            assignedIP: assignedIP,
            interfaceName: interfaceName,
            connectedAt: connectedAt,
            lastHealthCheckAt: date,
            latencyMs: latencyMs
        )
    }
}

struct GatewayInfo: Equatable, Sendable {
    let serverAddress: String
    let rawOutput: String
    let detectedMethods: [String]    // Ex: ["Username & Password", "OTP/Token", "Certificate"]
    let availableLoginTypes: [String] // Ex: ["vpn", "vpn_ufal"]
    let supportsIPsec: Bool
    let supportsSSL: Bool
}

enum ConnectionState: Equatable, Sendable {
    case disconnected
    case connecting(statusMessage: String)
    case awaitingMFA(prompt: String)
    case connected(ActiveSessionInfo)
    case degraded(ActiveSessionInfo, reason: String)
    case reconnecting(attempt: Int)
    case disconnecting
    case error(VPNAppError)

    var isConnectedOrDegraded: Bool {
        switch self {
        case .connected, .degraded:
            return true
        default:
            return false
        }
    }

    var isBusy: Bool {
        switch self {
        case .connecting, .reconnecting, .disconnecting, .awaitingMFA:
            return true
        default:
            return false
        }
    }

    var activeSession: ActiveSessionInfo? {
        switch self {
        case .connected(let info), .degraded(let info, _):
            return info
        default:
            return nil
        }
    }

    var shortLabel: String {
        switch self {
        case .disconnected:
            return "Desconectado"
        case .connecting(let msg):
            return msg.isEmpty ? "Conectando..." : msg
        case .awaitingMFA:
            return "Aguardando Token/OTP"
        case .connected:
            return "Conectado"
        case .degraded(_, let reason):
            return "Conectado com Alerta (\(reason))"
        case .reconnecting(let attempt):
            return "Reconectando (tentativa \(attempt))..."
        case .disconnecting:
            return "Desconectando..."
        case .error:
            return "Erro na Conexão"
        }
    }
}
