import AppKit
import AVKit
import PingVela
import SwiftUI
import UniformTypeIdentifiers

// AVFoundation seeks through the SDK payload without creating a cleartext movie on disk.
final class MemoryVideo: NSObject, AVAssetResourceLoaderDelegate, @unchecked Sendable {
  private let bytes: Data
  private let type: UTType
  let asset: AVURLAsset

  static func shouldPreview(_ file: Attachment) -> Bool {
    guard file.kind == .video, file.transient != true, let size = file.size else { return false }
    return size > 0 && size <= 5 * 1024 * 1024
  }

  init(data: Data, mimeType: String?, name: String) {
    bytes = data
    let mime = mimeType?.split(separator: ";").first.map(String.init)
    let candidate = mime.flatMap { UTType(mimeType: $0) }
      ?? UTType(filenameExtension: (name as NSString).pathExtension)
    type = candidate.flatMap { $0.conforms(to: .movie) ? $0 : nil } ?? .mpeg4Movie
    asset = AVURLAsset(url: URL(string: "pingvela-media://local/video")!,
      options: [AVURLAssetReferenceRestrictionsKey: AVAssetReferenceRestrictions.forbidAll.rawValue])
    super.init()
    asset.resourceLoader.setDelegate(self, queue: DispatchQueue(label: "PingVela.Video"))
  }

  static func range(offset: Int64, length: Int, toEnd: Bool, count: Int) -> Range<Int>? {
    guard offset >= 0, offset <= count, length >= 0 else { return nil }
    let start = Int(offset)
    return start..<(toEnd ? count : start + min(count - start, length))
  }

  func resourceLoader(_ resourceLoader: AVAssetResourceLoader,
    shouldWaitForLoadingOfRequestedResource request: AVAssetResourceLoadingRequest) -> Bool {
    guard request.request.url == asset.url else { return false }
    if let info = request.contentInformationRequest {
      info.contentType = type.identifier
      info.contentLength = Int64(bytes.count)
      info.isByteRangeAccessSupported = true
    }
    if let data = request.dataRequest {
      let delta = data.currentOffset - data.requestedOffset
      guard delta >= 0, delta <= data.requestedLength,
        let range = Self.range(offset: data.currentOffset, length: data.requestedLength - Int(delta),
          toEnd: data.requestsAllDataToEndOfResource, count: bytes.count)
      else {
        request.finishLoading(with: URLError(.badServerResponse))
        return true
      }
      data.respond(with: bytes.subdata(in: range))
    }
    request.finishLoading()
    return true
  }

  func thumbnail() async throws -> CGImage {
    let generator = AVAssetImageGenerator(asset: asset)
    generator.appliesPreferredTrackTransform = true
    generator.maximumSize = CGSize(width: 620, height: 720)
    return try await generator.image(at: .zero).image
  }
}

@MainActor
final class MediaViewer: NSObject, NSWindowDelegate {
  private static var current: MediaViewer?
  #if DEBUG
  static var previewTime: Double { current?.player?.currentTime().seconds ?? 0 }
  #endif
  private let window: NSWindow
  private var player: AVPlayer?
  private var video: MemoryVideo?
  private var upgrade: Task<Void, Never>?

  static func showAvatar(_ image: NSImage, key: String, api: PingVela) {
    showImage(image, title: "Фото профиля") {
      guard let data = try? await api.avatar(key: key).data else { return nil }
      return MediaTile.image(data, maxPixels: 2400)
    }
  }

  static func showImage(_ image: NSImage, title: String, load: @escaping () async -> NSImage?) {
    let viewer = MediaViewer()
    let content = ViewerPhoto(image: image)
    viewer.present(title: title, photo: content)
    viewer.upgrade = Task {
      guard let full = await load(), !Task.isCancelled else { return }
      content.image = full
    }
  }

  static func play(_ video: MemoryVideo, title: String, size: CGSize) {
    let viewer = MediaViewer()
    viewer.video = video
    let player = AVPlayer(playerItem: AVPlayerItem(asset: video.asset))
    player.allowsExternalPlayback = false
    viewer.player = player
    viewer.present(title: title, player: player, size: size)
    player.play()
  }

  private override init() {
    let area = NSApp.keyWindow?.screen?.visibleFrame ?? NSScreen.main?.visibleFrame
      ?? CGRect(x: 0, y: 0, width: 900, height: 650)
    let size = CGSize(width: min(940, area.width * 0.9), height: min(720, area.height * 0.9))
    window = NSWindow(contentRect: CGRect(origin: .zero, size: size),
      styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
    super.init()
    window.isReleasedWhenClosed = false
    window.isRestorable = false
    window.collectionBehavior = [.fullScreenPrimary]
    window.contentMinSize = CGSize(width: 350, height: 250)
    window.delegate = self
    window.setFrameOrigin(NSPoint(x: area.midX - window.frame.width / 2, y: area.midY - window.frame.height / 2))
  }

  private func present(title: String, photo: ViewerPhoto? = nil, player: AVPlayer? = nil, size: CGSize = .zero) {
    Self.current?.window.close()
    Self.current = self
    window.title = title
    window.contentView = NSHostingView(rootView: ViewerContent(photo: photo, player: player, videoSize: size,
      close: { [weak self] in self?.window.close() },
      fullscreen: { [weak self] in self?.window.toggleFullScreen(nil) }))
    window.makeKeyAndOrderFront(nil)
  }

  func windowWillClose(_ notification: Notification) {
    upgrade?.cancel()
    player?.pause()
    player?.replaceCurrentItem(with: nil)
    window.contentView = nil
    if Self.current === self { Self.current = nil }
  }
}

@MainActor
private final class ViewerPhoto: ObservableObject {
  @Published var image: NSImage
  init(image: NSImage) { self.image = image }
}

private struct ViewerContent: View {
  let photo: ViewerPhoto?
  let player: AVPlayer?
  let videoSize: CGSize
  let close: () -> Void
  let fullscreen: () -> Void

