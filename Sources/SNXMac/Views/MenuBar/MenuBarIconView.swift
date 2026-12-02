import SwiftUI

struct MenuBarIconView: View {
    let state: ConnectionState

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: symbolName)
                .symbolRenderingMode(.palette)
                .foregroundStyle(symbolColor)
            if case .connected = state {
                Text("VPN")
                    .font(.caption2.bold())
            } else if case .degraded = state {
                Text("!")
                    .font(.caption2.bold())
            }
        }
        .help(state.shortLabel)
    }

    private var symbolName: String {
        switch state {
        case .disconnected:
            return "shield.fill"
        case .connecting, .reconnecting, .disconnecting:
            return "shield.lefthalf.filled"
        case .awaitingMFA:
            return "lock.shield.fill"
        case .connected:
            return "checkmark.shield.fill"
        case .degraded:
            return "exclamationmark.shield.fill"
        case .error:
            return "xmark.shield.fill"
        }
    }

    private var symbolColor: Color {
        switch state {
        case .disconnected:
            return .red
        case .connecting, .reconnecting, .disconnecting, .awaitingMFA:
            return .orange
        case .connected:
            return .green
        case .degraded:
            return .orange
        case .error:
            return .red
        }
    }
}
