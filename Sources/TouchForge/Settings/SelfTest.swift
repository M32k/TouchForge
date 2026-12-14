import AppKit
import SwiftUI

/// 검사에서 바인딩 값을 담아 두는 상자
private final class Box<T> {
    var value: T
    init(_ value: T) { self.value = value }
}

/// CI 에서 돌리는 자체 검사
///   TouchForge --selftest          설정 저장·불러오기와 설정 화면 동작을 검사 (실패하면 종료 코드 1)
///   TouchForge --snapshot <폴더>   설정 창을 실제로 그려 PNG 로 저장
@MainActor
enum SelfTest {
    private static var failures = 0
    private static var passes = 0

    private static func check(_ condition: @autoclosure () -> Bool, _ name: String) {
        if condition() {
            passes += 1
            print("  ✓ \(name)")
        } else {
            failures += 1
            print("  ✗ \(name)")
        }
    }

    // MARK: - 검사

    @MainActor
    static func run() -> Int32 {
        print("TouchForge 자체 검사")

        print("[기본 설정]")
        let defaultConfig = ConfigCodec.defaultConfig
        check(defaultConfig != nil, "기본 설정(JSON)을 읽을 수 있다")
        guard let defaultConfig else { return finish() }
        check(defaultConfig.mode == "full" && defaultConfig.hideControlStrip == false, "기본 표시 방식은 '왼쪽 빈 칸'")
        check(defaultConfig.defaultItems.first?.type == "usage" && defaultConfig.defaultItems.first?.style == "wide", "왼쪽 첫 아이템은 넓은 구독 한도")
        check(defaultConfig.passthrough?.contains("com.naver.Whale") == true, "예외 앱에 웨일이 들어 있다")

        print("[저장 → 다시 읽기]")
        roundTrip(defaultConfig, name: "기본 설정")
        guard let sink = try? ConfigCodec.decode(Data(kitchenSinkJSON.utf8)) else {
            check(false, "모든 필드가 들어간 설정을 읽을 수 있다")
            return finish()
        }
        roundTrip(sink, name: "모든 필드가 들어간 설정")
        if let again = try? ConfigCodec.decode(ConfigCodec.encode(sink)) {
            let button = again.defaultItems.first
            check(button?.title == "새 탭" && button?.symbol == "plus" && button?.width == 58.5, "버튼 글자·아이콘·폭 유지")
            check(button?.bg == "#20C997" && button?.color == "#FFD60A80" && button?.fontSize == 13 && button?.bordered == false, "버튼 색·글자 크기·테두리 유지")
            check(button?.action?.type == "key" && button?.action?.key == "t" && button?.action?.modifiers == ["cmd", "shift"], "단축키 동작과 보조 키 유지")
            check(button?.longAction?.type == "launch" && button?.longAction?.app == "com.apple.Terminal", "길게 누르기 동작 유지")
            check(again.defaultItems.contains { $0.type == "weather" && $0.latitude == 35.1 && $0.longitude == 129.04 && $0.interval == 900 }, "날씨 위치·주기 유지")
            check(again.defaultItems.contains { $0.type == "stock" && $0.ticker == "005930.KS" && $0.name == "삼성전자" }, "주식 종목 유지")
            check(again.defaultItems.contains { $0.type == "usage" && $0.providers == ["claude", "codex"] && $0.style == "wide" }, "구독 한도 서비스·모양 유지")
            check(again.defaultItems.contains { $0.type == "marquee" && $0.text == "안녕" && $0.speed == 40 }, "흐르는 글자 유지")
            check(again.defaultItems.contains { $0.type == "shell" && $0.command == "echo \"a/b\" | tr a A" }, "셸 명령(따옴표·슬래시) 유지")
            check(again.defaultItems.contains { $0.type == "button" && $0.action?.type == "applescript" && $0.action?.source == "beep 2" }, "AppleScript 동작 유지")
            check(again.defaultItems.contains { $0.type == "button" && $0.action?.type == "media" && $0.action?.key == "volumeUp" }, "미디어 키 동작 유지")
            check(again.defaultItems.contains { $0.type == "button" && $0.action?.keyCode == 96 }, "키코드 직접 지정 유지")
            check(again.defaultItems.contains { $0.type == "app" && $0.app == "com.microsoft.VSCode" && $0.iconSize == 26 && $0.title == "코드" && $0.fontSize == 12 },
                  "앱 바로가기 · 아이콘 크기 · 글자 크기 유지")
            check(again.apps?["com.apple.Safari"]?.first?.type == "defaults", "앱 프리셋 유지")
            check(again.passthrough == ["com.naver.Whale", "com.apple.Music"], "예외 앱 순서 유지")
            check(again.strip?.count == 2 && again.strip?.first?.format == "HH:mm", "컨트롤 스트립 유지")
            check(again.mode == "strip" && again.hideControlStrip == true, "표시 방식 유지")
        }
        if let text = try? String(data: ConfigCodec.encode(defaultConfig), encoding: .utf8) {
            check(!text.contains("null"), "비어 있는 값은 저장하지 않는다 (null 없음)")
            check(text.contains("\"default\""), "기본 구성은 \"default\" 키로 저장된다")
        }

        print("[설정 화면 동작]")
        modelChecks(defaultConfig)

        print("[입력 칸 도우미]")
        helperChecks()

        print("[재생 중인 음악]")
        nowPlayingChecks()

        print("[예전 설정 옮기기]")
        migrationChecks()

        print("[추가 메뉴의 모든 아이템 만들기]")
        allItemsChecks()

        print("[모든 버튼 동작 실행]")
        allActionsChecks()

        print("[숫자 칸 폭 고정]")
        stableWidthChecks()

        print("[부팅 시 자동 실행]")
        loginItemChecks()

        print("[표시 방식별 구성]")
        layoutChecks()

        print("[Gemini 웹 사용량]")
        geminiWebChecks()

        return finish()
    }

    /// 설정 → 아이템 추가 메뉴에 나오는 모든 종류를 실제 터치바 아이템으로 만들고, 위젯을 켰다 끈다
    @MainActor
    private static func allItemsChecks() {
        let controllerOnly: Set<ItemCatalog.Kind> = [.flexibleSpace, .defaults]   // 터치바 쪽에서 처리하는 자리 표시
        for kind in ItemCatalog.Kind.allCases where !controllerOnly.contains(kind) {
            for leftArea in [true, false] {
                let config = kind.makeItem(forLeftArea: leftArea)
                let built = ItemFactory.make(config, identifier: NSTouchBarItem.Identifier("selftest.all.\(kind.rawValue).\(leftArea)"))
                let view = (built.item as? NSCustomTouchBarItem)?.view
                let title = (view as? NSButton)?.attributedTitle.string ?? ""
                let place = leftArea ? "왼쪽" : "컨트롤 스트립"
                check(view != nil && !title.contains("알 수 없는"), "「\(kind.title)」 아이템을 만든다 (\(place))")
                if let widget = built.widget {
                    widget.start()
                    RunLoop.main.run(until: Date().addingTimeInterval(0.05))
                    widget.stop()
                }
                if let action = config.action {
                    check(ItemCatalog.ActionKind.from(action) != .none, "「\(kind.title)」 기본 동작(\(action.type))을 실행기가 안다")
                }
            }
        }
        // 예시 모음 · 음악 세트 · 개발 도구 바로가기도 모두 만들어진다
        let extras = ItemCatalog.exampleItems() + ItemCatalog.musicItems() + ItemCatalog.installedDevApps().prefix(5).map { ItemCatalog.appItem($0.id) }
        let broken = extras.filter { config in
            let built = ItemFactory.make(config, identifier: NSTouchBarItem.Identifier("selftest.extra"))
            let title = ((built.item as? NSCustomTouchBarItem)?.view as? NSButton)?.attributedTitle.string ?? ""
            return (built.item as? NSCustomTouchBarItem)?.view == nil || title.contains("알 수 없는")
        }
        check(broken.isEmpty, "예시 모음 · 음악 세트 · 개발 도구 바로가기 \(extras.count)개를 모두 만든다")
    }

