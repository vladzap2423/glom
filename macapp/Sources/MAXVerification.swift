import AppKit
import SwiftUI
import WebKit

/// Displays the provider's verification challenge for a person to complete.
@available(macOS 14.0, *)
public struct MAXVerification: View {
  public let link: String
  public let completed: (String) -> Void
  public let cancelled: () -> Void

  public init(
    link: String, completed: @escaping (String) -> Void,
    cancelled: @escaping () -> Void
  ) {
    self.link = link
    self.completed = completed
    self.cancelled = cancelled
  }

  @State private var attempt = UUID()
  @State private var phase = VerificationPhase.loading

  public var body: some View {
    VStack(spacing: 8) {
      ZStack {
        if case .failed(let reason) = phase {
          VStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle").font(.title2)
            Text(reason).multilineTextAlignment(.center)
          }.padding()
        } else {
          let current = attempt
          VerificationPage(
            link: link,
            completed: { token in
              if current == attempt { completed(token) }
            },
            cancelled: {
              if current == attempt { cancelled() }
            },
            report: { status in
              if current == attempt { phase = status }
            }
          ).id(current)
          if phase != .visible {
            Rectangle().fill(.background)
            VStack(spacing: 12) {
              ProgressView().controlSize(.small)
              if phase == .slow {
                Text("Проверка MAX пока не появилась")
                  .font(.headline)
                Text("Можно подождать, повторить загрузку или выбрать вход по QR-коду.")
                  .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                Button("Показать страницу как есть") { phase = .visible }
              } else {
                Text("Загружаем проверку MAX…")
              }
            }.padding()
          }
        }
      }.frame(maxWidth: .infinity, maxHeight: .infinity).clipShape(
        RoundedRectangle(cornerRadius: 12))
      Button("Повторить загрузку") {
        attempt = UUID()
        phase = .loading
      }.buttonStyle(.plain).foregroundStyle(.teal).help(
        "Открыть ту же проверку без нового запроса кода")
    }.frame(minHeight: 240)
  }
}

enum VerificationPhase: Equatable {
  case loading, slow, visible
  case failed(String)
}

struct VerificationPage: NSViewRepresentable {
  let link: String
  let completed: (String) -> Void
  let cancelled: () -> Void
  let report: (VerificationPhase) -> Void

  static func validatedURL(_ link: String) -> URL? {
    guard link.utf8.count <= 16384,
      let parts = URLComponents(string: link),
      parts.scheme?.lowercased() == "https",
      let host = parts.host?.lowercased(),
      ["id.vk.ru", "id.vk.com"].contains(host),
      parts.port == nil, parts.user == nil, parts.password == nil,
      parts.percentEncodedPath == "/not_robot_captcha",
      parts.fragment == nil, let items = parts.queryItems,
      items.filter({ $0.name == "domain" }).map({ $0.value }) == ["web.max.ru"],
      items.filter({ $0.name == "session_token" }).count == 1,
      let token = items.first(where: { $0.name == "session_token" })?.value, !token.isEmpty
    else { return nil }
    return parts.url
  }

  // Some issued challenges explicitly prohibit being framed. Keep the provider
  // document at its real origin and preserve its signed query bytes verbatim.
  static func pageURL(_ link: String) -> URL? {
    guard let url = validatedURL(link), let host = url.host,
      var parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
      let query = parts.percentEncodedQuery, let items = parts.queryItems
    else { return nil }
    let origin = "https://" + host
    let origins = items.filter { $0.name == "origin" }
    guard origins.isEmpty || (origins.count == 1 && origins.first?.value == origin) else {
      return nil
    }
    var options = URLComponents()
    options.queryItems = [
      URLQueryItem(name: "origin", value: origin),
      URLQueryItem(name: "variant", value: "block"),
      URLQueryItem(name: "scheme", value: "light"),
      URLQueryItem(name: "autofocus", value: "1"),
    ].filter { item in !items.contains { $0.name == item.name } }
    if let suffix = options.percentEncodedQuery, !suffix.isEmpty {
      parts.percentEncodedQuery = query + "&" + suffix
    }
    return parts.url
  }

