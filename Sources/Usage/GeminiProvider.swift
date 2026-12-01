import Foundation

/// Gemini CLI 한도 (모델별 일일 요청 한도)
/// - CLI 계정: ~/.gemini/oauth_creds.json → cloudcode-pa.googleapis.com
///   loadCodeAssist(요금제·프로젝트) → retrieveUserQuota(모델별 남은 비율)
enum GeminiProvider {
    private static let base = "https://cloudcode-pa.googleapis.com/v1internal"

    /// 갱신한 토큰은 메모리에만 둔다 (Gemini CLI 파일은 건드리지 않음)
    private static var refreshedToken: (token: String, expiresAt: Date)?
    private static var clientCredentials: (id: String, secret: String)?
    private static let lock = NSLock()

    static func fetchCLI() async throws -> ProviderSnapshot {
        let credsURL = Paths.home.appendingPathComponent(".gemini/oauth_creds.json")
        guard let data = try? Data(contentsOf: credsURL),
              let creds = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw UsageError("Gemini CLI 로그인 정보(~/.gemini/oauth_creds.json)가 없어요. 터미널에서 gemini 실행 후 Google 로 로그인해 주세요")
        }
        let email = (creds["id_token"] as? String).flatMap { JSONValue.jwtPayload($0)?["email"] as? String }
        let token = try await validAccessToken(creds)

        // 1) 요금제 + 프로젝트
        let load = try await post("loadCodeAssist", token: token, body: [
            "metadata": ["ideType": "GEMINI_CLI", "pluginType": "GEMINI"],
        ])
        let plan = planLabel(load)
        var project: String?
        if let value = load["cloudaicompanionProject"] as? String {
            project = value
        } else if let value = (load["cloudaicompanionProject"] as? [String: Any])?["id"] as? String {
            project = value
        }
        let unsupportedClient = (load["ineligibleTiers"] as? [[String: Any]])?
            .contains { ($0["reasonCode"] as? String) == "UNSUPPORTED_CLIENT" } ?? false

        // 2) 모델별 한도
        let quotaBody: [String: Any] = project.map { ["project": $0] } ?? [:]
        let quota: [String: Any]
        do {
            quota = try await post("retrieveUserQuota", token: token, body: quotaBody)
        } catch let error as HTTPStatusError where error.status == 403 {
            if unsupportedClient || error.body.contains("SUBSCRIPTION_REQUIRED") {
                throw UsageError("Google 이 2026-06-18 부터 개인·AI Pro·Ultra 계정의 Gemini CLI 로그인을 끝내서 한도를 읽을 수 없어요 (Workspace·Standard 계정만 지원)")
            }
            throw error
        }

