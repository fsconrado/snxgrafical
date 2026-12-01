import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct ProfileEditorView: View {
    @EnvironmentObject private var store: VPNStore
    let profile: VPNProfile

    @State private var draft: VPNProfile
    @State private var secretInput: String = ""
    @State private var showAdvanced = false
    @State private var extraArgsText: String = ""
    @State private var savedFeedback = false

    init(profile: VPNProfile) {
        self.profile = profile
        _draft = State(initialValue: profile)
        _extraArgsText = State(initialValue: profile.extraArguments.joined(separator: " "))
    }

    var body: some View {
        Form {
            Section("Conexão e Servidor") {
                TextField("Nome do Perfil", text: $draft.name)
                HStack {
                    TextField("Endereço do Servidor (ex: vpn.empresa.com)", text: $draft.serverAddress)
                    TextField("Porta", value: $draft.port, format: .number)
                        .frame(width: 75)
                }

                HStack {
                    Button {
                        Task {
                            await store.inspectGateway(
                                server: draft.serverAddress,
                                port: draft.port,
                                ignoreServerCert: draft.ignoreServerCert,
                                caCertPath: draft.caCertPath
                            )
                            if let info = store.lastGatewayInfo,
                               let firstType = info.availableLoginTypes.first,
                               (draft.loginType ?? "").trimmingCharacters(in: .whitespaces).isEmpty {
                                draft.loginType = firstType
                            }
                        }
                    } label: {
                        if store.isInspectingGateway {
                            HStack(spacing: 6) {
                                ProgressView().controlSize(.small)
                                Text("Detectando...")
                            }
                        } else {
                            Label("Detectar Servidor", systemImage: "antenna.radiowaves.left.and.right")
                        }
                    }
                    .disabled(draft.serverAddress.trimmingCharacters(in: .whitespaces).isEmpty || store.isInspectingGateway)

                    Spacer()

                    if let info = store.lastGatewayInfo, info.serverAddress == draft.serverAddress.trimmingCharacters(in: .whitespacesAndNewlines) {
                        Text("Detectado: \(info.detectedMethods.joined(separator: ", "))")
                            .font(.caption)
                            .foregroundStyle(.green)
                    } else if let err = store.gatewayInspectionError {
                        Text(err)
                            .font(.caption)
                            .foregroundStyle(.orange)
                            .lineLimit(2)
                    }
                }
            }

            Section("Autenticação e Protocolo") {
                Picker("Método", selection: $draft.authMethod) {
                    ForEach(AuthMethod.allCases) { method in
                        Text(method.displayName).tag(method)
                    }
                }

                Picker("Protocolo", selection: $draft.transport) {
                    ForEach(TransportProtocol.allCases) { proto in
                        Text(proto.displayName).tag(proto)
                    }
                }

                Picker("Versão IKE (IPsec)", selection: $draft.ikeVersion) {
                    ForEach(IKEVersion.allCases) { version in
                        Text(version.displayName).tag(version)
                    }
                }

                TextField("Usuário / Login", text: $draft.username)

                TextField(
                    "Login Type (padrão: vpn ou detectado automaticamente)",
                    text: Binding(
                        get: { draft.loginType ?? "" },
                        set: { draft.loginType = $0.isEmpty ? nil : $0 }
                    )
                )

                SecureField("Senha ou Passphrase do Certificado", text: $secretInput)

                Toggle("Salvar senha com segurança no macOS Keychain", isOn: $draft.saveCredentialsInKeychain)

                Toggle("Ignorar validação do certificado SSL do servidor", isOn: $draft.ignoreServerCert)
                    .help("Ative se o servidor da sua empresa/instituição usar certificado autoassinado ou de AC não confiada pelo sistema.")
            }

            Section("Caminhos Locais (Salvos no Perfil)") {
                HStack {
                    TextField(
                        "Certificado .p12 / .pfx (opcional)",
                        text: Binding(
                            get: { draft.certificatePath ?? "" },
                            set: { draft.certificatePath = $0.isEmpty ? nil : $0 }
                        )
                    )
                    Button("Escolher...") {
                        if let path = pickFile(allowedTypes: ["p12", "pfx"]) {
                            draft.certificatePath = path
                        }
                    }
                }

                HStack {
                    TextField(
                        "Certificado CA customizado (.pem/.crt/.der, opcional)",
                        text: Binding(
                            get: { draft.caCertPath ?? "" },
                            set: { draft.caCertPath = $0.isEmpty ? nil : $0 }
                        )
                    )
                    Button("Escolher...") {
                        if let path = pickFile(allowedTypes: ["pem", "crt", "cer", "der"]) {
                            draft.caCertPath = path
                        }
                    }
                }

                HStack {
                    TextField(
                        "Arquivo .conf customizado (opcional)",
                        text: Binding(
                            get: { draft.customConfigPath ?? "" },
                            set: { draft.customConfigPath = $0.isEmpty ? nil : $0 }
                        )
                    )
                    Button("Escolher...") {
                        if let path = pickFile(allowedTypes: ["conf"]) {
                            draft.customConfigPath = path
                        }
                    }
                }
            }

            DisclosureGroup("Opções Avançadas e Health-Check", isExpanded: $showAdvanced) {
                HStack {
                    TextField(
                        "Host interno para Health-Check (ex: 10.0.0.1)",
                        text: Binding(
                            get: { draft.healthCheckHost ?? "" },
                            set: { draft.healthCheckHost = $0.isEmpty ? nil : $0 }
                        )
                    )
                    TextField("Porta", value: $draft.healthCheckPort, format: .number)
                        .frame(width: 75)
                }

                Toggle("Manter sessão IPsec após sleep/wake (ike-persist)", isOn: $draft.ikePersist)
                Toggle("Reconectar automaticamente se a conexão cair", isOn: $draft.autoReconnect)

                TextField("Argumentos extras do snxctl (separados por espaço)", text: $extraArgsText)
            }

            Section {
                HStack {
                    if savedFeedback {
                        Label("Perfil salvo!", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                            .font(.caption)
                    }
                    Spacer()
                    Button("Salvar Alterações") {
                        commitChanges()
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
        }
        .formStyle(.grouped)
        .onAppear {
            loadSecretFromKeychain()
        }
        .onChange(of: draft) { updated in
            store.saveProfile(updated, secret: nil)
        }
        .onChange(of: extraArgsText) { text in
            draft.extraArguments = text.split(separator: " ").map { String($0) }
        }
    }

    private func loadSecretFromKeychain() {
        secretInput = store.readStoredSecret(for: profile.id) ?? ""
    }

    private func commitChanges() {
        draft.extraArguments = extraArgsText
            .split(separator: " ")
            .map { String($0) }
        store.saveProfile(draft, secret: secretInput)
        savedFeedback = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
            savedFeedback = false
        }
    }

    private func pickFile(allowedTypes: [String]) -> String? {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowedContentTypes = allowedTypes.compactMap { UTType(filenameExtension: $0) }
        if panel.runModal() == .OK {
            return panel.url?.path
        }
        return nil
    }
}
