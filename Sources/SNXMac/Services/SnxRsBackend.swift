import Foundation
import Darwin

enum SnxConfigGenerator {
    static func defaultConfigDirectory(fileManager: FileManager = .default) -> URL {
        let home = fileManager.homeDirectoryForCurrentUser
        return home.appendingPathComponent(".config/snx-rs", isDirectory: true)
    }

    static func configFileURL(for profileId: UUID, directory: URL? = nil, fileManager: FileManager = .default) -> URL {
        let dir = directory ?? defaultConfigDirectory(fileManager: fileManager)
        return dir.appendingPathComponent("snxmac-\(profileId.uuidString.lowercased()).conf")
    }

    /// Gera o conteúdo do arquivo .conf para snx-rs (chaves oficiais) sem incluir senhas ou segredos.
    static func generateConfigContent(for profile: VPNProfile) -> String {
        let server = profile.serverAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        let serverValue = profile.port == 443 ? server : "\(server):\(profile.port)"

        var lines: [String] = [
            "# Gerado automaticamente pelo SNXMac",
            "server-name=\(serverValue)"
        ]

        let trimmedUser = profile.username.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedUser.isEmpty {
            lines.append("user-name=\(trimmedUser)")
        }

        if let loginType = profile.loginType?.trimmingCharacters(in: .whitespacesAndNewlines), !loginType.isEmpty {
            lines.append("login-type=\(loginType)")
        } else {
            lines.append("login-type=vpn")
        }

        if let certPath = profile.certificatePath?.trimmingCharacters(in: .whitespacesAndNewlines), !certPath.isEmpty {
            lines.append("cert-type=pkcs12")
            lines.append("cert-path=\(certPath)")
        }

        if let caPath = profile.caCertPath?.trimmingCharacters(in: .whitespacesAndNewlines), !caPath.isEmpty {
            lines.append("ca-cert=\(caPath)")
        }

        if profile.ignoreServerCert {
            lines.append("ignore-server-cert=true")
        }

        switch profile.transport {
        case .auto:
            break
        case .ssl:
            lines.append("tunnel-type=ssl")
        case .ipsec:
            lines.append("tunnel-type=ipsec")
        }

        if profile.ikeVersion != .auto {
            lines.append("ike-version=\(profile.ikeVersion.rawValue)")
        }

        if profile.ikePersist {
            lines.append("ike-persist=true")
            lines.append("ike-lifetime=604800")
        }

        lines.append("log-level=info")

        return lines.joined(separator: "\n") + "\n"
    }

    /// Grava o arquivo .conf no disco com permissão POSIX 0600 (leitura/escrita apenas pelo dono).
    @discardableResult
    static func writeConfig(
        for profile: VPNProfile,
        directory: URL? = nil,
        fileManager: FileManager = .default
    ) throws -> URL {
        let dir = directory ?? defaultConfigDirectory(fileManager: fileManager)
        if !fileManager.fileExists(atPath: dir.path) {
            try fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
        }

        let targetURL = configFileURL(for: profile.id, directory: dir, fileManager: fileManager)
        let content = generateConfigContent(for: profile)
        guard let data = content.data(using: .utf8) else {
            throw VPNAppError.invalidProfile(reason: "Não foi possível codificar o arquivo de configuração.")
        }

        try data.write(to: targetURL, options: [.atomic])
        try fileManager.setAttributes([.posixPermissions: NSNumber(value: Int16(0o600))], ofItemAtPath: targetURL.path)
        return targetURL
    }
}

final class SnxRsBackend: VPNBackendProtocol, @unchecked Sendable {
    private let binaryResolver: BinaryResolver
    private let customPathProvider: @Sendable () -> String?
    private let fileManager: FileManager
    private let lock = NSLock()
    private var activeProcess: Process?
    private var lastConfigPath: String?

    init(
        binaryResolver: BinaryResolver = BinaryResolver(),
        fileManager: FileManager = .default,
        customPathProvider: @escaping @Sendable () -> String? = { nil }
    ) {
        self.binaryResolver = binaryResolver
        self.fileManager = fileManager
        self.customPathProvider = customPathProvider
    }

