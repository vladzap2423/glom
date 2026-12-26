import SwiftUI
import UIKit

struct ProfileView: View {
    @Environment(\.scenePhase) private var scenePhase
    @ObservedObject var session: ProfileSession
    let close: (ProfileSession) -> Void

    @State private var phone = ""
    @State private var code = ""
    @State private var password = ""
    @State private var showPassword = false
    @State private var closing = false
    @State private var confirmResend = false
    @FocusState private var editingCode: Bool
    @FocusState private var editingPassword: Bool

    private var service: Service { session.profile.service }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    if session.auth?.step != "max-verify" {
                        ServiceMark(service: service, size: 64)
                            .accessibilityHidden(true)
                    }
                    #if DEBUG && targetEnvironment(simulator)
                    if ProcessInfo.processInfo.arguments.contains("--login-fixtures") {
                        Text("Проверка без сети").font(.caption).accessibilityIdentifier("auth.fixture")
                    }
                    #endif
                    authorization
                    if session.busy || session.waiting {
                        ProgressView(session.waiting ? "Ожидаем подтверждения…" : "Подключаемся…")
                            .font(.footnote)
                            .accessibilityIdentifier("auth.progress")
                    }
                    if let error = session.error {
                        Text(error).font(.footnote).foregroundStyle(.red)
                            .accessibilityIdentifier("auth.error")
                    }
                }
                .multilineTextAlignment(.center)
                .padding(.horizontal, 20)
                .padding(.vertical, 16)
                .frame(maxWidth: 480)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(backdrop)
            .navigationTitle(session.profile.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Закрыть", action: dismissSheet)
                        .accessibilityIdentifier("auth.close")
                }
            }
        }
        .onAppear {
            if session.auth?.step == "ready" && !session.interactiveLogin {
                dismissSheet()
            } else {
                session.start()
                if scenePhase == .active { session.finishHandoff() }
            }
        }
        .onChange(of: session.auth?.step) { step in
            if step != "phone" { clearFields() }
            if step == "ready" && !session.interactiveLogin { dismissSheet() }
        }
        .onChange(of: scenePhase) { phase in
            if phase == .active {
                session.finishHandoff()
            } else {
                // The privacy overlay covers the app switcher. Do not erase
                // the OTP or phone when the user goes to read a message.
                showPassword = false
                session.leavingApp()
            }
        }
        .interactiveDismissDisabled(session.inProgress || session.interactiveLogin && session.authorized)
        .onDisappear {
            if scenePhase == .active { clearFields(); session.finishHandoff() }
        }
        .privacySensitive()
        .overlay {
            if scenePhase != .active {
                backdrop.ignoresSafeArea().overlay {
                    Label("PingVela", systemImage: "lock.fill").font(.title2.bold()).foregroundStyle(accent)
                }
            }
        }
    }

    @ViewBuilder private var authorization: some View {
        if session.auth?.step == "ready" {
            Image(systemName: "checkmark.circle.fill").font(.largeTitle).foregroundStyle(accent)
            heading("\(service.rawValue) подключён", "Аккаунт добавлен. История чатов синхронизируется.")
            primary("Перейти к чатам", enabled: true, id: "auth.done", action: dismissSheet)
        } else if session.auth?.step == "max-verify" {
            if let link = session.auth?.verificationUrl, !link.isEmpty {
                Text("Проверка MAX").font(.title2.bold())
                #if DEBUG && targetEnvironment(simulator)
                if link == "fixture://max-login", ProcessInfo.processInfo.arguments.contains("--login-fixtures") {
                    Button("Подтвердить в тесте") { session.verified("local-fixture", challenge: link) }
                        .accessibilityIdentifier("auth.fixture.verify")
                } else {
                    verification(link)
                }
                #else
                verification(link)
                #endif
            } else {
                Notice(title: "Проверка MAX недоступна", icon: "exclamationmark.triangle",
                       detail: "MAX не прислал ссылку. Введите номер заново или войдите по QR-коду.")
            }
            changeMethod
        } else if session.auth?.step == "max-code" {
            heading("Код подтверждения", session.numberSuffix.map { "Вход для номера •••• \($0)" } ?? "Вход в MAX")
            VStack(alignment: .leading, spacing: 10) {
                Text("Уже вошли в MAX на другом устройстве? Проверьте чат «Коды подтверждения».")
                Link(destination: URL(string: "https://max.ru/verificationcodes_bot")!) {
                    Label("Открыть чат в MAX", systemImage: "arrow.up.right.square")
                        .font(.body.weight(.semibold)).frame(minHeight: 40)
                }.accessibilityIdentifier("auth.max.openCodes")
                Text("Если входа на других устройствах нет, проверьте SMS. При звонке от MAX введите последние 6 цифр номера.")
                    .foregroundStyle(.secondary)
            }
            .font(.subheadline).multilineTextAlignment(.leading)
            .padding(16).background(canvas, in: RoundedRectangle(cornerRadius: 16))

            if session.auth?.resent == true, session.error == nil {
                Label("MAX принял повторный запрос", systemImage: "checkmark.circle")
                    .font(.subheadline).foregroundStyle(accent).accessibilityIdentifier("auth.max.resent")
            }
            let length = session.auth?.codeLength ?? 6
            SecureField("Код подтверждения (\(length) цифр)", text: $code)
                .keyboardType(.numberPad)
                .focused($editingCode)
                .textContentType(.oneTimeCode)
                .accessibilityIdentifier("auth.max.code")
                .loginField()
                .disabled(session.busy)
            primary("Подтвердить код", enabled: validCode != nil, id: "auth.max.code.submit") {
                guard let submitted = validCode else { return }
                editingCode = false
                code = ""
                session.answer(code: submitted)
            }
            if let remaining = session.auth?.requestCountLeft {
                Text(remaining > 0 ? "Доступно повторных запросов: \(remaining)" :
                     "Повторные запросы закончились. Если код придёт, его можно ввести здесь.")
                    .font(.footnote).foregroundStyle(.secondary)
                    .accessibilityIdentifier("auth.max.remaining")
            }
            if let retryAt = session.retryAt {
                TimelineView(.periodic(from: .now, by: 1)) { tick in
                    let seconds = max(0, Int(ceil(retryAt.timeIntervalSince(tick.date))))
                    Button(seconds == 0 ? "Запросить новый код" : "Повторный запрос через \(seconds) с") {
                        confirmResend = true
                    }
                    .monospacedDigit().frame(minHeight: 44)
                    .disabled(seconds > 0 || session.busy)
                    .accessibilityIdentifier("auth.max.resend")
                }
                .confirmationDialog("Запросить другой код у MAX? Если придут два кода, используйте последний.", isPresented: $confirmResend, titleVisibility: .visible) {
                    Button("Запросить код заново") {
                        clearFields()
                        session.requestAnotherCode()
                    }.accessibilityIdentifier("auth.max.retry.confirm")
                    Button("Отмена", role: .cancel) { }
                }
            }
            changeMethod
        } else if session.auth?.step == "max-password" {
            heading("Пароль MAX", "Введите пароль аккаунта, чтобы завершить вход.")
            passwordField
            primary("Подтвердить пароль", enabled: !password.isEmpty, id: "auth.max.password.submit",
                    action: submitPassword)
            changeMethod
        } else if session.auth?.step == "wa-link", let pairingCode = session.auth?.pairingCode {
            heading("Код для WhatsApp", "В WhatsApp откройте «Связанные устройства» → «Привязка устройства». Выберите привязку по номеру телефона.")
            PairingCodeView(code: pairingCode)
            changeMethod
        } else if let qr = session.auth?.qr, let image = qrImage(qr) {
            Text("Вход по QR-коду").font(.title2.bold())
            Image(uiImage: image)
                .interpolation(.none)
                .resizable()
                .scaledToFit()
                .frame(maxWidth: 238)
                .padding(12)
                .background(.white, in: RoundedRectangle(cornerRadius: 16))
                .accessibilityLabel("QR-код для подключения профиля")
                .accessibilityIdentifier("auth.qr.code")
            changeMethod
            Text(service == .max
                 ? "В MAX откройте «Устройства» и отсканируйте этот код другим телефоном."
                 : "В WhatsApp на основном телефоне откройте «Связанные устройства» и выберите «Привязка устройства». Отсканируйте этот код.")
                .font(.subheadline).foregroundStyle(.secondary)
        } else if session.auth?.step == "phone" || (!session.waiting && !session.busy && session.auth?.step != "ready") {
            phoneForm
        } else if session.waiting {
            changeMethod
        }
    }

    private func verification(_ link: String) -> some View {
        MAXVerification(link: link, completed: { session.verified($0, challenge: link) },
                        cancelled: {
                            if session.auth?.verificationUrl == link { session.cancelChallenge() }
                        })
            .id(link)
            .frame(height: 410)
            .disabled(session.busy)
    }

    private var passwordField: some View {
        HStack {
            Group {
                if showPassword {
                    TextField("Пароль MAX", text: $password)
                } else {
                    SecureField("Пароль MAX", text: $password)
                }
            }
            .focused($editingPassword)
            .autocorrectionDisabled()
            .textInputAutocapitalization(.never)
            .textContentType(.password)
            .submitLabel(.go)
            .onSubmit(submitPassword)
            .accessibilityIdentifier("auth.max.password")
            Button {
                showPassword.toggle()
                DispatchQueue.main.async { editingPassword = true }
            } label: {
                Image(systemName: showPassword ? "eye.slash" : "eye")
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel(showPassword ? "Скрыть пароль" : "Показать пароль")
            .accessibilityIdentifier("auth.max.password.toggle")
        }
        .loginField()
        .disabled(session.busy)
    }

    private func submitPassword() {
        guard !session.busy, !password.isEmpty else { return }
        let submitted = password
        clearFields()
        session.answer(password: submitted)
    }

    private var phoneForm: some View {
        VStack(spacing: 14) {
            heading("Вход в \(service.rawValue)", "Введите номер телефона с кодом страны.")
            if session.interruptedLogin {
                Text("Приложение перезапустилось. Чтобы продолжить, начните вход ещё раз. Старый код не сохранён.")
                    .font(.subheadline).foregroundStyle(.secondary)
                    .accessibilityIdentifier("auth.interrupted")
            }
            TextField("+7 900 000-00-00", text: $phone)
                .keyboardType(.phonePad)
                .textContentType(.telephoneNumber)
                .accessibilityLabel("Номер телефона")
                .accessibilityIdentifier("auth.phone")
                .loginField()
                .disabled(session.busy)
            if !phone.isEmpty && normalizedPhone == nil {
                Text("Начните с + и кода страны. После +7 укажите 10 цифр.")
                    .font(.footnote).foregroundStyle(.secondary)
                    .accessibilityIdentifier("auth.phone.invalid")
            }
            primary("Продолжить", enabled: normalizedPhone != nil, id: "auth.phone.submit") {
                guard let number = normalizedPhone else { return }
                session.requestPhone(number)
            }
            if session.auth?.canQr != false {
                Button {
                    clearFields()
                    session.startQR()
                } label: {
                    Label("Войти по QR-коду", systemImage: "qrcode.viewfinder")
                        .frame(minHeight: 44)
                }
                .disabled(session.busy)
                .accessibilityIdentifier("auth.qr.start")
            }
        }
    }

    private func heading(_ title: String, _ detail: String) -> some View {
        VStack(spacing: 8) {
            Text(title).font(.title2.bold())
            Text(detail).font(.subheadline).foregroundStyle(.secondary)
        }
    }

    private func primary(_ title: String, enabled: Bool, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.headline).frame(maxWidth: .infinity, minHeight: 34)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
        .disabled(!enabled || session.busy)
        .accessibilityIdentifier(id)
    }

    private var changeMethod: some View {
        Button("Выбрать другой способ входа") {
            clearFields()
            session.cancelChallenge()
        }
        .frame(minHeight: 44)
        .disabled(session.busy)
        .accessibilityIdentifier("auth.cancel")
    }

    private func dismissSheet() {
        guard !closing else { return }
        closing = true
        clearFields()
        close(session)
    }

    private var validCode: String? {
        let digits = code.filter { !$0.isWhitespace && $0 != "-" }
        guard digits.count == (session.auth?.codeLength ?? 6), digits.allSatisfy({ "0123456789".contains($0) }) else { return nil }
        return digits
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
        showPassword = false
        editingPassword = false
        editingCode = false
    }

    private func qrImage(_ qr: String) -> UIImage? {
        let prefix = "data:image/png;base64,"
        guard qr.hasPrefix(prefix), qr.utf8.count < 2_000_000,
              let data = Data(base64Encoded: String(qr.dropFirst(prefix.count))) else { return nil }
        return UIImage(data: data)
    }
}

private extension View {
    func loginField() -> some View {
        self.multilineTextAlignment(.leading)
            .padding(.horizontal, 16)
            .frame(minHeight: 54)
            .background(canvas, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}
