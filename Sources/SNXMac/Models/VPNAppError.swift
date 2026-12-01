import Foundation

enum VPNAppError: LocalizedError, Equatable, Sendable {
    case binaryNotFound(expectedPaths: [String])
    case daemonNotRunning
    case authenticationFailed(details: String)
    case certificateNotFound(path: String)
    case connectionTimeout
    case unexpectedExit(code: Int32, stderr: String)
    case invalidProfile(reason: String)

    var errorDescription: String? {
        switch self {
        case .binaryNotFound(let expectedPaths):
            return "Binário snxctl não encontrado. Caminhos verificados: \(expectedPaths.joined(separator: ", "))"
        case .daemonNotRunning:
            return "O serviço de fundo (daemon) do snx-rs não está em execução. No Terminal, execute: sudo brew services start snx-rs"
        case .authenticationFailed(let details):
            return details.isEmpty ? "Falha na autenticação. Verifique usuário, senha, certificado ou token." : "Falha na autenticação: \(details)"
        case .certificateNotFound(let path):
            return "Arquivo de certificado não encontrado no caminho: \(path)"
        case .connectionTimeout:
            return "Tempo limite excedido ao tentar estabelecer o túnel VPN."
        case .unexpectedExit(let code, let stderr):
            let cleanErr = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            if cleanErr.isEmpty {
                return "O processo snxctl encerrou inesperadamente (código \(code))."
            }
            return "Erro no snxctl (código \(code)): \(cleanErr)"
        case .invalidProfile(let reason):
            return "Perfil inválido: \(reason)"
        }
    }
}
