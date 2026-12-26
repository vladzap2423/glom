import Combine
import SwiftUI
import PingVela
import ImageIO

let accent = Color(uiColor: UIColor { traits in
    traits.userInterfaceStyle == .dark ? UIColor(red: 0.27, green: 0.86, blue: 0.77, alpha: 1) :
        UIColor(red: 0.00, green: 0.43, blue: 0.41, alpha: 1)
})
let canvas = Color(uiColor: .secondarySystemGroupedBackground)
let backdrop = Color(uiColor: .systemGroupedBackground)

@main
struct PingVelaApp: App {
    @AppStorage("appearance") private var appearance = 0
    var body: some Scene {
        WindowGroup {
            HomeView()
                .tint(accent)
                .preferredColorScheme(appearance == 0 ? nil : (appearance == 1 ? .light : .dark))
                .environment(\.locale, Locale(identifier: "ru_RU"))
        }
    }
}

struct Notice: View {
    let title: String
    let icon: String
    let detail: String
    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: icon).font(.largeTitle).foregroundStyle(accent)
            Text(title).font(.headline)
            Text(detail).font(.subheadline).foregroundStyle(.secondary)
        }.multilineTextAlignment(.center).padding(24).frame(maxWidth: .infinity)
    }
}

struct ServiceMark: View {
    let service: Service
    let size: CGFloat
    var number = 1
    var body: some View {
        let start: Color = service == .max ? .cyan : .green
        let end: Color = service == .max ? .indigo : Color(red: 0, green: 0.50, blue: 0.34)
        Image(service == .max ? "max" : "whatsapp").resizable().scaledToFit()
            .frame(width: size, height: size)
            .background(LinearGradient(colors: [start,end], startPoint: .topLeading, endPoint: .bottomTrailing),
                        in: RoundedRectangle(cornerRadius: size * 0.31, style: .continuous))
            .hueRotation(.degrees(Double(number - 1) * 91))
            .accessibilityLabel(service.rawValue)
    }
}

struct ServiceBadge: View {
    let service: Service
    var body: some View {
        HStack { ServiceMark(service: service, size: 21); Text(service.rawValue).font(.subheadline.bold()) }
    }
}

struct ChatPortrait: View {
    let item: InboxItem
    let size: CGFloat
    @State private var avatar: UIImage?
    static let cache: NSCache<NSString,UIImage> = {
        let store = NSCache<NSString,UIImage>()
        store.countLimit = 180
        store.totalCostLimit = 12 * 1024 * 1024
        return store
    }()
    var body: some View {
        let initials = item.title.split(separator: " ").prefix(2).map { String($0.prefix(1)) }.joined()
        let hue = Double(item.title.utf8.reduce(0) { ($0 * 31 + Int($1)) % 360 }) / 360
        ZStack {
            Circle().fill(Color(hue: hue, saturation: 0.55, brightness: 0.77).gradient)
            if let avatar {
                Image(uiImage: avatar).resizable().scaledToFill()
            } else {
                Text(initials.uppercased()).font(.system(size: size * 0.35, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white).lineLimit(1)
            }
        }.frame(width: size, height: size).clipShape(Circle())
            .overlay(alignment: .bottomTrailing) {
                ServiceMark(service: item.profile.service, size: size * 0.37, number: item.profile.number)
                    .padding(1.5).background(Color(uiColor: .systemBackground), in: RoundedRectangle(cornerRadius: size * 0.13))
                    .offset(x: 2,y: 2)
            }
            .accessibilityHidden(true)
            .task(id: item.id) {
                avatar = Self.cache.object(forKey: item.id as NSString)
                guard avatar == nil else { return }
                try? await Task.sleep(nanoseconds: 210_000_000)
                guard !Task.isCancelled, let data = try? await item.client.avatar(key: item.chat.key).data,
                      !Task.isCancelled else { return }
                let thumb = await Task.detached(priority: .utility) { () -> CGImage? in
                    guard let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
                    return CGImageSourceCreateThumbnailAtIndex(src, 0, [
                        kCGImageSourceCreateThumbnailFromImageAlways: true,
                        kCGImageSourceCreateThumbnailWithTransform: true,
                        kCGImageSourceThumbnailMaxPixelSize: 164] as CFDictionary)
                }.value
                guard !Task.isCancelled, let thumb else { return }
                let image = UIImage(cgImage: thumb)
                avatar = image
                Self.cache.setObject(image, forKey: item.id as NSString, cost: thumb.bytesPerRow * thumb.height)
            }
    }
}

private struct HomeView: View {
    @Environment(\.scenePhase) private var phase
    @StateObject private var inbox = Inbox()
    @StateObject private var beacon = BeaconStore()
    @State private var tab = 0
    @State private var chat: InboxItem?
    @State private var focus: InboxItem?
    @State private var minute = Date()
    private let timer = Timer.publish(every: 30, on: .main, in: .common).autoconnect()

