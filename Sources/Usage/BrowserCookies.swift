import Foundation
import CommonCrypto
import SQLite3

/// 브라우저에 이미 로그인된 세션 쿠키를 읽어 온다.
///
/// 앱 안 WebView 로그인은 Google 이 임베디드 WebView 를 막아서(2021년 보안 정책) 자주 실패한다.
/// 그래서 이미 claude.ai / chatgpt.com 에 로그인돼 있는 브라우저의 쿠키를 그대로 가져온다.
/// - Chrome 계열: SQLite 쿠키 DB + 키체인 "Safe Storage" 키로 AES 복호화
/// - Safari: Cookies.binarycookies 바이너리 파싱 (전체 디스크 접근 권한이 있어야 읽히는 경로가 있음)
///
/// TouchForge 본체는 샌드박스가 아니라서 홈 폴더의 쿠키 파일을 읽을 수 있다.
enum BrowserCookies {
    /// 찾은 쿠키 하나
    struct Found {
        let name: String
        let value: String
        let browser: String
    }

    /// 지원하는 Chrome 계열 브라우저
    private struct Chromium {
        let name: String
        let folder: String       // ~/Library/Application Support/ 아래 폴더
        let keychainService: String
        let keychainAccount: String
    }

    private static let chromiums: [Chromium] = [
        Chromium(name: "Chrome", folder: "Google/Chrome", keychainService: "Chrome Safe Storage", keychainAccount: "Chrome"),
        Chromium(name: "Whale", folder: "Naver/Whale", keychainService: "Whale Safe Storage", keychainAccount: "Whale"),
        Chromium(name: "Brave", folder: "BraveSoftware/Brave-Browser", keychainService: "Brave Safe Storage", keychainAccount: "Brave"),
        Chromium(name: "Edge", folder: "Microsoft Edge", keychainService: "Microsoft Edge Safe Storage", keychainAccount: "Microsoft Edge"),
        Chromium(name: "Arc", folder: "Arc/User Data", keychainService: "Arc Safe Storage", keychainAccount: "Arc"),
        Chromium(name: "Vivaldi", folder: "Vivaldi", keychainService: "Vivaldi Safe Storage", keychainAccount: "Vivaldi"),
        Chromium(name: "Opera", folder: "com.operasoftware.Opera", keychainService: "Opera Safe Storage", keychainAccount: "Opera"),
        Chromium(name: "Chromium", folder: "Chromium", keychainService: "Chromium Safe Storage", keychainAccount: "Chromium"),
    ]

    // MARK: 공개 API

    /// 주어진 서비스의 로그인 쿠키를 브라우저들에서 찾는다. 먼저 찾은 것을 돌려준다.
    /// 세션 쿠키(sessionCookiePrefixes) 가 있는 쿠키 묶음을 반환.
    static func find(_ service: WebService) -> [Found] {
        for chromium in chromiums {
            if let cookies = chromiumCookies(chromium, service: service),
               cookies.contains(where: { found in service.sessionCookiePrefixes.contains { found.name.hasPrefix($0) } }) {
                return cookies
            }
        }
        if let cookies = safariCookies(service),
           cookies.contains(where: { found in service.sessionCookiePrefixes.contains { found.name.hasPrefix($0) } }) {
            return cookies
        }
        return []
    }

    // MARK: Chrome 계열

    private static func chromiumCookies(_ browser: Chromium, service: WebService) -> [Found]? {
        let base = Paths.home.appendingPathComponent("Library/Application Support/\(browser.folder)")
        guard FileManager.default.fileExists(atPath: base.path) else { return nil }

        // 프로필별 Cookies 파일 위치 (옛 위치와 새 위치 둘 다)
        var dbPaths: [URL] = []
        // 프로필 폴더들 + 브라우저 폴더 자체(Opera 는 프로필 폴더 없이 바로 둔다)
        let profiles = [""] + ((try? FileManager.default.contentsOfDirectory(atPath: base.path)) ?? [])
        for profile in profiles {
            let dir = profile.isEmpty ? base : base.appendingPathComponent(profile)
            for candidate in ["Cookies", "Network/Cookies"] {
                let path = dir.appendingPathComponent(candidate)
                if FileManager.default.fileExists(atPath: path.path) { dbPaths.append(path) }
            }
        }
        guard !dbPaths.isEmpty else { return nil }

        guard let key = chromiumKey(service: browser.keychainService, account: browser.keychainAccount) else {
            return nil  // 키체인 접근을 거부했거나 브라우저가 안 깔림
        }

        for dbPath in dbPaths {
            if let rows = readCookieDB(dbPath, host: service.cookieDomain, exactHosts: service.exactCookieHosts),
               let decrypted = decryptRows(rows, key: key, browser: browser.name),
               !decrypted.isEmpty {
                return decrypted
            }
        }
        return nil
    }

