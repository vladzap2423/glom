import PingVela
import SwiftUI
import UserNotifications

extension Color {
  static let sea = Color(red: 0.03, green: 0.46, blue: 0.43)
  static let paper = Color(
    nsColor: NSColor(name: nil) { appearance in
      appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        ? NSColor(srgbRed: 0.095, green: 0.123, blue: 0.13, alpha: 1)
        : NSColor(srgbRed: 0.993, green: 0.987, blue: 0.966, alpha: 1)
    })
}
@MainActor final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
  weak var hub: Hub?
  var reopen: (() -> Void)?
  private var pendingNotification: String?
  private var pendingMute: String?
  func applicationWillFinishLaunching(_ notification: Notification) {
    if Bundle.main.bundleIdentifier == "io.pingvela.mac" {
      UNUserNotificationCenter.current().delegate = self
    }
  }
  func applicationDidBecomeActive(_ notification: Notification) {
    Task { await hub?.alerts.refreshAuthorization() }
  }
  nonisolated func userNotificationCenter(
    _ center: UNUserNotificationCenter, willPresent notification: UNNotification,
    withCompletionHandler completion: @escaping (UNNotificationPresentationOptions) -> Void
  ) {
    let id = notification.request.identifier
    Task { @MainActor in completion(self.hub?.alerts.presentationOptions(for: id) ?? []) }
  }
  nonisolated func userNotificationCenter(
    _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
    withCompletionHandler completion: @escaping () -> Void
  ) {
    let id = response.notification.request.identifier
    if response.actionIdentifier == "pv.mute" {
      Task { @MainActor in
        self.pendingMute = id
        self.routePendingNotification()
        completion()
      }
      return
    }
    guard response.actionIdentifier == UNNotificationDefaultActionIdentifier else { completion(); return }
    Task { @MainActor in
      self.pendingNotification = id
      self.reopen?()
      NSApp.activate(ignoringOtherApps: true)
      self.routePendingNotification()
      completion()
    }
  }
  func routePendingNotification() {
    guard let hub else { return }
    if let id = pendingMute {
      pendingMute = nil
      if hub.saved.contains(where: { id.hasPrefix(UnifiedChatID.notificationPrefix($0.id)) }) {
        hub.alerts.muteNotification(id)
      }
    }
    guard let id = pendingNotification else { return }
    pendingNotification = nil
    hub.openNotification(id)
  }
  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
    if !flag { reopen?() }
    return true
  }
  func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    guard let hub else { return .terminateNow }
    Task { @MainActor in
      await hub.shutdown()
      sender.reply(toApplicationShouldTerminate: true)
    }
    return .terminateLater
  }
  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    guard let hub, !hub.saved.isEmpty else { return true }
    return !hub.alerts.runningInBackground
  }
  func applicationDidFinishLaunching(_ notification: Notification) {
    NSApp.setActivationPolicy(.regular)
    NSApp.activate(ignoringOtherApps: true)
  }
}
@main struct PingVelaDesktop: App {
  @Environment(\.openWindow) private var openWindow
  @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
  @StateObject private var hub = Hub()
  @AppStorage("theme") var theme = 0
  var body: some Scene {
    Window("PingVela", id: "main") {
      Group {
        if let s = hub.current {
          Connected(s: s)
        } else {
          Welcome(s: Session(Profile(id: UUID(), service: .max, name: ""), fresh: true))
        }
      }.frame(minWidth: 910, minHeight: 625).background(theme == 3 ? Color.black : Color.paper).ignoresSafeArea()
        .sheet(isPresented: $hub.settings) { Preferences().environmentObject(hub) }
        .alert(
          "PingVela",
          isPresented: Binding(get: { hub.problem != nil }, set: { if !$0 { hub.problem = nil } })
        ) {
          Button("OK") {}
        } message: {
          Text(hub.problem ?? "")
        }
        .environmentObject(hub).tint(.sea)
        .preferredColorScheme(theme == 0 ? nil : theme == 1 ? .light : .dark)
        .onAppear {
          if CommandLine.arguments.contains("--pingvela-history-check") { historyCheck(hub); return }
          #if DEBUG
            if let path = ProcessInfo.processInfo.environment["PV_RENDER_DIR"] {
              renderPreview(path, hub: hub)
              return
            }
          #endif
          guard delegate.hub == nil else { return }
          delegate.hub = hub
          delegate.reopen = { [openWindow] in openWindow(id: "main") }
          if Bundle.main.bundleIdentifier == "io.pingvela.mac" { hub.alerts.start() }
          hub.start()
          Task { _ = await AvatarCache.shared.cleanupAtStartup() }
          delegate.routePendingNotification()
          if CommandLine.arguments.contains("--mcp-settings") {
            hub.openSettings(.agents)
          }
          if !hub.saved.isEmpty {
            Task { await hub.alerts.requestIfNeeded() }
          }
        }
    }.windowStyle(.hiddenTitleBar).defaultSize(width: 1050, height: 700)
      .commands {
        CommandGroup(replacing: .appSettings) {
          Button("Настройки…") { hub.openSettings() }.keyboardShortcut(",")
        }
        CommandGroup(replacing: .newItem) {
          Button("Добавить аккаунт") { hub.add(.max) }.keyboardShortcut("n").disabled(hub.settings)
        }
      }
  }
}
struct Connected: View {
  @ObservedObject var s: Session
  @EnvironmentObject var hub: Hub
  var body: some View {
    if s.ready, let api = s.api {
      Workspace(s: s, api: api)
    } else if hub.unified, !s.fresh, let fallback = hub.saved.compactMap({ hub.session(for: $0.id) })
      .first(where: { $0.ready && $0.api != nil }), let api = fallback.api {
      Workspace(s: fallback, api: api)
    } else { Welcome(s: s).id(s.profile.id) }
  }
}
struct Rename: View {
  @EnvironmentObject var hub: Hub
  let p: Profile
  let connection: AccountConnection
  @State private var draft = ""
  @FocusState private var focused: Bool
  @State private var editing = false

