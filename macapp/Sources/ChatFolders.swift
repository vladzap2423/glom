import PingVela
import SwiftUI

struct ChatFolder: Codable, Equatable, Identifiable {
  var id = UUID()
  let profile: UUID
  var name = ""
  var symbol = "folder"
  var tint = AccountTint.ocean
  var transparent = false
  // Use the same opaque profile-scoped identifiers as notifications and pins.
  var members: Set<String> = []
  func contains(_ id: UnifiedChatID) -> Bool {
    profile == id.profile && members.contains(id.notificationID)
  }
}

struct FolderStore {
  private let defaults: UserDefaults
  private let storageKey = "chats.folders.v1"
  private(set) var entries: [ChatFolder]
  init(defaults: UserDefaults = .standard) {
    self.defaults = defaults
    entries = defaults.data(forKey: storageKey).flatMap {
      try? JSONDecoder().decode([ChatFolder].self, from: $0)
    } ?? []
  }

  func folders(for profile: UUID) -> [ChatFolder] { entries.filter { $0.profile == profile } }
  mutating func save(_ input: ChatFolder) {
    var folder = input
    folder.name = String(input.name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(48))
    guard !folder.name.isEmpty else { return }
    let prefix = UnifiedChatID.notificationPrefix(folder.profile)
    folder.members = folder.members.filter { $0.hasPrefix(prefix) }
    if let i = entries.firstIndex(where: { $0.id == folder.id }) {
      guard entries[i].profile == folder.profile else { return }
      entries[i] = folder
    } else { entries.append(folder) }
    persist()
  }

  mutating func toggle(_ id: UnifiedChatID, in folder: UUID) {
    guard let i = entries.firstIndex(where: { $0.profile == id.profile && $0.id == folder }) else { return }
    let route = id.notificationID
    if !entries[i].members.insert(route).inserted { entries[i].members.remove(route) }
    persist()
  }
  mutating func delete(_ folder: UUID) {
    entries.removeAll { $0.id == folder }
    persist()
  }
  mutating func forget(_ profile: UUID) {
    entries.removeAll { $0.profile == profile }
    persist()
  }
  mutating func forget(_ id: UnifiedChatID) {
    for i in entries.indices where entries[i].profile == id.profile {
      entries[i].members.remove(id.notificationID)
    }
    persist()
  }
  private func persist() {
    if let data = try? JSONEncoder().encode(entries) { defaults.set(data, forKey: storageKey) }
  }
}

struct FolderActions: View {
  @EnvironmentObject private var hub: Hub
  let id: UnifiedChatID
  var body: some View {
    Menu("Папки") {
      ForEach(hub.folders.folders(for: id.profile)) { folder in
        Toggle(isOn: Binding(get: { folder.contains(id) }, set: { _ in
          hub.folders.toggle(id, in: folder.id)
        })) { Label(folder.name, systemImage: folder.symbol) }
      }
      Button("Новая папка…") {
        hub.editingFolder = ChatFolder(profile: id.profile, members: [id.notificationID])
      }
    }
  }
}

struct FolderEditor: View {
  @EnvironmentObject private var hub: Hub
  @Environment(\.dismiss) private var dismiss
  @State var folder: ChatFolder
  @ObservedObject var session: Session
  @State private var query = ""
  @State private var loading = false
  @State private var confirmDelete = false
  private static let symbols = [
    "folder", "briefcase", "house", "heart", "person.2", "person.crop.square", "cpu", "newspaper",
    "bubble.left", "star", "graduationcap", "book", "tray", "car", "airplane", "gamecontroller",
    "music.note", "camera", "film", "chevron.left.forwardslash.chevron.right", "stethoscope", "wallet.pass", "building.columns", "globe",
    "trophy", "pawprint", "cup.and.saucer", "gift", "shippingbox", "shield", "face.smiling", "bookmark",
    "display", "envelope", "headphones", "building.2", "mappin", "calendar", "fork.knife", "paintpalette"
  ]