    /// 키체인 "<Browser> Safe Storage" 비밀번호 → PBKDF2 로 AES 키 유도
    private static func chromiumKey(service: String, account: String) -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let password = item as? Data else { return nil }

        // Chromium macOS: salt "saltysalt", 1003 라운드, 16바이트, SHA1
        var key = Data(count: 16)
        let salt = Data("saltysalt".utf8)
        let status = key.withUnsafeMutableBytes { keyBytes in
            password.withUnsafeBytes { passwordBytes in
                salt.withUnsafeBytes { saltBytes in
                    CCKeyDerivationPBKDF(
                        CCPBKDFAlgorithm(kCCPBKDF2),
                        passwordBytes.bindMemory(to: Int8.self).baseAddress, password.count,
                        saltBytes.bindMemory(to: UInt8.self).baseAddress, salt.count,
                        CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA1),
                        1003,
                        keyBytes.bindMemory(to: UInt8.self).baseAddress, 16
                    )
                }
            }
        }
        return status == kCCSuccess ? key : nil
    }

    private struct EncryptedCookie {
        let name: String
        let plainValue: String
        let encrypted: Data
    }

    /// 쿠키 DB 를 임시로 복사해서(브라우저가 잠가 둘 수 있음) 읽는다
    private static func readCookieDB(_ path: URL, host: String, exactHosts: [String]? = nil) -> [EncryptedCookie]? {
        let temp = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("tf-cookies-\(UUID().uuidString).db")
        defer { try? FileManager.default.removeItem(at: temp) }
        do {
            try FileManager.default.copyItem(at: path, to: temp)
        } catch {
            return nil
        }

        var db: OpaquePointer?
        guard sqlite3_open_v2(temp.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else {
            sqlite3_close(db)
            return nil
        }
        defer { sqlite3_close(db) }

        let sql = "SELECT name, value, encrypted_value, host_key FROM cookies WHERE host_key LIKE ?"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_finalize(stmt) }

        let pattern = "%\(host)"
        sqlite3_bind_text(stmt, 1, pattern, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))

        var cookies: [EncryptedCookie] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            let name = sqlite3_column_text(stmt, 0).map { String(cString: $0) } ?? ""
            let plain = sqlite3_column_text(stmt, 1).map { String(cString: $0) } ?? ""
            var encrypted = Data()
            if let blob = sqlite3_column_blob(stmt, 2) {
                let length = Int(sqlite3_column_bytes(stmt, 2))
                encrypted = Data(bytes: blob, count: length)
            }
            let hostKey = sqlite3_column_text(stmt, 3).map { String(cString: $0) } ?? ""
            if let exactHosts, !exactHosts.contains(hostKey) { continue }
            if !name.isEmpty { cookies.append(EncryptedCookie(name: name, plainValue: plain, encrypted: encrypted)) }
        }
        return cookies
    }

    private static func decryptRows(_ rows: [EncryptedCookie], key: Data, browser: String) -> [Found]? {
        var result: [Found] = []
        for row in rows {
            let value: String?
            if !row.plainValue.isEmpty {
                value = row.plainValue                       // 옛 브라우저는 평문
            } else if !row.encrypted.isEmpty {
                value = decryptChromiumValue(row.encrypted, key: key)
            } else {
                value = nil
            }
            if let value, !value.isEmpty {
                result.append(Found(name: row.name, value: value, browser: browser))
            }
        }
        return result.isEmpty ? nil : result
    }

    /// Chromium "v10" 쿠키 복호화: AES-128-CBC, IV 는 공백 16바이트
    private static func decryptChromiumValue(_ encrypted: Data, key: Data) -> String? {
        guard encrypted.count > 3 else { return nil }
        let prefix = String(decoding: encrypted.prefix(3), as: UTF8.self)
        guard prefix == "v10" || prefix == "v11" else {
            // 접두사가 없으면 이미 평문일 수 있음
            return String(data: encrypted, encoding: .utf8)
        }
        let payload = encrypted.dropFirst(3)
        let iv = Data(repeating: 0x20, count: 16)   // 공백 문자 16개

        var output = Data(count: payload.count + kCCBlockSizeAES128)
        let outputCapacity = output.count
        let keyCount = key.count
        let payloadCount = payload.count
        var moved = 0
        let status = output.withUnsafeMutableBytes { outBytes in
            payload.withUnsafeBytes { inBytes in
                iv.withUnsafeBytes { ivBytes in
                    key.withUnsafeBytes { keyBytes in
                        CCCrypt(
                            CCOperation(kCCDecrypt),
                            CCAlgorithm(kCCAlgorithmAES),
                            CCOptions(kCCOptionPKCS7Padding),
                            keyBytes.baseAddress, keyCount,
                            ivBytes.baseAddress,
                            inBytes.baseAddress, payloadCount,
                            outBytes.baseAddress, outputCapacity,
                            &moved
                        )
                    }
                }
            }
        }
        guard status == kCCSuccess else { return nil }
        output.removeSubrange(moved..<output.count)

        // Chrome 130+ macOS 는 복호화 결과 앞에 32바이트 도메인 해시를 붙인다.
        // 앞 32바이트가 보이지 않는 바이트면 건너뛴다.
        if output.count > 32 {
            let head = output.prefix(32)
            let printable = head.allSatisfy { $0 >= 0x20 && $0 < 0x7f }
            if !printable {
                output.removeFirst(32)
            }
        }
        return String(data: output, encoding: .utf8)
    }

    // MARK: Safari

    /// Safari 의 Cookies.binarycookies 를 읽는다. 컨테이너 경로는 전체 디스크 접근 권한이 필요할 수 있다.
    private static func safariCookies(_ service: WebService) -> [Found]? {
        let paths = [
            Paths.home.appendingPathComponent("Library/Containers/com.apple.Safari/Data/Library/Cookies/Cookies.binarycookies"),
            Paths.home.appendingPathComponent("Library/Cookies/Cookies.binarycookies"),
        ]
        for path in paths {
            guard let data = try? Data(contentsOf: path) else { continue }
            let cookies = parseBinaryCookies(data, host: service.cookieDomain, exactHosts: service.exactCookieHosts)
            if !cookies.isEmpty { return cookies }
        }
        return nil
    }

    /// Safari binarycookies 포맷 파서 (필요한 부분만)
    private static func parseBinaryCookies(_ data: Data, host: String, exactHosts: [String]? = nil) -> [Found] {
        func u32be(_ offset: Int) -> Int? {
            guard offset + 4 <= data.count else { return nil }
            return (Int(data[offset]) << 24) | (Int(data[offset + 1]) << 16) | (Int(data[offset + 2]) << 8) | Int(data[offset + 3])
        }
        func u32le(_ offset: Int) -> Int? {
            guard offset + 4 <= data.count else { return nil }
            return Int(data[offset]) | (Int(data[offset + 1]) << 8) | (Int(data[offset + 2]) << 16) | (Int(data[offset + 3]) << 24)
        }
        func cString(_ offset: Int) -> String? {
            guard offset >= 0, offset < data.count else { return nil }
            var end = offset
            while end < data.count, data[end] != 0 { end += 1 }
            return String(decoding: data[offset..<end], as: UTF8.self)
        }

        guard data.count > 8, data[0] == 0x63, data[1] == 0x6f, data[2] == 0x6f, data[3] == 0x6b,  // "cook"
              let pageCount = u32be(4) else { return [] }

        var pageSizes: [Int] = []
        var cursor = 8
        for _ in 0..<pageCount {
            guard let size = u32be(cursor) else { return [] }
            pageSizes.append(size)
            cursor += 4
        }

        var found: [Found] = []
        var pageStart = cursor
        for size in pageSizes {
            let page = pageStart
            pageStart += size
            guard let numCookies = u32le(page + 4) else { continue }
            for index in 0..<numCookies {
                guard let cookieOffset = u32le(page + 8 + index * 4) else { continue }
                let base = page + cookieOffset
                guard let urlOffset = u32le(base + 16),
                      let nameOffset = u32le(base + 20),
                      let valueOffset = u32le(base + 28) else { continue }
                guard let url = cString(base + urlOffset) else { continue }
                let domain = url.hasPrefix(".") ? String(url.dropFirst()) : url
                guard domain.hasSuffix(host) else { continue }
                if let exactHosts, !exactHosts.contains(url) { continue }
                guard let name = cString(base + nameOffset),
                      let value = cString(base + valueOffset),
                      !name.isEmpty, !value.isEmpty else { continue }
                found.append(Found(name: name, value: value, browser: "Safari"))
            }
        }
        return found
    }
}
