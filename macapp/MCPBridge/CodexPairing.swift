import AppKit
import Foundation
import MCPWire
import Security

/// An optional local credential for the signed Codex desktop client. No secrets in project config.
enum CodexPairing {
  private static let service = "io.pingvela.macos.mcp.codex"
  private static let account = "Codex"

  private static var query: [String: Any] {
    [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: service, kSecAttrAccount as String: account,
    ]
  }

  /// Refuse credential use by callers other than the signed desktop Codex runtime.
  static func trustedParent() -> Bool {
    let pid = getppid()
    var guest: SecCode?
    var requirement: SecRequirement?
    let flags = SecCSFlags(rawValue: 0)
    let rule =
      #"anchor apple generic and identifier "codex" and certificate leaf[subject.OU] = "2DC432GLL2""#
    guard pid > 1,
      SecRequirementCreateWithString(rule as CFString, flags, &requirement) == errSecSuccess,
      let requirement,
      SecCodeCopyGuestWithAttributes(
        nil, [kSecGuestAttributePid as String: pid] as CFDictionary, flags, &guest)
        == errSecSuccess,
      let guest, SecCodeCheckValidity(guest, flags, requirement) == errSecSuccess
    else { return false }
    return getppid() == pid
  }

  static func credential() -> Data? {
    guard trustedParent() else { return nil }
    var q = query
    q[kSecMatchLimit as String] = kSecMatchLimitOne
    q[kSecReturnData as String] = true
    var item: CFTypeRef?
    guard SecItemCopyMatching(q as CFDictionary, &item) == errSecSuccess,
      let data = item as? Data, data.count == 32
    else { return nil }
    return data
  }

  private static func save(_ token: Data) -> Bool {
    var q = query
    q[kSecAttrLabel as String] = "PingVela · Codex MCP"
    q[kSecValueData as String] = token
    let status = SecItemAdd(q as CFDictionary, nil)
    if status == errSecDuplicateItem {
      return SecItemUpdate(query as CFDictionary, [kSecValueData as String: token] as CFDictionary)
        == errSecSuccess
    }
    return status == errSecSuccess
  }

  // Verify a live response with this credential before changing any existing Keychain entry.
  private static func accepts(_ token: Data) -> Bool {
    let ping = Data(
      #"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-11-25","capabilities":{},"clientInfo":{"name":"pingvela-pair","version":"1"}}}"#
        .utf8)
    guard let packet = try? MCPWire.call(ping, token: token, path: MCPWire.endpoint(token: token)),
      let response = try? JSONSerialization.jsonObject(with: packet) as? [String: Any],
      let result = response["result"] as? [String: Any],
      let server = result["serverInfo"] as? [String: Any]
    else { return false }
    return server["name"] as? String == "pingvela-mac"
  }

  @MainActor static func pair() -> Int32 {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let menu = NSMenu()
    let edit = NSMenu(title: "Правка")
    edit.addItem(withTitle: "Вставить", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
    edit.addItem(
      withTitle: "Выбрать всё", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
    let editItem = NSMenuItem()
    editItem.submenu = edit
    menu.addItem(editItem)
    app.mainMenu = menu
    var error: String?
    while true {
      let alert = NSAlert()
      alert.messageText = "Подключить PingVela к Codex"
      alert.informativeText =
        error
        ?? "В PingVela нажмите «Ключ для бота» у клиента Codex. Вставьте ключ сюда с помощью ⌘V. Он сохранится в Связке ключей этого Mac. Режим отправки задаётся в карточке клиента."
      let field = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 344, height: 28))
      field.placeholderString = "Ключ клиента Codex"
      field.isAutomaticTextCompletionEnabled = false
      alert.accessoryView = field
      alert.addButton(withTitle: "Подключить")
      alert.addButton(withTitle: "Отмена")
      alert.window.initialFirstResponder = field
      app.activate(ignoringOtherApps: true)
      guard alert.runModal() == .alertFirstButtonReturn else { return 2 }
      let value = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
      field.stringValue = ""
      guard let token = Data(base64Encoded: value), token.count == 32, accepts(token) else {
        error =
          "Не удалось подтвердить ключ. Включите MCP в PingVela и вставьте действующий ключ клиента Codex."
        continue
      }
      guard save(token) else {
        error =
          "Не удалось сохранить ключ. Проверьте доступ к Связке ключей Mac и повторите попытку."
        continue
      }
      return 0
    }
  }
}
