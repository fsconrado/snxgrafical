import Foundation

enum LogSanitizer {
    static let mask = "••••••••"

    /// Mascara qualquer ocorrência dos segredos informados antes de armazenar ou exibir logs.
    static func sanitize(_ message: String, secrets: [String]) -> String {
        var result = message
        for secret in secrets where !secret.isEmpty {
            result = result.replacingOccurrences(of: secret, with: mask)
        }
        return result
    }
}
