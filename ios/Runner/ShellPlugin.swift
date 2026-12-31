import Flutter
import UIKit
import WebKit
import webview_flutter_wkwebview

/// 웹 화면에 메시지 통로를 붙이고, 파일 공유·인쇄·앱 링크처럼 웹이 할 수 없는 일을 맡는다.
/// 주소·메시지·파일 이름을 기록(log)하지 않는다.
final class ShellPlugin: NSObject, FlutterPlugin, FlutterSceneLifeCycleDelegate {
  private static let channelName = "agency.sairo.shell"

  private let channel: FlutterMethodChannel
  private let registrar: FlutterPluginRegistrar
  private var views: [Int64: AttachedView] = [:]
  private var initialLink: String?
  private var started = false

  private init(registrar: FlutterPluginRegistrar) {
    self.registrar = registrar
    channel = FlutterMethodChannel(
      name: Self.channelName, binaryMessenger: registrar.messenger())
    super.init()
  }

  static func register(with registrar: FlutterPluginRegistrar) {
    let plugin = ShellPlugin(registrar: registrar)
    registrar.addMethodCallDelegate(plugin, channel: plugin.channel)
    registrar.addSceneDelegate(plugin)
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any] ?? [:]
    let viewId = (args["viewId"] as? NSNumber)?.int64Value ?? -1
    switch call.method {
    case "attach":
      attach(viewId: viewId, args: args, result: result)
    case "detach":
      views.removeValue(forKey: viewId)?.detach()
      result(nil)
    case "clearWebData":
      WKWebsiteDataStore.default().removeData(
        ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast
      ) {
        URLCache.shared.removeAllCachedResponses()
        result(nil)
      }
    case "temporaryDirectory":
      do {
        result(try Self.shellDirectory().path)
      } catch {
        result(FlutterError(code: "temporary_failed", message: nil, details: nil))
      }
    case "clearTemporaryFiles":
      do {
        if FileManager.default.fileExists(atPath: Self.shellURL.path) {
          try FileManager.default.removeItem(at: Self.shellURL)
        }
        result(nil)
      } catch {
        result(FlutterError(code: "clear_failed", message: nil, details: nil))
      }
    case "shareFile":
      share(path: args["path"] as? String, result: result)
    case "openSettings":
      if let url = URL(string: UIApplication.openSettingsURLString) {
        UIApplication.shared.open(url)
      }
      result(nil)
    case "printPage":
      printPage(viewId: viewId, result: result)
    case "takeInitialLink":
      started = true
      result(initialLink)
      initialLink = nil
    case "pickFiles":
      // iOS는 WKWebView가 사진·카메라·파일 선택을 직접 띄운다.
      result([String]())
    case "openIntent":
      result(false)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  // MARK: - 웹 화면

  private func attach(viewId: Int64, args: [String: Any], result: FlutterResult) {
    guard
      let origin = args["origin"] as? String,
      let script = args["script"] as? String,
      let bridgeName = args["bridgeName"] as? String,
      let webView = FWFWebViewFlutterWKWebViewExternalAPI.webView(
        forIdentifier: viewId, withPluginRegistrar: registrar)
    else {
      result(FlutterError(code: "attach_failed", message: nil, details: nil))
      return
    }
    #if DEBUG
      if #available(iOS 16.4, *) { webView.isInspectable = true }
    #endif
    let view = AttachedView(webView: webView, bridgeName: bridgeName, origin: origin) {
      [weak self] method, values in
      var arguments = values
      arguments["viewId"] = viewId
      self?.channel.invokeMethod(method, arguments: arguments)
    }
    view.attach(script: script)
    views[viewId] = view
    result(true)
  }

  private func printPage(viewId: Int64, result: @escaping FlutterResult) {
    guard let webView = views[viewId]?.webView else {
      result(FlutterError(code: "print_failed", message: nil, details: nil))
      return
    }
    let printer = UIPrintInteractionController.shared
    printer.printFormatter = webView.viewPrintFormatter()
    let shown = printer.present(animated: true, completionHandler: nil)
    result(shown ? nil : FlutterError(code: "print_failed", message: nil, details: nil))
  }

  // MARK: - 파일

  private static var shellURL: URL {
    URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
      .appendingPathComponent("shell", isDirectory: true)
  }

  /// 기기가 잠기면 읽을 수 없는 임시 폴더. 백업에는 들어가지 않는다.
  private static func shellDirectory() throws -> URL {
    let url = shellURL
    try FileManager.default.createDirectory(
      at: url, withIntermediateDirectories: true,
      attributes: [.protectionKey: FileProtectionType.complete])
    return url
  }

  private func share(path: String?, result: @escaping FlutterResult) {
    let root = Self.shellURL.resolvingSymlinksInPath().path + "/"
    guard let path = path,
      case let file = URL(fileURLWithPath: path).resolvingSymlinksInPath(),
      file.path.hasPrefix(root),
      FileManager.default.fileExists(atPath: file.path),
      let presenter = topViewController()
    else {
      result(FlutterError(code: "share_failed", message: nil, details: nil))
      return
    }
    let sheet = UIActivityViewController(activityItems: [file], applicationActivities: nil)
    if let popover = sheet.popoverPresentationController {
      popover.sourceView = presenter.view
      popover.sourceRect = CGRect(
        x: presenter.view.bounds.midX, y: presenter.view.bounds.midY, width: 0, height: 0)
      popover.permittedArrowDirections = []
    }
    presenter.present(sheet, animated: true) { result(nil) }
  }

  private func topViewController() -> UIViewController? {
    var top = registrar.viewController
    while let next = top?.presentedViewController { top = next }
    return top
  }

  // MARK: - 앱 링크

  func scene(
    _ scene: UIScene, willConnectTo session: UISceneSession,
    options connectionOptions: UIScene.ConnectionOptions?
  ) -> Bool {
    let activity = connectionOptions?.userActivities.first {
      $0.activityType == NSUserActivityTypeBrowsingWeb
    }
    return receive(activity)
  }

  func scene(_ scene: UIScene, continue userActivity: NSUserActivity) -> Bool {
    receive(userActivity)
  }

  private func receive(_ activity: NSUserActivity?) -> Bool {
    guard let activity = activity,
      activity.activityType == NSUserActivityTypeBrowsingWeb,
      let url = activity.webpageURL?.absoluteString
    else { return false }
    if started {
      channel.invokeMethod("link", arguments: ["url": url])
    } else {
      initialLink = url
    }
    return true
  }
}

/// 웹 화면 하나에 붙인 메시지 통로와 응답 감시.
private final class AttachedView: NSObject, WKScriptMessageHandler {
  typealias Send = (_ method: String, _ values: [String: Any]) -> Void

