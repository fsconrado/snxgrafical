import Foundation
import SwiftUI
import UserNotifications

@MainActor
final class VPNStore: ObservableObject {
    @Published var profiles: [VPNProfile] = []
    @Published var selectedProfileId: UUID?
    @Published var connectionState: ConnectionState = .disconnected
    @Published var logs: [LogEntry] = []
    @Published var environmentStatus: EnvironmentStatus?
    @Published var lastGatewayInfo: GatewayInfo?
    @Published var isInspectingGateway = false
    @Published var gatewayInspectionError: String?
    @Published var showLogsDrawer = false

    // Preferências (sem segredos)
    @Published var customSnxctlPath: String {
        didSet {
            userDefaults.set(customSnxctlPath, forKey: Keys.customSnxctlPath)
            Task { await refreshEnvironment() }
        }
    }
    @Published var useMockBackend: Bool {
        didSet {
            userDefaults.set(useMockBackend, forKey: Keys.useMockBackend)
            Task { await refreshEnvironment() }
        }
    }
    @Published var disconnectOnQuit: Bool {
        didSet { userDefaults.set(disconnectOnQuit, forKey: Keys.disconnectOnQuit) }
    }
    @Published var monitorIntervalSeconds: Double {
        didSet {
            userDefaults.set(monitorIntervalSeconds, forKey: Keys.monitorInterval)
            restartMonitoringIfConnected()
        }
    }
    @Published var enableNotifications: Bool {
        didSet { userDefaults.set(enableNotifications, forKey: Keys.enableNotifications) }
    }

    // Dependências
    private let repository: ProfileRepositoryProtocol
    private let keychain: KeychainServicing
    private let realBackend: VPNBackendProtocol
    private let mockBackend: VPNBackendProtocol
    private let monitor: ConnectionMonitor
    private let systemObserver: SystemEventObserver
    private let userDefaults: UserDefaults

    private var monitorTask: Task<Void, Never>?
    private var mfaContinuation: CheckedContinuation<String?, Never>?
    private var activeSecrets: [String] = []
    private var reconnectAttempts = 0
    private let maxReconnectAttempts = 3

    private enum Keys {
        static let customSnxctlPath = "snxmac.customSnxctlPath"
        static let useMockBackend = "snxmac.useMockBackend"
        static let disconnectOnQuit = "snxmac.disconnectOnQuit"
        static let monitorInterval = "snxmac.monitorInterval"
        static let enableNotifications = "snxmac.enableNotifications"
        static let selectedProfileId = "snxmac.selectedProfileId"
    }

    init(
        repository: ProfileRepositoryProtocol = ProfileRepository(),
        keychain: KeychainServicing = KeychainService(),
        realBackend: VPNBackendProtocol? = nil,
        mockBackend: VPNBackendProtocol = MockVPNBackend(),
        systemObserver: SystemEventObserver = SystemEventObserver(),
        userDefaults: UserDefaults = .standard,
        startObservers: Bool = true
    ) {
        self.repository = repository
        self.keychain = keychain
        self.mockBackend = mockBackend
        self.systemObserver = systemObserver
        self.userDefaults = userDefaults

        let envMock = ProcessInfo.processInfo.environment["SNXMAC_MOCK"] == "1"
        let savedMock = userDefaults.object(forKey: Keys.useMockBackend) as? Bool ?? false
        self.useMockBackend = envMock || savedMock
        self.customSnxctlPath = userDefaults.string(forKey: Keys.customSnxctlPath) ?? ""
        self.disconnectOnQuit = userDefaults.object(forKey: Keys.disconnectOnQuit) as? Bool ?? true
        let interval = userDefaults.double(forKey: Keys.monitorInterval)
        self.monitorIntervalSeconds = interval > 0 ? interval : 5.0
        self.enableNotifications = userDefaults.object(forKey: Keys.enableNotifications) as? Bool ?? true

        if let realBackend {
            self.realBackend = realBackend
        } else {
            self.realBackend = SnxRsBackend(customPathProvider: { [userDefaults] in
                userDefaults.string(forKey: Keys.customSnxctlPath)
            })
        }

        self.monitor = ConnectionMonitor(isMockModeProvider: { [userDefaults] in
            let env = ProcessInfo.processInfo.environment["SNXMAC_MOCK"] == "1"
            let saved = userDefaults.object(forKey: Keys.useMockBackend) as? Bool ?? false
            return env || saved
        })

        loadProfiles()

        if startObservers {
            setupSystemEvents()
            Task {
                await refreshEnvironment()
                await syncInitialConnectionState()
            }
        }
    }