        let windows = parseBuckets(quota)
        guard !windows.isEmpty else { throw UsageError("Gemini 응답에 한도 정보가 없어요") }
        return ProviderSnapshot(
            provider: .gemini, windows: windows, plan: plan, account: email,
            source: .cliAccount, fetchedAt: Date(), error: nil
        )
    }

    private static func post(_ method: String, token: String, body: [String: Any]) async throws -> [String: Any] {
        let request = HTTP.request("\(base):\(method)", method: "POST", bearer: token, jsonBody: body)
        guard let json = try await HTTP.json(request) as? [String: Any] else {
            throw UsageError("Gemini \(method) 응답 형식을 알 수 없어요")
        }
        return json
    }

    private static func planLabel(_ load: [String: Any]) -> String? {
        if let name = (load["paidTier"] as? [String: Any])?["name"] as? String, !name.isEmpty { return name }
        let tier = load["currentTier"] as? [String: Any]
        switch tier?["id"] as? String {
        case "standard-tier": return "Standard"
        case "free-tier": return "Free"
        case "legacy-tier": return "Legacy"
        default: return tier?["name"] as? String
        }
    }

    /// 모델별로 가장 적게 남은 버킷을 골라 사용률로 바꾼다 (Pro → Flash → Flash Lite 순)
    static func parseBuckets(_ quota: [String: Any]) -> [UsageWindow] {
        guard let buckets = quota["buckets"] as? [[String: Any]] else { return [] }
        var lowest: [String: (fraction: Double, reset: Date?)] = [:]
        for bucket in buckets {
            guard let model = bucket["modelId"] as? String,
                  let fraction = JSONValue.double(bucket["remainingFraction"]) else { continue }
            let reset = JSONValue.date(bucket["resetTime"])
            if let current = lowest[model], current.fraction <= fraction { continue }
            lowest[model] = (fraction, reset)
        }
        func rank(_ model: String) -> Int {
            let name = model.lowercased()
            if name.contains("flash-lite") { return 2 }
            if name.contains("flash") { return 1 }
            if name.contains("pro") { return 0 }
            return 3
        }
        return lowest
            .sorted { lhs, rhs in
                rank(lhs.key) != rank(rhs.key) ? rank(lhs.key) < rank(rhs.key) : lhs.key > rhs.key
            }
            .prefix(5)
            .map { model, value in
                UsageWindow(
                    id: model,
                    title: prettyModel(model),
                    usedPercent: max(0, min(100, (1 - value.fraction) * 100)),
                    resetsAt: value.reset,
                    windowMinutes: nil
                )
            }
    }

    static func prettyModel(_ id: String) -> String {
        id.split(separator: "-").map { part -> String in
            let text = String(part)
            return text.first?.isLetter == true ? text.prefix(1).uppercased() + text.dropFirst() : text
        }.joined(separator: " ")
    }

    // MARK: 토큰

    private static func validAccessToken(_ creds: [String: Any]) async throws -> String {
        guard let token = creds["access_token"] as? String, !token.isEmpty else {
            throw UsageError("Gemini CLI 로그인 정보에 토큰이 없어요")
        }
        let expiry = JSONValue.date(creds["expiry_date"])
        if let expiry, expiry > Date().addingTimeInterval(60) {
            return token
        }
        if let memo = cachedToken(), memo.expiresAt > Date().addingTimeInterval(60) {
            return memo.token
        }
        guard let refresh = creds["refresh_token"] as? String else {
            throw UsageError("Gemini 토큰이 만료됐어요. 터미널에서 gemini 를 한 번 실행해 주세요")
        }
        guard let client = findClientCredentials() else {
            throw UsageError("Gemini 토큰이 만료됐어요. gemini 를 한 번 실행하면 갱신돼요 (설치된 Gemini CLI 를 찾지 못해 직접 갱신할 수 없어요)")
        }
        var request = URLRequest(url: URL(string: "https://oauth2.googleapis.com/token")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        let form: [(String, String)] = [
            ("client_id", client.id),
            ("client_secret", client.secret),
            ("refresh_token", refresh),
            ("grant_type", "refresh_token"),
        ]
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        request.httpBody = form
            .map { "\($0.0)=\($0.1.addingPercentEncoding(withAllowedCharacters: allowed) ?? $0.1)" }
            .joined(separator: "&")
            .data(using: .utf8)
        guard let json = try await HTTP.json(request) as? [String: Any],
              let newToken = json["access_token"] as? String else {
            throw UsageError("Gemini 토큰 갱신에 실패했어요")
        }
        let expiresIn = JSONValue.double(json["expires_in"]) ?? 3_000
        storeToken(newToken, expiresAt: Date().addingTimeInterval(expiresIn))
        return newToken
    }

    // 잠금은 동기 함수 안에서만 (async 안에서 NSLock 직접 쓰지 않기)
    private static func cachedToken() -> (token: String, expiresAt: Date)? {
        lock.lock()
        defer { lock.unlock() }
        return refreshedToken
    }

    private static func storeToken(_ token: String, expiresAt: Date) {
        lock.lock()
        defer { lock.unlock() }
        refreshedToken = (token, expiresAt)
    }

    /// 설치된 Gemini CLI 패키지 안에서 OAuth 클라이언트 ID/secret 을 찾는다
    static func findClientCredentials() -> (id: String, secret: String)? {
        lock.lock()
        let memo = clientCredentials
        lock.unlock()
        if let memo { return memo }

        let env = ProcessInfo.processInfo.environment
        if let id = env["GEMINI_OAUTH_CLIENT_ID"], let secret = env["GEMINI_OAUTH_CLIENT_SECRET"] {
            return (id, secret)
        }

        let fileManager = FileManager.default
        let home = SharedStore.realHome
        var roots = [
            "/opt/homebrew/lib/node_modules/@google/gemini-cli",
            "/usr/local/lib/node_modules/@google/gemini-cli",
            "\(home)/.npm-global/lib/node_modules/@google/gemini-cli",
            "\(home)/.bun/install/global/node_modules/@google/gemini-cli",
        ]
        let nvm = "\(home)/.nvm/versions/node"
        for version in (try? fileManager.contentsOfDirectory(atPath: nvm)) ?? [] {
            roots.append("\(nvm)/\(version)/lib/node_modules/@google/gemini-cli")
        }
        for cellar in ["/opt/homebrew/Cellar/gemini-cli", "/usr/local/Cellar/gemini-cli"] {
            for version in (try? fileManager.contentsOfDirectory(atPath: cellar)) ?? [] {
                roots.append("\(cellar)/\(version)/libexec/lib/node_modules/@google/gemini-cli")
            }
        }

        for root in roots where fileManager.fileExists(atPath: root) {
            if let found = scanForClient(root: root) {
                lock.lock()
                clientCredentials = found
                lock.unlock()
                return found
            }
        }
        return nil
    }

    private static func scanForClient(root: String) -> (id: String, secret: String)? {
        guard let enumerator = FileManager.default.enumerator(atPath: root) else { return nil }
        var candidates: [String] = []
        var others: [String] = []
        while let relative = enumerator.nextObject() as? String {
            guard relative.hasSuffix(".js") else { continue }
            if relative.contains("oauth2") { candidates.append(relative) } else if relative.contains("bundle") || relative.contains("chunk") { others.append(relative) }
            if candidates.count + others.count > 400 { break }
        }
        let idPattern = #"OAUTH_CLIENT_ID\s*=\s*['"]([^'"]+)['"]"#
        let secretPattern = #"OAUTH_CLIENT_SECRET\s*=\s*['"]([^'"]+)['"]"#
        for relative in candidates + others {
            let path = (root as NSString).appendingPathComponent(relative)
            let size = (try? FileManager.default.attributesOfItem(atPath: path)[.size] as? NSNumber)?.intValue ?? 0
            guard size < 40_000_000, let text = try? String(contentsOfFile: path, encoding: .utf8) else { continue }
            guard text.contains("OAUTH_CLIENT_SECRET") else { continue }
            if let id = firstMatch(idPattern, in: text), let secret = firstMatch(secretPattern, in: text) {
                return (id, secret)
            }
        }
        return nil
    }

    private static func firstMatch(_ pattern: String, in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              match.numberOfRanges > 1,
              let range = Range(match.range(at: 1), in: text) else { return nil }
        return String(text[range])
    }
}