    func checkEnvironment() async -> EnvironmentStatus {
        let resolved = binaryResolver.resolve(customSnxctlPath: customPathProvider())
        guard let snxctlPath = resolved.snxctlPath else {
            return EnvironmentStatus(
                snxctlPath: nil,
                snxRsPath: resolved.snxRsPath,
                isDaemonRunning: false,
                versionString: nil,
                checkedPaths: resolved.checkedSnxctlPaths
            )
        }

        async let versionResult = runSimpleCommand(executable: snxctlPath, arguments: ["--version"], timeoutSeconds: 4)
        async let statusResult = runSimpleCommand(executable: snxctlPath, arguments: ["status"], timeoutSeconds: 4)

        let versionOut = await versionResult
        let statusOut = await statusResult

        let combinedStatus = (statusOut.stdout + "\n" + statusOut.stderr).lowercased()
        let daemonStoppedIndicators = [
            "connection refused",
            "no such file or directory",
            "daemon is not running",
            "sem conexão ao serviço",
            "failed to connect to socket",
            "ipc"
        ]
        let isDaemonRunning: Bool
        if statusOut.exitCode == 0 {
            isDaemonRunning = true
        } else {
            isDaemonRunning = !daemonStoppedIndicators.contains { combinedStatus.contains($0) }
        }

        let cleanVersion = versionOut.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        return EnvironmentStatus(
            snxctlPath: snxctlPath,
            snxRsPath: resolved.snxRsPath,
            isDaemonRunning: isDaemonRunning,
            versionString: cleanVersion.isEmpty ? nil : cleanVersion,
            checkedPaths: resolved.checkedSnxctlPaths
        )
    }

    func inspectGateway(server: String, port: Int, ignoreServerCert: Bool = false, caCertPath: String? = nil) async throws -> GatewayInfo {
        let trimmedServer = server.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedServer.isEmpty else {
            throw VPNAppError.invalidProfile(reason: "Informe o endereço do servidor VPN.")
        }

        let resolved = binaryResolver.resolve(customSnxctlPath: customPathProvider())
        let serverArg = port == 443 ? trimmedServer : "\(trimmedServer):\(port)"
        let executable: String
        var args: [String]
        if let snxRsPath = resolved.snxRsPath {
            executable = snxRsPath
            args = ["-m", "info", "-s", serverArg]
            if ignoreServerCert {
                args.append(contentsOf: ["-X", "true"])
            }
            if let ca = caCertPath?.trimmingCharacters(in: .whitespacesAndNewlines), !ca.isEmpty {
                args.append(contentsOf: ["-k", ca])
            }
        } else if let snxctlPath = resolved.snxctlPath {
            executable = snxctlPath
            args = ["info"]
        } else {
            throw VPNAppError.binaryNotFound(expectedPaths: resolved.checkedSnxctlPaths)
        }

        let result = await runSimpleCommand(executable: executable, arguments: args, timeoutSeconds: 12)
        let output = [result.stdout, result.stderr]
            .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .joined(separator: "\n")

        if result.exitCode != 0 && output.isEmpty {
            throw VPNAppError.unexpectedExit(code: result.exitCode, stderr: "Falha ao consultar gateway \(trimmedServer).")
        }

        return Self.parseGatewayInfo(server: trimmedServer, rawOutput: output)
    }

    func connect(
        profile: VPNProfile,
        secret: String?,
        onLog: @escaping @Sendable (LogEntry) -> Void,
        onMFARequested: @escaping @Sendable (String) async -> String?
    ) async throws -> ActiveSessionInfo {
        let trimmedServer = profile.serverAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedServer.isEmpty else {
            throw VPNAppError.invalidProfile(reason: "Endereço do servidor não pode ficar vazio.")
        }

        if let certPath = profile.certificatePath?.trimmingCharacters(in: .whitespacesAndNewlines),
           !certPath.isEmpty,
           !fileManager.fileExists(atPath: certPath) {
            throw VPNAppError.certificateNotFound(path: certPath)
        }

        let resolved = binaryResolver.resolve(customSnxctlPath: customPathProvider())
        guard let snxctlPath = resolved.snxctlPath else {
            throw VPNAppError.binaryNotFound(expectedPaths: resolved.checkedSnxctlPaths)
        }

        let configPath: String
        if let customConf = profile.customConfigPath?.trimmingCharacters(in: .whitespacesAndNewlines), !customConf.isEmpty {
            guard fileManager.fileExists(atPath: customConf) else {
                throw VPNAppError.invalidProfile(reason: "Arquivo .conf não encontrado em: \(customConf)")
            }
            configPath = customConf
        } else {
            let url = try SnxConfigGenerator.writeConfig(for: profile, fileManager: fileManager)
            configPath = url.path
            onLog(LogEntry(level: .debug, source: "SnxRs", message: "Arquivo de configuração gerado em \(configPath) (0600)."))
        }

        var args = ["connect", "-c", configPath]
        args.append(contentsOf: profile.extraArguments.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty })

