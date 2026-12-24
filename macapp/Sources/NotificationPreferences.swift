import SwiftUI
import UserNotifications

struct NotificationPreferences: View {
  @ObservedObject var alerts: MessageAlerts
  @EnvironmentObject private var hub: Hub
  @Environment(\.scenePhase) private var scenePhase

  private var enabledBinding: Binding<Bool> {
    Binding(
      get: { alerts.enabled && hasPermission },
      set: { value in
        Task { await alerts.setEnabled(value) }
      })
  }

  private var hasPermission: Bool {
    switch alerts.authorization {
    case .authorized, .provisional: true
    default: false
    }
  }

  var body: some View {
    Form {
        Section {
          Toggle("Показывать уведомления", isOn: enabledBinding)
            .disabled(alerts.authorization == .denied)
          if alerts.authorization == .denied {
            VStack(alignment: .leading, spacing: 8) {
              Text("macOS запретила уведомления для PingVela.")
                .font(.caption).foregroundStyle(.secondary)
              Button("Открыть настройки системы") { alerts.openSystemSettings() }
            }
          } else if alerts.authorization == .notDetermined {
            Text("Разрешение macOS будет запрошено при включении уведомлений.")
              .font(.caption).foregroundStyle(.secondary)
          }
        } header: {
          Text("Разрешение")
        }

        Section("Содержание") {
          Toggle("Звук", isOn: $alerts.sound).disabled(!alerts.enabled || !hasPermission)
          Toggle("Показывать имя и текст сообщения", isOn: $alerts.previews)
            .disabled(!alerts.enabled || !hasPermission)
          Toggle("Счётчик непрочитанных в Dock", isOn: $alerts.badge)
            .disabled(!alerts.enabled || !hasPermission)
        }

        Section("Аккаунты") {
          if hub.saved.isEmpty {
            Text("Нет добавленных аккаунтов.").foregroundStyle(.secondary)
          } else {
            ForEach(hub.saved) { profile in
              Toggle(
                isOn: Binding(
                  get: { !alerts.isMuted(profile: profile.id) },
                  set: { enabled in
                    if enabled == alerts.isMuted(profile: profile.id) {
                      alerts.toggleMute(profile: profile.id)
                    }
                  }
                )
              ) {
                HStack(spacing: 10) {
                  Mark(profile: profile, size: 26)
                  Text(
                    profile.attribution(
                      phone: hub.session(for: profile.id)?.accountPhone, multiple: true))
                }
              }
              .disabled(!alerts.enabled || !hasPermission)
            }
          }
        }

        Section {
          Button {
            Task { await alerts.testNotification() }
          } label: {
            Label("Отправить пробное уведомление", systemImage: "paperplane")
          }
          .disabled(!alerts.enabled || !hasPermission)
          if let problem = alerts.problem {
            Text(problem).font(.caption).foregroundStyle(.red)
          } else if alerts.testAccepted && alerts.enabled && hasPermission {
            Label("macOS приняла пробное уведомление.", systemImage: "checkmark.circle")
              .font(.caption).foregroundStyle(.secondary)
            Text(
              "Если баннер или звук не появились, проверьте режим фокусирования, громкость и настройки уведомлений macOS."
            )
            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Button("Открыть настройки системы") { alerts.openSystemSettings() }
          }
        }
      }
      .formStyle(.grouped)
    .onAppear { Task { await alerts.refreshAuthorization() } }
    .onChange(of: scenePhase) { _, phase in
      if phase == .active { Task { await alerts.refreshAuthorization() } }
    }
  }
}

/// Per-conversation notification control for a chat header.
struct ChatMuteButton: View {
  @ObservedObject var alerts: MessageAlerts
  let id: UnifiedChatID

  private var muted: Bool { alerts.isMuted(id) || alerts.isMuted(profile: id.profile) }
  private var hint: String {
    if alerts.isMuted(profile: id.profile) {
      return "Уведомления отключены для аккаунта в настройках"
    }
    return muted ? "Включить уведомления для чата" : "Выключить уведомления для чата"
  }

  var body: some View {
    Button {
      alerts.toggleMute(id)
    } label: {
      Image(systemName: muted ? "bell.slash" : "bell")
        .frame(width: 28, height: 28)
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .disabled(alerts.isMuted(profile: id.profile))
    .help(hint)
    .accessibilityLabel(hint)
    .accessibilityAddTraits(.isButton)
  }
}
