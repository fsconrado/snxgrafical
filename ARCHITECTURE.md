# Análise de Viabilidade Técnica e Arquitetura: SNXMac (SNX Graphical para macOS)

Este documento contém a análise de viabilidade técnica e a **especificação arquitetural completa** para a criação do aplicativo nativo macOS **SNXMac**, projetado para gerenciar conexões VPN Check Point via `snx-rs` / `snxctl` com visibilidade inequívoca do estado da conexão.

---

## 1. Análise de Viabilidade Técnica

> **Veredito:** **100% viável**, com foco exclusivo e nativo para **macOS (Apple Silicon ARM64 e Intel x86_64)**.

### O Diferencial Técnico no macOS
No Linux, existe o binário oficial CLI `snx` (Check Point SSL Network Extender). **No macOS, a Check Point não disponibiliza o binário CLI `snx` nativamente** — apenas o cliente pesado *Check Point Endpoint Security VPN*.

Para entregar a mesma estabilidade, leveza e controle do `snx` no MacBook sem depender do aplicativo oficial problemático, a arquitetura usa o **`snx-rs`** (`ancwrd1/snx-rs`) como motor de túnel:

* **Suporte nativo macOS:** Builds oficiais para Apple Silicon (`aarch64`) e Intel (`x86_64`) via Homebrew ou `.dmg`/`.pkg`.
* **Compatibilidade de protocolo:** Suporta tanto túneis **SSL/SNX legado** quanto **IPsec (IKEv1/IKEv2)**.
* **Autenticação flexível:** Suporta usuário + senha, certificado `.p12`, 2FA/OTP interativo e SAML, além do comando de descoberta `snx-rs -m info -s <gateway>` que consulta o servidor e informa automaticamente quais métodos de login ele exige.
* **Sem `sudo` a cada conexão:** O `snx-rs` roda como `LaunchDaemon` privilegiado em segundo plano e recebe comandos da interface do usuário via CLI `snxctl` (IPC socket).

---

## 2. Stack Tecnológica (100% Nativa macOS)

* **Linguagem:** Swift 5.10+ / Swift 6
* **Interface:** SwiftUI (macOS 13.0 Ventura ou superior)
* **Build System:** Swift Package Manager (`Package.swift`) — permite compilar e testar facilmente via `swift build` e `swift test`, além de empacotar em `SNXMac.app` via script.
* **Persistência de Perfis:** JSON local em `~/Library/Application Support/SNXMac/profiles.json`
* **Armazenamento de Credenciais:** macOS Keychain (`Security.framework`)
* **Motor VPN:** `snx-rs` daemon + CLI `snxctl` (invocado via `Foundation.Process`)
* **Monitoramento de Rede e Sistema:** `Network.framework` (`NWPathMonitor`, `NWConnection`), `getifaddrs` (inspeção de interfaces `utunX` no kernel) e `NSWorkspace.didWakeNotification`

---

## 3. Arquitetura do Sistema

### 3.1 Visão Geral em Camadas

