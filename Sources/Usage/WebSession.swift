import AppKit
import WebKit

/// 웹 로그인을 지원하는 사이트
enum WebService: String, CaseIterable {
    case claude
    case chatgpt
    case gemini

    var host: String {
        switch self {
        case .claude: return "claude.ai"
        case .chatgpt: return "chatgpt.com"
        case .gemini: return "gemini.google.com"
        }
    }

    /// 로그인 쿠키가 붙는 도메인. Gemini 는 Google 계정 쿠키(.google.com)를 쓴다
    var cookieDomain: String {
        switch self {
        case .gemini: return "google.com"
        default: return host
        }
    }

    /// 브라우저에서 가져올 쿠키의 정확한 도메인 (nil 이면 cookieDomain 으로 끝나는 모두).
    /// Google 은 하위 도메인(메일 등) 쿠키가 많아서 계정 공통 쿠키와 gemini 것만 가져온다
    var exactCookieHosts: [String]? {
        switch self {
        case .gemini: return ["google.com", ".google.com", "gemini.google.com", ".gemini.google.com"]
        default: return nil
        }
    }

    var loginURL: URL {
        switch self {
        case .claude: return URL(string: "https://claude.ai/login")!
        case .chatgpt: return URL(string: "https://chatgpt.com/auth/login")!
        case .gemini: return URL(string: "https://accounts.google.com/ServiceLogin?continue=https%3A%2F%2Fgemini.google.com%2Fusage")!
        }
    }

    /// API 를 부를 때 머무르는 가벼운 같은 출처 페이지
    var originPage: URL {
        URL(string: "https://\(host)/robots.txt")!
    }

    /// 로그인됐는지 판단하는 쿠키 이름 (앞부분)
    var sessionCookiePrefixes: [String] {
        switch self {
        case .claude: return ["sessionKey"]
        case .chatgpt: return ["__Secure-next-auth.session-token"]
        case .gemini: return ["__Secure-1PSID", "__Secure-3PSID", "SID"]
        }
    }

    /// 로그아웃 때 지울 사이트 데이터 이름
    var dataRecordKeywords: [String] {
        switch self {
        case .claude: return ["claude.ai", "anthropic.com"]
        case .chatgpt: return ["chatgpt.com", "openai.com"]
        case .gemini: return ["google.com"]
        }
    }

    var title: String {
        switch self {
        case .claude: return "Claude 로그인"
        case .chatgpt: return "ChatGPT 로그인"
        case .gemini: return "Gemini(Google) 로그인"
        }
    }
}

/// 숨겨진 WKWebView 로 공식 웹사이트의 API 를 "브라우저처럼" 부른다.
/// 로그인 쿠키는 WebKit 기본 저장소에만 있고 TouchForge 가 따로 저장하지 않는다.
@MainActor
final class WebSessionManager: NSObject, WKNavigationDelegate {
    static let dataStore = WKWebsiteDataStore.default()
    static let safariUserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.5 Safari/605.1.15"

    private var webViews: [WebService: WKWebView] = [:]
    private var pendingLoads: [ObjectIdentifier: CheckedContinuation<Void, Error>] = [:]