        onLog(LogEntry(level: .info, source: "SnxRs", message: "Iniciando conexão com \(trimmedServer):\(profile.port) via snxctl..."))

        var masterFD: Int32 = 0
        var slaveFD: Int32 = 0
        guard openpty(&masterFD, &slaveFD, nil, nil, nil) == 0 else {
            throw VPNAppError.unexpectedExit(code: -1, stderr: "Falha ao alocar pseudo-terminal (PTY) para snxctl.")
        }

        let masterHandle = FileHandle(fileDescriptor: masterFD, closeOnDealloc: true)
        let slaveHandle = FileHandle(fileDescriptor: slaveFD, closeOnDealloc: true)

        let process = Process()
        process.executableURL = URL(fileURLWithPath: snxctlPath)
        process.arguments = args
        process.standardInput = slaveHandle
        process.standardOutput = slaveHandle
        process.standardError = slaveHandle

        let collector = ProcessStreamCoordinator(
            secret: secret,
            stdinHandle: masterHandle,
            onLog: onLog,
            onMFARequested: onMFARequested
        )

        masterHandle.readabilityHandler = { handle in
            let data = handle.availableData
            if data.isEmpty {
                handle.readabilityHandler = nil
                return
            }
            collector.processChunk(data, isError: false)
        }

        lock.lock()
        activeProcess = process
        lastConfigPath = configPath
        lock.unlock()

        let exitCode: Int32 = try await withCheckedThrowingContinuation { continuation in
            process.terminationHandler = { proc in
                masterHandle.readabilityHandler = nil
                continuation.resume(returning: proc.terminationStatus)
            }
            do {
                try process.run()
                try? slaveHandle.close()
            } catch {
                masterHandle.readabilityHandler = nil
                try? slaveHandle.close()
                continuation.resume(throwing: error)
            }
        }

        lock.lock()
        activeProcess = nil
        lock.unlock()

        let stderrText = collector.collectedStderr
        let stdoutText = collector.collectedStdout

        if exitCode != 0 {
            let combinedLower = (stdoutText + "\n" + stderrText).lowercased()
            if combinedLower.contains("sem conexão ao serviço") || combinedLower.contains("no such file or directory") || combinedLower.contains("daemon") || combinedLower.contains("connection refused") || combinedLower.contains("socket") {
                throw VPNAppError.daemonNotRunning
            }
            if combinedLower.contains("certificate was not trusted") || combinedLower.contains("certificate verify failed") {
                throw VPNAppError.unexpectedExit(
                    code: exitCode,
                    stderr: "O certificado SSL do servidor não é confiável pelo sistema. Ative 'Ignorar validação do certificado do servidor' nas opções do perfil (ou informe um arquivo CA)."
                )
            }
            if combinedLower.contains("auth") || combinedLower.contains("password") || combinedLower.contains("denied") || combinedLower.contains("invalid credentials") {
                throw VPNAppError.authenticationFailed(details: LogSanitizer.sanitize(stderrText, secrets: collector.allSecrets))
            }
            throw VPNAppError.unexpectedExit(code: exitCode, stderr: LogSanitizer.sanitize(stderrText, secrets: collector.allSecrets))
        }

        let status = await fetchStatus()
        guard status.isConnected else {
            throw VPNAppError.unexpectedExit(
                code: exitCode,
                stderr: "snxctl retornou sucesso, mas o daemon não confirmou sessão ativa."
            )
        }