```mermaid
flowchart TD
    subgraph UI["Camada de Apresentação (SwiftUI)"]
        MB["MenuBarExtra (Ícone de Status + Popover Rápido)"]
        MW["MainWindow (Perfis, Editor, Status Banner)"]
        LV["LogConsoleView (Logs em Tempo Real)"]
        OB["EnvironmentBannerView (Diagnóstico do snx-rs)"]
    end

    subgraph State["Camada de Estado (@Observable / @MainActor)"]
        Store["VPNStore (State Machine + Orquestração)"]
    end

    subgraph Services["Camada de Serviços e Domínio"]
        BackendProto["VPNBackendProtocol"]
        SnxBackend["SnxRsBackend (wrapper snxctl / snx-rs)"]
        MockBackend["MockVPNBackend (Testes / Modo Simulação)"]
        Monitor["ConnectionMonitor (Verificação em 3 camadas)"]
        NetInsp["NetworkInterfaceInspector (getifaddrs utunX)"]
        Repo["ProfileRepository (JSON Persistence)"]
        KC["KeychainService (Senhas e Passphrases)"]
        Resolver["BinaryResolver (Descoberta de snxctl/daemon)"]
        SysObs["SystemEventObserver (Sleep/Wake + Wi-Fi)"]
        Sanitizer["LogSanitizer (Mascara segredos nos logs)"]
    end

    subgraph OS["macOS & Sistema"]
        CLI["snxctl / snx-rs CLI"]
        Daemon["snx-rs LaunchDaemon (root / IPC socket)"]
        Net["Interface utunX / Tabela de Rotas"]
        Keychain["macOS Keychain"]
    end

    UI --> Store
    Store --> BackendProto
    BackendProto -.-> SnxBackend
    BackendProto -.-> MockBackend
    Store --> Monitor
    Store --> Repo
    Store --> KC
    Store --> Resolver
    Store --> SysObs

    SnxBackend --> CLI
    SnxBackend --> Sanitizer
    CLI --> Daemon
    Daemon --> Net
    Monitor --> CLI
    Monitor --> NetInsp
    NetInsp --> Net
    KC --> Keychain
```

### 3.2 Máquina de Estados da Conexão (`ConnectionState`)

Todas as transições são controladas estritamente pelo `VPNStore` para impedir estados ambíguos na UI:

```mermaid
stateDiagram-v2
    [*] --> disconnected
    disconnected --> connecting : connect(profile)
    connecting --> awaitingMFA : gateway exige OTP/token
    awaitingMFA --> connecting : submitMFA(code)
    awaitingMFA --> disconnected : cancel()
    connecting --> connected : túnel confirmado + IP válido
    connecting --> error : falha de auth / timeout / daemon offline
    connected --> degraded : interface ok, mas health-check falhou
    degraded --> connected : health-check recuperado
    degraded --> reconnecting : auto-reconnect ativo
    connected --> reconnecting : wake-from-sleep / troca de Wi-Fi
    reconnecting --> connected : túnel restabelecido
    reconnecting --> error : limite de tentativas excedido
    connected --> disconnecting : disconnect()
    degraded --> disconnecting : disconnect()
    disconnecting --> disconnected : túnel encerrado
    error --> connecting : retry()
    error --> disconnected : dismiss()
```

---

## 4. Modelos de Dados (Contratos Exatos)

### 4.1 `VPNProfile`

```swift
import Foundation

enum AuthMethod: String, Codable, CaseIterable, Identifiable {
    case auto               // Detecta/responde dinamicamente (incluindo prompt de OTP se o servidor pedir)
    case password           // Usuário + Senha
    case certificate        // Certificado PKCS#12 (.p12) + Passphrase opcional
    case passwordWithOTP    // Usuário + Senha + Token/OTP interativo
    case saml               // Login via navegador (SSO/SAML)
    var id: String { rawValue }
}

enum TransportProtocol: String, Codable, CaseIterable, Identifiable {
    case auto               // Deixa o snx-rs negociar (recomendado)
    case ssl                // SSL / SNX legado
    case ipsec              // IPsec (IKEv1/IKEv2)
    var id: String { rawValue }
}

struct VPNProfile: Identifiable, Codable, Equatable, Hashable {
    var id: UUID = UUID()
    var name: String                         // Ex: "Trabalho - Matriz"
    var serverAddress: String                // Ex: "vpn.empresa.com.br"
    var port: Int = 443                      // Porta padrão Check Point
    var username: String = ""
    var authMethod: AuthMethod = .auto       // Padrão .auto lida com senha e eventual OTP automaticamente
    var transport: TransportProtocol = .auto
    var certificatePath: String?             // Caminho local do arquivo .p12/.pfx
    var customConfigPath: String?            // Opcional: usar arquivo .conf manual
    var healthCheckHost: String?             // Opcional: IP/host interno (ex: 10.0.0.1)
    var healthCheckPort: Int = 443
    var saveCredentialsInKeychain: Bool = true
    var ikePersist: Bool = true              // Mantém sessão IPsec após sleep/rede
    var autoReconnect: Bool = true
    var extraArguments: [String] = []        // Flags adicionais avançadas
    var createdAt: Date = Date()
    var lastConnectedAt: Date?
}
```

