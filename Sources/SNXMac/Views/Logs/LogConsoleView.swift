import SwiftUI
import AppKit

struct LogConsoleView: View {
    @EnvironmentObject private var store: VPNStore
    @State private var selectedLevel: LogLevel? = nil
    @State private var searchText: String = ""

    private var filteredLogs: [LogEntry] {
        store.logs.filter { entry in
            let matchesLevel = selectedLevel == nil || entry.level == selectedLevel
            let matchesSearch = searchText.isEmpty
                || entry.message.localizedCaseInsensitiveContains(searchText)
                || entry.source.localizedCaseInsensitiveContains(searchText)
            return matchesLevel && matchesSearch
        }
    }

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Label("Console de Logs", systemImage: "terminal.fill")
                    .font(.headline)

                Spacer()

                TextField("Filtrar logs...", text: $searchText)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 180)

                Picker("Nível", selection: $selectedLevel) {
                    Text("Todos").tag(Optional<LogLevel>.none)
                    ForEach(LogLevel.allCases, id: \.self) { level in
                        Text(level.displayName).tag(Optional(level))
                    }
                }
                .frame(width: 120)

                Button("Copiar") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(store.formattedLogsText(), forType: .string)
                }

                Button("Limpar") {
                    store.clearLogs()
                }
            }

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 3) {
                        ForEach(filteredLogs) { entry in
                            HStack(alignment: .top, spacing: 6) {
                                Text(formatTime(entry.timestamp))
                                    .foregroundStyle(.secondary)
                                Text("[\(entry.level.displayName)]")
                                    .foregroundStyle(colorForLevel(entry.level))
                                Text("[\(entry.source)]")
                                    .foregroundStyle(.secondary)
                                Text(entry.message)
                                    .textSelection(.enabled)
                            }
                            .font(.system(.caption, design: .monospaced))
                            .id(entry.id)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
                }
                .background(Color(nsColor: .textBackgroundColor))
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .overlay(
                    RoundedRectangle(cornerRadius: 6)
                        .stroke(Color.secondary.opacity(0.2), lineWidth: 1)
                )
                .onChange(of: filteredLogs.count) { _ in
                    if let last = filteredLogs.last {
                        proxy.scrollTo(last.id, anchor: .bottom)
                    }
                }
            }
        }
    }

    private func colorForLevel(_ level: LogLevel) -> Color {
        switch level {
        case .debug: return .secondary
        case .info: return .blue
        case .warning: return .orange
        case .error: return .red
        }
    }

    private func formatTime(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter.string(from: date)
    }
}
