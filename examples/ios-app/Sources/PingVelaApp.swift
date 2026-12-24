import PingVela
import SwiftUI

let accent = Color(red: 8 / 255, green: 127 / 255, blue: 115 / 255)
let canvas = Color(uiColor: .secondarySystemGroupedBackground)
let backdrop = Color(uiColor: .systemGroupedBackground)

@main
struct PingVelaApp: App {
    var body: some Scene {
        WindowGroup {
            ProfilesView()
                .tint(accent)
        }
    }
}

struct ServiceBadge: View {
    let service: Service

    var body: some View {
        Label(service.rawValue, systemImage: service.symbol)
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .foregroundStyle(accent)
            .background(accent.opacity(0.10), in: Capsule())
    }
}

struct Notice: View {
    let title: String
    let icon: String
    let detail: String

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 28, weight: .medium))
                .foregroundStyle(accent)
            Text(title).font(.headline)
            Text(detail).font(.subheadline).foregroundStyle(.secondary)
        }
        .multilineTextAlignment(.center)
        .padding(24)
        .frame(maxWidth: .infinity)
    }
}

struct ProfilesView: View {
    @Environment(\.scenePhase) private var scenePhase
    @State private var profiles: [Profile] = []
    @State private var selected: Profile?
    @State private var removal: Profile?
    @State private var loaded = false
    @State private var closing = false
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if profiles.isEmpty && loaded {
                        Notice(title: "Подключите мессенджер", icon: "qrcode.viewfinder",
                               detail: "Добавьте профиль MAX или WhatsApp и отсканируйте QR-код на основном устройстве.")
                    }
                    ForEach(profiles) { profile in
                        Button {
                            selected = profile
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 8) {
                                    ServiceBadge(service: profile.service)
                                    Text("Профиль \(profile.number)").font(.headline).foregroundStyle(.primary)
                                }
                                Spacer()
                                Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                            }
                            .padding(.vertical, 7)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(profile.title)
                        .accessibilityIdentifier("profiles.open.\(profile.service.rawValue)")
                        .swipeActions(allowsFullSwipe: false) {
                            Button(role: .destructive) {
                                removal = profile
                            } label: {
                                Label("Удалить", systemImage: "trash")
                            }
                        }
                        .contextMenu {
                            Button(role: .destructive) {
                                removal = profile
                            } label: {
                                Label("Удалить профиль", systemImage: "trash")
                            }
                        }
                    }
                } header: {
                    Text("Профили на этом устройстве")
                }

                Section {
                    Menu {
                        ForEach(Service.allCases) { service in
                            Button { add(service) } label: {
                                Label(service.rawValue, systemImage: service.symbol)
                            }
                            .accessibilityIdentifier("profiles.add.\(service.rawValue)")
                        }
                    } label: {
                        Label("Добавить профиль", systemImage: "plus.circle.fill")
                            .font(.headline)
                            .padding(.vertical, 7)
                    }
                    .accessibilityIdentifier("profiles.add")
                    .disabled(!loaded || closing)
                }

                if let problem {
                    Section {
                        Text(problem).foregroundStyle(.secondary)
                        if !loaded {
                            Button("Повторить", action: load)
                        }
                    }
                }
            }
            .disabled(closing)
            .navigationTitle("PingVela")
        }
        .task { if !loaded { load() } }
        .alert("Удалить профиль с iPhone?", isPresented: Binding(
            get: { removal != nil },
            set: { if !$0 { removal = nil } }
        ), presenting: removal) { profile in
            Button("Удалить профиль", role: .destructive) { remove(profile) }
            Button("Отмена", role: .cancel) {}
        } message: { profile in
            Text("Данные профиля будут удалены с этого iPhone. Чтобы завершить связанную сессию, удалите устройство также в официальном приложении \(profile.service.rawValue).")
        }
        .fullScreenCover(item: $selected) { profile in
            ProfileView(session: ProfileSession(profile: profile)) { session in
                closing = true
                selected = nil
                Task {
                    await session.close()
                    closing = false
                }
            }
        }
        .overlay {
            if scenePhase != .active {
                backdrop.ignoresSafeArea().overlay {
                    Label("PingVela", systemImage: "lock.fill").font(.title2.bold()).foregroundStyle(accent)
                }
                .accessibilityHidden(true)
            }
        }
    }

    private func load() {
        do {
            profiles = try ProfileStorage.load()
            problem = nil
            loaded = true
        } catch {
            problem = "Не удалось загрузить список профилей. Разблокируйте устройство и повторите попытку."
        }
    }

    private func remove(_ profile: Profile) {
        do {
            let folder = try ProfileStorage.directory()
                .appendingPathComponent(profile.id.uuidString.lowercased(), isDirectory: true)
            do {
                try FileManager.default.removeItem(at: folder)
            } catch let error as CocoaError where error.code == .fileNoSuchFile {
                // A profile may have been created without opening the SDK.
            }
            try KeychainMasterKey().delete(profile.id)
            let remaining = profiles.filter { $0.id != profile.id }
            try ProfileStorage.save(remaining)
            profiles = remaining
            problem = nil
        } catch {
            problem = "Не удалось удалить профиль полностью. Повторите удаление."
        }
    }

    private func add(_ service: Service) {
        let number = (profiles.filter { $0.service == service }.map(\.number).max() ?? 0) + 1
        let profile = Profile(id: UUID(), service: service, number: number)
        do {
            let keys = try KeychainMasterKey()
            _ = try keys.loadOrCreate(profile.id)
            do {
                try ProfileStorage.save(profiles + [profile])
            } catch {
                try? keys.delete(profile.id)
                throw error
            }
            profiles.append(profile)
            problem = nil
            selected = profile
        } catch {
            problem = "Не удалось сохранить профиль. Повторите попытку."
        }
    }
}

