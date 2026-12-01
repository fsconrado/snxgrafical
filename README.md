# SNXMac — Cliente Gráfico Nativo macOS para Check Point VPN (`snx-rs`)

Aplicativo nativo para macOS (Swift + SwiftUI) projetado para gerenciar conexões VPN Check Point usando o motor **`snx-rs`** (`snxctl`) por baixo dos panos, oferecendo visibilidade inequívoca do status da conexão na barra de menu e gerenciamento seguro de perfis e credenciais.

---

## Principais Recursos

- **Ícone Permanente na Barra de Menu (`MenuBarExtra`):**
  - Cinza: Desconectado
  - Amarelo: Conectando / Reconectando
  - Azul: Aguardando código Token/OTP
  - Verde: Conectado e saudável (com IP e cronômetro)
  - Laranja: Conectado com alerta (túnel ativo, mas health-check interno falhou)
  - Vermelho: Erro na conexão
- **Verificação Real em 3 Camadas (`ConnectionMonitor`):**
  1. Consulta o daemon via `snxctl status`.
  2. Inspeciona diretamente a interface `utunX` no kernel via `getifaddrs`.
  3. Health-check TCP opcional para um host/porta interno da empresa.
- **Perfis Salvos & Keychain:** Salve múltiplos servidores, caminhos de certificados `.p12` ou `.conf` via Finder, e armazene senhas exclusivamente no **macOS Keychain**.
- **Descoberta Automática de Servidor:** Botão **"Detectar Servidor"** consulta o gateway (`snx-rs -m info`) para identificar os métodos de login aceitos, além de abrir automaticamente o prompt de OTP/Token caso o servidor exija 2FA.
- **Modo Simulação (`MockVPNBackend`):** Teste toda a interface sem precisar estar conectado à VPN ou com o `snx-rs` instalado.

---

## 1. Instalando o `snx-rs` no MacBook

O `SNXMac` controla o motor `snx-rs` em segundo plano. Instale-o antes de usar em produção:

### Opção A — Homebrew (Recomendado)
```bash
brew install snx-rs
```

### Opção B — Instalador oficial (`.dmg` / `.pkg`)
Baixe a versão para Apple Silicon (`aarch64-apple-darwin`) ou Intel (`x86_64-apple-darwin`) diretamente nos Releases do projeto `ancwrd1/snx-rs` no GitHub e instale o pacote para habilitar o `LaunchDaemon` e o `snxctl`.

Para confirmar que o `snxctl` está instalado e o serviço respondendo:
```bash
which snxctl
snxctl status
```

---

## 2. Compilando, Testando e Gerando o `.app`

### Executar testes unitários
```bash
swift test
```

### Rodar em Modo Simulação (sem `snx-rs`)
```bash
SNXMAC_MOCK=1 swift run SNXMac
```

### Gerar o aplicativo clicável `SNXMac.app`
```bash
chmod +x Scripts/build_app.sh
./Scripts/build_app.sh
open build/SNXMac.app
```

Para instalar permanentemente na pasta Aplicativos:
```bash
cp -R build/SNXMac.app /Applications/
```

> **Dica:** Para rodar o app apenas como ícone na Menu Bar (sem aparecer no Dock), gere o build com:
> `LS_UI_ELEMENT=true ./Scripts/build_app.sh`
