import SwiftUI

enum PreferencesSection: String, CaseIterable {
  case general = "Основные"
  case accounts = "Аккаунты"
  case notifications = "Уведомления"
  case voice = "Голосовые"
  case agents = "Агенты"

  var icon: String {
    switch self {
    case .general: "gearshape.fill"
    case .accounts: "person.2.fill"
    case .notifications: "bell.fill"
    case .voice: "waveform"
    case .agents: "point.3.connected.trianglepath.dotted"
    }
  }

  var color: Color {
    switch self {
    case .general: .gray
    case .accounts: .blue
    case .notifications: .red
    case .voice: .purple
    case .agents: .sea
    }
  }
}

struct Preferences: View {
  @EnvironmentObject var hub: Hub
  @AppStorage("theme") var theme = 0
  @AppStorage("autoVoiceText") var autoVoiceText = true
  @AppStorage("language") var language = "ru-RU"
  @State var removing: Profile?
  var body: some View {
    HStack(spacing: 0) {
      VStack(alignment: .leading, spacing: 4) {
        Text("Настройки").font(.title2.bold()).padding(.leading, 9).padding(.bottom, 14)
        ForEach(PreferencesSection.allCases, id: \.self) { item in
          let selected = item == hub.preferencesSection
          Button {
            hub.preferencesSection = item
          } label: {
            HStack(spacing: 9) {
              Image(systemName: item.icon).font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white).frame(width: 26, height: 26)
                .background(item.color.gradient, in: .rect(cornerRadius: 7))
              Text(item.rawValue).fontWeight(selected ? .semibold : .regular)
              Spacer(minLength: 0)
              if item == .agents { ProposalCount(access: hub.agent) }
            }
            .padding(8)
            .background(selected ? Color.sea.opacity(0.14) : Color.clear, in: .rect(cornerRadius: 10))
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .accessibilityAddTraits(selected ? .isSelected : [])
        }
        Spacer()
      }
      .padding(.horizontal, 12).padding(.top, 24).frame(width: 197)
      .background(.thinMaterial)
      Divider()
      VStack(spacing: 0) {
        HStack {
          Text(hub.preferencesSection.rawValue).font(.title2.bold())
          Spacer()
          Button("Готово") { hub.settings = false }.keyboardShortcut(.defaultAction)
        }.padding(20)
        switch hub.preferencesSection {
        case .general:
          Form {
            Section("Оформление") {
              Picker("Тема", selection: $theme) {
                Text("Как в системе").tag(0)
                Text("Светлая").tag(1)
                Text("Тёмная").tag(2)
              }.pickerStyle(.segmented)
            }
            Section("При закрытии окна") {
              BackgroundPreferences(alerts: hub.alerts)
            }
          }.formStyle(.grouped)
        case .notifications:
          NotificationPreferences(alerts: hub.alerts)
        case .agents:
          AgentSettings(access: hub.agent)
        case .voice:
          Form {
            Section("Распознавание речи") {
              Toggle("Расшифровывать автоматически", isOn: $autoVoiceText)
              Picker("Язык голосовых", selection: $language) {
                Text("Русский").tag("ru-RU")
                Text("English").tag("en-US")
              }
              Text("Распознавание выполняется на Mac. Нажмите «А» справа от записи, чтобы увидеть текст.")
                .font(.callout).foregroundStyle(.secondary)
            }
          }.formStyle(.grouped)
        case .accounts:
          accounts
        }
      }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Color(nsColor: .windowBackgroundColor))
    }.frame(width: 795, height: 575)
      .alert(
        "Убрать аккаунт с Mac?",
        isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
        presenting: removing
      ) { p in
        Button("Убрать", role: .destructive) { hub.remove(p) }
        Button("Отмена", role: .cancel) {}
      } message: { p in
        Text(
          "Локальная история и ключ «\(p.tooltip(phone: hub.session(for: p.id)?.accountPhone))» будут удалены. Для отключения устройства откройте настройки \(p.service.rawValue)."
        )
      }
  }

  private var accounts: some View {
    Form {
        Section("Аккаунты на этом Mac") {
          ForEach(hub.saved) { p in
            HStack {
              Mark(profile: p, size: 37)
              let session = hub.session(for: p.id)
              VStack(alignment: .leading, spacing: 3) {
                Rename(p: p, connection: session?.connectionState ?? .checking)
                AccountNumber(number: session?.accountPhone, fallback: "Номер недоступен")
                AccountPalette(profile: p).padding(.leading, -4)
              }.frame(maxWidth: .infinity, alignment: .leading)
              Button("Открыть") {
                hub.settings = false
                hub.select(p)
              }.disabled(!hub.unified && hub.current?.profile.id == p.id)
              Button(role: .destructive) {
                removing = p
              } label: {
                Image(systemName: "trash")
              }.help("Убрать с Mac")
            }
          }
          Button("Добавить аккаунт") {
            hub.settings = false
            hub.add(.max)
          }
        }
      }.formStyle(.grouped)
  }
}

private struct ProposalCount: View {
  @ObservedObject var access: AgentAccess
  var body: some View {
    if !access.proposals.isEmpty {
      Text("\(access.proposals.count)").font(.caption.bold()).foregroundStyle(.white)
        .padding(.horizontal, 6).frame(minHeight: 18).background(Color.orange, in: Capsule())
    }
  }
}

private struct BackgroundPreferences: View {
  @ObservedObject var alerts: MessageAlerts
  var body: some View {
    Group {
          Toggle("Оставаться на связи при закрытом окне", isOn: $alerts.keepRunning)
            .disabled(!alerts.enabled || !(alerts.authorization == .authorized || alerts.authorization == .provisional))
          Text(
            "При закрытии окна сообщения и включённый MCP останутся доступны. Для полного выхода нажмите ⌘Q."
          )
          .font(.caption).foregroundStyle(.secondary)
    }
  }
}