  public final class Coordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
    var parent: VerificationPage
    var active = true
    var watchdog: Task<Void, Never>?
    func stop() {
      active = false
      watchdog?.cancel()
      watchdog = nil
    }
    @MainActor func startTimer(delay: Duration = .seconds(10)) {
      watchdog = Task { [weak self] in
        do { try await Task.sleep(for: delay) } catch { return }
        guard let self, active else { return }
        parent.report(.slow)
      }
    }
    init(_ parent: VerificationPage) { self.parent = parent }

    func finish(_ token: String?) {
      guard active else { return }
      stop()
      if let token = token { parent.completed(token) } else { parent.cancelled() }
    }

    func fail(_ message: String) {
      guard active else { return }
      stop()
      parent.report(.failed(message))
    }

    func accepts(_ url: URL?) -> Bool {
      guard active, let url, let expected = VerificationPage.pageURL(parent.link) else {
        return false
      }
      // The widget may re-encode the origin with URLSearchParams. Compare
      // decoded items, including duplicates, while pinning the full endpoint.
      guard var current = URLComponents(url: url, resolvingAgainstBaseURL: false),
        var target = URLComponents(url: expected, resolvingAgainstBaseURL: false),
        current.queryItems == target.queryItems
      else { return false }
      current.query = nil
      target.query = nil
      return current.url == target.url
    }

    public func webView(
      _ view: WKWebView, decidePolicyFor response: WKNavigationResponse,
      decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void
    ) {
      guard active else {
        decisionHandler(.cancel)
        return
      }
      guard response.isForMainFrame else {
        decisionHandler(.allow)
        return
      }
      guard accepts(response.response.url), response.canShowMIMEType,
        let http = response.response as? HTTPURLResponse
      else {
        decisionHandler(.cancel)
        fail("Не удалось открыть страницу проверки MAX. Начните вход заново.")
        return
      }
      if let reason = VerificationPage.failure(for: http.statusCode) {
        decisionHandler(.cancel)
        fail(reason)
      } else {
        decisionHandler(.allow)
      }
    }

    public func userContentController(
      _ controller: WKUserContentController,
      didReceive message: WKScriptMessage
    ) {
      let frame = message.frameInfo
      guard frame.isMainFrame, frame.securityOrigin.protocol == "https",
        frame.securityOrigin.host == VerificationPage.validatedURL(parent.link)?.host,
        accepts(message.webView?.url)
      else { return }
      if message.name == "rendered" {
        watchdog?.cancel()
        parent.report(.visible)
      } else if message.name == "verification", let token = message.body as? String,
        token.utf8.count <= 16384, !token.contains(where: { $0.isWhitespace })
      {
        finish(token.isEmpty ? nil : token)
      }
    }

    public func webView(
      _ view: WKWebView, decidePolicyFor action: WKNavigationAction,
      decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
    ) {
      guard active, let frame = action.targetFrame, let url = action.request.url else {
        decisionHandler(.cancel)
        return
      }
      if frame.isMainFrame {
        let allowed = accepts(url) && action.request.httpMethod == "GET"
        decisionHandler(allowed ? .allow : .cancel)
        if !allowed && action.navigationType != .linkActivated {
          fail("Страница проверки MAX изменила адрес. Начните вход заново или выберите QR-код.")
        }
      } else {
        decisionHandler(
          url.scheme?.lowercased() == "https" || url.absoluteString == "about:blank"
            ? .allow : .cancel)
      }
    }

    public func webView(
      _ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error
    ) {
      if (error as NSError).code != NSURLErrorCancelled {
        fail(
          "Не удалось подключиться к странице проверки MAX. Проверьте сеть и повторите загрузку.")
      }
    }

