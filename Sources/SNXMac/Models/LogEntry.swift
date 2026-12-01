import Foundation

enum LogLevel: String, Codable, CaseIterable, Sendable {
    case debug
    case info
    case warning
    case error

    var displayName: String {
        rawValue.uppercased()
    }
}

struct LogEntry: Identifiable, Equatable, Sendable {
    let id: UUID
    let timestamp: Date
    let level: LogLevel
    let source: String    // "UI", "SnxRs", "Monitor", "Keychain", "System"
    let message: String   // Sempre sanitizada pelo LogSanitizer

    init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        level: LogLevel,
        source: String,
        message: String
    ) {
        self.id = id
        self.timestamp = timestamp
        self.level = level
        self.source = source
        self.message = message
    }
}