### 4.2 `ActiveSessionInfo`, `ConnectionState` e `GatewayInfo`

```swift
struct ActiveSessionInfo: Equatable {
    let profileId: UUID
    let profileName: String
    let gatewayAddress: String
    let assignedIP: String?          // Ex: "10.212.134.45"
    let interfaceName: String?       // Ex: "utun4"
    let connectedAt: Date
    let lastHealthCheckAt: Date?
    let latencyMs: Int?
}

struct GatewayInfo: Equatable {
    let serverAddress: String
    let rawOutput: String
    let detectedMethods: [String]    // Ex: ["Username & Password", "OTP/Token", "Certificate"]
    let supportsIPsec: Bool
    let supportsSSL: Bool
}

enum ConnectionState: Equatable {
    case disconnected
    case connecting(statusMessage: String)
    case awaitingMFA(prompt: String)
    case connected(ActiveSessionInfo)
    case degraded(ActiveSessionInfo, reason: String)
    case reconnecting(attempt: Int)
    case disconnecting
    case error(VPNAppError)
}
```

### 4.3 `VPNAppError` e `LogEntry`

```swift
enum VPNAppError: LocalizedError, Equatable {
    case binaryNotFound(expectedPaths: [String])
    case daemonNotRunning
    case authenticationFailed(details: String)
    case certificateNotFound(path: String)
    case connectionTimeout
    case unexpectedExit(code: Int32, stderr: String)
    case invalidProfile(reason: String)

    var errorDescription: String? { /* mensagens amigáveis em PT-BR */ }
}

enum LogLevel: String, Codable, CaseIterable {
    case debug, info, warning, error
}

struct LogEntry: Identifiable, Equatable {
    let id = UUID()
    let timestamp: Date
    let level: LogLevel
    let source: String    // "UI", "SnxRs", "Monitor", "Keychain", "System"
    let message: String   // Sempre sanitizada pelo LogSanitizer
}
```

---

## 5. Especificação Detalhada dos Serviços

### 5.1 `VPNBackendProtocol` e `SnxRsBackend`

```swift
struct EnvironmentStatus: Equatable {
    let snxctlPath: String?
    let snxRsPath: String?
    let isDaemonRunning: Bool
    let versionString: String?
}

struct BackendStatusSnapshot: Equatable {
    let isConnected: Bool
    let assignedIP: String?
    let interfaceName: String?
    let rawOutput: String
}

protocol VPNBackendProtocol: Sendable {
    func checkEnvironment() async -> EnvironmentStatus
    func inspectGateway(server: String, port: Int) async throws -> GatewayInfo
    func connect(
        profile: VPNProfile,
        secret: String?,
        onLog: @escaping @Sendable (LogEntry) -> Void,
        onMFARequested: @escaping @Sendable (String) async -> String?
    ) async throws -> ActiveSessionInfo
    func disconnect() async throws
    func fetchStatus() async -> BackendStatusSnapshot
}
```

**Comportamento obrigatório do `SnxRsBackend`:**
1. **Auto-detecção do Gateway (`inspectGateway`):** Executa `snxctl info` ou `snx-rs -m info -s <server>` para listar os métodos de autenticação suportados pelo servidor da empresa. Isso permite ao usuário clicar em **"Testar / Detectar Servidor"** ao criar o perfil e saber na hora se a VPN exige token/OTP ou apenas usuário e senha.
2. **Geração segura de `.conf`:** Se `profile.customConfigPath` estiver vazio, gera `~/.config/snx-rs/snxmac-<uuid>.conf` com permissão POSIX `0600` (`chmod 0600`), contendo `server`, `port`, `username`, `certificate`, `ike-persist`, etc. **Nunca grava senhas em arquivo.**
3. **Execução do `snxctl`:**
   * Conectar: `snxctl connect -c <config_path>` (enviando senha/OTP exclusivamente via `stdin` pipe quando solicitado — nunca como argumento de linha de comando).
   * Desconectar: `snxctl disconnect`.
   * Status: `snxctl status`.
