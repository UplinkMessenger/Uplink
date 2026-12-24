import Cocoa
import FlutterMacOS
import WebKit

/// Makes the view a service's own sign-in page is shown in, inside the app's sign-in window (lib/ui/inbox/sign_in_page.dart).
final class SignInPageFactory: NSObject, FlutterPlatformViewFactory {
  static let viewType = "ghost/sign_in_page"
  private let messenger: FlutterBinaryMessenger
  init(messenger: FlutterBinaryMessenger) { self.messenger = messenger }

  func create(withViewIdentifier id: Int64, arguments args: Any?) -> NSView {
    SignInPageView(id: id, rules: SignInPageRules(args as? [String: Any] ?? [:]), messenger: messenger)
  }

  func createArgsCodec() -> (FlutterMessageCodec & NSObjectProtocol)? { FlutterStandardMessageCodec.sharedInstance() }
}

/// What the app asks of a page (lib/inbox/sign_in_page.dart says what each one means): nothing about any one service is
/// written here.
struct SignInPageRules {
  let url: String, site: String, hosts: [String], needed: [String], taken: [String], kept: [String]
  let done: String?, script: String?, detour: [String: String]

  init(_ a: [String: Any]) {
    func list(_ k: String) -> [String] { a[k] as? [String] ?? [] }
    url = a["url"] as? String ?? ""
    site = a["site"] as? String ?? ""
    hosts = list("hosts"); needed = list("needed"); taken = list("taken"); kept = list("kept")
    done = a["done"] as? String
    script = a["script"] as? String
    detour = a["detour"] as? [String: String] ?? [:]
  }

  static func within(_ host: String?, _ sites: [String]) -> Bool {
    guard let host = host?.lowercased().trimmingCharacters(in: ["."]) else { return false }
    return sites.contains { host == $0 || host.hasSuffix("." + $0) }
  }

  /// Where an address that only the service's own app can open goes instead, with what [detour] takes from it (the
  /// workspace) at its end; null for any other address.
  func around(_ address: String) -> URL? {
    guard let match = detour["match"], let to = detour["to"], address.range(of: match, options: .regularExpression) != nil else { return nil }
    var end = ""
    if let take = detour["take"], let r = try? NSRegularExpression(pattern: take),
       let m = r.firstMatch(in: address, range: NSRange(address.startIndex..., in: address)), m.numberOfRanges > 1, let at = Range(m.range(at: 1), in: address) {
      end = String(address[at])
    }
    return URL(string: to + end)
  }
}

/// A service's own page in a web view that remembers nothing: the person signs in on it, and once the page has the
/// sign-in, its cookies and what the page keeps of it are given to the app and the page is emptied. What the person types
/// is never read: a script runs only where [SignInPageRules.done] matches, past the sign-in, in a world the page can't see.
///
/// The page is told it is Safari on this Mac, which is the engine it is in; the session is then used under that name
/// (native/bridges/ACCOUNT_HELPERS.md, `agent`).
final class SignInPageView: NSView, WKNavigationDelegate, WKUIDelegate {
  private let rules: SignInPageRules
  private let channel: FlutterMethodChannel
  private let store = WKWebsiteDataStore.nonPersistent()
  /// The page, and over it any window it opened of its own (Google's sign-in, a workspace), the newest last.
  private var pages: [WKWebView] = []
  private var watching: [NSKeyValueObservation] = []
  private var timer: Timer?
  private var asking = false, over = false, focused = false
  /// The sign-in as it was at the last look: taken once it has stood still for a moment.
  private var last: ([String: String], [String: String])?
  private weak var before: NSResponder?

  /// Cookies that name the browser and not the person ([SignInPageRules.kept]), for as long as the app runs: a second try
  /// is then the same browser's, where a new one at every try would look odd to the service.
  private static var browsers: [String: [HTTPCookie]] = [:]