    static func makeWebView(frame: NSRect = NSRect(x: 0, y: 0, width: 1000, height: 760)) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = dataStore
        let webView = WKWebView(frame: frame, configuration: configuration)
        webView.customUserAgent = safariUserAgent
        return webView
    }

    // MARK: 로그인 상태

    static func allCookies() async -> [HTTPCookie] {
        await withCheckedContinuation { continuation in
            dataStore.httpCookieStore.getAllCookies { cookies in
                continuation.resume(returning: cookies)
            }
        }
    }

    static func isLoggedIn(_ service: WebService) async -> Bool {
        let cookies = await allCookies()
        return cookies.contains { cookie in
            cookie.domain.hasSuffix(service.cookieDomain)
                && service.sessionCookiePrefixes.contains { cookie.name.hasPrefix($0) }
        }
    }

    /// 사용자가 직접 붙여 넣은 쿠키(이름/값)를 TouchForge 의 웹 저장소에 넣는다
    static func install(_ pairs: [(name: String, value: String)], for service: WebService) async {
        let store = dataStore.httpCookieStore
        let names = Set(pairs.map(\.name))
        // 예전 로그인 쿠키가 다른 도메인 표기로 남아 있으면 지운다
        for cookie in await allCookies() where cookie.domain.hasSuffix(service.cookieDomain) && names.contains(cookie.name) {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                store.delete(cookie) { continuation.resume() }
            }
        }
        for pair in pairs {
            // __Host- 쿠키는 도메인 없이(정확한 호스트) 넣어야 받아 준다
            let isHostOnly = pair.name.hasPrefix("__Host-")
            let properties: [HTTPCookiePropertyKey: Any] = [
                .name: pair.name,
                .value: pair.value,
                .domain: isHostOnly ? service.host : "." + service.cookieDomain,
                .path: "/",
                .secure: "TRUE",
                .expires: Date().addingTimeInterval(365 * 24 * 3_600),
            ]
            guard let cookie = HTTPCookie(properties: properties) else { continue }
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                store.setCookie(cookie) { continuation.resume() }
            }
        }
    }

    /// "sk-ant-sid…" 같은 세션 키만 붙여 넣었거나, "a=b; c=d" 형태의 Cookie 헤더 전체를 붙여 넣은 경우 모두 처리
    static func parsePasted(_ text: String, service: WebService) -> [(name: String, value: String)] {
        var trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.lowercased().hasPrefix("cookie:") {
            trimmed = String(trimmed.dropFirst("cookie:".count)).trimmingCharacters(in: .whitespaces)
        }
        var pairs: [(name: String, value: String)] = []
        if trimmed.contains("=") {
            for part in trimmed.split(separator: ";") {
                let piece = part.trimmingCharacters(in: .whitespaces)
                guard let equals = piece.firstIndex(of: "=") else { continue }
                let name = String(piece[..<equals])
                let value = String(piece[piece.index(after: equals)...])
                if !name.isEmpty, !value.isEmpty { pairs.append((name, value)) }
            }
        } else if service == .claude, trimmed.hasPrefix("sk-ant-") {
            pairs = [("sessionKey", trimmed)]
        }
        return pairs
    }

    /// 직접 붙여 넣은 세션 키 / Cookie 헤더 설치
    static func installPasted(_ text: String, for service: WebService) async throws {
        let pairs = parsePasted(text, service: service)
        guard pairs.contains(where: { pair in service.sessionCookiePrefixes.contains { pair.name.hasPrefix($0) } }) else {
            switch service {
            case .claude:
                throw UsageError("sessionKey 를 찾지 못했어요. sk-ant-sid 로 시작하는 값이나 Cookie 헤더 전체를 붙여 넣어 주세요")
            case .chatgpt:
                throw UsageError("__Secure-next-auth.session-token 쿠키를 찾지 못했어요. Cookie 헤더 전체를 붙여 넣어 주세요")
            case .gemini:
                throw UsageError("Google 로그인 쿠키(__Secure-1PSID 등)를 찾지 못했어요. gemini.google.com 의 Cookie 헤더 전체를 붙여 넣어 주세요")
            }
        }
        await install(pairs, for: service)
    }

    /// 브라우저(Chrome 계열·Safari)에 이미 로그인된 세션 쿠키를 찾아 설치한다.
    /// 설치에 성공하면 true. 못 찾으면 UsageError 를 던진다.
    @discardableResult
    static func importFromBrowser(_ service: WebService) async throws -> String {
        let found = await Task.detached(priority: .userInitiated) {
            BrowserCookies.find(service)
        }.value
        guard !found.isEmpty,
              found.contains(where: { f in service.sessionCookiePrefixes.contains { f.name.hasPrefix($0) } }) else {
            switch service {
            case .claude:
                throw UsageError("브라우저에서 claude.ai 로그인 쿠키를 찾지 못했어요. Chrome(또는 Safari)에서 claude.ai 에 로그인돼 있는지 확인하고, 키체인 허용 창이 뜨면 「허용」을 눌러 주세요")
            case .chatgpt:
                throw UsageError("브라우저에서 chatgpt.com 로그인 쿠키를 찾지 못했어요. Chrome(또는 Safari)에서 chatgpt.com 에 로그인돼 있는지 확인해 주세요")
            case .gemini:
                throw UsageError("브라우저에서 Google 로그인 쿠키를 찾지 못했어요. 웨일 · 크롬(또는 Safari)에서 gemini.google.com 에 로그인돼 있는지 확인하고, 키체인 허용 창이 뜨면 「허용」을 눌러 주세요")
            }
        }
        await install(found.map { (name: $0.name, value: $0.value) }, for: service)
        return found.first?.browser ?? "브라우저"
    }

    static func logout(_ service: WebService) async {
        let types = WKWebsiteDataStore.allWebsiteDataTypes()
        let records: [WKWebsiteDataRecord] = await withCheckedContinuation { continuation in
            dataStore.fetchDataRecords(ofTypes: types) { records in
                continuation.resume(returning: records)
            }
        }
        let matching = records.filter { record in
            service.dataRecordKeywords.contains { record.displayName.contains($0) }
        }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            dataStore.removeData(ofTypes: types, for: matching) {
                continuation.resume()
            }
        }
    }

    // MARK: API 호출

    /// 로그인된 웹 세션으로 path 를 fetch 해서 JSON 을 돌려준다
    func fetchJSON(_ service: WebService, path: String, headers: [String: String] = [:]) async throws -> Any {
        guard await Self.isLoggedIn(service) else {
            throw UsageError("\(service.host) 웹 로그인이 안 돼 있어요")
        }
        let webView = try await readyWebView(for: service)
        let script = """
        const response = await fetch(path, { credentials: 'include', headers: headers });
        const text = await response.text();
        return JSON.stringify({ status: response.status, body: text });
        """
        let result = try await webView.callAsyncJavaScript(
            script,
            arguments: ["path": path, "headers": headers],
            in: nil,
            contentWorld: .defaultClient
        )
        guard let wrapped = result as? String,
              let envelope = try JSONSerialization.jsonObject(with: Data(wrapped.utf8)) as? [String: Any] else {
            throw UsageError("웹 응답을 읽지 못했어요")
        }
        let status = (envelope["status"] as? NSNumber)?.intValue ?? 0
        let body = envelope["body"] as? String ?? ""
        guard (200..<300).contains(status) else {
            if status == 401 || status == 403 {
                throw UsageError("\(service.host) 로그인이 만료됐거나 막혔어요 (\(status)). 다시 로그인해 주세요")
            }
            throw HTTPStatusError(status: status, body: String(body.prefix(400)))
        }
        guard let json = try? JSONSerialization.jsonObject(with: Data(body.utf8)) else {
            throw UsageError("\(service.host) 응답이 JSON 이 아니에요 (보안 확인 페이지일 수 있어요)")
        }
        return json
    }

    /// 로그인된 웹 세션으로 페이지를 열고, 그 페이지 안에서 script(비동기 JavaScript 본문)를 돌려 결과 글자를 돌려준다.
    /// API 가 따로 없고 화면에만 값이 있는 경우(Gemini 사용량 페이지)에 쓴다
    func readPage(_ service: WebService, url: URL, script: String) async throws -> String {
        guard await Self.isLoggedIn(service) else {
            throw UsageError("\(service.host) 웹 로그인이 안 돼 있어요")
        }
        let webView = pageViews[service] ?? Self.makeWebView()
        webView.navigationDelegate = self
        pageViews[service] = webView
        try await load(webView, url: url)
        let result = try await webView.callAsyncJavaScript(script, arguments: [:], in: nil, contentWorld: .defaultClient)
        guard let text = result as? String else { throw UsageError("\(service.host) 페이지를 읽지 못했어요") }
        return text
    }

    private var pageViews: [WebService: WKWebView] = [:]

    private func readyWebView(for service: WebService) async throws -> WKWebView {
        if let existing = webViews[service], !existing.isLoading, existing.url?.host == service.host {
            return existing
        }
        let webView = webViews[service] ?? Self.makeWebView()
        webView.navigationDelegate = self
        webViews[service] = webView
        try await load(webView, url: service.originPage)
        return webView
    }

    private func load(_ webView: WKWebView, url: URL) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            pendingLoads[ObjectIdentifier(webView)] = continuation
            webView.load(URLRequest(url: url))
            Task { [weak self, weak webView] in
                try? await Task.sleep(nanoseconds: 25_000_000_000)
                guard let self, let webView else { return }
                self.finishLoad(webView, error: UsageError("페이지를 불러오는 데 시간이 너무 오래 걸려요"))
            }
        }
    }

    private func finishLoad(_ webView: WKWebView, error: Error?) {
        guard let continuation = pendingLoads.removeValue(forKey: ObjectIdentifier(webView)) else { return }
        if let error {
            continuation.resume(throwing: error)
        } else {
            continuation.resume()
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        finishLoad(webView, error: nil)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        finishLoad(webView, error: error)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        finishLoad(webView, error: error)
    }
}

