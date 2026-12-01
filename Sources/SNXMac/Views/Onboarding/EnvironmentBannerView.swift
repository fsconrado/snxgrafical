import SwiftUI
import AppKit

struct EnvironmentBannerView: View {
    @EnvironmentObject private var store: VPNStore
    let status: EnvironmentStatus

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.title2)
                .foregroundStyle(.orange)

            VStack(alignment: .leading, spacing: 4) {
                if status.snxctlPath == nil {
                    Text("Motor VPN (snx-rs / snxctl) não encontrado")
                        .font(.headline)
                    Text("Instale o snx-rs no seu MacBook (ex: `brew install snx-rs` ou via .dmg oficial) ou configure o caminho manualmente em Ajustes (⌘,). Você também pode ativar o Modo Simulação em Ajustes para testar a interface.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else if !status.isDaemonRunning {
                    Text("O serviço de fundo (daemon) do snx-rs não está em execução")
                        .font(.headline)
                    Text("O binário snxctl foi encontrado em \(status.snxctlPath ?? ""), mas o serviço em segundo plano está parado. Execute `sudo brew services start snx-rs` no Terminal.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                HStack(spacing: 8) {
                    Button(status.snxctlPath == nil ? "Copiar comando de instalação" : "Copiar comando para iniciar serviço") {
                        NSPasteboard.general.clearContents()
                        let cmd = status.snxctlPath == nil ? "brew install snx-rs" : "sudo brew services start snx-rs"
                        NSPasteboard.general.setString(cmd, forType: .string)
                    }
                    .font(.caption)

                    Button("Reverificar") {
                        Task { await store.refreshEnvironment() }
                    }
                    .font(.caption)
                }
                .padding(.top, 2)
            }

            Spacer()
        }
        .padding(12)
        .background(Color.orange.opacity(0.10))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(Color.orange.opacity(0.35), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }
}