  init(id: Int64, rules: SignInPageRules, messenger: FlutterBinaryMessenger) {
    self.rules = rules
    channel = FlutterMethodChannel(name: "\(SignInPageFactory.viewType)/\(id)", binaryMessenger: messenger)
    super.init(frame: .zero)
    wantsLayer = true
    channel.setMethodCallHandler { [weak self] call, result in
      switch call.method {
      case "back": self?.back()
      case "stop": self?.stop()
      default: return result(FlutterMethodNotImplemented)
      }
      result(nil)
    }
    let c = WKWebViewConfiguration()
    c.websiteDataStore = store
    c.applicationNameForUserAgent = "Version/\(Self.safari) Safari/605.1.15"
    add(c)
    guard let url = URL(string: rules.url), url.scheme == "https" else { return }
    let cookies = store.httpCookieStore, waiting = DispatchGroup()
    for cookie in Self.browsers[rules.site] ?? [] {
      waiting.enter()
      cookies.setCookie(cookie) { waiting.leave() }
    }
    waiting.notify(queue: .main) { [weak self] in
      guard let self, !self.over else { return }
      self.front?.load(URLRequest(url: url))
      self.timer = Timer.scheduledTimer(withTimeInterval: 0.7, repeats: true) { [weak self] _ in self?.look() }
    }
  }

  required init?(coder: NSCoder) { nil }
  deinit { timer?.invalidate() }

  /// The version of the Safari on this Mac, as Safari itself says it.
  private static let safari: String = {
    let named = Bundle(path: "/Applications/Safari.app")?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
    if let named, named.range(of: #"^\d+(\.\d+)*$"#, options: .regularExpression) != nil { return named }
    let system = ProcessInfo.processInfo.operatingSystemVersion.majorVersion
    return system >= 26 ? "\(system).0" : "18.6"
  }()

  // MARK: the page

  private var front: WKWebView? { pages.last }

  @discardableResult
  private func add(_ c: WKWebViewConfiguration) -> WKWebView {
    let w = WKWebView(frame: bounds, configuration: c)
    w.autoresizingMask = [.width, .height]
    w.navigationDelegate = self
    w.uiDelegate = self
    w.allowsMagnification = true
    addSubview(w)
    pages.append(w)
    watching.append(w.observe(\.url) { [weak self] _, _ in self?.tell() })
    watching.append(w.observe(\.isLoading) { [weak self] _, _ in self?.tell() })
    return w
  }

  /// Where the page in front is, for the address the app draws above it.
  private func tell() {
    guard !over, let w = front else { return }
    channel.invokeMethod("at", arguments: ["host": w.url?.host ?? "", "loading": w.isLoading, "back": w.canGoBack || pages.count > 1])
  }

  private func back() {
    guard let w = front else { return }
    if w.canGoBack { w.goBack() } else if pages.count > 1 { shut(w) }
  }

  private func shut(_ w: WKWebView) {
    guard pages.count > 1, let i = pages.firstIndex(of: w) else { return }
    pages.remove(at: i)
    w.removeFromSuperview()
    window?.makeFirstResponder(front)
    tell()
  }

  // MARK: the sign-in

  /// Whether the page in front has the sign-in by now: on the service's own site, past the sign-in, every cookie there.
  private func look() {
    guard !over, !asking, let w = front, let at = w.url, at.scheme == "https", SignInPageRules.within(at.host, [rules.site]),
          rules.done.map({ at.absoluteString.range(of: $0, options: .regularExpression) != nil }) ?? true
    else { if !asking { last = nil }; return }
    asking = true
    store.httpCookieStore.getAllCookies { [weak self] all in
      guard let self else { return }
      let found = self.ours(all)
      guard self.rules.needed.allSatisfy({ !(found[$0] ?? "").isEmpty }) else { return self.looked(nil) }
      guard let script = self.rules.script else { return self.looked((found, [:])) }
      w.callAsyncJavaScript(script, arguments: [:], in: nil, in: .world(name: "uplink")) { [weak self] r in
        if case .success(let v) = r, let values = v as? [String: String], !values.isEmpty { self?.looked((found, values)) } else { self?.looked(nil) }
      }
    }
  }

  /// The service's cookies by name; where one is kept for more than one of its hosts, the whole site's.
  private func ours(_ all: [HTTPCookie]) -> [String: String] {
    var found: [String: HTTPCookie] = [:]
    for c in all where SignInPageRules.within(c.domain, [rules.site]) && (rules.taken.isEmpty || rules.taken.contains(c.name)) {
      if let had = found[c.name], had.domain.count <= c.domain.count { continue }
      found[c.name] = c
    }
    return found.mapValues(\.value)
  }

  private func looked(_ now: ([String: String], [String: String])?) {
    asking = false
    guard !over else { return }
    defer { last = now }
    guard let now, let last, now.1 == last.1, rules.needed.allSatisfy({ now.0[$0] == last.0[$0] }) else { return }
    asking = true
    front?.callAsyncJavaScript("return navigator.userAgent", arguments: [:], in: nil, in: .world(name: "uplink")) { [weak self] r in
      guard let self, !self.over else { return }
      var agent = ""
      if case .success(let v) = r { agent = v as? String ?? "" }
      self.stop()
      self.channel.invokeMethod("signedIn", arguments: ["cookies": now.0, "values": now.1, "agent": agent])
    }
  }

  /// Leaves the page and forgets it. The session is not signed out of: the app has it now, or nobody does.
  private func stop() {
    if over { return }
    over = true
    timer?.invalidate()
    watching.removeAll()
    let site = rules.site, kept = rules.kept, store = store
    store.httpCookieStore.getAllCookies { all in
      Self.browsers[site] = all.filter { kept.contains($0.name) && SignInPageRules.within($0.domain, [site]) }
      store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast) {}
    }
    for w in pages {
      w.stopLoading()
      w.loadHTMLString("", baseURL: nil)
    }
    if let window, focused { window.makeFirstResponder(before) }
  }