  private var existing: Bool { hub.folders.entries.contains { $0.id == folder.id } }
  private var matches: [Chat] {
    session.chats.filter { chat in
      let id = UnifiedChatID(profile: folder.profile, key: chat.key)
      return !hub.chatPreferences.isHidden(id) &&
        (query.isEmpty || chat.visibleTitle.localizedCaseInsensitiveContains(query))
    }
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack {
        Text(existing ? "Изменить папку" : "Новая папка").font(.title2.bold())
        Spacer()
        Text(session.profile.sourceLabel).font(.caption).foregroundStyle(.secondary).lineLimit(1)
      }
      TextField("Название папки", text: $folder.name).textFieldStyle(.roundedBorder).controlSize(.large)
        .onChange(of: folder.name) { if folder.name.count > 48 { folder.name = String(folder.name.prefix(48)) } }
      LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 8), spacing: 4) {
        ForEach(Self.symbols, id: \.self) { symbol in
          let selected = symbol == folder.symbol
          Button { folder.symbol = symbol } label: {
            Image(systemName: symbol).frame(width: 42, height: 28)
              .foregroundStyle(selected ? .white : Color.secondary)
              .background { if selected { RoundedRectangle(cornerRadius: 7).fill(folder.tint.gradient) } }
              .contentShape(Rectangle())
          }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
        }
      }
      HStack(spacing: 10) {
        ForEach(AccountTint.allCases, id: \.self) { tint in
          Button { folder.tint = tint } label: {
            Circle().fill(tint.gradient).frame(width: 24, height: 24).overlay {
              if tint == folder.tint { Image(systemName: "checkmark").bold().foregroundStyle(.white) }
            }
          }.buttonStyle(.plain).help(tint.name).accessibilityLabel(tint.name)
            .accessibilityAddTraits(tint == folder.tint ? .isSelected : [])
        }
        Spacer()
        Toggle("Без фона", isOn: $folder.transparent)
      }
      SearchBox(text: $query, title: "Найти чат или группу")
      ScrollView {
        LazyVStack(spacing: 2) {
          ForEach(matches, id: \.key) { chat in
            let id = UnifiedChatID(profile: folder.profile, key: chat.key)
            let selected = folder.contains(id)
            Button {
              if selected { folder.members.remove(id.notificationID) }
              else { folder.members.insert(id.notificationID) }
            } label: {
              HStack {
                if let api = session.api {
                  Portrait(chat: chat, api: api, profile: session.profile).scaleEffect(0.7).frame(width: 32, height: 32)
                }
                Text(chat.visibleTitle).lineLimit(1)
                Spacer()
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                  .foregroundStyle(selected ? Color.sea : .secondary)
              }.padding(4).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
          }
          if matches.isEmpty { Text("Нет подходящих чатов").foregroundStyle(.secondary).padding() }
          if session.more {
            Button("Показать ещё") {
              loading = true
              Task { session.limit += 100; await session.reload(); loading = false }
            }.disabled(loading)
          }
        }
      }.frame(minHeight: 90, maxHeight: 190)
      HStack {
        if existing {
          Button(role: .destructive) { confirmDelete = true } label: { Image(systemName: "trash") }
            .help("Удалить папку")
        }
        Spacer()
        Button("Отмена") { dismiss() }.keyboardShortcut(.cancelAction)
        Button("Сохранить · \(folder.members.count)") {
          guard hub.session(for: folder.profile) === session else { dismiss(); return }
          hub.folders.save(folder)
          dismiss()
        }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
          .disabled(folder.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
      }
    }.padding(22).frame(width: 448)
      .alert("Удалить папку?", isPresented: $confirmDelete) {
        Button("Удалить", role: .destructive) {
          if hub.folderID == folder.id { hub.folderID = nil }
          hub.folders.delete(folder.id)
          dismiss()
        }
        Button("Отмена", role: .cancel) {}
      } message: { Text("Все чаты и сообщения сохранятся.") }
  }
}
