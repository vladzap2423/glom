import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct PairingCodeView: View {
    let code: String
    @State private var copied = false

    private var pasteValue: String {
        code.filter { !$0.isWhitespace && $0 != "-" }
    }

    var body: some View {
        VStack(spacing: 12) {
            Text(code)
                .font(.system(.largeTitle, design: .monospaced).bold())
                .lineLimit(1)
                .minimumScaleFactor(0.55)
                .foregroundStyle(accent)
                .padding(.vertical, 18)
                .frame(maxWidth: .infinity)
                .background(canvas, in: RoundedRectangle(cornerRadius: 16))
                .accessibilityIdentifier("auth.whatsapp.pairingCode")

            Button(action: copyCode) {
                Label(copied ? "Код скопирован" : "Скопировать код",
                      systemImage: copied ? "checkmark" : "doc.on.doc")
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 34)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(pasteValue.isEmpty)
            .accessibilityIdentifier("auth.whatsapp.copy")
            .task(id: copied) {
                guard copied else { return }
                do {
                    try await Task.sleep(for: .seconds(2))
                    copied = false
                } catch {
                    // SwiftUI cancels the feedback timer when the view disappears.
                }
            }
            .onChange(of: code) { _ in copied = false }

            Text("Вставьте или введите код в WhatsApp и вернитесь в PingVela для завершения привязки.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }

    private func copyCode() {
        UIPasteboard.general.setItems(
            [[UTType.utf8PlainText.identifier: pasteValue]],
            options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(60)]
        )
        copied = true
    }
}
