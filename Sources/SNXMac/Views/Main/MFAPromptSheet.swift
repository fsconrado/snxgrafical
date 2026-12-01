import SwiftUI

struct MFAPromptSheet: View {
    let promptMessage: String
    let onSubmit: (String) -> Void
    let onCancel: () -> Void

    @State private var code: String = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 10) {
                Image(systemName: "lock.shield.fill")
                    .font(.title)
                    .foregroundStyle(.blue)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Autenticação em Duas Etapas (Token / OTP)")
                        .font(.headline)
                    Text(promptMessage)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            TextField("Digite o código do token / OTP", text: $code)
                .textFieldStyle(.roundedBorder)
                .font(.title3.monospaced())
                .onSubmit {
                    submitIfValid()
                }

            HStack {
                Spacer()
                Button("Cancelar", role: .cancel) {
                    onCancel()
                }
                Button("Enviar Código") {
                    submitIfValid()
                }
                .buttonStyle(.borderedProminent)
                .disabled(code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 400)
    }

    private func submitIfValid() {
        let trimmed = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        onSubmit(trimmed)
    }
}