        return ActiveSessionInfo(
            profileId: profile.id,
            profileName: profile.name,
            gatewayAddress: trimmedServer,
            assignedIP: status.assignedIP,
            interfaceName: status.interfaceName,
            connectedAt: Date(),
            lastHealthCheckAt: Date(),
            latencyMs: nil
        )
    }

    func disconnect() async throws {
        lock.lock()
        let runningProc = activeProcess
        let configPath = lastConfigPath
        lock.unlock()

        if let runningProc, runningProc.isRunning {
            runningProc.terminate()
        }

        let resolved = binaryResolver.resolve(customSnxctlPath: customPathProvider())
        guard let snxctlPath = resolved.snxctlPath else {
            throw VPNAppError.binaryNotFound(expectedPaths: resolved.checkedSnxctlPaths)
        }

        var args = ["disconnect"]
        if let configPath {
            args = ["-c", configPath, "disconnect"]
        }
        let result = await runSimpleCommand(executable: snxctlPath, arguments: args, timeoutSeconds: 10)
        if result.exitCode != 0 {
            let err = result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            if !err.lowercased().contains("not connected") {
                throw VPNAppError.unexpectedExit(code: result.exitCode, stderr: err)
            }
        }
    }

    func fetchStatus() async -> BackendStatusSnapshot {
        let resolved = binaryResolver.resolve(customSnxctlPath: customPathProvider())
        guard let snxctlPath = resolved.snxctlPath else {
            return BackendStatusSnapshot(isConnected: false, assignedIP: nil, interfaceName: nil, rawOutput: "snxctl não encontrado")
        }

        lock.lock()
        let configPath = lastConfigPath
        lock.unlock()

        let args = configPath.map { ["-c", $0, "status"] } ?? ["status"]
        let result = await runSimpleCommand(executable: snxctlPath, arguments: args, timeoutSeconds: 5)
        let raw = [result.stdout, result.stderr]
            .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .joined(separator: "\n")

        return Self.parseStatusOutput(raw, exitCode: result.exitCode)
    }

    // MARK: - Parsers & Helpers

    static func parseStatusOutput(_ raw: String, exitCode: Int32) -> BackendStatusSnapshot {
        let lower = raw.lowercased()
        let disconnectedIndicators = ["disconnected", "not connected", "no active", "inactive", "daemon is not running", "connection refused"]
        let seemsDisconnected = disconnectedIndicators.contains { lower.contains($0) }
        let seemsConnected = exitCode == 0 && !seemsDisconnected && (lower.contains("connected") || lower.contains("ip") || lower.contains("utun"))

        let ip = firstMatch(pattern: #"\b(?:\d{1,3}\.){3}\d{1,3}\b"#, in: raw)
        let iface = firstMatch(pattern: #"\butun\d+\b"#, in: raw)

        return BackendStatusSnapshot(
            isConnected: seemsConnected,
            assignedIP: ip,
            interfaceName: iface,
            rawOutput: raw
        )
    }

    static func parseGatewayInfo(server: String, rawOutput: String) -> GatewayInfo {
        let lower = rawOutput.lowercased()
        var methods: [String] = []
        if lower.contains("password") || lower.contains("username") { methods.append("Usuário e Senha") }
        if lower.contains("otp") || lower.contains("token") || lower.contains("passcode") || lower.contains("challenge") { methods.append("Token / OTP") }
        if lower.contains("cert") || lower.contains("p12") || lower.contains("pkcs") { methods.append("Certificado (.p12)") }
        if lower.contains("saml") || lower.contains("sso") || lower.contains("browser") { methods.append("SAML / SSO") }
        if methods.isEmpty {
            methods.append("Verifique saída bruta")
        }

        var loginTypes: [String] = []
        if let regex = try? NSRegularExpression(pattern: #"\bvpn_[A-Za-z0-9_-]+\b"#) {
            let range = NSRange(rawOutput.startIndex..., in: rawOutput)
            let matches = regex.matches(in: rawOutput, range: range)
            for m in matches {
                if let r = Range(m.range, in: rawOutput) {
                    let val = String(rawOutput[r])
                    if !loginTypes.contains(val) {
                        loginTypes.append(val)
                    }
                }
            }
        }
        if loginTypes.isEmpty && lower.contains("login-type") {
            loginTypes.append("vpn")
        }

        return GatewayInfo(
            serverAddress: server,
            rawOutput: rawOutput,
            detectedMethods: methods,
            availableLoginTypes: loginTypes,
            supportsIPsec: lower.contains("ipsec") || lower.contains("ike"),
            supportsSSL: lower.contains("ssl") || lower.contains("snx")
        )
    }

    private static func firstMatch(pattern: String, in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        guard let match = regex.firstMatch(in: text, range: range),
              let swiftRange = Range(match.range, in: text) else {
            return nil
        }
        return String(text[swiftRange])
    }

    private func runSimpleCommand(executable: String, arguments: [String], timeoutSeconds: TimeInterval) async -> (exitCode: Int32, stdout: String, stderr: String) {
        await withCheckedContinuation { continuation in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: executable)
            process.arguments = arguments

            let outPipe = Pipe()
            let errPipe = Pipe()
            process.standardOutput = outPipe
            process.standardError = errPipe

            let lock = NSLock()
            var didResume = false

            let finish: @Sendable (Int32, String, String) -> Void = { code, out, err in
                lock.lock()
                defer { lock.unlock() }
                guard !didResume else { return }
                didResume = true
                continuation.resume(returning: (code, out, err))
            }

            process.terminationHandler = { proc in
                let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
                let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
                let outStr = String(data: outData, encoding: .utf8) ?? ""
                let errStr = String(data: errData, encoding: .utf8) ?? ""
                finish(proc.terminationStatus, outStr, errStr)
            }

            do {
                try process.run()
                DispatchQueue.global().asyncAfter(deadline: .now() + timeoutSeconds) {
                    if process.isRunning {
                        process.terminate()
                        finish(-1, "", "Timeout ao executar \(executable)")
                    }
                }
            } catch {
                finish(-1, "", error.localizedDescription)
            }
        }
    }
}