    var activeBackend: VPNBackendProtocol {
        useMockBackend ? mockBackend : realBackend
    }

    var selectedProfile: VPNProfile? {
        guard let id = selectedProfileId else { return profiles.first }
        return profiles.first(where: { $0.id == id })
    }

    // MARK: - Perfis & Keychain

    func loadProfiles() {
        do {
            profiles = try repository.loadProfiles()
            if let savedIdStr = userDefaults.string(forKey: Keys.selectedProfileId),
               let savedId = UUID(uuidString: savedIdStr),
               profiles.contains(where: { $0.id == savedId }) {
                selectedProfileId = savedId
            } else {
                selectedProfileId = profiles.first?.id
            }
        } catch {
            appendLog(level: .error, source: "UI", message: "Erro ao carregar perfis: \(error.localizedDescription)")
        }
    }

    func selectProfile(_ id: UUID?) {
        selectedProfileId = id
        if let id {
            userDefaults.set(id.uuidString, forKey: Keys.selectedProfileId)
        } else {
            userDefaults.removeObject(forKey: Keys.selectedProfileId)
        }
        lastGatewayInfo = nil
        gatewayInspectionError = nil
    }

    @discardableResult
    func createNewProfile() -> VPNProfile {
        let profile = VPNProfile(
            name: "Nova VPN \(profiles.count + 1)",
            serverAddress: ""
        )
        profiles.append(profile)
        persistProfiles()
        selectProfile(profile.id)
        appendLog(level: .info, source: "UI", message: "Novo perfil criado: \(profile.name)")
        return profile
    }

    func saveProfile(_ profile: VPNProfile, secret: String?) {
        if let index = profiles.firstIndex(where: { $0.id == profile.id }) {
            profiles[index] = profile
        } else {
            profiles.append(profile)
        }
        persistProfiles()

        if profile.saveCredentialsInKeychain {
            if let secret, !secret.isEmpty {
                do {
                    try keychain.saveSecret(secret, for: profile.id)
                    appendLog(level: .debug, source: "Keychain", message: "Credencial salva com segurança no Keychain para \(profile.name).")
                } catch {
                    appendLog(level: .error, source: "Keychain", message: "Falha ao salvar no Keychain: \(error.localizedDescription)")
                }
            }
        } else {
            try? keychain.deleteSecret(for: profile.id)
        }
    }

    func duplicateProfile(_ profile: VPNProfile) {
        var copy = profile
        copy.id = UUID()
        copy.name = "\(profile.name) (Cópia)"
        copy.createdAt = Date()
        copy.lastConnectedAt = nil
        profiles.append(copy)
        persistProfiles()
        selectProfile(copy.id)
    }

    func deleteProfile(_ profile: VPNProfile) {
        profiles.removeAll { $0.id == profile.id }
        persistProfiles()
        try? keychain.deleteSecret(for: profile.id)
        if selectedProfileId == profile.id {
            selectProfile(profiles.first?.id)
        }
        appendLog(level: .info, source: "UI", message: "Perfil excluído: \(profile.name)")
    }

    func readStoredSecret(for profileId: UUID) -> String? {
        try? keychain.readSecret(for: profileId)
    }

