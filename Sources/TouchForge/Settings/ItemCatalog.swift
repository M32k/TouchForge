import Foundation

/// 설정 화면에서 고를 수 있는 아이템·동작 종류
enum ItemCatalog {
    enum Kind: String, CaseIterable, Identifiable {
        case usage, nowPlaying, app, button, label, clock, battery, cpu, memory, weather, stock, shell, image, marquee
        case space, flexibleSpace, close, escape, defaults

        var id: String { rawValue }

        var title: String {
            switch self {
            case .usage: return "구독 한도"
            case .nowPlaying: return "재생 중인 음악"
            case .app: return "앱 바로가기"
            case .button: return "버튼"
            case .label: return "글자"
            case .clock: return "시계"
            case .battery: return "배터리"
            case .cpu: return "CPU 사용률"
            case .memory: return "메모리 사용률"
            case .weather: return "날씨"
            case .stock: return "주식"
            case .shell: return "셸 명령 결과"
            case .image: return "이미지 · GIF"
            case .marquee: return "흐르는 글자"
            case .space: return "빈 칸 (고정 폭)"
            case .flexibleSpace: return "빈 칸 (남는 폭 채우기)"
            case .close: return "« 접기 버튼"
            case .escape: return "esc 키"
            case .defaults: return "기본 구성 넣기"
            }
        }

        var symbol: String {
            switch self {
            case .usage: return "chart.bar.fill"
            case .nowPlaying: return "music.note"
            case .app: return "square.grid.2x2"
            case .button: return "rectangle.fill"
            case .label: return "textformat"
            case .clock: return "clock"
            case .battery: return "battery.75"
            case .cpu: return "cpu"
            case .memory: return "memorychip"
            case .weather: return "cloud.sun"
            case .stock: return "chart.line.uptrend.xyaxis"
            case .shell: return "terminal"
            case .image: return "photo"
            case .marquee: return "text.append"
            case .space: return "arrow.left.and.right"
            case .flexibleSpace: return "arrow.left.and.right.square"
            case .close: return "chevron.left.2"
            case .escape: return "escape"
            case .defaults: return "square.stack"
            }
        }

        /// 추가 메뉴에서 묶을 그룹
        var group: Int {
            switch self {
            case .usage, .nowPlaying, .clock, .battery, .cpu, .memory, .weather, .stock, .shell: return 0   // 정보
            case .app, .button, .label, .image, .marquee: return 1                                // 버튼·꾸미기
            case .space, .flexibleSpace, .close, .escape, .defaults: return 2                      // 배치
            }
        }

        static let groupTitles = ["정보", "버튼 · 꾸미기", "배치"]

        /// JSON type 문자열 → 종류 (별칭 포함)
        static func from(_ type: String) -> Kind? {
            switch type.lowercased() {
            case "usage", "limitlens": return .usage
            case "nowplaying", "music", "now-playing": return .nowPlaying
            case "app", "launcher": return .app
            case "button": return .button
            case "label": return .label
            case "clock": return .clock
            case "battery": return .battery
            case "cpu": return .cpu
            case "memory", "ram": return .memory
            case "weather": return .weather
            case "stock": return .stock
            case "shell": return .shell
            case "image", "gif": return .image
            case "marquee": return .marquee
            case "space", "smallspace", "largespace": return .space
            case "flexiblespace", "flexible": return .flexibleSpace
            case "close", "minimize": return .close
            case "escape", "esc": return .escape
            case "defaults": return .defaults
            default: return nil
            }
        }

        /// 새로 추가할 때의 기본값
        func makeItem(forLeftArea: Bool) -> ItemConfig {
            var item = ItemConfig(type: rawValue)
            switch self {
            case .usage:
                item.style = forLeftArea ? "wide" : "bars"
            case .nowPlaying:
                item.style = forLeftArea ? "full" : "icon"
                item.width = forLeftArea ? 220 : nil
            case .app:
                item.app = "com.apple.Terminal"
            case .button:
                item.title = "새 버튼"
                item.action = ActionConfig(type: "launch", app: "com.apple.Terminal")
            case .label:
                item.title = "글자"
            case .clock:
                item.format = "HH:mm"
                item.width = 50
            case .battery:
                item.width = 58
            case .cpu, .memory:
                item.interval = 3
            case .weather:
                item.latitude = 37.57
                item.longitude = 126.98
                item.interval = 900
            case .stock:
                item.ticker = "005930.KS"
                item.name = "삼성전자"
                item.interval = 300
            case .shell:
                item.title = ""
                item.command = "date +%H:%M"
                item.interval = 10
            case .image:
                item.image = "sample.gif"
                item.width = 60
            case .marquee:
                item.text = "흐르는 글자"
                item.speed = 30
                item.width = 200
            case .space:
                item.width = 16
            case .flexibleSpace:
                item.type = "flexibleSpace"
            case .close, .escape, .defaults:
                break
            }
            return item
        }
    }