  private func save() {
    hub.rename(p.id, draft)
    editing = false
  }

  var body: some View {
    HStack(spacing: 6) {
      if editing {
        TextField("Название аккаунта", text: $draft).textFieldStyle(.roundedBorder)
          .focused($focused).onSubmit(save).onExitCommand { editing = false }
          .onAppear { focused = true }
        Button("Сохранить", action: save)
          .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        Button { editing = false } label: { Image(systemName: "xmark") }
          .buttonStyle(.plain).help("Отменить")
      } else {
        Text(p.displayTitle).fontWeight(.medium).lineLimit(1)
        ConnectionDot(state: connection)
        Button {
          draft = p.displayTitle
          editing = true
        } label: {
          Image(systemName: "pencil").foregroundStyle(.secondary)
        }.buttonStyle(.plain).help("Переименовать аккаунт")
      }
    }
  }
}
struct Welcome: View {
  @EnvironmentObject var hub: Hub
  @ObservedObject var s: Session
  @State var number = ""
  @State var secret = ""
  @Environment(\.colorScheme) var scheme
  var color: Color { scheme == .light ? .sea : .mint }
  @State private var configureTelegram = false
  var service: Service { s.profile.service }
  var digits: String { number.filter { $0.isASCII && $0.isNumber } }
  var good: Bool {
    (7...15).contains(digits.count) && digits.first != "0"
      && (digits.first != "7" || digits.count == 11)
      && number.allSatisfy { "+0123456789 ()-".contains($0) }
  }
  var body: some View {
    GeometryReader { geo in
      let w = min(geo.size.width * 0.45, geo.size.height * 0.84)
      HStack(spacing: 0) {
        Image(
          nsImage: NSImage(named: "Coast") ?? NSImage(contentsOfFile: "Resources/Coast.png")
            ?? NSImage()
        )
        .resizable().scaledToFill().frame(width: w, height: geo.size.height).clipped()
        .overlay(alignment: .bottomLeading) {
          Label("PingVela", systemImage: "sailboat.fill").font(
            .system(size: 34, weight: .bold, design: .rounded)
          )
          .foregroundStyle(.white).padding(36).shadow(radius: 8)
        }
        VStack {
          HStack {
            if let p = hub.saved.first(where: { $0.id != s.profile.id }) {
              Button {
                hub.select(p)
              } label: {
                Label("К чатам", systemImage: "chevron.left")
              }
            }
            Spacer()
            Button {
              hub.openSettings()
            } label: {
              Image(systemName: "gearshape").font(.title3)
            }.help("Настройки")
          }.buttonStyle(.plain).foregroundStyle(.secondary).padding(24)
          Spacer(minLength: 0)
          VStack(alignment: .leading, spacing: 18) {
            if s.busy {
              ProgressView("Подключаемся к \(service.rawValue)…").frame(maxWidth: .infinity)
              back
            } else if let a = s.auth,
              a.error == nil || ["max-password", "max-code"].contains(a.step ?? "") ||
                (service == .tg && ["code", "password", "email", "emailCode"].contains(a.step ?? "")),
              a.step != "phone"
            {
              if service == .tg { TelegramChallengeView(s: s, state: a).id(a.step) } else { challenge(a) }
              back
            } else {
              form
            }
            if let error = s.error {
              Text(error).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            }
          }.frame(maxWidth: s.auth?.step == "max-verify" ? 495 : 364).padding(.horizontal, 28)
          Spacer(minLength: 0)
          Label("Ключи аккаунтов хранятся в Связке ключей Mac", systemImage: "lock.fill")
            .foregroundStyle(.secondary).font(.system(size: 12)).padding(.bottom, 30)
        }.frame(maxWidth: .infinity)
      }
    }.background(Color.paper)
      .onChange(of: s.auth?.step) { secret = "" }
  }
  var back: some View {
    Button {
      secret = ""
      if service != .tg { s.begin("cancel") }
      else if s.fresh || s.auth?.step == "qr" || s.telegram != nil { hub.add(.tg) }
      else { s.chooseTelegramLogin() }
    } label: {
      Label(service == .tg && !s.fresh && (s.auth?.step == "qr" || s.telegram != nil)
        ? "Войти в отдельный профиль" : "Другой способ входа", systemImage: "chevron.left")
        .frame(maxWidth: .infinity)
    }.buttonStyle(.plain).foregroundStyle(color)
  }
  func heading(_ title: String, _ hint: String) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      Text(title).font(.system(size: 30, weight: .bold)).tracking(-0.7)
      Text(hint).font(.system(size: 15)).foregroundStyle(.secondary).fixedSize(
        horizontal: false, vertical: true)
    }
  }
  var form: some View {
    Group {
      heading(
        hub.saved.isEmpty ? "Добро пожаловать" : "Вход в аккаунт",
        s.fresh ? "Выберите мессенджер для входа в PingVela." : s.profile.attribution(phone: s.accountPhone, multiple: true))
      HStack(spacing: 10) {
        ForEach(Service.allCases, id: \.self) { item in
          let selected = item == service
          Button {
            if !selected { hub.add(item) }
          } label: {
            HStack(spacing: 5) {
              Mark(service: item, size: 21)
              Text(item.rawValue).font(.system(size: 13, weight: .semibold))
            }
            .frame(maxWidth: .infinity, minHeight: 54)
            .background(
              selected ? color.opacity(0.08) : Color.primary.opacity(0.018),
              in: .rect(cornerRadius: 13)
            )
            .overlay(
              RoundedRectangle(cornerRadius: 13).stroke(
                selected ? color : .secondary.opacity(0.28), lineWidth: selected ? 1.6 : 1))
          }.buttonStyle(.plain).disabled(!s.fresh && !selected)
        }
      }.padding(.bottom, 5)
      if service == .tg && (!TelegramDesktop.configured || configureTelegram) {
        TelegramSetupView { configureTelegram = false; s.reloadTelegramCredentials() }
      } else {
      VStack(alignment: .leading, spacing: 9) {
        Text("Номер телефона").font(.system(size: 14, weight: .medium))
        HStack(spacing: 12) {
          Image(systemName: "phone").foregroundStyle(.secondary)
          TextField("+7 900 000-00-00", text: $number).textFieldStyle(.plain).font(
            .system(size: 17)
          ).onSubmit { if good { login() } }
        }.padding(.horizontal, 15).frame(height: 49).background(
          .background, in: .rect(cornerRadius: 12)
        ).overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.secondary.opacity(0.3)))
      }
      primary("Продолжить", enabled: good, action: login)
      HStack {
        line
        Text("или").foregroundStyle(.secondary).padding(.horizontal, 6)
        line
      }
      Button {
        start("qr")
      } label: {
        Label("Войти по QR-коду", systemImage: "qrcode").font(.system(size: 15, weight: .medium))
          .frame(maxWidth: .infinity, minHeight: 47)
          .overlay(RoundedRectangle(cornerRadius: 12).stroke(.secondary.opacity(0.32)))
      }.buttonStyle(.plain)
      if service == .tg {
        Button("Настройки API Telegram") { configureTelegram = true }.buttonStyle(.link)
      }
      }
    }
  }
  var line: some View { Rectangle().fill(.secondary.opacity(0.22)).frame(height: 1) }
  func login() { start("phone", phone: "+" + digits) }
  func start(_ method: String, phone: String = "") {
    if hub.current == nil || (service == .wa && !s.fresh) { hub.add(service) }
    hub.current?.begin(method, phone: phone)
  }
  func primary(_ title: String, enabled: Bool, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      HStack {
        Text(title)
        Image(systemName: "arrow.right")
      }.font(.system(size: 15, weight: .semibold))
        .foregroundStyle(.white).frame(maxWidth: .infinity, minHeight: 49).background(
          Color.sea, in: .rect(cornerRadius: 12))
    }.buttonStyle(.plain).disabled(!enabled).opacity(enabled ? 1 : 0.78)
  }
  @ViewBuilder func challenge(_ a: AuthState) -> some View {
    if a.step == "max-verify" {
      if let link = a.verificationUrl, !link.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        heading("Проверка MAX", "Завершите проверку, чтобы получить код.")
        MAXVerification(
          link: link,
          completed: { token in
            if s.auth?.verificationUrl == link { s.submit(.answer, ["captchaToken": token]) }
          }, cancelled: {
            if s.auth?.verificationUrl == link { s.begin("cancel") }
          }
        ).id(link).frame(maxHeight: 385)
      } else {
        heading("Проверка MAX недоступна", "MAX не прислал ссылку для подтверждения. Вернитесь и начните вход заново или выберите QR-код.")
      }
    } else if a.step == "max-password" || a.step == "max-code" {
      let password = a.step == "max-password"
      heading(
        password ? "Пароль MAX" : "Код подтверждения",
        a.note ?? (password ? "Введите пароль аккаунта MAX." : "Введите код, полученный от MAX."))
      if password {
        PasswordEntry(text: $secret) { answer(true) }
      } else {
        SecureField("Код", text: $secret).textFieldStyle(.roundedBorder).controlSize(.large)
          .onSubmit { answer(false) }
      }
      primary("Подтвердить", enabled: !secret.isEmpty) { answer(password) }
    } else if let code = a.pairingCode {
      heading(
        "Связать WhatsApp",
        "На телефоне откройте «Связанные устройства» → «Привязка устройства». Выберите привязку по номеру телефона и введите этот код."
      )
      Text(code).font(.system(size: 34, weight: .bold, design: .monospaced)).tracking(3)
        .textSelection(.enabled).frame(maxWidth: .infinity).padding(.vertical, 24).background(
          color.opacity(0.08), in: .rect(cornerRadius: 16))
    } else if let qr = a.qr,
      let data = Data(base64Encoded: String(qr.split(separator: ",").last ?? "")),
      let image = NSImage(data: data)
    {
      heading(
        "Вход в " + service.rawValue,
        "Откройте раздел «Устройства» на телефоне и отсканируйте QR-код.")
      Image(nsImage: image).interpolation(.none).resizable().scaledToFit().frame(height: 238)
        .padding(10).background(.white, in: .rect(cornerRadius: 15)).frame(maxWidth: .infinity)
    } else {
      ProgressView("Ожидаем подтверждения…").frame(maxWidth: .infinity)
    }
  }
  func answer(_ password: Bool) {
    if !secret.isEmpty {
      s.submit(.answer, [password ? "password" : "code": secret])
      secret = ""
    }
  }
}