    /// 버튼 동작을 빌드 서버에서 실제로 실행해 본다.
    /// 키 입력 · 미디어 키는 손쉬운 사용 권한이 있어야 해서 실제로 보내지는 않고, 이름 → 키코드 변환까지 확인한다
    @MainActor
    private static func allActionsChecks() {
        // 앱 실행: 계산기를 실제로 열었다 닫는다
        let calculator = "com.apple.calculator"
        check(ActionRunner.appURL(calculator) != nil && ActionRunner.appURL("/System/Applications/Calculator.app") != nil, "앱 실행: 번들 ID · 경로로 앱을 찾는다")
        ActionRunner.run(ActionConfig(type: "launch", app: calculator))
        var launched: NSRunningApplication?
        let launchDeadline = Date().addingTimeInterval(15)
        while launched == nil && Date() < launchDeadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.2))
            launched = NSRunningApplication.runningApplications(withBundleIdentifier: calculator).first
        }
        check(launched != nil, "앱 실행: 실제로 계산기가 열린다")
        launched?.terminate()

        // 셸 명령: 실제로 실행하고 결과를 받는다
        var shellOutput: String?
        Shell.run("echo TouchForge-$((1+1))") { shellOutput = $0 }
        let shellDeadline = Date().addingTimeInterval(10)
        while shellOutput == nil && Date() < shellDeadline { RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }
        check(shellOutput == "TouchForge-2", "셸 명령: 실제로 실행되고 결과를 받는다")

        // AppleScript: 실제로 실행한다
        check(ActionRunner.runAppleScript("return \"ok \" & (1 + 1)") == "ok 2", "AppleScript: 실제로 실행되고 결과를 받는다")
        check(ActionRunner.runAppleScript("this is not applescript") == nil, "AppleScript: 틀린 스크립트는 오류로 알려 준다")

        // URL · 파일 열기: 주소 해석
        check(ActionRunner.resolveOpenURL("https://github.com/M32k/TouchForge")?.host == "github.com", "URL 열기: 웹 주소")
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        check(ActionRunner.resolveOpenURL("~/Desktop")?.path == home + "/Desktop", "URL 열기: ~/ 경로를 파일로 연다")
        check(ActionRunner.resolveOpenURL("x-apple.systempreferences:com.apple.preference.security")?.scheme == "x-apple.systempreferences", "URL 열기: 시스템 설정 주소(:// 없는 주소)")
        check(ActionRunner.resolveOpenURL("mailto:test@example.com")?.scheme == "mailto", "URL 열기: mailto 주소")
        check(ActionRunner.resolveOpenURL("/Applications")?.isFileURL == true, "URL 열기: / 로 시작하는 폴더 경로")

        // 단축키: 설정 창 목록의 모든 키 · 조합키가 키코드로 바뀐다
        let missingKeys = ItemCatalog.keyNames.filter { ActionRunner.keyCode(ActionConfig(type: "key", key: $0)) == nil }
        check(missingKeys.isEmpty, "단축키: 목록의 키 \(ItemCatalog.keyNames.count)개 모두 키코드가 있다")
        check(ItemCatalog.modifiers.allSatisfy { ActionRunner.modifierFlag($0.id) != nil }, "단축키: ⌘ ⇧ ⌥ ⌃ fn 조합키를 안다")
        check(ActionRunner.keyCode(ActionConfig(type: "key", key: "ESC")) == 53, "단축키: 대소문자 상관없이 키 이름을 안다")

        // 미디어 · 밝기 키: 목록의 모든 키
        check(ItemCatalog.mediaKeys.allSatisfy { ActionRunner.isKnownMediaKey($0.id) }, "미디어 · 밝기 키: 목록의 \(ItemCatalog.mediaKeys.count)개 모두 보낼 수 있다")

        // 터치바 접기 · 구독 한도 펼치기 · 새로고침: 앱 쪽 동작이 불린다
        var called: [String] = []
        let saved = (ActionRunner.minimizeHandler, ActionRunner.usageHandler, ActionRunner.usageRefreshHandler)
        ActionRunner.minimizeHandler = { called.append("minimize") }
        ActionRunner.usageHandler = { called.append("usage") }
        ActionRunner.usageRefreshHandler = { called.append("usageRefresh") }
        for type in ["minimize", "usage", "usageRefresh"] { ActionRunner.run(ActionConfig(type: type)) }
        (ActionRunner.minimizeHandler, ActionRunner.usageHandler, ActionRunner.usageRefreshHandler) = saved
        check(called == ["minimize", "usage", "usageRefresh"], "터치바 접기 · 구독 한도 펼치기 · 새로고침 동작이 불린다")

        // 설정 창의 동작 목록이 모두 실행기에 있는 종류
        let knownTypes: Set<String> = ["launch", "key", "media", "url", "shell", "applescript", "minimize", "usage", "usagerefresh"]
        check(ItemCatalog.ActionKind.allCases.filter { $0 != .none }.allSatisfy { knownTypes.contains($0.rawValue.lowercased()) }, "설정 창의 동작 \(ItemCatalog.ActionKind.allCases.count - 1)가지를 모두 실행할 수 있다")
    }

    @MainActor
    private static func stableWidthChecks() {
        for type in ["cpu", "memory", "battery"] {
            let built = ItemFactory.make(ItemConfig(type: type), identifier: NSTouchBarItem.Identifier("selftest.\(type)"))
            let view = (built.item as? NSCustomTouchBarItem)?.view
            let width = view?.constraints.first { $0.firstAttribute == .width }?.constant ?? 0
            check(width > 30, "\(type) 칸은 숫자가 바뀌어도 폭이 고정된다 (\(Int(width))pt)")
            if type == "cpu", let button = view as? ActionButton {
                let longest = ("CPU 100%" as NSString).size(withAttributes: [.font: button.textFont]).width
                check(width >= longest, "CPU 100% 도 잘리지 않는 폭")
            }
        }
    }

    @MainActor
    private static func loginItemChecks() {
        let url = LoginItem.bundledAgentPlist
        guard let data = try? Data(contentsOf: url),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
            check(false, "앱 안에 launchd 에이전트 설정이 들어 있다 (\(url.path))")
            return
        }
        check(plist["Label"] as? String == LoginItem.agentLabel, "에이전트 이름이 앱과 맞다")
        let program = plist["BundleProgram"] as? String ?? ""
        check(FileManager.default.isExecutableFile(atPath: Bundle.main.bundleURL.appendingPathComponent(program).path), "에이전트가 실행할 파일이 앱 안에 있다 (\(program))")
        check(plist["RunAtLoad"] as? Bool == true, "로그인하면 바로 실행")
        check((plist["KeepAlive"] as? [String: Any])?["SuccessfulExit"] as? Bool == false, "오류로 꺼지면 다시 실행, 「종료」로 끄면 그대로")
        check(plist["AbandonProcessGroup"] as? Bool == true, "자동 실행을 꺼도 지금 앱은 다시 열린다")
        check(!LoginItem.launchedByAgent, "자체 점검은 launchd 로 실행된 게 아니다")
    }

    @MainActor
    private static func layoutChecks() {
        var config = TouchForgeConfig(defaultItems: [ItemConfig(type: "usage"), ItemConfig(type: "close")])
        config.mode = "full"
        config.hideControlStrip = false
        config.fullBarItems = [ItemConfig(type: "clock"), ItemConfig(type: "battery"), ItemConfig(type: "close")]
        check(config.baseItems.first?.type == "usage", "왼쪽 빈 칸 방식은 「왼쪽 빈 칸」 구성을 쓴다")
        config.hideControlStrip = true
        check(config.baseItems.first?.type == "clock" && config.baseItems.count == 3, "전체 덮기 방식은 「전체 덮기」 구성을 쓴다")
        config.fullBarItems = []
        check(config.baseItems.first?.type == "usage", "전체 덮기 구성이 비어 있으면 왼쪽 빈 칸 구성을 쓴다")
        config.fullBarItems = [ItemConfig(type: "clock")]
        if let data = try? ConfigCodec.encode(config), let again = try? ConfigCodec.decode(data),
           let text = String(data: data, encoding: .utf8) {
            check(again.fullBarItems?.first?.type == "clock" && text.contains("\"fullBar\""), "전체 덮기 구성이 config.json 의 \"fullBar\" 로 저장된다")
        } else {
            check(false, "전체 덮기 구성이 config.json 의 \"fullBar\" 로 저장된다")
        }

        let model = SettingsModel(config: config, fileURL: nil)
        check(model.activeList == .fullBar, "설정 창: 지금 쓰이는 구성을 알아본다 (전체 덮기)")
        model.displayMode = .leftArea
        check(model.activeList == .leftDefault, "설정 창: 표시 방식을 바꾸면 쓰이는 구성도 바뀐다")
        model.copyItems(from: .leftDefault, to: .fullBar)
        check(model.slots(.fullBar).map(\.item.type) == ["usage", "close"], "왼쪽 빈 칸 구성을 전체 덮기로 복사해 온다")
        let built = model.buildConfig()
        check(built.fullBarItems?.count == 2 && built.defaultItems.count == 2, "두 구성이 따로 저장된다")
        // 예외 앱일 때 컨트롤 스트립
        check(TouchForgeConfig(defaultItems: []).effectivePassthroughStrip.first?.type == "nowPlaying", "예외 앱일 때 기본으로 컨트롤 스트립에 재생 중인 곡 칸이 들어간다")
        check(model.slots(.passthroughStrip).first?.item.type == "nowPlaying", "설정 창 「예외 앱일 때」 목록에 기본 음악 칸이 보인다")
        for slot in model.slots(.passthroughStrip) { model.removeItem(slot.id, from: .passthroughStrip) }
        let off = model.buildConfig()
        check(off.passthroughStrip?.isEmpty == true && off.effectivePassthroughStrip.isEmpty, "다 지우면 예외 앱에서 아무것도 넣지 않는다")
        if let data = try? ConfigCodec.encode(off), let again = try? ConfigCodec.decode(data) {
            check(again.passthroughStrip?.isEmpty == true, "「넣지 않기」가 저장했다 다시 읽어도 유지된다")
        } else {
            check(false, "「넣지 않기」가 저장했다 다시 읽어도 유지된다")
        }
        _ = model.addItem(.nowPlaying, to: .passthroughStrip)
        check(model.slots(.passthroughStrip).first?.item.style == "icon", "컨트롤 스트립에 넣는 음악 칸은 좁은 모양")

        model.addPreset("com.apple.Terminal")
        model.displayMode = .fullBar
        _ = model.addItem(.clock, to: .fullBar)
        check(model.expandedItems(.app("com.apple.Terminal")).contains { $0.type == "clock" }, "앱 프리셋의 '기본 구성'은 지금 표시 방식의 구성으로 펼쳐진다")
    }

    @MainActor
    private static func geminiWebChecks() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 1, hour: 20, minute: 0))!
        let current = GeminiProvider.parseUsageCard("현재 사용량\ninfo\n42% 사용됨\n오전 12:09에 초기화", id: "five_hour", title: "5시간", minutes: 300, now: now)
        let expected = calendar.date(from: DateComponents(year: 2026, month: 12, day: 2, hour: 0, minute: 9))
        check(current?.usedPercent == 42 && current?.resetsAt == expected, "Gemini 현재 사용량: 42% · 다음 날 오전 12:09 초기화")
        let weekly = GeminiProvider.parseUsageCard("주간 한도\n12월 8일 오후 6:09에 초기화\n7% 사용됨", id: "weekly", title: "주간", minutes: 10_080, now: now)
        check(weekly?.usedPercent == 7 && weekly?.resetsAt == calendar.date(from: DateComponents(year: 2026, month: 12, day: 8, hour: 18, minute: 9)),
              "Gemini 주간 한도: 7% · 12월 8일 오후 6:09 초기화")
        let english = GeminiProvider.parseUsageCard("Weekly limit\nResets Dec 8, 6:09 PM\n13% used", id: "weekly", title: "주간", minutes: 10_080, now: now)
        check(english?.usedPercent == 13 && english?.resetsAt == calendar.date(from: DateComponents(year: 2026, month: 12, day: 8, hour: 18, minute: 9)),
              "Gemini 영어 화면도 읽는다")
        check(GeminiProvider.planLabel(fromHeader: "사용량 한도\nPRO") == "Pro", "Gemini 요금제 표시(PRO)")
        check(ProviderID.gemini.autoOrder.contains(.webLogin) && ProviderID.gemini.webService == .gemini, "Gemini 에 웹 로그인 방식이 있다")
        check(WebService.gemini.cookieDomain == "google.com" && WebService.gemini.exactCookieHosts?.contains(".google.com") == true,
              "Gemini 는 Google 계정 쿠키(.google.com)만 가져온다")
    }

    @MainActor
    private static func migrationChecks() {
        var old = TouchForgeConfig(defaultItems: [ItemConfig(type: "clock"), ItemConfig(type: "close")])
        old.mode = "strip"
        old.hideControlStrip = true
        var usage = ItemConfig(type: "usage")
        usage.style = "bars"
        usage.width = 60
        old.strip = [usage, ItemConfig(type: "battery"), ItemConfig(type: "clock")]
        old.passthrough = ["com.naver.Whale"]
        let migrated = old.migratedToLeftArea()
        check(!migrated.isStripMode && migrated.hideControlStrip == false, "컨트롤 스트립에만 → 왼쪽 빈 칸(애플 컨트롤 스트립 유지)으로 바뀐다")
        check(migrated.defaultItems.first?.type == "usage" && migrated.defaultItems.first?.style == "wide" && migrated.defaultItems.first?.width == nil,
              "왼쪽에 구독 한도가 없으면 넓은 모양으로 맨 앞에 넣는다")
        check(migrated.defaultItems.count == 3 && migrated.passthrough == ["com.naver.Whale"], "내가 만든 왼쪽 구성 · 예외 앱은 그대로 둔다")
        var already = old
        already.defaultItems.insert(ItemConfig(type: "usage"), at: 0)
        check(already.migratedToLeftArea().defaultItems.filter { $0.type == "usage" }.count == 1, "구독 한도가 이미 있으면 또 넣지 않는다")
        if let data = try? ConfigCodec.encode(migrated), let again = try? ConfigCodec.decode(data) {
            check(!again.isStripMode && again.hideControlStrip == false, "옮긴 설정을 저장했다 다시 읽어도 같다")
        } else {
            check(false, "옮긴 설정을 저장했다 다시 읽어도 같다")
        }
    }

    @MainActor
    private static func nowPlayingChecks() {
        let parsed = NowPlayingInfo.parseScriptOutput("playing\n밤바다 산책\n터치포지 밴드\n부산 앨범", source: "com.apple.Music")
        check(parsed?.title == "밤바다 산책" && parsed?.artist == "터치포지 밴드" && parsed?.album == "부산 앨범" && parsed?.isPlaying == true,
              "음악 앱 답(재생 중)을 곡 · 가수 · 앨범으로 읽는다")
        check(NowPlayingInfo.parseScriptOutput("paused\n곡\n가수\n", source: "com.spotify.client")?.isPlaying == false, "일시정지 상태를 읽는다")
        check(NowPlayingInfo.parseScriptOutput("stopped", source: "com.apple.Music") == nil, "정지 상태면 곡 없음")
        let web = NowPlayingInfo.parseScriptOutput("playing\n영상 제목\n채널 이름\n\ncom.apple.Safari", source: "")
        check(web?.title == "영상 제목" && web?.artist == "채널 이름" && web?.source == "com.apple.Safari", "웹사이트 음악: 제목 · 채널 · 재생하는 브라우저를 읽는다")
        check(NowPlayingCenter.systemScriptRuns(), "macOS 지금 재생 중 읽기 스크립트(osascript)가 오류 없이 돈다")
        let info = NowPlayingInfo(title: "곡", artist: "가수", album: "앨범", isPlaying: true)
        check(info.formatted(nil) == "곡 · 가수", "기본 형식은 '곡 · 가수'")
        check(info.formatted("{artist} - {title} ({album})") == "가수 - 곡 (앨범)", "형식을 바꿀 수 있다")
        check(NowPlayingInfo(title: "곡만", artist: "", isPlaying: true).formatted(nil) == "곡만", "가수가 없으면 구분자 없이 곡 이름만")

        check(ItemCatalog.Kind.from("music") == .nowPlaying && ItemCatalog.Kind.from("nowPlaying") == .nowPlaying, "type music / nowPlaying 둘 다 알아본다")
        var item = ItemCatalog.Kind.nowPlaying.makeItem(forLeftArea: true)
        item.app = "com.spotify.client"
        item.format = "{title}"
        item.text = "조용"
        item.speed = 0
        let built = ItemFactory.make(item, identifier: NSTouchBarItem.Identifier("selftest.music"))
        let view = (built.item as? NSCustomTouchBarItem)?.view as? NowPlayingView
        check(view != nil && built.widget != nil, "재생 중인 음악 위젯을 만든다")
        check(view?.onlyApp == "com.spotify.client" && view?.format == "{title}" && view?.placeholder == "조용" && view?.speed == 0, "위젯이 앱 · 형식 · 빈 글자 · 속도 설정을 따른다")
        check(view?.onTap != nil && view?.onLongPress != nil, "누르기(재생/일시정지) · 길게 누르기(다음 곡) 기본 동작이 있다")
        let music = ItemCatalog.musicItems()
        check(music.count == 4 && music.dropFirst().allSatisfy { ActionRunner.isKnownMediaKey($0.action?.key ?? "") }, "음악 세트의 ⏮ ⏯ ⏭ 버튼이 미디어 키를 보낸다")
        if let data = try? ConfigCodec.encode(TouchForgeConfig(defaultItems: music)),
           let again = try? ConfigCodec.decode(data) {
            check(again.defaultItems.first?.type == "nowPlaying" && again.defaultItems.first?.style == "full", "음악 세트를 저장했다 다시 읽어도 같다")
        } else {
            check(false, "음악 세트를 저장했다 다시 읽어도 같다")
        }

        // 실제 감지 (빌드 서버에는 재생 중인 곡이 없으니 결과만 적는다)
        var detected: NowPlayingInfo?? = .none
        NowPlayingCenter.shared.detect { detected = .some($0) }
        let deadline = Date().addingTimeInterval(5)
        while detected == nil && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }
        let description: String
        switch detected {
        case .some(.some(let found)): description = "\(found.formatted(nil)) (\(found.source))"
        case .some(.none): description = "재생 중인 곡 없음"
        case .none: description = "5초 안에 답 없음"
        }
        print("  · 이 맥에서 실제로 찾아본 결과: \(description) / MediaRemote 사용 가능: \(MediaRemote.isAvailable ? "예" : "아니요")")
    }

    private static func roundTrip(_ config: TouchForgeConfig, name: String) {
        do {
            let first = try ConfigCodec.encode(config)
            let decoded = try ConfigCodec.decode(first)
            let second = try ConfigCodec.encode(decoded)
            check(first == second, "\(name): 저장했다 다시 읽어도 내용이 같다")
        } catch {
            check(false, "\(name): 저장 실패 — \(error)")
        }
    }

    @MainActor
    private static func modelChecks(_ base: TouchForgeConfig) {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("touchforge-selftest-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let model = SettingsModel(config: base, fileURL: file)

        check(model.displayMode == .leftArea, "표시 방식을 '왼쪽 빈 칸'으로 읽는다")
        model.displayMode = .stripOnly
        check(model.buildConfig().mode == "strip", "'컨트롤 스트립에만'으로 바꾸면 mode = strip")
        model.displayMode = .fullBar
        check(model.buildConfig().mode == "full" && model.buildConfig().hideControlStrip == true, "'전체 덮기'로 바꾸면 컨트롤 스트립까지 덮는다")
        model.displayMode = .leftArea
        check(model.buildConfig().mode == "full" && model.buildConfig().hideControlStrip == false, "'왼쪽 빈 칸'으로 되돌리기")

        let leftBefore = model.slots(.leftDefault).count
        let clock = model.addItem(.clock, to: .leftDefault)
        let left = model.slots(.leftDefault)
        check(left.count == leftBefore + 1, "왼쪽에 아이템 추가")
        check(left.count >= 3 && left[left.count - 3].id == clock && left[left.count - 2].item.type == "flexibleSpace" && left.last?.item.type == "close",
              "새 아이템은 '남는 폭 채우기'와 « 버튼 앞에 들어간다")
        check(model.slots(.leftDefault).first(where: { $0.id == clock })?.item.format == "HH:mm", "시계 기본 형식은 HH:mm")

        let stripUsage = model.addItem(.usage, to: .strip)
        check(model.slots(.strip).first(where: { $0.id == stripUsage })?.item.style == "bars", "컨트롤 스트립에 넣는 구독 한도는 미니 막대")
        check(model.slots(.leftDefault).first?.item.style == "wide", "왼쪽 구독 한도는 넓게")

        let indexBefore = model.slots(.leftDefault).firstIndex { $0.id == clock } ?? -1
        model.moveItem(clock, in: .leftDefault, by: -1)
        let movedIndex = model.slots(.leftDefault).firstIndex { $0.id == clock }
        check(movedIndex == indexBefore - 1, "아이템을 앞으로 옮기기")
        let firstID = model.slots(.leftDefault).first?.id
        model.moveItems(in: .leftDefault, from: IndexSet(integer: 0), to: model.slots(.leftDefault).count)
        check(model.slots(.leftDefault).last?.id == firstID, "끌어서 순서 바꾸기")
        model.moveItems(in: .leftDefault, from: IndexSet(integer: model.slots(.leftDefault).count - 1), to: 0)

        if let copy = model.duplicateItem(clock, in: .leftDefault) {
            check(model.slots(.leftDefault).count == leftBefore + 2 && copy != clock, "아이템 복제")
            model.removeItem(copy, from: .leftDefault)
        } else {
            check(false, "아이템 복제")
        }
        model.removeItem(clock, from: .leftDefault)
        check(model.slots(.leftDefault).count == leftBefore, "아이템 삭제")

        // 예시 모음
        if let firstExample = model.addExamples(to: .leftDefault) {
            let slots = model.slots(.leftDefault)
            let types = slots.map { $0.item.type }
            check(slots.count == leftBefore + 7, "예시 모음 7개 넣기")
            check(slots[1].id == firstExample && types.suffix(2) == ["flexibleSpace", "close"],
                  "예시 모음은 구독 한도 뒤, 빈 칸·« 앞에 들어간다")
            check(Array(types[1...7]) == ["clock", "weather", "stock", "image", "marquee", "button", "button"], "예시 모음 순서")
            check(slots[5].item.text?.isEmpty == false && slots[6].item.action?.type == "launch" && slots[7].item.action?.modifiers == ["cmd"],
                  "예시 모음의 글자·버튼 동작")
            for slot in slots[1...7] { model.removeItem(slot.id, from: .leftDefault) }
            check(model.slots(.leftDefault).count == leftBefore, "예시 모음 지우기")
        } else {
            check(false, "예시 모음 넣기")
        }
        check(ItemCatalog.exampleItems().allSatisfy { ItemCatalog.Kind.from($0.type) != nil }, "예시 모음은 모두 지원하는 종류")

        // 앱 바로가기
        let appIDs = ["com.apple.Terminal", "com.apple.dt.Xcode", "com.microsoft.VSCode"]
        if let firstApp = model.insertItems(appIDs.map(ItemCatalog.appItem), to: .leftDefault) {
            let slots = model.slots(.leftDefault)
            check(slots.count == leftBefore + 3 && slots[1].id == firstApp, "앱 바로가기 3개 넣기")
            check(slots[1...3].map { $0.item.type } == ["app", "app", "app"] && slots[1...3].map { $0.item.app ?? "" } == appIDs,
                  "앱 바로가기에 번들 ID 가 들어간다")
            if let binding = model.binding(for: slots[2].id, in: .leftDefault) {
                binding.wrappedValue.iconSize = ItemCatalog.SizePreset.large.iconSize
                binding.wrappedValue.fontSize = ItemCatalog.SizePreset.large.fontSize
                binding.wrappedValue.width = 120
            }
            let saved = model.buildConfig().defaultItems[2]
            check(saved.iconSize == 28 && saved.fontSize == 18 && saved.width == 120, "크기(아이콘 · 글자 · 폭) 바꾸기가 저장된다")
            for slot in slots[1...3] { model.removeItem(slot.id, from: .leftDefault) }
            check(model.slots(.leftDefault).count == leftBefore, "앱 바로가기 지우기")
        } else {
            check(false, "앱 바로가기 넣기")
        }
        check(Set(ItemCatalog.devApps.map(\.id)).count == ItemCatalog.devApps.count, "개발 도구 목록에 겹치는 앱이 없다")
        check(ItemCatalog.installedDevApps().allSatisfy { AppInfo.url(for: $0.id) != nil }, "설치된 개발 도구만 보여준다")
        check(ItemCatalog.installedDevApps().contains { $0.id == "com.apple.Terminal" }, "터미널은 설치된 앱으로 잡힌다")
        check(ItemCatalog.SizePreset.normal.fontSize == nil && ItemCatalog.SizePreset.normal.iconSize == nil, "'보통' 은 기본값(키 없음)")

        if let binding = model.binding(for: model.slots(.leftDefault)[0].id, in: .leftDefault) {
            binding.wrappedValue.providers = ["claude"]
            check(model.buildConfig().defaultItems.first?.providers == ["claude"], "속성 편집이 설정에 반영된다")
            binding.wrappedValue.providers = nil
        }

        let passBefore = model.passthrough.count
        model.addPassthrough("com.naver.Whale")
        check(model.passthrough.count == passBefore, "이미 있는 예외 앱은 다시 넣지 않는다")
        model.addPassthrough("com.example.Test")
        check(model.buildConfig().passthrough?.last == "com.example.Test", "예외 앱 추가")
        model.removePassthrough("com.naver.Whale")
        check(model.passthrough.contains("com.naver.Whale") == false, "예외 앱 빼기")
        model.restoreDefaultPassthrough()
        check(model.passthrough.contains("com.naver.Whale"), "기본 예외 목록 다시 넣기")
        model.removePassthrough("com.example.Test")

        model.addPreset("com.apple.Terminal")
        check(model.buildConfig().apps?["com.apple.Terminal"]?.first?.type == "defaults", "앱 프리셋 추가 (기본 구성 포함)")
        let button = model.addItem(.button, to: .app("com.apple.Terminal"))
        check(model.slots(.app("com.apple.Terminal")).contains { $0.id == button }, "앱 프리셋에 버튼 추가")
        let expanded = model.expandedItems(.app("com.apple.Terminal"))
        check(expanded.count == model.slots(.leftDefault).count + 1 && expanded.first?.type == "usage", "프리셋의 '기본 구성'이 기본 아이템으로 펼쳐진다")

        model.saveNow()
        if let data = try? Data(contentsOf: file), let saved = try? ConfigCodec.decode(data) {
            check(saved.apps?["com.apple.Terminal"]?.count == 2, "저장한 파일에 앱 프리셋이 들어 있다")
            check(saved.defaultItems.count == base.defaultItems.count, "저장한 파일의 왼쪽 구성")
            check((try? ConfigCodec.encode(saved)) == data, "저장한 파일을 다시 저장해도 같다")
        } else {
            check(false, "설정 파일 저장")
        }

        model.removePreset("com.apple.Terminal")
        check(model.buildConfig().apps?["com.apple.Terminal"] == nil, "앱 프리셋 삭제")
    }

    @MainActor
    private static func helperChecks() {
        let number = Box<Double?>(nil)
        let numberText = Binding<Double?>(get: { number.value }, set: { number.value = $0 }).asText
        numberText.wrappedValue = "58"
        check(number.value == 58, "숫자 칸: 58 입력")
        check(numberText.wrappedValue == "58", "숫자 칸: 정수는 소수점 없이 보인다")
        numberText.wrappedValue = "12.5"
        check(number.value == 12.5, "숫자 칸: 소수 입력")
        numberText.wrappedValue = "abc"
        check(number.value == 12.5, "숫자 칸: 숫자가 아니면 바꾸지 않는다")
        numberText.wrappedValue = ""
        check(number.value == nil, "숫자 칸: 비우면 키를 지운다")

        let text = Box<String?>("a")
        let textBinding = Binding<String?>(get: { text.value }, set: { text.value = $0 }).orEmpty
        textBinding.wrappedValue = ""
        check(text.value == nil, "글자 칸: 비우면 키를 지운다")

        for hex in ["#20C997", "#FF453A", "#000000", "#FFD60A80"] {
            let color = Color(nsColor: NSColor.fromHex(hex)!)
            check(HexColor.string(from: color) == hex, "색 \(hex) 가 그대로 저장된다")
        }
        check(ItemCatalog.Kind.allCases.allSatisfy { ItemCatalog.Kind.from($0.makeItem(forLeftArea: true).type) == $0 }, "추가 메뉴의 모든 종류를 다시 알아본다")
        check(ItemCatalog.ActionKind.allCases.allSatisfy { ItemCatalog.ActionKind.from($0 == .none ? nil : ActionConfig(type: $0.rawValue)) == $0 }, "모든 동작 종류를 다시 알아본다")
        check(ItemCatalog.mediaKeys.allSatisfy { ActionRunner.isKnownMediaKey($0.id) }, "미디어 키 이름이 실제 동작과 맞다")
    }

    private static func finish() -> Int32 {
        print(failures == 0 ? "통과: \(passes)개" : "실패: \(failures)개 / 통과: \(passes)개")
        return failures == 0 ? 0 : 1
    }

    /// 모든 필드를 한 번씩 쓰는 설정
    static let kitchenSinkJSON = #"""
    {
      "mode": "strip",
      "hideControlStrip": true,
      "passthrough": ["com.naver.Whale", "com.apple.Music"],
      "strip": [
        {"type": "clock", "format": "HH:mm", "width": 50},
        {"type": "usage", "style": "bars"}
      ],
      "default": [
        {"type": "button", "title": "새 탭", "symbol": "plus", "width": 58.5, "bg": "#20C997", "color": "#FFD60A80",
         "fontSize": 13, "bordered": false, "image": "~/icons/a.png",
         "action": {"type": "key", "key": "t", "modifiers": ["cmd", "shift"]},
         "longAction": {"type": "launch", "app": "com.apple.Terminal"}},
        {"type": "button", "title": "F5", "action": {"type": "key", "keyCode": 96}},
        {"type": "button", "symbol": "speaker.wave.3", "action": {"type": "media", "key": "volumeUp"}},
        {"type": "button", "title": "삐", "action": {"type": "applescript", "source": "beep 2"}},
        {"type": "button", "title": "웹", "action": {"type": "url", "url": "https://claude.ai"}},
        {"type": "weather", "latitude": 35.1, "longitude": 129.04, "interval": 900, "title": "부산"},
        {"type": "stock", "ticker": "005930.KS", "name": "삼성전자", "interval": 300},
        {"type": "usage", "style": "wide", "providers": ["claude", "codex"]},
        {"type": "shell", "command": "echo \"a/b\" | tr a A", "interval": 10},
        {"type": "marquee", "text": "안녕", "speed": 40, "width": 200},
        {"type": "image", "image": "sample.gif", "width": 60},
        {"type": "app", "app": "com.microsoft.VSCode", "iconSize": 26, "title": "코드", "fontSize": 12},
        {"type": "space", "width": 16},
        {"type": "flexibleSpace"},
        {"type": "close"}
      ],
      "apps": {
        "com.apple.Safari": [{"type": "defaults"}, {"type": "label", "title": "사파리"}]
      }
    }
    """#

    // MARK: - 화면 캡처

    @MainActor
    static func snapshot(to directory: String) -> Int32 {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.finishLaunching()

        guard var config = ConfigCodec.defaultConfig else { return 1 }
        // 캡처용: 앱 프리셋 하나와 버튼 하나를 넣어 둔다
        var newTab = ItemCatalog.Kind.button.makeItem(forLeftArea: true)
        newTab.title = "새 탭"
        newTab.symbol = "plus"
        newTab.action = ActionConfig(type: "key", key: "t", modifiers: ["cmd"])
        config.apps = ["com.apple.Terminal": [ItemConfig(type: "defaults"), newTab]]

        // 예시용 설정: 왼쪽에 예시 모음, 터미널 프리셋에 셸 명령·글자·버튼
        var demo = config
        demo.defaultItems = ItemCatalog.exampleItems() + [ItemConfig(type: "flexibleSpace"), ItemConfig(type: "close")]
        var shell = ItemCatalog.Kind.shell.makeItem(forLeftArea: true)
        shell.title = "⏱"
        shell.command = "date +%H:%M:%S"
        shell.interval = 1
        var label = ItemConfig.label("터미널", color: "#FFD60A")
        label.fontSize = 13
        var clear = ItemConfig(type: "button")
        clear.title = "화면 지우기"
        clear.action = ActionConfig(type: "key", key: "k", modifiers: ["cmd"])
        clear.longAction = ActionConfig(type: "shell", command: "open -a Terminal ~")
        demo.apps = ["com.apple.Terminal": [label, shell, clear, ItemConfig(type: "flexibleSpace"), ItemConfig(type: "close")]]

        // 개발 도구 바로가기 장면: 이 맥에 설치된 개발 도구 + 크기를 바꾼 버튼
        var devDemo = config
        var bigButton = ItemConfig(type: "button")
        bigButton.title = "빌드"
        bigButton.symbol = "hammer.fill"
        bigButton.fontSize = 18
        bigButton.iconSize = 28
        bigButton.width = 110
        bigButton.action = ActionConfig(type: "key", key: "b", modifiers: ["cmd"])
        devDemo.defaultItems = Array(ItemCatalog.installedDevApps().prefix(10)).map { ItemCatalog.appItem($0.id) }
            + [bigButton, ItemConfig(type: "flexibleSpace"), ItemConfig(type: "close")]

        // 음악 장면: 음악 세트 + 곡 이름만 · 앨범 아트만 모양
        var musicDemo = config
        var songText = ItemCatalog.Kind.nowPlaying.makeItem(forLeftArea: true)
        songText.style = "text"
        songText.format = "{artist} - {title}"
        songText.width = 200
        let songIcon = ItemCatalog.Kind.nowPlaying.makeItem(forLeftArea: false)
        musicDemo.defaultItems = ItemCatalog.musicItems() + [songText, songIcon, ItemConfig(type: "flexibleSpace"), ItemConfig(type: "close")]
        NowPlayingCenter.shared.demo = sampleNowPlaying()

        let outputDir = URL(fileURLWithPath: directory, isDirectory: true)
        try? FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)
        prepareSampleGIF()

        struct Scene {
            let name: String
            let tab: SettingsTab
            var list: BarListKey = .leftDefault
            var item: Int? = nil
            var dark = false
            var useDemo = false
            var scroll: String? = nil
            var useDevDemo = false
            var useMusic = false
            var custom: TouchForgeConfig? = nil
            var realUsage = false
        }

        // 표시 방식별 구성: 전체 덮기 방식 + 전체 덮기 전용 구성(볼륨 · 밝기 버튼 포함)
        var fullDemo = config
        fullDemo.mode = "full"
        fullDemo.hideControlStrip = true
        var fullUsage = ItemCatalog.Kind.usage.makeItem(forLeftArea: true)
        fullUsage.style = "wide"
        func mediaButton(_ symbol: String, _ key: String) -> ItemConfig {
            var button = ItemConfig(type: "button")
            button.symbol = symbol
            button.width = 44
            button.action = ActionConfig(type: "media", key: key)
            return button
        }
        fullDemo.fullBarItems = [fullUsage, ItemCatalog.Kind.nowPlaying.makeItem(forLeftArea: true), ItemConfig(type: "flexibleSpace"),
                                 mediaButton("sun.min", "brightnessDown"), mediaButton("sun.max", "brightnessUp"),
                                 mediaButton("speaker.wave.1", "volumeDown"), mediaButton("speaker.wave.3", "volumeUp"),
                                 ItemConfig(type: "clock"), ItemConfig(type: "close")]
        var emptyFull = config
        emptyFull.fullBarItems = nil
        let scenes = [
            Scene(name: "1-일반", tab: .general),
            Scene(name: "2-구성-구독한도", tab: .layout, list: .leftDefault, item: 0),
            Scene(name: "3-구성-앱프리셋-버튼", tab: .layout, list: .app("com.apple.Terminal"), item: 1),
            Scene(name: "4-구성-컨트롤스트립", tab: .layout, list: .strip, item: 0),
            Scene(name: "5-예외앱", tab: .exceptions),
            Scene(name: "6-구성-다크모드", tab: .layout, list: .leftDefault, item: 0, dark: true),
            Scene(name: "7-예시-시계", tab: .layout, item: 0, useDemo: true),
            Scene(name: "8-예시-날씨", tab: .layout, item: 1, useDemo: true),
            Scene(name: "9-예시-주식", tab: .layout, item: 2, useDemo: true),
            Scene(name: "10-예시-GIF", tab: .layout, item: 3, useDemo: true),
            Scene(name: "11-예시-흐르는글자", tab: .layout, item: 4, useDemo: true),
            Scene(name: "12-예시-버튼-앱실행", tab: .layout, item: 5, useDemo: true),
            Scene(name: "13-예시-버튼-단축키", tab: .layout, item: 6, useDemo: true, scroll: "action"),
            Scene(name: "14-예시-터미널-셸명령", tab: .layout, list: .app("com.apple.Terminal"), item: 1, useDemo: true),
            Scene(name: "15-예시-터미널-버튼-길게누르기", tab: .layout, list: .app("com.apple.Terminal"), item: 2, useDemo: true, scroll: "longAction"),
            Scene(name: "16-개발도구-바로가기", tab: .layout, item: 0, useDevDemo: true),
            Scene(name: "17-개발도구-바로가기-크기", tab: .layout, item: 0, scroll: "size", useDevDemo: true),
            Scene(name: "18-크기조절-버튼", tab: .layout, item: min(10, ItemCatalog.installedDevApps().count), scroll: "size", useDevDemo: true),
            Scene(name: "19-재생중인-음악", tab: .layout, item: 0, useMusic: true),
            Scene(name: "20-재생중인-음악-모양", tab: .layout, item: 0, scroll: "nowPlayingLook", useMusic: true),
            Scene(name: "21-음악-버튼-다음곡", tab: .layout, item: 3, scroll: "action", useMusic: true),
            Scene(name: "22-구성-전체덮기-비어있음", tab: .layout, list: .fullBar, custom: emptyFull),
            Scene(name: "23-구성-전체덮기", tab: .layout, list: .fullBar, item: 5, custom: fullDemo),
            Scene(name: "24-구성-왼쪽빈칸-안쓰임", tab: .layout, list: .leftDefault, item: 0, custom: fullDemo),
            Scene(name: "25-구독한도-설정", tab: .usage, realUsage: true),
            Scene(name: "26-구성-예외앱일때", tab: .layout, list: .passthroughStrip, item: 0),
        ]

        var saved = 0
        for scene in scenes {
            let model = SettingsModel(config: scene.custom ?? (scene.useMusic ? musicDemo : (scene.useDevDemo ? devDemo : (scene.useDemo ? demo : config))), fileURL: nil)
            let root = SettingsView(
                model: model,
                tabState: SettingsTabState(scene.tab),
                usageContent: scene.realUsage
                    ? AnyView(UsageSettingsView().environmentObject(UsageStore.shared))
                    : AnyView(Text("구독 한도 설정").frame(maxWidth: .infinity, maxHeight: .infinity)),
                onPreviewOnTouchBar: { _ in },
                initialList: scene.list,
                initialItemIndex: scene.item,
                initialInspectorScroll: scene.scroll
            )
            let controller = NSHostingController(rootView: root)
            let window = NSWindow(contentViewController: controller)
            window.title = "TouchForge 설정"
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            window.appearance = NSAppearance(named: scene.dark ? .darkAqua : .aqua)
            window.setContentSize(NSSize(width: 980, height: 700))
            window.center()
            window.orderFrontRegardless()

            RunLoop.main.run(until: Date().addingTimeInterval(1.5))
            window.displayIfNeeded()

            guard let view = window.contentView,
                  let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
                print("✗ \(scene.name): 캡처 실패")
                continue
            }
            view.cacheDisplay(in: view.bounds, to: rep)
            // 캡처에는 창 배경이 빠지므로(투명) 창 모양에 맞는 배경색을 깔아 준다
            let output = NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: rep.pixelsWide, pixelsHigh: rep.pixelsHigh,
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
            ) ?? rep
            if output !== rep {
                output.size = rep.size
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: output)
                window.effectiveAppearance.performAsCurrentDrawingAppearance {
                    NSColor.windowBackgroundColor.setFill()
                    NSRect(origin: .zero, size: rep.size).fill()
                }
                // draw(in:) 는 복사 합성이라 배경을 덮어쓴다 → 위에 얹기(sourceOver)로 그린다
                _ = rep.draw(in: NSRect(origin: .zero, size: rep.size), from: .zero, operation: .sourceOver,
                             fraction: 1, respectFlipped: false, hints: nil)
                NSGraphicsContext.restoreGraphicsState()
            }
            if let png = output.representation(using: .png, properties: [:]) {
                let url = outputDir.appendingPathComponent("\(scene.name).png")
                do {
                    try png.write(to: url)
                    saved += 1
                    print("✓ \(scene.name).png (\(rep.pixelsWide)×\(rep.pixelsHigh))")
                } catch {
                    print("✗ \(scene.name): 저장 실패 \(error)")
                }
            }
            window.orderOut(nil)
        }
        return saved == scenes.count ? 0 : 1
    }

    /// 아이템 추가 메뉴의 모든 종류를 두 줄로 나눠 그린다 (빨간 "알 수 없는" 칸이 없어야 한다)
    static func allKindsRow(part: Int) -> [ItemConfig] {
        let kinds = ItemCatalog.Kind.allCases.filter { !([.flexibleSpace, .defaults, .space, .close, .escape] as [ItemCatalog.Kind]).contains($0) }
        let half = (kinds.count + 1) / 2
        let slice = part == 0 ? Array(kinds.prefix(half)) : Array(kinds.dropFirst(half))
        var items: [ItemConfig] = []
        for kind in slice {
            var item = kind.makeItem(forLeftArea: true)
            if kind == .nowPlaying || kind == .marquee { item.width = 150 }
            if kind == .usage { item.style = "bars" }
            items.append(item)
        }
        if part == 1 { items += [ItemConfig(type: "space"), ItemCatalog.Kind.escape.makeItem(forLeftArea: true), ItemCatalog.Kind.close.makeItem(forLeftArea: true)] }
        return items
    }

    /// 화면 캡처용 예시 곡 (앨범 아트는 그라데이션으로 만든다)
    static func sampleNowPlaying() -> NowPlayingInfo {
        let side: CGFloat = 64
        let art = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            NSGradient(colors: [NSColor(srgbRed: 1, green: 0.42, blue: 0.42, alpha: 1),
                                NSColor(srgbRed: 0.36, green: 0.36, blue: 0.95, alpha: 1)])?.draw(in: rect, angle: -45)
            if let note = NSImage(systemSymbolName: "music.note", accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 30, weight: .bold).applying(.init(hierarchicalColor: .white))) {
                let size = note.size
                note.draw(in: NSRect(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2, width: size.width, height: size.height))
            }
            return true
        }
        return NowPlayingInfo(title: "밤바다 드라이브", artist: "터치포지 밴드", album: "광안대교 야경",
                              isPlaying: true, source: "com.apple.Music", artwork: art)
    }

    /// 같은 아이템을 크기만 바꿔 나란히 놓은 줄
    private static func sizeDemoItems() -> [ItemConfig] {
        var items: [ItemConfig] = []
        for size in [16.0, 22, 28] {
            var app = ItemCatalog.appItem("com.apple.Terminal")
            app.iconSize = size
            items.append(app)
        }
        items.append(ItemConfig(type: "space"))
        for preset in ItemCatalog.SizePreset.allCases {
            var button = ItemConfig(type: "button")
            button.title = preset.title
            button.symbol = "hammer.fill"
            button.fontSize = preset.fontSize
            button.iconSize = preset.iconSize
            items.append(button)
        }
        items.append(ItemConfig(type: "space"))
        for size in [11.0, 15, 22] {
            var clock = ItemCatalog.Kind.clock.makeItem(forLeftArea: true)
            clock.fontSize = size
            clock.width = nil
            items.append(clock)
        }
        items.append(ItemConfig(type: "space"))
        for width in [60.0, 140] {
            var button = ItemConfig(type: "button")
            button.title = "폭 \(Int(width))"
            button.width = width
            items.append(button)
        }
        items.append(ItemConfig(type: "flexibleSpace"))
        return items
    }

    /// 예시 GIF 를 설정 폴더에 둔다 (실제 설치 때 앱이 만드는 것과 같은 위치)
    private static func prepareSampleGIF() {
        try? FileManager.default.createDirectory(at: ConfigPaths.directory, withIntermediateDirectories: true)
        let gifURL = ConfigPaths.directory.appendingPathComponent("sample.gif")
        if !FileManager.default.fileExists(atPath: gifURL.path), let gif = DefaultConfig.sampleGIF {
            try? gif.write(to: gifURL)
        }
    }

    // MARK: - 실제 위젯 그리기

    /// 터치바 아이템을 실제 TouchForge 코드(ItemFactory·위젯)로 만들어 터치바 크기로 그린다.
    /// 시계·CPU·메모리·날씨·주식·셸 명령은 빌드 서버의 실제 값, 구독 한도만 예시 값.
    static func renderBars(to directory: String) -> Int32 {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.finishLaunching()

        let outputDir = URL(fileURLWithPath: directory, isDirectory: true)
        try? FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)
        prepareSampleGIF()
        // 재생 중인 곡도 예시 값 (빌드 서버에서는 음악이 나오지 않는다)
        NowPlayingCenter.shared.demo = sampleNowPlaying()
        // 구독 한도는 예시 값 (빌드 서버에는 로그인된 계정이 없다)
        UsageCache.shared.set(SnapshotBundle.sample.snapshots, updatedAt: Date())

        func usage(_ style: String) -> ItemConfig {
            var item = ItemConfig(type: "usage")
            item.style = style
            return item
        }
        var clockDate = ItemCatalog.Kind.clock.makeItem(forLeftArea: true)
        clockDate.format = "M/d E"
        clockDate.width = 70
        var weather = ItemCatalog.Kind.weather.makeItem(forLeftArea: true)
        weather.latitude = 35.10
        weather.longitude = 129.04
        weather.title = "부산"
        var stockApple = ItemCatalog.Kind.stock.makeItem(forLeftArea: true)
        stockApple.ticker = "AAPL"
        stockApple.name = "애플"
        var shell = ItemCatalog.Kind.shell.makeItem(forLeftArea: true)
        shell.title = "⏱"
        shell.command = "date +%H:%M:%S"
        var terminal = ItemConfig(type: "button")
        terminal.title = "터미널"
        terminal.symbol = "terminal"
        var label = ItemConfig.label("글자", color: "#FFD60A")
        label.fontSize = 13
        var red = ItemConfig(type: "button")
        red.title = "녹화"
        red.symbol = "record.circle"
        red.bg = "#FF453A"
        let examples = ItemCatalog.exampleItems()

        let rows: [(name: String, items: [ItemConfig])] = [
            ("1-구독한도-넓게", [usage("wide"), ItemConfig(type: "flexibleSpace"), ItemConfig(type: "close")]),
            ("2-구독한도-미니막대-글자만", [usage("bars"), ItemConfig(type: "space"), usage("text"), ItemConfig(type: "flexibleSpace")]),
            ("3-정보위젯", [ItemCatalog.Kind.clock.makeItem(forLeftArea: true), clockDate, ItemCatalog.Kind.battery.makeItem(forLeftArea: true),
                          ItemCatalog.Kind.cpu.makeItem(forLeftArea: true), ItemCatalog.Kind.memory.makeItem(forLeftArea: true),
                          weather, ItemCatalog.Kind.stock.makeItem(forLeftArea: true), stockApple, shell, ItemConfig(type: "flexibleSpace")]),
            ("4-버튼-꾸미기", [ItemConfig(type: "escape")] + Array(examples[3...6]) + [terminal, red, label, ItemConfig(type: "flexibleSpace"), ItemConfig(type: "close")]),
            ("5-예시모음", examples + [ItemConfig(type: "flexibleSpace"), ItemConfig(type: "close")]),
            ("6-개발도구-바로가기", Array(ItemCatalog.installedDevApps().prefix(16)).map { ItemCatalog.appItem($0.id) }
                + [ItemConfig(type: "flexibleSpace"), ItemConfig(type: "close")]),
            ("7-크기-조절", sizeDemoItems()),
            ("9-모든-아이템-1", allKindsRow(part: 0)),
            ("9-모든-아이템-2", allKindsRow(part: 1)),
            ("8-재생중인-음악", {
                var text = ItemCatalog.Kind.nowPlaying.makeItem(forLeftArea: true)
                text.style = "text"
                text.format = "{artist} - {title}"
                text.width = 200
                var long = ItemCatalog.Kind.nowPlaying.makeItem(forLeftArea: true)
                long.format = "{title} · {artist} · {album}"
                long.width = 180
                return ItemCatalog.musicItems() + [ItemConfig(type: "space"), text, ItemConfig(type: "space"),
                        ItemCatalog.Kind.nowPlaying.makeItem(forLeftArea: false), ItemConfig(type: "space"), long,
                        ItemConfig(type: "flexibleSpace"), ItemConfig(type: "close")]
            }()),
        ]

        final class BarBackground: NSView {
            override func draw(_ dirtyRect: NSRect) {
                NSColor.black.setFill()
                bounds.fill()
            }
        }

        let barSize = NSSize(width: 1085, height: 30)
        var windows: [(name: String, window: NSWindow, view: NSView)] = []
        var widgets: [BarWidget] = []
        for (rowIndex, row) in rows.enumerated() {
            let container = BarBackground(frame: NSRect(origin: .zero, size: barSize))
            let stack = NSStackView()
            stack.orientation = .horizontal
            stack.spacing = 6
            stack.alignment = .centerY
            stack.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(stack)
            NSLayoutConstraint.activate([
                stack.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 6),
                stack.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -6),
                stack.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            ])
            for (index, config) in row.items.enumerated() {
                let view: NSView
                switch config.type.lowercased() {
                case "flexiblespace":
                    let spacer = NSView()
                    spacer.setContentHuggingPriority(.init(1), for: .horizontal)
                    spacer.setContentCompressionResistancePriority(.init(1), for: .horizontal)
                    view = spacer
                default:
                    let built = ItemFactory.make(config, identifier: NSTouchBarItem.Identifier("render.\(rowIndex).\(index)"))
                    if let widget = built.widget { widgets.append(widget) }
                    guard let itemView = (built.item as? NSCustomTouchBarItem)?.view else { continue }
                    view = itemView
                    view.setContentHuggingPriority(.defaultHigh, for: .horizontal)
                }
                view.translatesAutoresizingMaskIntoConstraints = false
                view.heightAnchor.constraint(equalToConstant: 30).isActive = true
                stack.addArrangedSubview(view)
            }
            let window = NSWindow(contentRect: NSRect(origin: NSPoint(x: 40, y: 80 + rowIndex * 50), size: barSize),
                                  styleMask: .borderless, backing: .buffered, defer: false)
            window.appearance = NSAppearance(named: .darkAqua)
            window.contentView = container
            window.orderFrontRegardless()
            windows.append((name: row.name, window: window, view: container as NSView))
        }

        widgets.forEach { $0.start() }
        // 날씨·주식은 인터넷에서 받아 오므로 조금 기다린다
        RunLoop.main.run(until: Date().addingTimeInterval(9))

        var saved = 0
        for entry in windows {
            entry.window.displayIfNeeded()
            let view = entry.view
            let scale: CGFloat = 2
            guard let rep = NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: Int(view.bounds.width * scale), pixelsHigh: Int(view.bounds.height * scale),
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
            ) else { continue }
            rep.size = view.bounds.size
            view.cacheDisplay(in: view.bounds, to: rep)
            if let png = rep.representation(using: .png, properties: [:]) {
                let url = outputDir.appendingPathComponent("\(entry.name).png")
                if (try? png.write(to: url)) != nil {
                    saved += 1
                    print("✓ \(entry.name).png")
                }
            }
        }
        widgets.forEach { $0.stop() }
        return saved == rows.count ? 0 : 1
    }
}