  var body: some View {
    ZStack {
      Color.black.onTapGesture(perform: close)
      if let photo {
        ZoomPhoto(photo: photo)
      } else if let player {
        GeometryReader { proxy in
          let rect = AVMakeRect(aspectRatio: videoSize, insideRect: CGRect(origin: .zero, size: proxy.size))
          MoviePlayer(player: player)
            .frame(width: rect.width, height: rect.height)
            .position(x: rect.midX, y: rect.midY)
        }
        .padding(.top, 42)
      }
      HStack {
        Button(action: fullscreen) { Image(systemName: "arrow.up.left.and.arrow.down.right") }
          .help("Полноэкранный режим").keyboardShortcut("f", modifiers: [.control, .command])
        Button(action: close) { Image(systemName: "xmark") }
          .help("Закрыть").keyboardShortcut(.cancelAction)
      }
      .padding(9).background(.black.opacity(0.65), in: Capsule())
      .padding(8).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
    }
    .buttonStyle(.borderless).foregroundStyle(.white).preferredColorScheme(.dark)
    .ignoresSafeArea()
  }
}

struct PhotoTransform: Equatable {
  var scale: CGFloat = 1
  var offset: CGSize = .zero

  func adjusted(by factor: CGFloat, translation: CGSize = .zero, image: CGSize, viewport: CGSize) -> Self {
    let zoom = min(6, max(1, scale * factor))
    func limit(_ distance: CGFloat, _ length: CGFloat, _ bound: CGFloat) -> CGFloat {
      let edge = max(0, (length * zoom - bound) / 2)
      return min(edge, max(-edge, distance))
    }
    return Self(scale: zoom, offset: CGSize(
      width: limit(offset.width + translation.width, image.width, viewport.width),
      height: limit(offset.height + translation.height, image.height, viewport.height)))
  }
}

private struct ZoomPhoto: View {
  @ObservedObject var photo: ViewerPhoto
  @State private var transform = PhotoTransform()
  @GestureState private var magnification: CGFloat = 1
  @GestureState private var translation: CGSize = .zero

  var body: some View {
    GeometryReader { proxy in
      let viewport = proxy.size
      let size = AVMakeRect(aspectRatio: photo.image.size,
        insideRect: CGRect(origin: .zero, size: viewport).insetBy(dx: 20, dy: 20)).size
      let current = transform.adjusted(by: magnification, translation: translation, image: size, viewport: viewport)
      Image(nsImage: photo.image).resizable()
        .frame(width: size.width * current.scale, height: size.height * current.scale)
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { transform = PhotoTransform(scale: current.scale > 1 ? 1 : 2) }
        .gesture(DragGesture().updating($translation) { value, state, _ in state = value.translation }
          .onEnded { value in
            transform = transform.adjusted(by: 1, translation: value.translation, image: size, viewport: viewport)
          })
        .gesture(MagnifyGesture().updating($magnification) { value, state, _ in state = value.magnification }
          .onEnded { value in
            transform = transform.adjusted(by: value.magnification, image: size, viewport: viewport)
          })
        .position(x: viewport.width / 2 + current.offset.width, y: viewport.height / 2 + current.offset.height)
      HStack {
        Button { transform = current.adjusted(by: 0.8, image: size, viewport: viewport) } label: {
          Image(systemName: "minus")
        }.help("Уменьшить").keyboardShortcut("-")
        Button { transform = PhotoTransform() } label: {
          Text(current.scale, format: .percent.precision(.fractionLength(0))).monospacedDigit()
        }.help("Сбросить масштаб").keyboardShortcut("0")
        Button { transform = current.adjusted(by: 1.25, image: size, viewport: viewport) } label: {
          Image(systemName: "plus")
        }.help("Увеличить").keyboardShortcut("=")
      }
      .padding(10).background(.black.opacity(0.65), in: Capsule()).padding(8)
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
    }
    .clipped()
  }
}

private struct MoviePlayer: NSViewRepresentable {
  let player: AVPlayer
  func makeNSView(context: Context) -> AVPlayerView {
    let view = AVPlayerView()
    view.controlsStyle = .floating
    view.showsFullScreenToggleButton = false
    view.allowsPictureInPicturePlayback = false
    view.allowsVideoFrameAnalysis = false
    view.player = player
    return view
  }
  func updateNSView(_ view: AVPlayerView, context: Context) {}
}
