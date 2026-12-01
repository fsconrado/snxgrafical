import Foundation

enum AuthMethod: String, Codable, CaseIterable, Identifiable, Sendable {
    case auto               // Detecta/responde dinamicamente (incluindo prompt de OTP se o servidor pedir)
    case password           // Usuário + Senha
    case certificate        // Certificado PKCS#12 (.p12) + Passphrase opcional
    case passwordWithOTP    // Usuário + Senha + Token/OTP interativo
    case saml               // Login via navegador (SSO/SAML)

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .auto: return "Automático (Recomendado)"
        case .password: return "Usuário e Senha"
        case .certificate: return "Certificado (.p12)"
        case .passwordWithOTP: return "Usuário, Senha e Token (OTP)"
        case .saml: return "Navegador (SAML / SSO)"
        }
    }
}

enum TransportProtocol: String, Codable, CaseIterable, Identifiable, Sendable {
    case auto               // Deixa o snx-rs negociar (recomendado)
    case ssl                // SSL / SNX legado
    case ipsec              // IPsec (IKEv1/IKEv2)

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .auto: return "Automático"
        case .ssl: return "SSL / SNX"
        case .ipsec: return "IPsec (IKEv1/IKEv2)"
        }
    }
}

enum IKEVersion: String, Codable, CaseIterable, Identifiable, Sendable {
    case auto = "auto"
    case v2 = "2"
    case v1 = "1"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .auto: return "Automático"
        case .v2: return "IKEv2 (Recomendado)"
        case .v1: return "IKEv1"
        }
    }
}

struct VPNProfile: Identifiable, Codable, Equatable, Hashable, Sendable {
    var id: UUID = UUID()
    var name: String                         // Ex: "Trabalho - Matriz"
    var serverAddress: String                // Ex: "vpn.empresa.com.br"
    var port: Int = 443                      // Porta padrão Check Point
    var username: String = ""
    var loginType: String? = nil             // Ex: "vpn" ou "vpn_..." retornado por snx-rs -m info
    var authMethod: AuthMethod = .auto       // Padrão .auto lida com senha e eventual OTP automaticamente
    var transport: TransportProtocol = .auto
    var ikeVersion: IKEVersion = .auto       // Versão IKE (auto, 2 para IKEv2, 1 para IKEv1)
    var certificatePath: String?             // Caminho local do arquivo .p12/.pfx
    var caCertPath: String?                  // Opcional: CA customizada (.pem/.crt/.der)
    var ignoreServerCert: Bool = false       // Ignora validação TLS do servidor (certificados institucionais/autoassinados)
    var customConfigPath: String?            // Opcional: usar arquivo .conf manual
    var healthCheckHost: String?             // Opcional: IP/host interno (ex: 10.0.0.1)
    var healthCheckPort: Int = 443
    var saveCredentialsInKeychain: Bool = true
    var ikePersist: Bool = true              // Mantém sessão IPsec após sleep/rede
    var autoReconnect: Bool = true
    var extraArguments: [String] = []        // Flags adicionais avançadas
    var createdAt: Date = Date()
    var lastConnectedAt: Date?

    init(
        id: UUID = UUID(),
        name: String,
        serverAddress: String,
        port: Int = 443,
        username: String = "",
        loginType: String? = nil,
        authMethod: AuthMethod = .auto,
        transport: TransportProtocol = .auto,
        ikeVersion: IKEVersion = .auto,
        certificatePath: String? = nil,
        caCertPath: String? = nil,
        ignoreServerCert: Bool = false,
        customConfigPath: String? = nil,
        healthCheckHost: String? = nil,
        healthCheckPort: Int = 443,
        saveCredentialsInKeychain: Bool = true,
        ikePersist: Bool = true,
        autoReconnect: Bool = true,
        extraArguments: [String] = [],
        createdAt: Date = Date(),
        lastConnectedAt: Date? = nil
    ) {
        self.id = id
        self.name = name
        self.serverAddress = serverAddress
        self.port = port
        self.username = username
        self.loginType = loginType
        self.authMethod = authMethod
        self.transport = transport
        self.ikeVersion = ikeVersion
        self.certificatePath = certificatePath
        self.caCertPath = caCertPath
        self.ignoreServerCert = ignoreServerCert
        self.customConfigPath = customConfigPath
        self.healthCheckHost = healthCheckHost
        self.healthCheckPort = healthCheckPort
        self.saveCredentialsInKeychain = saveCredentialsInKeychain
        self.ikePersist = ikePersist
        self.autoReconnect = autoReconnect
        self.extraArguments = extraArguments
        self.createdAt = createdAt
        self.lastConnectedAt = lastConnectedAt
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try container.decode(String.self, forKey: .name)
        serverAddress = try container.decode(String.self, forKey: .serverAddress)
        port = try container.decodeIfPresent(Int.self, forKey: .port) ?? 443
        username = try container.decodeIfPresent(String.self, forKey: .username) ?? ""
        loginType = try container.decodeIfPresent(String.self, forKey: .loginType)
        authMethod = try container.decodeIfPresent(AuthMethod.self, forKey: .authMethod) ?? .auto
        transport = try container.decodeIfPresent(TransportProtocol.self, forKey: .transport) ?? .auto
        ikeVersion = try container.decodeIfPresent(IKEVersion.self, forKey: .ikeVersion) ?? .auto
        certificatePath = try container.decodeIfPresent(String.self, forKey: .certificatePath)
        caCertPath = try container.decodeIfPresent(String.self, forKey: .caCertPath)
        ignoreServerCert = try container.decodeIfPresent(Bool.self, forKey: .ignoreServerCert) ?? false
        customConfigPath = try container.decodeIfPresent(String.self, forKey: .customConfigPath)
        healthCheckHost = try container.decodeIfPresent(String.self, forKey: .healthCheckHost)
        healthCheckPort = try container.decodeIfPresent(Int.self, forKey: .healthCheckPort) ?? 443
        saveCredentialsInKeychain = try container.decodeIfPresent(Bool.self, forKey: .saveCredentialsInKeychain) ?? true
        ikePersist = try container.decodeIfPresent(Bool.self, forKey: .ikePersist) ?? true
        autoReconnect = try container.decodeIfPresent(Bool.self, forKey: .autoReconnect) ?? true
        extraArguments = try container.decodeIfPresent([String].self, forKey: .extraArguments) ?? []
        createdAt = try container.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        lastConnectedAt = try container.decodeIfPresent(Date.self, forKey: .lastConnectedAt)
    }
}