private final class ProcessStreamCoordinator: @unchecked Sendable {
    private let lock = NSLock()
    private var secrets: [String]
    private var sentInitialSecret = false
    private let initialSecret: String?
    private let stdinHandle: FileHandle
    private let onLog: @Sendable (LogEntry) -> Void
    private let onMFARequested: @Sendable (String) async -> String?

    private(set) var collectedStdout = ""
    private(set) var collectedStderr = ""

    var allSecrets: [String] {
        lock.lock()
        defer { lock.unlock() }
        return secrets
    }

    init(
        secret: String?,
        stdinHandle: FileHandle,
        onLog: @escaping @Sendable (LogEntry) -> Void,
        onMFARequested: @escaping @Sendable (String) async -> String?
    ) {
        self.initialSecret = secret
        self.secrets = secret.map { [$0] } ?? []
        self.stdinHandle = stdinHandle
        self.onLog = onLog
        self.onMFARequested = onMFARequested
    }

    func processChunk(_ data: Data, isError: Bool) {
        guard let raw = String(data: data, encoding: .utf8), !raw.isEmpty else { return }

        lock.lock()
        if isError {
            collectedStderr += raw
        } else {
            collectedStdout += raw
        }
        let currentSecrets = secrets
        lock.unlock()

        let lines = raw.components(separatedBy: .newlines).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        for line in lines {
            let strippedAnsi = line.replacingOccurrences(
                of: #"\u{1B}\[[0-9;]*[A-Za-z]"#,
                with: "",
                options: .regularExpression
            )
            let cleanLine = LogSanitizer.sanitize(strippedAnsi, secrets: currentSecrets)
            onLog(LogEntry(level: isError ? .warning : .info, source: "SnxRs", message: cleanLine))
            handleInteractivePromptsIfNeeded(line: strippedAnsi)
        }
    }

    private func handleInteractivePromptsIfNeeded(line: String) {
        let lower = line.lowercased()

        // Verifica MFA/OTP antes de senha genérica
        let mfaKeywords = ["otp", "token", "passcode", "challenge", "2fa", "two-factor", "verification code"]
        if mfaKeywords.contains(where: { lower.contains($0) }) {
            Task {
                if let code = await onMFARequested(line) {
                    lock.lock()
                    if !code.isEmpty {
                        secrets.append(code)
                    }
                    lock.unlock()
                    writeToStdin(code + "\r")
                }
            }
            return
        }

        let passwordKeywords = ["password", "passphrase", "pin:", "senha"]
        if passwordKeywords.contains(where: { lower.contains($0) }) {
            lock.lock()
            let shouldSend = !sentInitialSecret
            if shouldSend { sentInitialSecret = true }
            lock.unlock()

            if shouldSend, let initialSecret, !initialSecret.isEmpty {
                writeToStdin(initialSecret + "\r")
            }
        }
    }

    private func writeToStdin(_ text: String) {
        guard let data = text.data(using: .utf8) else { return }
        try? stdinHandle.write(contentsOf: data)
    }
}
