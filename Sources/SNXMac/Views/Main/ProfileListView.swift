import SwiftUI

struct ProfileListView: View {
    @EnvironmentObject private var store: VPNStore

    var body: some View {
        List(selection: Binding(
            get: { store.selectedProfileId },
            set: { store.selectProfile($0) }
        )) {
            Section("Perfis Salvos") {
                ForEach(store.profiles) { profile in
                    HStack(spacing: 8) {
                        statusIndicator(for: profile)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(profile.name)
                                .font(.body)
                                .lineLimit(1)
                            Text(profile.serverAddress.isEmpty ? "Sem servidor" : profile.serverAddress)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    .tag(profile.id)
                    .contextMenu {
                        Button("Conectar") {
                            store.selectProfile(profile.id)
                            Task { await store.connect(profile: profile) }
                        }
                        Button("Duplicar") {
                            store.duplicateProfile(profile)
                        }
                        Divider()
                        Button("Excluir", role: .destructive) {
                            store.deleteProfile(profile)
                        }
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    store.createNewProfile()
                } label: {
                    Label("Novo Perfil", systemImage: "plus")
                }
                .help("Criar novo perfil VPN")
            }
        }
    }

    @ViewBuilder
    private func statusIndicator(for profile: VPNProfile) -> some View {
        if let active = store.connectionState.activeSession, active.profileId == profile.id {
            Circle()
                .fill(Color.green)
                .frame(width: 8, height: 8)
        } else {
            Circle()
                .fill(Color.secondary.opacity(0.3))
                .frame(width: 8, height: 8)
        }
    }
}