struct PasswordEntry: View {
  @Binding var text: String
  let submit: () -> Void
  @State private var visible = false
  @FocusState private var editing: Bool
  @Environment(\.scenePhase) private var phase
  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack(spacing: 10) {
        Image(systemName: "lock").foregroundStyle(.secondary)
        Group {
          if visible {
            TextField("Пароль", text: $text)
              .autocorrectionDisabled()
              .textContentType(.password)
          } else {
            SecureField("Пароль", text: $text).textContentType(.password)
          }
        }
        .textFieldStyle(.plain)
        .font(.system(size: 16))
        .focused($editing)
        .onSubmit(submit)
        Button {
          visible.toggle()
          Task { @MainActor in
            await Task.yield()
            editing = true
          }
        } label: {
          Image(systemName: visible ? "eye.slash" : "eye")
            .font(.system(size: 16)).frame(width: 32, height: 32).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(visible ? "Скрыть пароль" : "Показать пароль")
        .help(visible ? "Скрыть пароль" : "Показать пароль")
      }
      .padding(.leading, 14).padding(.trailing, 8).frame(height: 48)
      .background(.background, in: .rect(cornerRadius: 12))
      .overlay(
        RoundedRectangle(cornerRadius: 12).stroke(
          editing ? Color.sea : Color.secondary.opacity(0.35), lineWidth: 1.4))
      if text.first?.isWhitespace == true || text.last?.isWhitespace == true {
        Text("В начале или конце пароля есть пробел.").font(.callout).foregroundStyle(.orange)
      }
    }
    .onAppear { editing = true }
    .onChange(of: phase) { if phase != .active { visible = false } }
    .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in
      visible = false
    }
    .onDisappear { visible = false }
  }
}