// MARK: - 웹 로그인 (gemini.google.com/usage)

extension GeminiProvider {
    static let usageURL = URL(string: "https://gemini.google.com/usage")!

    /// 사용량 페이지에서 "현재 사용량"(5시간)과 "주간 한도" 칸을 찾아 글자를 돌려준다.
    /// 칸은 data-testid="current-usage" / "weekly-usage" 로 표시돼 있다 (2026-12 기준)
    static let usagePageScript = """
    const pick = () => ({
        current: document.querySelector('[data-testid="current-usage"]'),
        weekly: document.querySelector('[data-testid="weekly-usage"]'),
    });
    for (let i = 0; i < 60; i++) {
        const found = pick();
        if (found.current || found.weekly) {
            await new Promise(r => setTimeout(r, 300));
            const again = pick();
            const header = (document.querySelector('h1') || {}).parentElement;
            return JSON.stringify({
                current: again.current ? again.current.innerText : null,
                weekly: again.weekly ? again.weekly.innerText : null,
                header: header ? header.innerText : '',
                page: location.host + location.pathname,
            });
        }
        if (location.host.startsWith('accounts.')) break;
        await new Promise(r => setTimeout(r, 250));
    }
    return JSON.stringify({ page: location.host + location.pathname, title: document.title });
    """

