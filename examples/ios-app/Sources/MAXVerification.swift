import SwiftUI
import WebKit

/// The provider renders and validates the challenge. Only the result of the
/// currently displayed frame may be submitted, and only once.
struct MAXVerification: UIViewRepresentable {
    let link: String
    let completed: (String) -> Void
    let cancelled: () -> Void

    final class Coordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
        var active = true
        let parent: MAXVerification
        init(_ parent: MAXVerification) { self.parent = parent }

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard active, message.frameInfo.isMainFrame,
                  let token = message.body as? String, token.utf8.count <= 16384 else { return }
            active = false
            if token.isEmpty { parent.cancelled() } else { parent.completed(token) }
        }

        func webView(_ view: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            guard let frame = action.targetFrame, let url = action.request.url else {
                decisionHandler(.cancel)
                return
            }
            if frame.isMainFrame {
                decisionHandler(url.absoluteString == "about:blank" || url.absoluteString == "https://pingvela.invalid/" ? .allow : .cancel)
            } else {
                decisionHandler(url.scheme == "https" || url.absoluteString == "about:blank" ? .allow : .cancel)
            }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.userContentController.add(context.coordinator, name: "verification")
        let view = WKWebView(frame: .zero, configuration: config)
        view.navigationDelegate = context.coordinator
        guard let url = URL(string: link), url.scheme == "https", url.port == nil,
              url.user == nil, url.password == nil, let host = url.host,
              ["id.vk.ru", "id.vk.com"].contains(host), url.path == "/not_robot_captcha" else {
            DispatchQueue.main.async { cancelled() }
            return view
        }
        let encoded = Data(link.utf8).base64EncodedString()
        let html = """
        <!doctype html><meta name="viewport" content="width=device-width, initial-scale=1">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; frame-src https://\(host)">
        <style>body,iframe{border:0;margin:0;width:100%;height:100vh;background:white}</style>
        <iframe title="Проверка MAX" sandbox="allow-scripts allow-same-origin allow-forms"></iframe>
        <script>
        const frame=document.querySelector('iframe'), url=new URL(atob('\(encoded)'));
        for (const [k,v] of Object.entries({origin:location.origin,variant:'block',scheme:'light',autofocus:'1'}))
          url.searchParams.set(k,v);
        window.addEventListener('message', e => {
          if (e.origin !== url.origin || e.source !== frame.contentWindow || e.data?.type !== 'vk-sak-sdk') return;
          const handler=e.data.handler, token=e.data.params?.token;
          if (handler==='VKCaptchaGetResult' && typeof token==='string' && token.length)
            window.webkit.messageHandlers.verification.postMessage(token);
          if (handler==='VKCaptchaCloseCaptcha' || handler==='common: close')
            window.webkit.messageHandlers.verification.postMessage('');
        });
        frame.src=url.href;
        </script>
        """
        view.loadHTMLString(html, baseURL: URL(string: "https://pingvela.invalid/"))
        return view
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    static func dismantleUIView(_ view: WKWebView, coordinator: Coordinator) {
        coordinator.active = false
        view.configuration.userContentController.removeScriptMessageHandler(forName: "verification")
        view.stopLoading()
    }
}