    // MARK: 개발 도구 바로가기

    /// 개발할 때 자주 쓰는 앱 (번들 ID). 설정 화면에는 이 맥에 설치된 것만 보여준다
    static let devApps: [Choice] = [
        // 터미널
        Choice(id: "com.apple.Terminal", title: "터미널"),
        Choice(id: "com.googlecode.iterm2", title: "iTerm"),
        Choice(id: "dev.warp.Warp-Stable", title: "Warp"),
        Choice(id: "com.mitchellh.ghostty", title: "Ghostty"),
        // 에디터 · IDE
        Choice(id: "com.microsoft.VSCode", title: "Visual Studio Code"),
        Choice(id: "com.todesktop.230313mxl4w4u92", title: "Cursor"),
        Choice(id: "dev.zed.Zed", title: "Zed"),
        Choice(id: "com.apple.dt.Xcode", title: "Xcode"),
        Choice(id: "com.jetbrains.intellij", title: "IntelliJ IDEA"),
        Choice(id: "com.jetbrains.intellij.ce", title: "IntelliJ IDEA CE"),
        Choice(id: "com.jetbrains.pycharm", title: "PyCharm"),
        Choice(id: "com.jetbrains.pycharm.ce", title: "PyCharm CE"),
        Choice(id: "com.jetbrains.WebStorm", title: "WebStorm"),
        Choice(id: "com.google.android.studio", title: "Android Studio"),
        Choice(id: "com.sublimetext.4", title: "Sublime Text"),
        // AI
        Choice(id: "com.anthropic.claudefordesktop", title: "Claude"),
        Choice(id: "com.openai.chat", title: "ChatGPT"),
        // 브라우저
        Choice(id: "com.google.Chrome", title: "Chrome"),
        Choice(id: "com.naver.Whale", title: "웨일"),
        Choice(id: "com.apple.Safari", title: "Safari"),
        Choice(id: "company.thebrowser.Browser", title: "Arc"),
        // 도구
        Choice(id: "com.github.GitHubClient", title: "GitHub Desktop"),
        Choice(id: "com.docker.docker", title: "Docker"),
        Choice(id: "com.postmanlabs.mac", title: "Postman"),
        Choice(id: "com.tinyapp.TablePlus", title: "TablePlus"),
        Choice(id: "com.figma.Desktop", title: "Figma"),
        Choice(id: "notion.id", title: "Notion"),
        Choice(id: "com.tinyspeck.slackmacgap", title: "Slack"),
        Choice(id: "com.hnc.Discord", title: "Discord"),
        Choice(id: "com.apple.ActivityMonitor", title: "활성 상태 보기"),
        Choice(id: "com.apple.finder", title: "Finder"),
    ]

    /// 이 맥에 설치된 개발 도구만
    static func installedDevApps() -> [Choice] {
        devApps.filter { AppInfo.url(for: $0.id) != nil }
    }

    /// 앱 바로가기 아이템 하나
    static func appItem(_ bundleID: String) -> ItemConfig {
        var item = ItemConfig(type: "app")
        item.app = bundleID
        return item
    }

    /// 크기 한 번에 맞추기 (글자 크기, 아이콘 크기). nil 은 기본값
    enum SizePreset: String, CaseIterable, Identifiable {
        case small, normal, large
        var id: String { rawValue }
        var title: String {
            switch self {
            case .small: return "작게"
            case .normal: return "보통"
            case .large: return "크게"
            }
        }
        var fontSize: Double? {
            switch self {
            case .small: return 12
            case .normal: return nil
            case .large: return 18
            }
        }
        var iconSize: Double? {
            switch self {
            case .small: return 16
            case .normal: return nil
            case .large: return 28
            }
        }
    }

    /// "음악 세트 넣기": 재생 중인 곡 + 이전 · 재생/일시정지 · 다음 버튼
    static func musicItems() -> [ItemConfig] {
        var song = Kind.nowPlaying.makeItem(forLeftArea: true)
        song.width = 240
        func control(_ symbol: String, _ key: String) -> ItemConfig {
            var button = ItemConfig(type: "button")
            button.symbol = symbol
            button.width = 44
            button.action = ActionConfig(type: "media", key: key)
            return button
        }
        return [song, control("backward.fill", "previous"), control("playpause.fill", "playPause"), control("forward.fill", "next")]
    }

