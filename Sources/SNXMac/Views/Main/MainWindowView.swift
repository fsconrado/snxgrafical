import SwiftUI

struct MainWindowView: View {
    @EnvironmentObject private var store: VPNStore

    var body: some View {
        NavigationSplitView {
            ProfileListView()
                .navigationSplitViewColumnWidth(min: 210, ideal: 240, max: 300)
        } detail: {
            VStack(spacing: 12) {
                if !store.useMockBackend, let env = store.environmentStatus, !env.isReady {
                    EnvironmentBannerView(status: env)
                }

                ConnectionStatusBanner()

                if let selected = store.selectedProfile {
                    ProfileEditorView(profile: selected)
                        .id(selected.id)
                } else {
                    emptyStateView
                }

                if store.showLogsDrawer {
                    Divider()
                    LogConsoleView()
                        .frame(minHeight: 160, maxHeight: 230)
                }
            }
            .padding(16)
            .toolbar {
                ToolbarItemGroup(placement: .automatic) {
                    if store.useMockBackend {
                        Label("Modo Simulação", systemImage: "ladybug.fill")
                            .foregroundStyle(.orange)
                            .font(.caption)
                            .help("O app está usando o MockVPNBackend (nenhuma conexão real é aberta).")
                    }

                    Button {
                        store.showLogsDrawer.toggle()
                    } label: {
                        Label("Logs", systemImage: "terminal")
                    }
                    .help("Mostrar/ocultar console de logs")
                }
            }
        }
        .sheet(isPresented: mfaSheetBinding) {
            if case .awaitingMFA(let prompt) = store.connectionState {
                MFAPromptSheet(
                    promptMessage: prompt,
                    onSubmit: { code in store.submitMFA(code) },
                    onCancel: { store.cancelMFA() }
                )
            }
        }
    }

    private var mfaSheetBinding: Binding<Bool> {
        Binding(
            get: {
                if case .awaitingMFA = store.connectionState { return true }
                return false
            },
            set: { newValue in
                if !newValue {
                    store.cancelMFA()
                }
            }
        )
    }

    private var emptyStateView: some View {
        VStack(spacing: 12) {
            Spacer()
            Image(systemName: "shield.lefthalf.filled")
                .font(.system(size: 44))
                .foregroundStyle(.secondary)
            Text("Nenhum Perfil Selecionado")
                .font(.title3.bold())
            Text("Crie um perfil para salvar os caminhos do servidor, certificado e configurações da sua VPN.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 380)
            Button {
                store.createNewProfile()
            } label: {
                Label("Criar Primeiro Perfil", systemImage: "plus")
            }
            .buttonStyle(.borderedProminent)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
