import SwiftUI

struct MenuBarPopoverView: View {
    @EnvironmentObject private var store: VPNStore
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            statusHeader

            Divider()

            if store.profiles.isEmpty {
                Text("Nenhum perfil salvo ainda.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Perfil Ativo")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    Picker("Perfil", selection: Binding(
                        get: { store.selectedProfileId },
                        set: { store.selectProfile($0) }
                    )) {
                        ForEach(store.profiles) { profile in
                            Text(profile.name).tag(Optional(profile.id))
                        }
                    }
                    .labelsHidden()
                    .disabled(store.connectionState.isBusy || store.connectionState.isConnectedOrDegraded)
                }
            }

            primaryActionButton

            if store.useMockBackend {
                Label("Modo Simulação Ativo", systemImage: "ladybug")
                    .font(.caption2)
                    .foregroundStyle(.orange)
            }

            Divider()

            HStack {
                Button("Abrir Janela Principal") {
                    openMainWindow()
                }
                .buttonStyle(.link)

                Spacer()

                Button("Ver Logs") {
                    store.showLogsDrawer = true
                    openMainWindow()
                }
                .buttonStyle(.link)
            }
            .font(.caption)

            HStack {
                Spacer()
                Button("Sair do SNXMac") {
                    NSApplication.shared.terminate(nil)
                }
                .buttonStyle(.plain)
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .frame(width: 290)
    }

    @ViewBuilder
    private var statusHeader: some View {
        HStack(alignment: .top, spacing: 10) {
            Circle()
                .fill(statusColor)
                .frame(width: 12, height: 12)
                .padding(.top, 4)

            VStack(alignment: .leading, spacing: 2) {
                Text(store.connectionState.shortLabel)
                    .font(.headline)

                if let session = store.connectionState.activeSession {
                    Text(session.profileName)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    HStack(spacing: 8) {
                        if let ip = session.assignedIP {
                            Text("IP: \(ip)")
                                .font(.caption.monospaced())
                        }
                        TimelineView(.periodic(from: session.connectedAt, by: 1)) { context in
                            Text(formatDuration(from: session.connectedAt, to: context.date))
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                } else if let selected = store.selectedProfile {
                    Text(selected.serverAddress.isEmpty ? selected.name : selected.serverAddress)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    @ViewBuilder
    private var primaryActionButton: some View {
        if store.connectionState.isConnectedOrDegraded {
            Button {
                Task { await store.disconnect() }
            } label: {
                Label("Desconectar", systemImage: "xmark.circle.fill")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(.red)
        } else if store.connectionState.isBusy {
            Button {
                Task { await store.disconnect() }
            } label: {
                HStack {
                    ProgressView()
                        .controlSize(.small)
                    Text("Cancelar")
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
        } else {
            Button {
                Task { await store.connect() }
            } label: {
                Label("Conectar", systemImage: "bolt.shield.fill")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .disabled(store.selectedProfile == nil)
        }
    }

    private var statusColor: Color {
        switch store.connectionState {
        case .disconnected: return .gray
        case .connecting, .reconnecting, .disconnecting: return .yellow
        case .awaitingMFA: return .blue
        case .connected: return .green
        case .degraded: return .orange
        case .error: return .red
        }
    }

    private func openMainWindow() {
        NSApplication.shared.activate(ignoringOtherApps: true)
        openWindow(id: "main")
    }

    private func formatDuration(from start: Date, to end: Date) -> String {
        let total = max(0, Int(end.timeIntervalSince(start)))
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        return String(format: "%02d:%02d:%02d", h, m, s)
    }
}
