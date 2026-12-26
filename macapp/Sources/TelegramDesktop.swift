import CoreImage.CIFilterBuiltins
import ImageIO
import PingVela
import PingVelaDirect
import PingVelaTelegram
import Security
import SwiftUI

enum TelegramDesktop {
  struct Credentials: Codable {
    let id: Int
    let hash: String

    init?(id: String, hash: String) {
      let hash = hash.trimmingCharacters(in: .whitespacesAndNewlines)
      guard let id = Int32(id.trimmingCharacters(in: .whitespacesAndNewlines)), id > 0,
        hash.utf8.count == 32, hash.allSatisfy({ $0.isASCII && $0.isHexDigit })
      else { return nil }
      self.id = Int(id)
      self.hash = hash
    }
  }

  static var supported: Bool {
    #if arch(arm64)
      if #available(macOS 27, *) { return true }
    #endif
    return false
  }

  private static var query: [String: Any] {
    [kSecClass as String: kSecClassGenericPassword,
     kSecAttrService as String: "io.pingvela.mac.telegram.app.v1",
     kSecAttrAccount as String: "application"]
  }

  static var configured: Bool {
    supported && SecItemCopyMatching(query as CFDictionary, nil) == errSecSuccess
  }

  static func save(_ credentials: Credentials) throws {
    let changes: [String: Any] = [
      kSecValueData as String: try JSONEncoder().encode(credentials),
      kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
    ]
    var status = SecItemAdd(query.merging(changes) { _, new in new } as CFDictionary, nil)
    if status == errSecDuplicateItem {
      status = SecItemUpdate(query as CFDictionary, changes as CFDictionary)
    }
    guard status == errSecSuccess else { throw PingVelaError("TELEGRAM_KEYCHAIN") }
  }

  enum Connection {
    case direct(GoBridgeTransport)
    case legacy(TelegramTransport)
  }

  // Never start a second TDLib session when a legacy database is inaccessible.
  static func usesLegacyDatabase(_ profile: URL) throws -> Bool {
    let db = profile.appendingPathComponent("telegram/db")
    do {
      let info = try db.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
      guard info.isDirectory == true, info.isSymbolicLink != true else {
        throw PingVelaError("TELEGRAM_STORAGE")
      }
      return true
    } catch let error as NSError where error.domain == NSCocoaErrorDomain &&
      error.code == NSFileReadNoSuchFileError {
      return false
    }
  }

  static func open(profileID: UUID, root: URL, key: Data) throws -> Connection {
    guard supported, let frameworks = Bundle.main.privateFrameworksURL else {
      throw PingVelaError("TELEGRAM_PLATFORM")
    }
    var request = query
    request[kSecReturnData as String] = true
    var result: CFTypeRef?
    guard SecItemCopyMatching(request as CFDictionary, &result) == errSecSuccess,
      let data = result as? Data,
      let credentials = try? JSONDecoder().decode(Credentials.self, from: data)
    else { throw PingVelaError("TELEGRAM_KEYCHAIN") }
    let profile = root.appendingPathComponent(profileID.uuidString.lowercased())
    let library = frameworks.appendingPathComponent("libtdjson.dylib")
    if try !usesLegacyDatabase(profile) {
      guard let id = Int32(exactly: credentials.id) else { throw PingVelaError("TELEGRAM_API_INVALID") }
      return .direct(try .openTelegram(directory: root, slot: profileID, key: key,
        library: library, apiID: id, apiHash: credentials.hash))
    }
    let db = profile.appendingPathComponent("telegram/db")
    let files = profile.appendingPathComponent("telegram/files")
    for url in [db, files] {
      try FileManager.default.createDirectory(
        at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    }
    let config = try TelegramConfiguration(
      account: profileID, apiID: credentials.id, apiHash: credentials.hash,
      databaseEncryptionKey: key, databaseDirectory: db.path, filesDirectory: files.path)
    let client = try NativeTDJSONClient(libraryPath: library.path)
    return .legacy(TelegramTransport(client: client, configuration: config))
  }

  static func loginError(_ reason: String?) -> String {
    switch reason {
    case "TELEGRAM_API_INVALID", "API_ID_INVALID", "API_ID_PUBLISHED_FLOOD":
      return "Проверьте API ID и API Hash приложения."
    case "TELEGRAM_CODE_INVALID", "PHONE_CODE_INVALID", "EMAIL_CODE_INVALID":
      return "Проверьте код подтверждения."
    case "PHONE_CODE_EXPIRED": return "Срок действия кода истёк. Начните вход заново."
    case "TELEGRAM_PASSWORD_INVALID", "PASSWORD_HASH_INVALID": return "Проверьте пароль Telegram."
    case "EMAIL_INVALID": return "Проверьте адрес электронной почты."
    case "TELEGRAM_LIMIT", "RATE_LIMITED": return "Telegram временно ограничил попытки входа."
    case "TELEGRAM_AUTH_UNSUPPORTED": return "Этот способ подтверждения пока не поддерживается."
    case "TELEGRAM_PHONE_INVALID", "PHONE_NUMBER_INVALID": return "Проверьте номер с кодом страны."
    case "PHONE_NUMBER_BANNED": return "Telegram заблокировал этот номер."
    case "TELEGRAM_KEYCHAIN", "KEY_MISSING": return "Проверьте доступ к Связке ключей."
    case "TDLIB_UNAVAILABLE", "TELEGRAM_PLATFORM": return "Библиотека Telegram недоступна на этом Mac."
    case "TELEGRAM_STORAGE", "STORAGE_ERROR": return "Не удалось открыть хранилище Telegram."
    case "BUSY": return "Профиль Telegram уже открыт. Повторите попытку позже."
    case "TELEGRAM_SERVER_ERROR": return "Telegram временно недоступен. Повторите вход позже."
    case "TRANSFER_BUSY": return "Дождитесь завершения передачи файла и повторите вход."
    case "NOT_AUTHORIZED": return "Сессия Telegram завершена. Войдите заново."
    case "OFFLINE": return "Нет связи с Telegram. Проверьте подключение к сети."
    default: return "Не удалось подключить Telegram. Проверьте настройки подключения."
    }
  }
}

struct TelegramSetupView: View {
  let onSaved: () -> Void
  @State private var id = ""
  @State private var hash = ""
  @State private var failed = false
  private var credentials: TelegramDesktop.Credentials? {
    TelegramDesktop.Credentials(id: id, hash: hash)
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      Text("Подключение Telegram").font(.title2.bold())
      if TelegramDesktop.supported {
        Text("Зарегистрируйте приложение в Telegram и введите его реквизиты. Они сохранятся в Связке ключей Mac для всех профилей Telegram.")
          .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        Link("Получить API ID и API hash ↗", destination: URL(string: "https://my.telegram.org/apps")!)
        TextField("API ID", text: $id)
        SecureField("API hash · 32 символа", text: $hash).onSubmit(save)
        if failed { Text("Не удалось сохранить данные в Связке ключей.").foregroundStyle(.red) }
        TelegramButton(title: "Сохранить", enabled: credentials != nil, action: save)
      } else {
        Text("Для Telegram в этой сборке нужен Mac с процессором Apple и macOS 27 или новее.")
          .fixedSize(horizontal: false, vertical: true)
      }
    }.controlSize(.large).textFieldStyle(.roundedBorder)
  }
  private func save() {
    guard let credentials else { return }
    do {
      try TelegramDesktop.save(credentials)
      hash = ""
      onSaved()
    } catch { failed = true }
  }
}

