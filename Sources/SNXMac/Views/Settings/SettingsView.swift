import SwiftUI
import ServiceManagement
import AppKit
import UniformTypeIdentifiers

struct SettingsView: View {
    @EnvironmentObject private var store: VPNStore
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var testStatusMessage: String?

    var body: some View {
        Form {
            Section("Motor VPN (snx-rs)") {
                HStack {
                    TextField("Caminho customizado do snxctl (opcional)", text: $store.customSnxctlPath)
                    Button("Escolher...") {
                        let panel = NSOpenPanel()
                        panel.canChooseFiles = true
                        panel.canChooseDirectories = false
                        panel.allowsMultipleSelection = false
                        if panel.runModal() == .OK, let path = panel.url?.path {
                            store.customSnxctlPath = path
                        }
                    }
                    Button("Testar") {
                        Task {
                            await store.refreshEnvironment()
                            if let env = store.environmentStatus {
                                if env.isReady {
                                    testStatusMessage = "OK: \(env.snxctlPath ?? "") (\(env.versionString ?? "daemon ativo"))"
                                } else if env.snxctlPath == nil {
                                    testStatusMessage = "snxctl não encontrado."
                                } else {
                                    testStatusMessage = "snxctl encontrado, mas o daemon não respondeu."
                                }
                            }
                        }
                    }
                }

                if let testStatusMessage {
                    Text(testStatusMessage)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Toggle("Modo Simulação (MockVPNBackend)", isOn: $store.useMockBackend)
                    .help("Permite testar toda a interface sem o snx-rs instalado.")
            }

            Section("Monitoramento e Comportamento") {
                Picker("Intervalo de verificação de status", selection: $store.monitorIntervalSeconds) {
                    Text("A cada 3 segundos").tag(3.0)
                    Text("A cada 5 segundos (Padrão)").tag(5.0)
                    Text("A cada 10 segundos").tag(10.0)
                }

                Toggle("Desconectar VPN ao encerrar o SNXMac", isOn: $store.disconnectOnQuit)
                Toggle("Exibir notificações do macOS ao conectar/desconectar/cair", isOn: $store.enableNotifications)

                Toggle("Iniciar automaticamente ao fazer login", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { enabled in
                        do {
                            if enabled {
                                try SMAppService.mainApp.register()
                            } else {
                                try SMAppService.mainApp.unregister()
                            }
                        } catch {
                            launchAtLogin = SMAppService.mainApp.status == .enabled
                        }
                    }
            }
        }
        .formStyle(.grouped)
        .frame(width: 520, height: 320)
    }
}