    @MainActor
    static func fetchWeb(_ web: WebSessionManager) async throws -> ProviderSnapshot {
        if await !WebSessionManager.isLoggedIn(.gemini) {
            try await WebSessionManager.importFromBrowser(.gemini)
        }
        let text = try await web.readPage(.gemini, url: usageURL, script: usagePageScript)
        guard let json = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any] else {
            throw UsageError("Gemini 사용량 페이지를 읽지 못했어요")
        }
        let page = json["page"] as? String ?? ""
        if page.hasPrefix("accounts.") {
            throw UsageError("Google 로그인이 만료됐어요. 「브라우저에서 가져오기」를 다시 눌러 주세요")
        }
        var windows: [UsageWindow] = []
        if let current = json["current"] as? String, let window = parseUsageCard(current, id: "five_hour", title: "5시간", minutes: 300) {
            windows.append(window)
        }
        if let weekly = json["weekly"] as? String, let window = parseUsageCard(weekly, id: "weekly", title: "주간", minutes: 10_080) {
            windows.append(window)
        }
        guard !windows.isEmpty else {
            throw UsageError("Gemini 사용량 페이지에서 한도를 찾지 못했어요 (\(page))")
        }
        return ProviderSnapshot(
            provider: .gemini, windows: windows, plan: planLabel(fromHeader: json["header"] as? String ?? ""),
            account: nil, source: .webLogin, fetchedAt: Date(), error: nil
        )
    }

    /// "현재 사용량\ninfo\n12% 사용됨\n오전 12:09에 초기화" 같은 칸 글자를 읽는다
    static func parseUsageCard(_ text: String, id: String, title: String, minutes: Int, now: Date = Date()) -> UsageWindow? {
        guard let percentText = firstMatch(#"(\d+(?:[.,]\d+)?)\s*%"#, in: text),
              let percent = Double(percentText.replacingOccurrences(of: ",", with: ".")) else { return nil }
        let resetLine = text.components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { $0.contains("초기화") || $0.lowercased().contains("reset") }
        return UsageWindow(
            id: id, title: title, usedPercent: min(100, max(0, percent)),
            resetsAt: resetLine.flatMap { parseResetTime($0, now: now) },
            windowMinutes: minutes
        )
    }

    /// "오전 12:09에 초기화" / "12월 8일 오후 6:09에 초기화" / "Resets at 12:09 AM" / "Resets Dec 8, 6:09 PM"
    static func parseResetTime(_ line: String, now: Date = Date()) -> Date? {
        let calendar = Calendar.current
        var hour: Int?
        var minute: Int?
        var month: Int?
        var day: Int?

        let korean = try? NSRegularExpression(pattern: #"(?:(\d{1,2})월\s*(\d{1,2})일\s*)?(오전|오후)\s*(\d{1,2}):(\d{2})"#)
        let english = try? NSRegularExpression(pattern: #"(?:([A-Za-z]{3})[a-z]*\.?\s+(\d{1,2}),?\s+(?:at\s+)?)?(\d{1,2}):(\d{2})\s*([AaPp])\.?[Mm]"#)
        let range = NSRange(line.startIndex..., in: line)
        func group(_ match: NSTextCheckingResult, _ index: Int) -> String? {
            guard let r = Range(match.range(at: index), in: line) else { return nil }
            return String(line[r])
        }
        if let match = korean?.firstMatch(in: line, range: range) {
            month = group(match, 1).flatMap(Int.init)
            day = group(match, 2).flatMap(Int.init)
            let pm = group(match, 3) == "오후"
            guard let h = group(match, 4).flatMap(Int.init), let m = group(match, 5).flatMap(Int.init) else { return nil }
            hour = (h % 12) + (pm ? 12 : 0)
            minute = m
        } else if let match = english?.firstMatch(in: line, range: range) {
            if let name = group(match, 1)?.lowercased() {
                let names = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]
                month = names.firstIndex(of: name).map { $0 + 1 }
            }
            day = group(match, 2).flatMap(Int.init)
            let pm = group(match, 5)?.lowercased() == "p"
            guard let h = group(match, 3).flatMap(Int.init), let m = group(match, 4).flatMap(Int.init) else { return nil }
            hour = (h % 12) + (pm ? 12 : 0)
            minute = m
        } else {
            return nil
        }

        var components = calendar.dateComponents([.year, .month, .day], from: now)
        if let month, let day {
            components.month = month
            components.day = day
        }
        components.hour = hour
        components.minute = minute
        components.second = 0
        guard var date = calendar.date(from: components) else { return nil }
        // 날짜 없이 시각만 있으면 지난 시각은 다음 날, 날짜가 있는데 지났으면 다음 해
        if date < now.addingTimeInterval(-60) {
            if month == nil {
                date = calendar.date(byAdding: .day, value: 1, to: date) ?? date
            } else {
                date = calendar.date(byAdding: .year, value: 1, to: date) ?? date
            }
        }
        return date
    }

    /// 제목 옆 "PRO" / "ULTRA" / "PLUS" 표시
    static func planLabel(fromHeader header: String) -> String? {
        for (token, label) in [("ULTRA", "Ultra"), ("PRO", "Pro"), ("PLUS", "Plus")] {
            if header.range(of: #"\b\#(token)\b"#, options: .regularExpression) != nil { return label }
        }
        return nil
    }
}
