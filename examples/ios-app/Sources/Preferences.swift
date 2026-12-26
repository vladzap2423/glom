import SwiftUI
import Speech

struct Preferences: View {
    @EnvironmentObject private var inbox: Inbox
    @AppStorage("appearance") private var appearance = 0
    @AppStorage("autoRead") private var autoRead = true
    @AppStorage("autoTranscribe") private var autoTranscribe = false
    @State private var awaiting = false
    @State private var speechProblem: String?
    var body: some View {
        List {
            Section("Аккаунты") {
                ForEach(inbox.sessions) { s in
                    NavigationLink { AccountSettings(session: s) } label: { AccountLabel(session: s) }
                }
                AddMenu { Label("Добавить аккаунт", systemImage: "plus.circle.fill") }
            }.disabled(inbox.removing)
            Section("Оформление") {
                Picker(selection: $appearance) {
                    Text("Системная").tag(0)
                    Text("Светлая").tag(1)
                    Text("Тёмная").tag(2)
                } label: { Label("Тема", systemImage: "circle.lefthalf.filled") }
            }
            Section {
                Toggle("Отмечать прочитанным", isOn: $autoRead)
            } header: { Text("Переписка") }
              footer: { Text("Отметка отправляется, когда вы дошли до последнего сообщения в открытом чате. Просмотр в «Маяке» не меняет статус.") }
            Section {
                Toggle("Голосовые в текст", isOn: Binding(get: { autoTranscribe }, set: enableTranscription))
                    .disabled(awaiting)
                if let speechProblem { Text(speechProblem).font(.footnote).foregroundStyle(.secondary) }
            } footer: { Text("Автоматически распознавать видимые голосовые сообщения на русском языке. Только на устройстве. Нажмите на значок текста у записи, чтобы развернуть расшифровку.") }
            Section {
                Label("Данные на iPhone", systemImage: "lock.shield")
                Text("Ключи аккаунтов находятся в Связке ключей. История каждого профиля хранится отдельно. Синхронизация возобновляется при открытии приложения.")
                    .font(.subheadline).foregroundStyle(.secondary)
            } footer: {
                Text("PingVela  ·  Сборка " + (Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? ""))
            }
        }.navigationTitle("Настройки")
    }

    private func enableTranscription(_ on: Bool) {
        speechProblem = nil
        guard on else { autoTranscribe = false; return }
        guard SFSpeechRecognizer(locale: Locale(identifier: "ru-RU"))?.supportsOnDeviceRecognition == true else {
            speechProblem = "На этом iPhone сейчас нет локального распознавания русской речи."
            return
        }
        awaiting = true
        SFSpeechRecognizer.requestAuthorization { status in
            DispatchQueue.main.async {
                awaiting = false
                autoTranscribe = status == .authorized
                if !autoTranscribe { speechProblem = "Разрешите распознавание речи для PingVela в настройках iOS." }
            }
        }
    }
}

private struct AccountSettings: View {
    @EnvironmentObject private var inbox: Inbox
    @EnvironmentObject private var beacon: BeaconStore
    @ObservedObject var session: ProfileSession
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var confirm = false

    var body: some View {
        Form {
            Section {
                AccountLabel(session: session)
                if let phone = session.phone, !session.online { LabeledContent("Телефон", value: phone) }
                if !session.authorized {
                    Button("Продолжить вход") { inbox.login = session }
                }
            }
            Section {
                TextField("Название аккаунта", text: $name)
                Button("Сохранить") { inbox.rename(session,name); dismiss() }
                    .disabled(name == (session.profile.alias ?? ""))
            } footer: { Text("Название видно только вам. Оставьте поле пустым, чтобы вернуть стандартное имя.") }
            Section {
                Button("Удалить с iPhone", role: .destructive) { confirm = true }
            } footer: { Text("Удаляет локальный профиль, его ключ и загруженную историю. Управлять связанными устройствами можно в \(session.profile.service.rawValue).") }
        }.navigationTitle("Аккаунт").navigationBarTitleDisplayMode(.inline)
            .disabled(inbox.removing)
            .onAppear { name = session.profile.alias ?? "" }
            .confirmationDialog("Удалить «\(session.profile.title)» и его историю с этого iPhone?", isPresented: $confirm, titleVisibility: .visible) {
                Button("Удалить локальные данные", role: .destructive) {
                    dismiss()
                    Task { await inbox.remove(session, beacon: beacon) }
                }
                Button("Отмена", role: .cancel) { }
            }
    }
}