4. **Streaming de Logs + Detecção Dinâmica de Token/MFA:** Lê `stdout`/`stderr` em tempo real via `readabilityHandler`. Se detectar prompt de senha, envia a credencial salva/informada; se detectar prompt de token/OTP/challenge (regex case-insensitive para `otp|token|passcode|challenge|code|2fa|two-factor`), aciona `onMFARequested` abrindo o sheet nativo `MFAPromptSheet` no app.

### 5.2 `ConnectionMonitor` (Verificação Real em 3 Camadas)
Roda periodicamente (padrão: a cada 5s) enquanto conectado para eliminar qualquer dúvida sobre o estado da VPN:

1. **Camada 1 — Status do Daemon (`snxctl status`):** Confirma sessão ativa no daemon e extrai IP atribuído + interface `utunX`.
2. **Camada 2 — Inspeção do Kernel (`NetworkInterfaceInspector` via `getifaddrs`):** Consulta diretamente as interfaces de rede do macOS em Swift puro para confirmar que a interface `utunX` existe, está `IFF_UP | IFF_RUNNING` e possui endereço IP ativo.
3. **Camada 3 — Health Check TCP (Opcional por Perfil):** Se `healthCheckHost` estiver configurado, faz um handshake TCP leve (`NWConnection`) com timeout de 3s.
   * Camadas 1 e 2 OK + Camada 3 falhou → estado `degraded` (alerta laranja: *"Túnel ativo, mas host interno inacessível"*).
   * Camada 1 ou 2 caiu → estado `disconnected` ou `reconnecting` + notificação nativa do macOS.

### 5.3 `KeychainService`
* Service ID: `com.snxmac.vpn.credentials`
* Account Key: `profile.id.uuidString`
* Operações: `saveSecret(_:for:)`, `readSecret(for:)`, `deleteSecret(for:)`.
* Excluir um perfil remove automaticamente a senha correspondente no Keychain.

### 5.4 `BinaryResolver`
Localiza `snxctl` e `snx-rs` na ordem:
1. Caminho customizado salvo em Preferências.
2. `/opt/homebrew/bin/snxctl` (Apple Silicon).
3. `/usr/local/bin/snxctl` (Intel / instalador `.pkg`).
4. `/Applications/snx-rs.app/Contents/MacOS/snxctl`.

### 5.5 `SystemEventObserver`
* Escuta `NSWorkspace.didWakeNotification` (abrir a tampa do MacBook) e `NWPathMonitor` (mudança de Wi-Fi/Ethernet).
* Após 2 segundos de estabilização da rede, dispara verificação imediata no `ConnectionMonitor` e, se `autoReconnect == true` e a sessão tiver caído, tenta reconectar automaticamente (com backoff simples e limite de 3 tentativas).

---

## 6. Design de Interface (UI / UX Nativa macOS)

### 6.1 Barra de Menu (`MenuBarExtra`)
Ícone sempre visível no topo da tela com estado inequívoco via SF Symbols coloridos:
* **Desconectado:** `shield` (cinza)
* **Conectando / Reconectando:** `shield.lefthalf.filled` (amarelo/âmbar)
* **Aguardando Token/OTP:** `lock.shield` (azul)
* **Conectado e Saudável:** `checkmark.shield.fill` (verde)
* **Conectado com Alerta (Degradado):** `exclamationmark.shield.fill` (laranja)
* **Erro:** `xmark.shield.fill` (vermelho)