    public func webView(
      _ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!,
      withError error: Error
    ) {
      if (error as NSError).code != NSURLErrorCancelled {
        fail(
          "Не удалось подключиться к странице проверки MAX. Проверьте сеть и повторите загрузку.")
      }
    }

    public func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
      fail("Процесс отображения проверки завершился. Повторите загрузку.")
    }
  }

  static func failure(for status: Int) -> String? {
    switch status {
    case 200...203, 206...299: return nil
    case 401, 410:
      return "Срок проверки мог истечь. Вернитесь к выбору способа входа и введите номер заново."
    case 429: return "Слишком много попыток. Попробуйте войти позже."
    default:
      return
        "Страница проверки MAX недоступна (HTTP \(status)). Попробуйте позже или войдите по QR-коду."
    }
  }

  // The isolated client world can listen for the provider's window messages
  // without exposing native handlers to scripts in the page or its children.
  static let events = """
    (() => {
      if (window !== window.top) return;
      window.addEventListener('message', e => {
        if (!e.isTrusted || e.origin !== location.origin || e.source !== window ||
            e.data?.type !== 'vk-sak-sdk') return;
        const handler=e.data.handler, token=e.data.params?.token;
        if (handler==='VKCaptchaGetResult' && typeof token==='string' && token.length && token.length <= 16384)
          window.webkit.messageHandlers.verification.postMessage(token);
        if (handler==='VKCaptchaCloseCaptcha' || handler==='common: close')
          window.webkit.messageHandlers.verification.postMessage('');
      });
    })();
    """

  static let readiness = """
    (() => {
      const timer = setInterval(() => {
        if (!document.body) return;
        for (const el of document.body.querySelectorAll('button,input,canvas,img,svg,[role=button],iframe,a,span,p,label')) {
          const r = el.getBoundingClientRect();
          if (r.width < 5 || r.height < 5 || r.right <= 0 || r.bottom <= 0 ||
              r.left >= innerWidth || r.top >= innerHeight ||
              (el.checkVisibility && !el.checkVisibility({opacityProperty:true,visibilityProperty:true}))) continue;
          clearInterval(timer);
          window.webkit.messageHandlers.rendered.postMessage(true);
          break;
        }
      }, 250);
    })();
    """

  public func makeCoordinator() -> Coordinator { Coordinator(self) }

  static func configuration(handler: WKScriptMessageHandler) -> WKWebViewConfiguration {
    let config = WKWebViewConfiguration()
    config.websiteDataStore = .nonPersistent()
    let content = config.userContentController
    for name in ["verification", "rendered"] {
      content.add(handler, contentWorld: .defaultClient, name: name)
    }
    content.addUserScript(
      WKUserScript(
        source: events, injectionTime: .atDocumentStart,
        forMainFrameOnly: true, in: .defaultClient))
    content.addUserScript(
      WKUserScript(
        source: readiness, injectionTime: .atDocumentEnd,
        forMainFrameOnly: true, in: .defaultClient))
    return config
  }

  public func makeNSView(context: Context) -> WKWebView {
    let coordinator = context.coordinator
    let view = WKWebView(frame: .zero, configuration: Self.configuration(handler: coordinator))
    view.navigationDelegate = coordinator
    guard let url = Self.pageURL(link) else {
      DispatchQueue.main.async { [weak coordinator] in
        coordinator?.fail("Ссылка проверки MAX недействительна. Начните вход заново.")
      }
      return view
    }
    coordinator.startTimer()
    view.load(URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData))
    return view
  }

  public func updateNSView(_ view: WKWebView, context: Context) {
    let coordinator = context.coordinator
    coordinator.parent = self
  }

  public static func dismantleNSView(_ view: WKWebView, coordinator: Coordinator) {
    coordinator.stop()
    view.configuration.userContentController.removeScriptMessageHandler(
      forName: "rendered", contentWorld: .defaultClient)
    view.navigationDelegate = nil
    view.configuration.userContentController.removeScriptMessageHandler(
      forName: "verification", contentWorld: .defaultClient)
    view.stopLoading()
  }
}