    var body: some View {
        let rows = inbox.rows
        Group {
            if !inbox.loaded {
                if inbox.problem == nil { ProgressView() }
                else { Button("Повторить загрузку") { inbox.load() } }
            } else if inbox.sessions.isEmpty && rows.isEmpty {
                Welcome()
            } else {
                TabView(selection: $tab) {
                    NavigationStack {
                        ChatList(rows: rows, open: { chat = $0 })
                            .threadDestination($chat)
                    }.tabItem { Label("Чаты", systemImage: "bubble.left.and.bubble.right.fill") }
                        .badge(rows.reduce(0) { $0 + max(0, $1.chat.unread ?? 0) }).tag(0)
                    NavigationStack {
                        BeaconView(rows: rows, open: { focus = $0 })
                            .threadDestination($focus)
                    }.tabItem { Label("Маяк", systemImage: "light.beacon.max.fill") }
                        .badge(beacon.count(rows, now: minute)).tag(1)
                    NavigationStack { Preferences() }
                        .tabItem { Label("Настройки", systemImage: "gearshape.fill") }.tag(2)
                }
            }
        }
        .environmentObject(inbox).environmentObject(beacon)
        .onAppear { inbox.foreground(phase == .active) }
        .onChange(of: phase) { phase in
            if phase == .active { minute = Date(); inbox.foreground(true) }
            else { inbox.prepareHandoff() }
            if phase == .background { inbox.foreground(false) }
        }
        .onChange(of: inbox.sessions.map(\.id)) { ids in
            if ids.isEmpty { tab = 0 }
            if let chat, !ids.contains(chat.profile.id) { self.chat = nil }
            if let focus, !ids.contains(focus.profile.id) { self.focus = nil }
        }
        .onReceive(timer) { minute = $0 }
        .sheet(item: $inbox.login) { s in
            ProfileView(session: s) { session in
                inbox.endLogin()
                if session.authorized {
                    tab = 0
                    Task { await session.refresh() }
                }
            }.id(s.id)
        }
        .alert("PingVela", isPresented: Binding(get: { inbox.problem != nil }, set: { if !$0 { inbox.problem = nil } })) {
            Button("Понятно", role: .cancel) { }
        } message: { Text(inbox.problem ?? "") }
        .privacySensitive().privacyCover()
    }
}

extension View {
    func privacyCover() -> some View { modifier(PrivacyCover()) }
    fileprivate func threadDestination(_ row: Binding<InboxItem?>) -> some View {
        navigationDestination(isPresented: Binding(get: { row.wrappedValue != nil },
                                                   set: { if !$0 { row.wrappedValue = nil } })) {
            if let item = row.wrappedValue {
                ConversationView(chat: item.chat, client: item.client).id(item.id)
                    .toolbar(.hidden, for: .tabBar)
            }
        }
    }
}

private struct PrivacyCover: ViewModifier {
    @Environment(\.scenePhase) private var phase
    func body(content: Content) -> some View {
        content.overlay {
            if phase != .active {
                backdrop.ignoresSafeArea().overlay {
                    Label("PingVela", systemImage: "sailboat.fill").font(.title.bold()).foregroundStyle(accent)
                }
            }
        }
    }
}

struct AddMenu<Content: View>: View {
    @EnvironmentObject var inbox: Inbox
    @ViewBuilder var label: () -> Content
    var body: some View {
        Menu {
            ForEach(Service.allCases) { service in
                Button { inbox.add(service) } label: { Label(service.rawValue, systemImage: service.symbol) }
                    .accessibilityIdentifier("profiles.add." + service.rawValue)
            }
        } label: { label() }
        .disabled(inbox.removing)
        .accessibilityLabel("Добавить аккаунт").accessibilityIdentifier("profiles.add")
    }
}

private struct Welcome: View {
    var body: some View {
        GeometryReader { geo in
            ScrollView {
                VStack(spacing: 0) {
                    Color.clear.frame(height: max(265, geo.size.height * 0.51))
                        .overlay { Image("Coast").resizable().scaledToFill() }.clipped()
                        .overlay(alignment: .bottomLeading) {
                            Label("PingVela", systemImage: "sailboat.fill")
                                .font(.system(.largeTitle, design: .rounded).bold()).foregroundStyle(.white)
                                .padding(.horizontal, 28).padding(.bottom, 28)
                        }
                    VStack(alignment: .leading, spacing: 14) {
                        Text("Все чаты в одном месте").font(.title.bold()).fixedSize(horizontal: false, vertical: true)
                        Text("Подключите MAX и WhatsApp по номеру или QR-коду. Можно добавить несколько аккаунтов одного сервиса.")
                            .font(.body).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 10)
                        AddMenu {
                            HStack { Image(systemName: "plus"); Text("Добавить аккаунт") }
                                .font(.headline).foregroundStyle(.white).frame(maxWidth: .infinity)
                                .padding(.vertical, 18).background(Color(red: 0.02, green: 0.46, blue: 0.43), in: Capsule())
                        }
                        Label("История хранится на этом iPhone", systemImage: "lock.fill")
                            .font(.footnote).foregroundStyle(.secondary).frame(maxWidth: .infinity)
                    }.padding(26).frame(minHeight: geo.size.height * 0.49 - geo.safeAreaInsets.bottom)
                }.frame(width: geo.size.width)
            }
            .ignoresSafeArea(edges: .top)
        }
    }
}
