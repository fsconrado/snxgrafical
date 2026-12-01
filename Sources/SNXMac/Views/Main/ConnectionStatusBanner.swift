import SwiftUI

struct ConnectionStatusBanner: View {
    @EnvironmentObject private var store: VPNStore

    var body: some View {
        HStack(spacing: 14) {
            statusBadge

            VStack(alignment: .leading, spacing: 4) {
                Text(store.connectionState.shortLabel)
                    .font(.headline)

                if let session = store.connectionState.activeSession {
                    HStack(spacing: 12) {
                        Label(session.gatewayAddress, systemImage: "server.rack")
                        if let ip = session.assignedIP {
                            Label(ip, systemImage: "network")
                                .font(.caption.monospaced())
                        }
                        if let iface = session.interfaceName {
                            Label(iface, systemImage: "cable.connector")
                                .font(.caption.monospaced())
                        }
                        if let latency = session.latencyMs {
                            Label("\(latency) ms", systemImage: "speedometer")
                        }
                        TimelineView(.periodic(from: session.connectedAt, by: 1)) { context in
                            Label(formatDuration(from: session.connectedAt, to: context.date), systemImage: "clock")
                                .font(.caption.monospacedDigit())
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                } else if case .error(let err) = store.connectionState {
                    Text(err.localizedDescription)
                        .font(.caption)
                        .foregroundStyle(.red)
                } else if let selected = store.selectedProfile {
                    Text("Pronto para conectar em \(selected.serverAddress.isEmpty ? "servidor não configurado" : selected.serverAddress)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Text("Selecione ou crie um perfil VPN na barra lateral.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Spacer()

            actionControls
        }
        .padding(14)
        .background(backgroundTint)
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(borderTint, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    @ViewBuilder
    private var statusBadge: some View {
        ZStack {
            Circle()
                .fill(accentColor.opacity(0.16))
                .frame(width: 40, height: 40)

            if store.connectionState.isBusy {
                ProgressView()
                    .controlSize(.small)
            } else {
                Image(systemName: iconName)
                    .font(.title3)
                    .foregroundStyle(accentColor)
            }
        }
    }

    @ViewBuilder
    private var actionControls: some View {
        if store.connectionState.isConnectedOrDegraded {
            Button {
                Task { await store.disconnect() }
            } label: {
                Label("Desconectar", systemImage: "stop.fill")
            }
            .buttonStyle(.borderedProminent)
            .tint(.red)
        } else if store.connectionState.isBusy {
            Button("Cancelar") {
                Task { await store.disconnect() }
            }
            .buttonStyle(.bordered)
        } else {
            HStack(spacing: 8) {
                if case .error = store.connectionState {
                    Button("Limpar") {
                        store.dismissError()
                    }
                    .buttonStyle(.bordered)
                }
                Button {
                    Task { await store.connect() }
                } label: {
                    Label("Conectar", systemImage: "play.fill")
                }
                .buttonStyle(.borderedProminent)
                .disabled(store.selectedProfile == nil)
            }
        }
    }

    private var iconName: String {
        switch store.connectionState {
        case .disconnected: return "shield"
        case .connecting, .reconnecting, .disconnecting: return "shield.lefthalf.filled"
        case .awaitingMFA: return "lock.shield"
        case .connected: return "checkmark.shield.fill"
        case .degraded: return "exclamationmark.shield.fill"
        case .error: return "xmark.shield.fill"
        }
    }

    private var accentColor: Color {
        switch store.connectionState {
        case .disconnected: return .secondary
        case .connecting, .reconnecting, .disconnecting: return .yellow
        case .awaitingMFA: return .blue
        case .connected: return .green
        case .degraded: return .orange
        case .error: return .red
        }
    }

    private var backgroundTint: Color {
        accentColor.opacity(0.06)
    }

    private var borderTint: Color {
        accentColor.opacity(0.25)
    }

    private func formatDuration(from start: Date, to end: Date) -> String {
        let total = max(0, Int(end.timeIntervalSince(start)))
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        return String(format: "%02d:%02d:%02d", h, m, s)
    }
}