/// 공식 로그인 페이지를 띄우는 창. 로그인 쿠키가 생기면 자동으로 닫힌다.
/// Google·Apple 로그인은 팝업 창으로 열어 주고, 메일 로그인은 링크를 붙여 넣어 열 수 있다.
/// 그래도 안 되면 "세션 키 직접 붙여넣기" 로 claude.ai / chatgpt.com 쿠키를 넣는다.
@MainActor
final class LoginWindowController: NSObject, NSWindowDelegate, WKUIDelegate, WKNavigationDelegate {
    private static var open: [WebService: LoginWindowController] = [:]

    private let service: WebService
    private let window: NSWindow
    private let webView: WKWebView
    private let statusLabel = NSTextField(wrappingLabelWithString: "")
    private let linkField = NSTextField()
    private var pollTimer: Timer?
    private let onFinish: (Bool) -> Void
    private var finished = false
    private var popupWindows: [NSWindow] = []

    static func show(_ service: WebService, onFinish: @escaping (Bool) -> Void) {
        if let existing = open[service] {
            existing.window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        let controller = LoginWindowController(service: service, onFinish: onFinish)
        open[service] = controller
        controller.start()
    }

    private init(service: WebService, onFinish: @escaping (Bool) -> Void) {
        self.service = service
        self.onFinish = onFinish
        let frame = NSRect(x: 0, y: 0, width: 560, height: 820)
        webView = WebSessionManager.makeWebView(frame: frame)
        window = NSWindow(
            contentRect: frame,
            styleMask: [.titled, .closable, .resizable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        super.init()
        window.title = service.title
        window.isReleasedWhenClosed = false
        window.delegate = self
        webView.uiDelegate = self
        webView.navigationDelegate = self
        window.contentView = makeContent()
    }

    // MARK: 화면

    private func makeContent() -> NSView {
        let hint = NSTextField(wrappingLabelWithString: hintText)
        hint.font = .systemFont(ofSize: 12)
        hint.textColor = .secondaryLabelColor

        let importButton = NSButton(title: "브라우저에서 가져오기", target: self, action: #selector(importFromBrowser))
        importButton.bezelStyle = .rounded
        importButton.keyEquivalent = "\r"   // 기본 버튼
        let pasteButton = NSButton(title: "세션 키 직접 붙여넣기…", target: self, action: #selector(pasteSessionKey))
        pasteButton.bezelStyle = .rounded
        let buttons = NSStackView(views: [importButton, pasteButton])
        buttons.spacing = 8

        linkField.placeholderString = "메일로 받은 로그인 링크 붙여넣기"
        linkField.target = self
        linkField.action = #selector(openPastedLink)
        let openButton = NSButton(title: "열기", target: self, action: #selector(openPastedLink))
        openButton.bezelStyle = .rounded
        let linkRow = NSStackView(views: [linkField, openButton])
        linkRow.spacing = 8
        linkField.setContentHuggingPriority(.defaultLow, for: .horizontal)

        statusLabel.font = .systemFont(ofSize: 12)
        statusLabel.textColor = .systemOrange
        statusLabel.isHidden = true

        var rows: [NSView] = [hint, buttons]
        if service == .claude { rows.append(linkRow) }
        rows.append(statusLabel)
        let panel = NSStackView(views: rows)
        panel.orientation = .vertical
        panel.alignment = .leading
        panel.spacing = 8
        panel.edgeInsets = NSEdgeInsets(top: 12, left: 14, bottom: 12, right: 14)
        for row in rows {
            row.widthAnchor.constraint(equalTo: panel.widthAnchor, constant: -28).isActive = true
        }

        let separator = NSBox()
        separator.boxType = .separator

        let container = NSStackView(views: [panel, separator, webView])
        container.orientation = .vertical
        container.spacing = 0
        container.alignment = .leading
        for view in [panel, separator, webView] as [NSView] {
            view.widthAnchor.constraint(equalTo: container.widthAnchor).isActive = true
        }
        webView.setContentHuggingPriority(.defaultLow, for: .vertical)
        webView.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        return container
    }

    private var hintText: String {
        switch service {
        case .claude:
            return """
            Chrome·웨일·Safari 등에서 claude.ai 에 이미 로그인돼 있으면 「브라우저에서 가져오기」만 누르면 돼요 (키체인 허용 창이 뜨면 「허용」).
            직접 로그인하려면 아래 창을 쓰세요. 단, Google 로그인은 앱 안 창에서 막힐 수 있어요 — 그때는 메일 로그인 링크를 오른쪽 클릭 → 링크 복사 후 아래 칸에 붙여 넣거나, 「브라우저에서 가져오기」를 쓰세요.
            """
        case .chatgpt:
            return """
            Chrome·웨일·Safari 등에서 chatgpt.com 에 이미 로그인돼 있으면 「브라우저에서 가져오기」만 누르면 돼요.
            직접 로그인하려면 아래 창을 쓰세요. Google 로그인이 막히면 「브라우저에서 가져오기」나 「세션 키 직접 붙여넣기」를 쓰세요.
            """
        case .gemini:
            return """
            웨일 · 크롬 · Safari 에서 gemini.google.com 에 이미 로그인돼 있으면 「브라우저에서 가져오기」만 누르면 돼요 (키체인 허용 창이 뜨면 「허용」).
            Google 은 앱 안 창에서 로그인을 막는 경우가 많아요. 막히면 「브라우저에서 가져오기」를 쓰세요.
            """
        }
    }

    private func showStatus(_ text: String, isError: Bool = true) {
        statusLabel.stringValue = text
        statusLabel.textColor = isError ? .systemOrange : .systemGreen
        statusLabel.isHidden = false
    }

    private func start() {
        webView.load(URLRequest(url: service.loginURL))
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        let timer = Timer(timeInterval: 1.5, target: self, selector: #selector(poll), userInfo: nil, repeats: true)
        RunLoop.main.add(timer, forMode: .common)
        pollTimer = timer
    }

    // MARK: 동작

    @objc private func importFromBrowser() {
        showStatus("브라우저에서 쿠키를 가져오는 중…", isError: false)
        Task { @MainActor in
            do {
                let browser = try await WebSessionManager.importFromBrowser(service)
                showStatus("\(browser) 에서 가져왔어요. 연결하는 중…", isError: false)
                complete(success: true)
            } catch {
                showStatus(error.localizedDescription)
            }
        }
    }

    @objc private func pasteSessionKey() {
        let alert = NSAlert()
        alert.messageText = "세션 키 붙여넣기"
        alert.informativeText = service == .claude
            ? "Chrome 에서 claude.ai 를 열고 개발자 도구(⌥⌘I) → Application → Cookies → https://claude.ai 의 sessionKey 값(sk-ant-sid…)을 복사해 붙여 넣으세요. Cookie 헤더 전체도 돼요."
            : "Chrome 에서 chatgpt.com 을 열고 개발자 도구(⌥⌘I) → Network 에서 아무 요청의 Cookie 헤더 전체를 복사해 붙여 넣으세요."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 380, height: 24))
        field.placeholderString = service == .claude ? "sk-ant-sid…" : "Cookie 헤더"
        alert.accessoryView = field
        alert.addButton(withTitle: "연결")
        alert.addButton(withTitle: "취소")
        alert.window.initialFirstResponder = field
        alert.beginSheetModal(for: window) { [weak self] response in
            guard let self, response == .alertFirstButtonReturn else { return }
            let text = field.stringValue
            Task { @MainActor in
                do {
                    try await WebSessionManager.installPasted(text, for: self.service)
                    self.complete(success: true)
                } catch {
                    self.showStatus(error.localizedDescription)
                }
            }
        }
    }

    @objc private func openPastedLink() {
        let text = linkField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: text), let host = url.host, host.hasSuffix(service.host) || host.hasSuffix("anthropic.com") else {
            showStatus("\(service.host) 로 시작하는 로그인 링크를 붙여 넣어 주세요.")
            return
        }
        statusLabel.isHidden = true
        webView.load(URLRequest(url: url))
    }

    @objc private func poll() {
        Task { @MainActor [weak self] in
            guard let self, !self.finished else { return }
            if await WebSessionManager.isLoggedIn(self.service) {
                self.complete(success: true)
            }
        }
    }

    private func complete(success: Bool) {
        guard !finished else { return }
        finished = true
        pollTimer?.invalidate()
        pollTimer = nil
        for popup in popupWindows { popup.close() }
        popupWindows.removeAll()
        window.delegate = nil
        window.close()
        Self.open[service] = nil
        onFinish(success)
    }

    func windowWillClose(_ notification: Notification) {
        guard let closing = notification.object as? NSWindow else { return }
        if closing === window {
            complete(success: false)
        } else {
            popupWindows.removeAll { $0 === closing }
        }
    }

    // MARK: 팝업 (Google · Apple 로그인 창)

    /// 팝업은 같은 설정으로 만든 새 웹뷰를 돌려줘야 window.opener 가 살아 있어서 로그인이 끝까지 진행된다
    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        let frame = NSRect(x: 0, y: 0, width: 480, height: 640)
        let popup = WKWebView(frame: frame, configuration: configuration)
        popup.customUserAgent = WebSessionManager.safariUserAgent
        popup.uiDelegate = self
        let popupWindow = NSWindow(
            contentRect: frame,
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        popupWindow.title = "로그인"
        popupWindow.isReleasedWhenClosed = false
        popupWindow.contentView = popup
        popupWindow.delegate = self
        popupWindow.center()
        popupWindow.makeKeyAndOrderFront(nil)
        popupWindows.append(popupWindow)
        return popup
    }

    func webViewDidClose(_ webView: WKWebView) {
        if let popupWindow = popupWindows.first(where: { $0.contentView === webView }) {
            popupWindow.close()
        }
    }

    // MARK: 앱 안 로그인이 막혔을 때 안내

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        Task { @MainActor [weak self] in
            guard let self, !self.finished else { return }
            if await WebSessionManager.isLoggedIn(self.service) {
                self.complete(success: true)
            }
        }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        let code = (error as NSError).code
        guard code != NSURLErrorCancelled else { return }
        showStatus("페이지를 열지 못했어요: \(error.localizedDescription)")
    }
}