private struct TelegramButton: View {
  let title: String
  let enabled: Bool
  let action: () -> Void
  var body: some View {
    Button(action: action) {
      Text(title).font(.system(size: 16, weight: .semibold))
        .frame(maxWidth: .infinity, minHeight: 48)
        .foregroundStyle(.white).background(Color.sea, in: .rect(cornerRadius: 13))
    }.buttonStyle(.plain).disabled(!enabled).opacity(enabled ? 1 : 0.45)
  }
}

struct TelegramChallengeView: View {
  @ObservedObject var s: Session
  let state: AuthState
  @State private var value = ""
  private var field: String {
    switch state.step {
    case "password": return "password"
    case "email": return "email"
    default: return "code"
    }
  }
  private var input: String {
    field == "password" ? value : value.trimmingCharacters(in: .whitespacesAndNewlines)
  }
  private func answer() {
    guard !input.isEmpty, !s.busy else { return }
    s.submit(.answer, [field: input])
    value = ""
  }
  static func qrImage(_ link: String?) -> NSImage? {
    guard let link, link.utf8.count <= 128 * 1024 else { return nil }
    let prefix = "data:image/png;base64,"
    if link.hasPrefix(prefix) {
      guard let data = Data(base64Encoded: String(link.dropFirst(prefix.count))),
        data.starts(with: [137, 80, 78, 71, 13, 10, 26, 10]),
        let source = CGImageSourceCreateWithData(data as CFData, nil),
        let metadata = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
        let width = metadata[kCGImagePropertyPixelWidth] as? Int,
        let height = metadata[kCGImagePropertyPixelHeight] as? Int,
        width == height, (1...1024).contains(width),
        let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
      else { return nil }
      return NSImage(cgImage: image, size: .zero)
    }
    guard link.hasPrefix("tg://login?token="), (18...2048).contains(link.utf8.count) else { return nil }
    let generator = CIFilter.qrCodeGenerator()
    generator.message = Data(link.utf8)
    guard let output = generator.outputImage else { return nil }
    let scaled = output.transformed(by: .init(scaleX: 6, y: 6))
    guard let image = CIContext().createCGImage(scaled, from: scaled.extent) else { return nil }
    return NSImage(cgImage: image, size: .zero)
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      Text("Вход в Telegram").font(.title.bold())
      switch state.step {
      case "qr":
        Text("На телефоне откройте Telegram → Настройки → Устройства → Подключить устройство и отсканируйте код.")
          .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        if let image = Self.qrImage(state.qr) {
          Image(nsImage: image).interpolation(.none).resizable().scaledToFit().frame(height: 224)
            .padding(24).background(.white, in: .rect(cornerRadius: 15)).frame(maxWidth: .infinity)
        } else { ProgressView("Обновляем QR-код…") }
      case "code", "password", "email", "emailCode":
        switch state.step {
        case "password":
          Text("Введите облачный пароль Telegram.").foregroundStyle(.secondary)
          PasswordEntry(text: $value, submit: answer)
        case "email":
          Text("Введите адрес почты для входа в Telegram.").foregroundStyle(.secondary)
          TextField("Электронная почта", text: $value).autocorrectionDisabled().onSubmit(answer)
        default:
          Text(state.step == "emailCode" ? "Введите код из письма Telegram." : "Введите код подтверждения от Telegram.")
            .foregroundStyle(.secondary)
          SecureField("Код", text: $value).textContentType(.oneTimeCode).onSubmit(answer)
        }
        TelegramButton(title: "Подтвердить", enabled: !input.isEmpty && !s.busy, action: answer)
      default:
        ProgressView("Ожидаем подтверждения Telegram…")
      }
    }.controlSize(.large).textFieldStyle(.roundedBorder)
      .onChange(of: state.step) { _, _ in value = "" }
  }
}