struct ProfileView: View {
    @Environment(\.scenePhase) private var scenePhase
    @StateObject var session: ProfileSession
    let close: (ProfileSession) -> Void
    @State private var phone = ""
    @State private var code = ""
    @State private var password = ""

    var body: some View {
        NavigationStack {
            Group {
                if session.auth?.step == "ready", let client = session.client {
                    ChatsView(service: session.profile.service, client: client)
                } else {
                    authorization
                }
            }
            .navigationTitle(session.profile.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Профили") {
                        clearFields()
                        close(session)
                    }
                    .accessibilityIdentifier("auth.close")
                }
            }
        }
        .task { session.start() }
        .onChange(of: session.auth?.step) { step in
            if let step, step != "phone" { phone = "" }
        }
        .onChange(of: scenePhase) { phase in
            if phase == .active {
                session.finishHandoff()
            } else {
                session.leavingApp()
                clearFields()
            }
        }
        .onDisappear { session.finishHandoff() }
        .privacySensitive()
        .overlay {
            if scenePhase != .active {
                backdrop.ignoresSafeArea().overlay {
                    Label("PingVela", systemImage: "lock.fill").font(.title2.bold()).foregroundStyle(accent)
                }
            }
        }
    }

    private var authorization: some View {
        ScrollView {
            VStack(spacing: 18) {
                ServiceBadge(service: session.profile.service)
                if session.auth?.step == "max-verify", let link = session.auth?.verificationUrl {
                    Text("Проверка MAX").font(.title2.bold())
                    Text("Пройдите проверку VK ID. После неё MAX сможет отправить код входа.")
                        .font(.subheadline).foregroundStyle(.secondary)
                    MAXVerification(link: link, completed: { session.verified($0, challenge: link) },
                                    cancelled: { session.cancelChallenge() })
                        .id(link)
                        .frame(height: 440)
                        .allowsHitTesting(!session.busy)
                    changeMethod
                } else if session.auth?.step == "max-code" {
                    Text("Введите код MAX").font(.title2.bold())
                    Text("Проверьте чат «Коды подтверждения» в MAX или SMS. Введите полученный код здесь.")
                        .font(.subheadline).foregroundStyle(.secondary)
                    SecureField("Код подтверждения", text: $code)
                        .keyboardType(.numberPad)
                        .textContentType(.oneTimeCode)
                        .textFieldStyle(.roundedBorder)
                        .accessibilityIdentifier("auth.max.code")
                    Button("Подтвердить код") {
                        let submitted = code
                        code = ""
                        session.answer(code: submitted)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(code.isEmpty || session.busy)
                    .accessibilityIdentifier("auth.max.code.submit")
                    changeMethod
                } else if session.auth?.step == "max-password" {
                    Text("Подтвердите вход в MAX").font(.title2.bold())
                    SecureField("Пароль MAX", text: $password)
                        .textContentType(.password)
                        .textFieldStyle(.roundedBorder)
                        .accessibilityIdentifier("auth.max.password")
                    Button("Подтвердить пароль") {
                        let submitted = password
                        password = ""
                        session.answer(password: submitted)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(password.isEmpty || session.busy)
                    .accessibilityIdentifier("auth.max.password.submit")
                    changeMethod
                } else if session.auth?.step == "wa-link", let pairingCode = session.auth?.pairingCode,
                          scenePhase == .active {
                    Text("Код для WhatsApp").font(.title2.bold())
                    Text(pairingCode)
                        .font(.system(.largeTitle, design: .monospaced).weight(.bold))
                        .textSelection(.enabled)
                        .foregroundStyle(accent)
                        .accessibilityIdentifier("auth.whatsapp.pairingCode")
                    Text("В WhatsApp на основном телефоне откройте «Связанные устройства», нажмите «Связать устройство» и выберите вход по номеру телефона. Введите показанный код. Если WhatsApp показывает загрузку, сразу вернитесь в PingVela, чтобы завершить привязку.")
                        .font(.subheadline).foregroundStyle(.secondary)
                    changeMethod
                } else if let qr = session.auth?.qr, let image = qrImage(qr), scenePhase == .active {
                    Text("Вход по QR-коду").font(.title2.bold())
                    Image(uiImage: image)
                        .interpolation(.none)
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: 250)
                        .padding(12)
                        .background(.white, in: RoundedRectangle(cornerRadius: 16))
                        .accessibilityLabel("QR-код для подключения профиля")
                        .accessibilityIdentifier("auth.qr.code")
                    Text("Откройте раздел связанных устройств в \(session.profile.service.rawValue) и отсканируйте код.")
                        .font(.subheadline).foregroundStyle(.secondary)
                    changeMethod
                } else if session.auth?.step == "phone" || (!session.waiting && !session.busy) {
                    phoneForm
                } else {
                    if session.waiting { changeMethod }
                }

                if session.busy || session.waiting {
                    ProgressView("Ожидаем подключения…")
                        .font(.footnote)
                        .accessibilityIdentifier("auth.progress")
                }
                if let error = session.error {
                    Text(error).font(.footnote).foregroundStyle(.red)
                        .accessibilityIdentifier("auth.error")
                }
            }
            .multilineTextAlignment(.center)
            .padding(24)
            .frame(maxWidth: 480)
            .frame(maxWidth: .infinity)
        }
        .background(backdrop)
    }

    private var phoneForm: some View {
        VStack(spacing: 16) {
            Text("Вход по номеру телефона").font(.title2.bold())
            Text("Введите номер аккаунта \(session.profile.service.rawValue) с кодом страны.")
                .font(.subheadline).foregroundStyle(.secondary)
            TextField("+7 900 000-00-00", text: $phone)
                .keyboardType(.phonePad)
                .textFieldStyle(.roundedBorder)
                .accessibilityLabel("Номер телефона")
                .accessibilityIdentifier("auth.phone")
            if !phone.isEmpty && normalizedPhone == nil {
                Text("Введите номер полностью с + и кодом страны. Для +7 укажите ещё 10 цифр.")
                    .font(.footnote).foregroundStyle(.secondary)
                    .accessibilityIdentifier("auth.phone.invalid")
            }
            Button("Продолжить") {
                guard let number = normalizedPhone else { return }
                session.requestPhone(number)
            }
            .buttonStyle(.borderedProminent)
            .disabled(normalizedPhone == nil || session.busy)
            .accessibilityIdentifier("auth.phone.submit")

            Button("Войти по QR-коду") {
                clearFields()
                session.startQR()
            }
            .disabled(session.busy)
            .accessibilityIdentifier("auth.qr.start")
        }
    }

    private var changeMethod: some View {
        Button("Выбрать другой способ входа") {
            clearFields()
            session.cancelChallenge()
        }
        .disabled(session.busy)
        .accessibilityIdentifier("auth.cancel")
    }

    private var normalizedPhone: String? {
        let number = phone.filter { !$0.isWhitespace && !"-().".contains($0) }
        guard number.first == "+", (8...16).contains(number.count),
              !number.hasPrefix("+7") || number.count == 12,
              let firstDigit = number.dropFirst().first, firstDigit != "0",
              number.dropFirst().allSatisfy({ "0123456789".contains($0) }) else { return nil }
        return number
    }

    private func clearFields() {
        phone = ""
        code = ""
        password = ""
    }

    private func qrImage(_ qr: String) -> UIImage? {
        let prefix = "data:image/png;base64,"
        guard qr.hasPrefix(prefix), qr.utf8.count < 2_000_000,
              let data = Data(base64Encoded: String(qr.dropFirst(prefix.count))) else { return nil }
        return UIImage(data: data)
    }
}