  // MARK: the keyboard

  override func viewWillMove(toWindow to: NSWindow?) {
    if to == nil { stop() }
    super.viewWillMove(toWindow: to)
  }

  /// What the page leaves unused ends here: Escape in a page must not close the window round it.
  override func keyDown(with event: NSEvent) {}

  // MARK: where the page may go

  func webView(_ w: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
    guard let url = action.request.url else { return decisionHandler(.cancel) }
    let scheme = url.scheme?.lowercased() ?? ""
    let web = scheme == "https" || ["about", "blob", "data"].contains(scheme)
    if let frame = action.targetFrame, !frame.isMainFrame { return decisionHandler(web ? .allow : .cancel) }
    if let to = rules.around(url.absoluteString) {
      decisionHandler(.cancel)
      // The service's web app asks for the desktop one too, once it is open: it stays where it is.
      let there = rules.detour["to"] ?? ""
      if web || !(w.url?.absoluteString.hasPrefix(there) ?? false) { w.load(URLRequest(url: to)) }
      return
    }
    if scheme == "about" { return decisionHandler(.allow) }
    guard scheme == "https" else { return decisionHandler(.cancel) }
    guard rules.hosts.isEmpty || SignInPageRules.within(url.host, rules.hosts) else {
      decisionHandler(.cancel)
      // A link to somewhere else (terms, help) is read in the person's own browser.
      if action.navigationType == .linkActivated { NSWorkspace.shared.open(url) } else { channel.invokeMethod("outside", arguments: url.host ?? "") }
      return
    }
    decisionHandler(.allow)
  }

  func webView(_ w: WKWebView, decidePolicyFor response: WKNavigationResponse, decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
    decisionHandler(response.canShowMIMEType ? .allow : .cancel)   // nothing is downloaded here
  }

  /// A window the page opens of its own is laid over it, still the page's: Google's and Apple's sign-ins answer the page
  /// that opened them.
  func webView(_ w: WKWebView, createWebViewWith c: WKWebViewConfiguration, for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
    if over || pages.count > 3 { return nil }
    if let url = action.request.url, url.scheme == "https", !rules.hosts.isEmpty, !SignInPageRules.within(url.host, rules.hosts) {
      NSWorkspace.shared.open(url)
      return nil
    }
    let made = add(c)
    window?.makeFirstResponder(made)
    return made
  }

  func webViewDidClose(_ w: WKWebView) { shut(w) }

  func webView(_ w: WKWebView, didFinish navigation: WKNavigation!) {
    // The keyboard is the page's once there is a page.
    guard !over, !focused, let window else { return }
    focused = true
    before = window.firstResponder
    window.makeFirstResponder(front)
  }

  func webView(_ w: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
    let e = error as NSError
    // A page left for another one, or an address this view turned away, is not a failure.
    if over || w !== front || (e.domain == NSURLErrorDomain && e.code == NSURLErrorCancelled) || e.domain == "WebKitErrorDomain" { return }
    channel.invokeMethod("failed", arguments: e.code)
  }

  func webViewWebContentProcessDidTerminate(_ w: WKWebView) { if !over { w.reload() } }

  func webView(_ w: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin, initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType, decisionHandler: @escaping (WKPermissionDecision) -> Void) {
    decisionHandler(.deny)
  }
}