  private static let maxMessage = 400_000

  weak var webView: WKWebView?
  private let bridgeName: String
  private let origin: String
  private let send: Send
  private var responses: ResponseObserver?

  init(webView: WKWebView, bridgeName: String, origin: String, send: @escaping Send) {
    self.webView = webView
    self.bridgeName = bridgeName
    self.origin = origin
    self.send = send
  }

  func attach(script: String) {
    guard let webView = webView else { return }
    let content = webView.configuration.userContentController
    content.add(WeakHandler(self), name: bridgeName)
    content.addUserScript(
      WKUserScript(source: script, injectionTime: .atDocumentStart, forMainFrameOnly: true))
    let observer = ResponseObserver(forwardingTo: webView.navigationDelegate, send: send)
    responses = observer
    webView.navigationDelegate = observer
  }

  func detach() {
    guard let webView = webView else { return }
    // Stop the retired document before clearing website data. Starting another
    // navigation here races the page's own redirect and the new WKWebView.
    let content = webView.configuration.userContentController
    content.removeScriptMessageHandler(forName: bridgeName)
    content.removeAllUserScripts()
    webView.stopLoading()
    if let responses, webView.navigationDelegate === responses {
      webView.navigationDelegate = nil
    }
    responses = nil
  }

  func userContentController(
    _ userContentController: WKUserContentController, didReceive message: WKScriptMessage
  ) {
    let source = message.frameInfo.securityOrigin
    var sender = "\(source.protocol)://\(source.host)"
    let isDefaultPort =
      source.port == 0 || (source.protocol == "https" && source.port == 443)
      || (source.protocol == "http" && source.port == 80)
    if !isDefaultPort { sender += ":\(source.port)" }
    guard message.frameInfo.isMainFrame, sender == origin,
      let data = message.body as? String, data.utf16.count <= Self.maxMessage
    else { return }
    send("message", ["data": data, "origin": sender, "isMainFrame": true])
  }
}

/// WKUserContentController가 처리기를 강하게 붙잡아 화면이 해제되지 않는 것을 막는다.
private final class WeakHandler: NSObject, WKScriptMessageHandler {
  private weak var target: WKScriptMessageHandler?

  init(_ target: WKScriptMessageHandler) { self.target = target }

  func userContentController(
    _ userContentController: WKUserContentController, didReceive message: WKScriptMessage
  ) {
    target?.userContentController(userContentController, didReceive: message)
  }
}

/// 플러그인의 이동 처리(허용 판정·인증서 검사)는 그대로 넘기고, 응답 단계만 함께 본다.
private final class ResponseObserver: NSObject, WKNavigationDelegate {
  private let target: WKNavigationDelegate?
  private let send: AttachedView.Send

  init(forwardingTo target: WKNavigationDelegate?, send: @escaping AttachedView.Send) {
    self.target = target
    self.send = send
  }

  override func responds(to aSelector: Selector!) -> Bool {
    super.responds(to: aSelector) || (target?.responds(to: aSelector) ?? false)
  }

  override func forwardingTarget(for aSelector: Selector!) -> Any? { target }

  @objc(webView:decidePolicyForNavigationResponse:decisionHandler:)
  func webView(
    _ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse,
    decisionHandler: @escaping @MainActor (WKNavigationResponsePolicy) -> Void
  ) {
    let response = navigationResponse.response as? HTTPURLResponse
    let disposition = response?.value(forHTTPHeaderField: "Content-Disposition") ?? ""
    let isFile =
      !navigationResponse.canShowMIMEType
      || disposition.trimmingCharacters(in: .whitespaces).lowercased().hasPrefix("attachment")
    if navigationResponse.isForMainFrame, isFile, let url = response?.url?.absoluteString {
      decisionHandler(.cancel)
      send("download", ["url": url])
      return
    }
    if navigationResponse.isForMainFrame, let status = response?.statusCode, status >= 500 {
      send("mainFrameStatus", ["status": status])
    }
    decisionHandler(.allow)
  }
}