**Popover rápido da Menu Bar:**
* Indicador visual grande de status + nome do perfil + IP atribuído + cronômetro de sessão (`01:42:15`).
* Botão principal de 1 clique: **Conectar** / **Desconectar**.
* Lista rápida para alternar entre perfis salvos.
* Atalhos: *"Abrir Janela Principal"*, *"Ver Logs"*, *"Sair"*.

### 6.2 Janela Principal (`NavigationSplitView`)
* **Sidebar:** Lista de perfis salvos (com ponto verde no perfil conectado), botão `+ Novo Perfil` e menu de contexto (Duplicar, Excluir).
* **Painel Principal:**
  * **Banner de Diagnóstico** (exibido somente se `snxctl` não for encontrado ou o daemon estiver parado, com comando pronto para copiar/instalar).
  * **Status Card:** Estado atual, botão grande Conectar/Desconectar, IP da VPN, interface `utunX`, latência e uptime.
  * **Editor de Perfil:**
    * Nome, Servidor, Porta + botão **"Detectar Servidor"** (`inspectGateway`).
    * Usuário, Senha (`SecureField` + toggle *"Salvar senha no Keychain"*).
    * Método de Autenticação (padrão `Automático`) e Protocolo (`Automático`, `SSL`, `IPsec`).
    * Campos de caminho de Certificado `.p12` e Arquivo `.conf` customizado com botão **"Escolher..."** (`NSOpenPanel`) que salva o caminho completo.
    * Seção **Avançado**: Host/Porta de Health-Check interno, `ike-persist`, Auto-reconectar, argumentos extras.
  * **Console de Logs:** Visualizador monospace em tempo real com filtro por nível, busca, botão *"Limpar"* e *"Copiar Logs"*.
* **Preferências (`Settings`):**
  * Caminho customizado do `snxctl` (com botão "Testar").
  * Toggle **Modo Simulação (`MockVPNBackend`)** para testar a UI sem precisar do `snx-rs`.
  * Iniciar no login (`SMAppService.mainApp`).
  * Desconectar VPN ao encerrar o app.
  * Intervalo de verificação do monitor (3s / 5s / 10s).
  * Notificações nativas do macOS.

---

## 7. Segurança e Permissões no macOS

* **GUI sem privilégios de `root`:** O aplicativo roda estritamente como usuário comum; apenas o `LaunchDaemon` do `snx-rs` possui privilégios de rede.
* **App Sandbox desabilitado (`com.apple.security.app-sandbox = false`):** Necessário para distribuição local direta fora da Mac App Store, permitindo executar `snxctl` e acessar o IPC socket do daemon.
* **Proteção de Credenciais:**
  * Senhas nunca são gravadas em JSON, `UserDefaults`, arquivos `.conf` ou argumentos de linha de comando.
  * `LogSanitizer` substitui qualquer ocorrência da senha/token atual por `••••••••` antes de qualquer log ser armazenado ou exibido.
* **Permissões de Arquivo:** Todo `.conf` gerado recebe `0600`.

---

## 8. Estrutura de Diretórios do Projeto

```text
snxgrafical/
├── ARCHITECTURE.md
├── Package.swift
├── README.md
├── Scripts/
│   └── build_app.sh
├── Sources/
│   └── SNXMac/
│       ├── App/
│       │   ├── SNXMacApp.swift
│       │   └── AppDelegate.swift
│       ├── Models/
│       │   ├── VPNProfile.swift
│       │   ├── ConnectionState.swift
│       │   ├── VPNAppError.swift
│       │   └── LogEntry.swift
│       ├── State/
│       │   └── VPNStore.swift
│       ├── Services/
│       │   ├── VPNBackendProtocol.swift
│       │   ├── SnxRsBackend.swift
│       │   ├── MockVPNBackend.swift
│       │   ├── ConnectionMonitor.swift
│       │   ├── NetworkInterfaceInspector.swift
│       │   ├── KeychainService.swift
│       │   ├── ProfileRepository.swift
│       │   ├── BinaryResolver.swift
│       │   ├── SystemEventObserver.swift
│       │   └── LogSanitizer.swift
│       └── Views/
│           ├── MenuBar/
│           │   ├── MenuBarIconView.swift
│           │   └── MenuBarPopoverView.swift
│           ├── Main/
│           │   ├── MainWindowView.swift
│           │   ├── ProfileListView.swift
│           │   ├── ProfileEditorView.swift
│           │   ├── ConnectionStatusBanner.swift
│           │   └── MFAPromptSheet.swift
│           ├── Logs/
│           │   └── LogConsoleView.swift
│           ├── Onboarding/
│           │   └── EnvironmentBannerView.swift
│           └── Settings/
│               └── SettingsView.swift
└── Tests/
    └── SNXMacTests/
        ├── VPNStoreTests.swift
        ├── ProfileRepositoryTests.swift
        ├── SnxConfigGeneratorTests.swift
        └── LogSanitizerTests.swift
```