    private func persistProfiles() {
        do {
            try repository.saveProfiles(profiles)
        } catch {
            appendLog(level: .error, source: "UI", message: "Erro ao salvar perfis: \(error.localizedDescription)")
        }
    }

    // MARK: - Ambiente & Descoberta de Gateway

    func refreshEnvironment() async {
        let status = await activeBackend.checkEnvironment()
        environmentStatus = status
    }

    func inspectGateway(server: String, port: Int, ignoreServerCert: Bool = false, caCertPath: String? = nil) async {
        isInspectingGateway = true
        gatewayInspectionError = nil
        lastGatewayInfo = nil
        defer { isInspectingGateway = false }

        do {
            let info = try await activeBackend.inspectGateway(
                server: server,
                port: port,
                ignoreServerCert: ignoreServerCert,
                caCertPath: caCertPath
            )
            lastGatewayInfo = info
            let loginTypesDesc = info.availableLoginTypes.isEmpty ? "" : " | login-type: \(info.availableLoginTypes.joined(separator: ", "))"
            appendLog(level: .info, source: "SnxRs", message: "Gateway \(server) detectado: \(info.detectedMethods.joined(separator: ", "))\(loginTypesDesc)")
            if !info.rawOutput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                appendLog(level: .debug, source: "SnxRs", message: "Saída gateway:\n\(info.rawOutput)")
            }
        } catch {
            gatewayInspectionError = error.localizedDescription
            appendLog(level: .warning, source: "SnxRs", message: "Falha ao detectar gateway \(server): \(error.localizedDescription)")
        }
    }

    // MARK: - Conexão & Máquina de Estados

    func connect(profile: VPNProfile? = nil, oneTimeSecret: String? = nil) async {
        guard let targetProfile = profile ?? selectedProfile else {
            connectionState = .error(.invalidProfile(reason: "Nenhum perfil selecionado."))
            return
        }

        if connectionState.isBusy {
            return
        }

        if connectionState.isConnectedOrDegraded {
            await disconnect()
        }

        reconnectAttempts = 0
        await performConnect(profile: targetProfile, oneTimeSecret: oneTimeSecret, isReconnect: false)
    }

    private func performConnect(profile: VPNProfile, oneTimeSecret: String?, isReconnect: Bool) async {
        let trimmedServer = profile.serverAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedServer.isEmpty else {
            connectionState = .error(.invalidProfile(reason: "Informe o endereço do servidor VPN."))
            return
        }

        if !isReconnect {
            connectionState = .connecting(statusMessage: "Conectando a \(profile.name)...")
        }

        let storedSecret = oneTimeSecret ?? (profile.saveCredentialsInKeychain ? readStoredSecret(for: profile.id) : nil)
        if let storedSecret, !storedSecret.isEmpty {
            activeSecrets.append(storedSecret)
        }

        do {
            let session = try await activeBackend.connect(
                profile: profile,
                secret: storedSecret,
                onLog: { [weak self] entry in
                    Task { @MainActor [weak self] in
                        self?.appendLog(entry)
                    }
                },
                onMFARequested: { [weak self] prompt in
                    guard let self else { return nil }
                    return await self.requestMFAFromUser(prompt: prompt)
                }
            )

            reconnectAttempts = 0
            connectionState = .connected(session)

            if let idx = profiles.firstIndex(where: { $0.id == profile.id }) {
                profiles[idx].lastConnectedAt = Date()
                persistProfiles()
            }

            appendLog(level: .info, source: "UI", message: "Conectado com sucesso a \(profile.name) (IP: \(session.assignedIP ?? "N/A")).")
            sendNotification(title: "VPN Conectada", body: "\(profile.name) • IP \(session.assignedIP ?? "atribuído")")
            startMonitoring(for: session, profile: profile)
        } catch let appError as VPNAppError {
            stopMonitoring()
            connectionState = .error(appError)
            appendLog(level: .error, source: "SnxRs", message: appError.localizedDescription)
            sendNotification(title: "Falha na VPN", body: appError.localizedDescription)
        } catch {
            stopMonitoring()
            let wrapped = VPNAppError.unexpectedExit(code: -1, stderr: error.localizedDescription)
            connectionState = .error(wrapped)
            appendLog(level: .error, source: "SnxRs", message: error.localizedDescription)
        }
    }

    func disconnect() async {
        stopMonitoring()
        if let cont = mfaContinuation {
            mfaContinuation = nil
            cont.resume(returning: nil)
        }

        guard connectionState != .disconnected else { return }
        connectionState = .disconnecting
        appendLog(level: .info, source: "UI", message: "Encerrando conexão VPN...")

        do {
            try await activeBackend.disconnect()
            connectionState = .disconnected
            appendLog(level: .info, source: "UI", message: "VPN desconectada.")
            sendNotification(title: "VPN Desconectada", body: "O túnel foi encerrado.")
        } catch {
            connectionState = .error(.unexpectedExit(code: -1, stderr: error.localizedDescription))
            appendLog(level: .error, source: "SnxRs", message: "Erro ao desconectar: \(error.localizedDescription)")
        }
    }

    func dismissError() {
        if case .error = connectionState {
            connectionState = .disconnected
        }
    }

    // MARK: - MFA / Token

    private func requestMFAFromUser(prompt: String) async -> String? {
        connectionState = .awaitingMFA(prompt: prompt)
        return await withCheckedContinuation { continuation in
            self.mfaContinuation = continuation
        }
    }

    func submitMFA(_ code: String) {
        let trimmed = code.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            activeSecrets.append(trimmed)
        }
        connectionState = .connecting(statusMessage: "Validando Token/OTP...")
        let cont = mfaContinuation
        mfaContinuation = nil
        cont?.resume(returning: trimmed.isEmpty ? nil : trimmed)
    }

    func cancelMFA() {
        let cont = mfaContinuation
        mfaContinuation = nil
        cont?.resume(returning: nil)
        connectionState = .disconnected
    }

    // MARK: - Monitoramento Contínuo (3 Camadas)

    private func startMonitoring(for initialSession: ActiveSessionInfo, profile: VPNProfile) {
        stopMonitoring()
        let intervalNs = UInt64(max(monitorIntervalSeconds, 2.0) * 1_000_000_000)

        monitorTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: intervalNs)
                guard !Task.isCancelled, let self else { break }
                await self.runSingleMonitorCycle(expectedProfile: profile)
            }
        }
    }

    private func restartMonitoringIfConnected() {
        guard let session = connectionState.activeSession else { return }
        if let profile = profiles.first(where: { $0.id == session.profileId }) {
            startMonitoring(for: session, profile: profile)
        }
    }

    private func stopMonitoring() {
        monitorTask?.cancel()
        monitorTask = nil
    }

    func runSingleMonitorCycle(expectedProfile: VPNProfile? = nil) async {
        guard let session = connectionState.activeSession else { return }
        let profile = expectedProfile ?? profiles.first(where: { $0.id == session.profileId })

        let result = await monitor.evaluate(backend: activeBackend, session: session, profile: profile)

        switch result {
        case .healthy(let ip, let iface, let latency):
            let updated = ActiveSessionInfo(
                profileId: session.profileId,
                profileName: session.profileName,
                gatewayAddress: session.gatewayAddress,
                assignedIP: ip ?? session.assignedIP,
                interfaceName: iface ?? session.interfaceName,
                connectedAt: session.connectedAt,
                lastHealthCheckAt: Date(),
                latencyMs: latency
            )
            if case .degraded = connectionState {
                appendLog(level: .info, source: "Monitor", message: "Conectividade interna restabelecida.")
            }
            connectionState = .connected(updated)

        case .degraded(let ip, let iface, let reason):
            let updated = ActiveSessionInfo(
                profileId: session.profileId,
                profileName: session.profileName,
                gatewayAddress: session.gatewayAddress,
                assignedIP: ip ?? session.assignedIP,
                interfaceName: iface ?? session.interfaceName,
                connectedAt: session.connectedAt,
                lastHealthCheckAt: Date(),
                latencyMs: nil
            )
            if case .connected = connectionState {
                appendLog(level: .warning, source: "Monitor", message: reason)
                sendNotification(title: "Alerta na VPN", body: reason)
            }
            connectionState = .degraded(updated, reason: reason)

        case .disconnected(let reason):
            appendLog(level: .warning, source: "Monitor", message: "Queda detectada: \(reason)")
            stopMonitoring()

            if let profile, profile.autoReconnect, reconnectAttempts < maxReconnectAttempts {
                reconnectAttempts += 1
                connectionState = .reconnecting(attempt: reconnectAttempts)
                appendLog(level: .info, source: "System", message: "Tentando reconexão automática (\(reconnectAttempts)/\(maxReconnectAttempts))...")
                await performConnect(profile: profile, oneTimeSecret: nil, isReconnect: true)
            } else {
                connectionState = .disconnected
                sendNotification(title: "VPN Desconectada", body: reason)
            }
        }
    }

    private func syncInitialConnectionState() async {
        let status = await activeBackend.fetchStatus()
        if status.isConnected {
            let matchedProfile = selectedProfile ?? profiles.first
            let session = ActiveSessionInfo(
                profileId: matchedProfile?.id ?? UUID(),
                profileName: matchedProfile?.name ?? "Sessão Ativa",
                gatewayAddress: matchedProfile?.serverAddress ?? "Gateway Ativo",
                assignedIP: status.assignedIP,
                interfaceName: status.interfaceName,
                connectedAt: Date(),
                lastHealthCheckAt: Date(),
                latencyMs: nil
            )
            connectionState = .connected(session)
            if let matchedProfile {
                startMonitoring(for: session, profile: matchedProfile)
            }
            appendLog(level: .info, source: "Monitor", message: "Sessão VPN já ativa detectada ao iniciar.")
        }
    }

    // MARK: - Eventos do Sistema

    private func setupSystemEvents() {
        systemObserver.start { [weak self] reason in
            Task { @MainActor [weak self] in
                guard let self else { return }
                guard self.connectionState.isConnectedOrDegraded else { return }
                self.appendLog(level: .info, source: "System", message: "\(reason). Verificando estado da VPN...")
                await self.runSingleMonitorCycle()
            }
        }
    }

    // MARK: - Logs & Notificações

    func appendLog(level: LogLevel, source: String, message: String) {
        appendLog(LogEntry(level: level, source: source, message: message))
    }

    private func appendLog(_ entry: LogEntry) {
        let sanitizedMessage = LogSanitizer.sanitize(entry.message, secrets: activeSecrets)
        let cleanEntry = LogEntry(
            id: entry.id,
            timestamp: entry.timestamp,
            level: entry.level,
            source: entry.source,
            message: sanitizedMessage
        )
        logs.append(cleanEntry)
        if logs.count > 1000 {
            logs.removeFirst(logs.count - 1000)
        }
    }

    func clearLogs() {
        logs.removeAll()
    }

    func formattedLogsText() -> String {
        let formatter = ISO8601DateFormatter()
        return logs.map { entry in
            "[\(formatter.string(from: entry.timestamp))] [\(entry.level.displayName)] [\(entry.source)] \(entry.message)"
        }.joined(separator: "\n")
    }

    private func sendNotification(title: String, body: String) {
        guard enableNotifications else { return }
        guard Bundle.main.bundleURL.pathExtension == "app", Bundle.main.bundleIdentifier != nil else {
            return
        }
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
            guard granted else { return }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            content.sound = .default
            let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
            center.add(request)
        }
    }
}
