import SwiftUI

struct CachePreferences: View {
  @State private var policy = CachePolicy.saved
  @State private var sizeBytes: Int64 = 0
  @State private var busy = false
  @State private var status: String?

  private var sizeText: String {
    ByteCountFormatter.string(fromByteCount: sizeBytes, countStyle: .file)
  }

  var body: some View {
    Form {
      Section("Локальный кэш") {
        LabeledContent("Размер кэша", value: sizeText)
        Toggle("Очищать автоматически при запуске", isOn: Binding(
          get: { policy.automaticEnabled },
          set: { policy.automaticEnabled = $0; policy.save() }
        ))
        Stepper(value: Binding(
          get: { policy.maxAgeDays },
          set: { policy.maxAgeDays = $0; policy.save() }
        ), in: 1...365) {
          LabeledContent("Хранить аватары", value: "\(policy.maxAgeDays) дн.")
        }
        Stepper(value: Binding(
          get: { Int(policy.maxSizeBytes / (1024 * 1024)) },
          set: { policy.maxSizeBytes = Int64($0) * 1024 * 1024; policy.save() }
        ), in: 64...1024, step: 64) {
          LabeledContent("Максимальный размер", value: "\(policy.maxSizeBytes / (1024 * 1024)) МБ")
        }
        Button {
          Task { await cleanManually() }
        } label: {
          if busy { ProgressView().controlSize(.small) }
          else { Label("Очистить кэш сейчас", systemImage: "trash") }
        }
        .disabled(busy)
        if let status {
          Text(status).font(.caption).foregroundStyle(.secondary)
        }
        Text("Временные копии вложений MAX и WhatsApp хранятся до 7 дней. После очистки для повторной загрузки потребуется интернет. История, восстановленные профили и данные Telegram сохранятся.")
          .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      }
    }
    .formStyle(.grouped)
    .task { await refreshSize() }
  }

  @MainActor private func refreshSize() async {
    sizeBytes = await AvatarCache.shared.diskSizeBytes()
  }

  @MainActor private func cleanManually() async {
    busy = true
    defer { busy = false }
    let result = await AvatarCache.shared.cleanup(policy: policy)
    sizeBytes = result.bytesAfter
    status = result.filesRemoved == 0
      ? "Сейчас нет доступных для очистки файлов."
      : "Удалено файлов: \(result.filesRemoved), освобождено: \(ByteCountFormatter.string(fromByteCount: result.bytesRemoved, countStyle: .file))."
  }
}