---

## 9. Fases de Implementação

1. **Fase 1 — Fundação & Domínio:** `Package.swift` (macOS 13+), `Models`, `ProfileRepository`, `KeychainService`, `LogSanitizer`, `VPNBackendProtocol` e `MockVPNBackend`.
2. **Fase 2 — Motor Real (`snx-rs`) & Monitoramento:** `BinaryResolver`, `SnxRsBackend` (incluindo `inspectGateway`, gerador de `.conf` com `0600`, `stdin` seguro e detecção dinâmica de OTP), `NetworkInterfaceInspector` (`getifaddrs`) e `ConnectionMonitor` em 3 camadas.
3. **Fase 3 — Estado & Resiliência:** `VPNStore`, `SystemEventObserver` (sleep/wake + `NWPathMonitor`) e notificações nativas (`UNUserNotificationCenter`).
4. **Fase 4 — Interface SwiftUI Completa:** `MenuBarExtra`, `MainWindowView`, `ProfileEditorView` (com `NSOpenPanel` e botão "Detectar Servidor"), `MFAPromptSheet`, `LogConsoleView`, `EnvironmentBannerView` e `SettingsView`.
5. **Fase 5 — Empacotamento & Validação:** `Scripts/build_app.sh` (gera `SNXMac.app` clicável com `Info.plist`), `README.md` com instruções de instalação do `snx-rs`, e validação completa com `swift build` e `swift test`.

---

## 10. Prompt Pronto para o Gemini (Modo Hydrogen)

Copie e envie o prompt abaixo no Gemini em modo Hydrogen dentro deste repositório:

```text
Leia integralmente o arquivo ARCHITECTURE.md na raiz deste repositório e implemente o aplicativo nativo macOS "SNXMac" seguindo rigorosamente todas as especificações, modelos, serviços, telas e requisitos de segurança definidos nele.

Diretrizes obrigatórias:
1. Crie o projeto Swift Package Manager (Package.swift) para macOS 13+ com o executável SwiftUI "SNXMac" e o target de testes "SNXMacTests".
2. Implemente todas as camadas descritas na Seção 8, incluindo o botão "Detectar Servidor" (inspectGateway via snx-rs/snxctl), o tratamento automático de usuário/senha + prompt dinâmico de OTP/token via stdin, a verificação real de status em 3 camadas (snxctl status + getifaddrs utunX + health-check TCP opcional) e o modo de simulação (MockVPNBackend) ativável nas Configurações ou via SNXMAC_MOCK=1.
3. Respeite estritamente as regras de segurança da Seção 7: credenciais exclusivamente no macOS Keychain, nunca em JSON/UserDefaults/CLI args, sanitização obrigatória nos logs e arquivos .conf com permissão 0600.
4. Crie o script Scripts/build_app.sh para compilar em release e gerar o bundle SNXMac.app funcional com Info.plist, além de um README.md claro com o passo a passo para instalar o snx-rs no MacBook e rodar o app.
5. Escreva e execute os testes unitários em Tests/SNXMacTests/ e valide que `swift build` e `swift test` passam sem erros.
```
