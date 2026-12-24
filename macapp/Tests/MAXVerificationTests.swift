import WebKit
import XCTest

@testable import PingVelaMac

final class MAXVerificationTests: XCTestCase {
  private let link = "https://id.vk.ru/not_robot_captcha?domain=web.max.ru&session_token=example"

  func testProviderLink() {
    XCTAssertNotNil(VerificationPage.validatedURL(link))
    XCTAssertNotNil(
      VerificationPage.validatedURL(link.replacingOccurrences(of: ".ru/", with: ".com/")))
    for invalid in [
      link + "&session_token=two", link + "&domain=web.max.ru",
      link.replacingOccurrences(of: "example", with: ""),
      link.replacingOccurrences(of: "web.max.ru", with: "invalid"),
      link.replacingOccurrences(of: "id.vk.ru", with: "id.vk.ru.invalid"),
      link.replacingOccurrences(of: "https:", with: "http:"),
    ] {
      XCTAssertNil(VerificationPage.validatedURL(invalid))
    }
  }

  func testErrors() {
    XCTAssertNil(VerificationPage.failure(for: 200))
    for status in [204, 403, 410, 429, 500] {
      XCTAssertNotNil(VerificationPage.failure(for: status))
    }
  }

  @MainActor func testSlowLoadAndRetry() async throws {
    var phases = [VerificationPhase]()
    var results = [String]()
    let page = VerificationPage(
      link: link, completed: { results.append($0) },
      cancelled: { XCTFail("Unexpected cancellation") }, report: { phases.append($0) })
    let old = page.makeCoordinator()
    old.startTimer(delay: .milliseconds(5))
    try await Task.sleep(for: .milliseconds(100))
    XCTAssertEqual(phases, [.slow])
    old.stop()
    old.finish("late")
    let fresh = page.makeCoordinator()
    fresh.startTimer(delay: .milliseconds(5))
    fresh.finish("new")
    fresh.finish("duplicate")
    try await Task.sleep(for: .milliseconds(50))
    XCTAssertEqual(results, ["new"])
    XCTAssertEqual(phases, [.slow])
  }

  @MainActor func testFailureStopsCompletion() {
    var phases = [VerificationPhase]()
    let page = VerificationPage(
      link: link, completed: { _ in XCTFail() },
      cancelled: { XCTFail() }, report: { phases.append($0) })
    let coordinator = page.makeCoordinator()
    coordinator.fail("offline")
    coordinator.finish("late")
    coordinator.fail("duplicate")
    XCTAssertEqual(phases, [.failed("offline")])
  }
}

@MainActor private final class VerificationRecorder: NSObject, WKScriptMessageHandler {
  var rendered = false
  var results = [String]()
  func userContentController(
    _ controller: WKUserContentController, didReceive message: WKScriptMessage
  ) {
    guard message.frameInfo.isMainFrame else { return }
    if message.name == "rendered" { rendered = true }
    if message.name == "verification", let value = message.body as? String { results.append(value) }
  }
}

extension MAXVerificationTests {
  @MainActor func testDirectPagePreservesSessionAndRejectsRedirects() throws {
    let source = link + "%2B%2F%3D&lang=ru"
    let page = VerificationPage(
      link: source, completed: { _ in XCTFail() }, cancelled: { XCTFail() }, report: { _ in })
    let coordinator = page.makeCoordinator()
    let url = try XCTUnwrap(VerificationPage.pageURL(source))
    XCTAssertTrue(url.absoluteString.hasPrefix(source + "&"))
    let items = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
    XCTAssertEqual(items.first { $0.name == "origin" }?.value, "https://id.vk.ru")
    XCTAssertTrue(coordinator.accepts(url))
    let encoded = url.absoluteString.replacingOccurrences(
      of: "origin=https://", with: "origin=https%3A%2F%2F")
    XCTAssertTrue(coordinator.accepts(URL(string: encoded)))
    XCTAssertFalse(
      coordinator.accepts(
        URL(string: encoded.replacingOccurrences(of: "id.vk.ru/", with: "other.invalid/"))))
    XCTAssertFalse(
      coordinator.accepts(
        URL(string: encoded.replacingOccurrences(of: "not_robot_captcha", with: "other"))))
    XCTAssertFalse(coordinator.accepts(VerificationPage.pageURL(source + "2")))
    XCTAssertFalse(coordinator.accepts(URL(string: "https://example.invalid/")))
    XCTAssertFalse(coordinator.accepts(URL(string: "about:blank")))
    XCTAssertNil(VerificationPage.pageURL(link + "&origin=https://example.invalid"))
    XCTAssertNil(
      VerificationPage.pageURL(link + "&origin=https://id.vk.ru&origin=https://id.vk.ru"))
    coordinator.stop()
    XCTAssertFalse(coordinator.accepts(url))
  }

  @MainActor func testWebKitTopLevelEventOnly() async throws {
    _ = NSApplication.shared
    let recorder = VerificationRecorder()
    let config = VerificationPage.configuration(handler: recorder)
    XCTAssertFalse(config.websiteDataStore.isPersistent)
    let view = WKWebView(frame: NSRect(x: 0, y: 0, width: 440, height: 350), configuration: config)
    defer {
      view.stopLoading()
      for name in ["verification", "rendered"] {
        config.userContentController.removeScriptMessageHandler(
          forName: name, contentWorld: .defaultClient)
      }
    }
    // Static local fixture. No HTTP, real verification tokens or user data.
    view.loadHTMLString(
      """
      <!doctype html><button>Fixture</button>
      <iframe srcdoc="<script>parent.postMessage({type:'vk-sak-sdk',handler:'VKCaptchaGetResult',params:{token:'child'}},'*')</script>"></iframe>
      <script>
      window.onload = () => {
        const result = {type:'vk-sak-sdk',handler:'VKCaptchaGetResult',params:{token:'test'}};
        if (window.webkit?.messageHandlers?.verification) window.webkit.messageHandlers.verification.postMessage('exposed');
        window.dispatchEvent(new MessageEvent('message',{source:window, origin:location.origin,data:{...result,params:{token:'synthetic'}}}));
        window.postMessage({...result, type:'unknown'},location.origin);
        window.postMessage({...result, params:{token:''}},location.origin);
        window.postMessage(result,location.origin);
        window.postMessage({...result,handler:'VKCaptchaCloseCaptcha'},location.origin);
      };
      </script>
      """, baseURL: URL(string: "https://fixture.invalid/"))
    for _ in 0..<120 {
      if recorder.rendered && recorder.results.last == "" { break }
      try await Task.sleep(for: .milliseconds(50))
    }
    XCTAssertTrue(recorder.rendered)
    XCTAssertEqual(recorder.results, ["test", ""])
  }
}