    /// "예시 모음 넣기" 로 한 번에 넣는 아이템들 (구독 한도 말고 다른 기능을 바로 써 볼 수 있게)
    static func exampleItems() -> [ItemConfig] {
        let clock = Kind.clock.makeItem(forLeftArea: true)
        let weather = Kind.weather.makeItem(forLeftArea: true)
        let stock = Kind.stock.makeItem(forLeftArea: true)
        var gif = Kind.image.makeItem(forLeftArea: true)
        gif.width = nil   // 그림 비율대로
        var marquee = Kind.marquee.makeItem(forLeftArea: true)
        marquee.text = "TouchForge — 터치바를 내 마음대로"
        marquee.width = 160
        var safari = ItemConfig(type: "button")
        safari.symbol = "safari"
        safari.action = ActionConfig(type: "launch", app: "com.apple.Safari")
        var newTab = ItemConfig(type: "button")
        newTab.title = "새 탭"
        newTab.symbol = "plus"
        newTab.bg = "#20C997"
        newTab.action = ActionConfig(type: "key", key: "t", modifiers: ["cmd"])
        return [clock, weather, stock, gif, marquee, safari, newTab]
    }

    /// 버튼 동작 종류
    enum ActionKind: String, CaseIterable, Identifiable {
        case none = ""
        case launch, key, media, url, shell, applescript, minimize, usage
        case usageRefresh = "usageRefresh"

        var id: String { rawValue }

        var title: String {
            switch self {
            case .none: return "없음"
            case .launch: return "앱 실행"
            case .key: return "단축키 입력"
            case .media: return "미디어 · 밝기 키"
            case .url: return "URL · 파일 열기"
            case .shell: return "셸 명령 실행"
            case .applescript: return "AppleScript 실행"
            case .minimize: return "터치바 접기"
            case .usage: return "구독 한도 펼치기"
            case .usageRefresh: return "구독 한도 새로고침"
            }
        }

        static func from(_ action: ActionConfig?) -> ActionKind {
            guard let type = action?.type.lowercased() else { return .none }
            switch type {
            case "launch", "app": return .launch
            case "key": return .key
            case "media": return .media
            case "url", "open": return .url
            case "shell": return .shell
            case "applescript": return .applescript
            case "minimize", "close": return .minimize
            case "usage": return .usage
            case "usagerefresh": return .usageRefresh
            default: return .none
            }
        }
    }

    /// 고를 수 있는 값 하나 (id 는 config.json 에 들어가는 값)
    struct Choice: Identifiable, Hashable {
        let id: String
        let title: String
    }

    static let mediaKeys: [Choice] = [
        Choice(id: "volumeUp", title: "볼륨 올리기"), Choice(id: "volumeDown", title: "볼륨 내리기"),
        Choice(id: "mute", title: "음소거"),
        Choice(id: "brightnessUp", title: "밝기 올리기"), Choice(id: "brightnessDown", title: "밝기 내리기"),
        Choice(id: "playPause", title: "재생 · 일시정지"), Choice(id: "next", title: "다음 곡"),
        Choice(id: "previous", title: "이전 곡"),
    ]

    static let keyNames: [String] = KeyCodes.map.keys.sorted { a, b in
        // 글자 한 개짜리 → 기능키 → 나머지 순
        func rank(_ s: String) -> Int { s.count == 1 ? 0 : (s.hasPrefix("f") && Int(s.dropFirst()) != nil ? 1 : 2) }
        let (ra, rb) = (rank(a), rank(b))
        if ra != rb { return ra < rb }
        if ra == 1 { return Int(a.dropFirst())! < Int(b.dropFirst())! }
        return a < b
    }

    static let modifiers: [Choice] = [
        Choice(id: "cmd", title: "⌘"), Choice(id: "shift", title: "⇧"), Choice(id: "option", title: "⌥"),
        Choice(id: "control", title: "⌃"), Choice(id: "fn", title: "fn"),
    ]

    static let usageProviders: [Choice] = [
        Choice(id: "claude", title: "Claude"), Choice(id: "codex", title: "ChatGPT · Codex"),
        Choice(id: "gemini", title: "Gemini CLI"),
    ]
}
