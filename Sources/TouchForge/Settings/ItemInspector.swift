import AppKit
import SwiftUI

// MARK: - 바인딩 도우미 (비어 있으면 nil 로 저장 → config.json 에서 키가 빠진다)

extension Binding where Value == String? {
    var orEmpty: Binding<String> {
        Binding<String>(
            get: { wrappedValue ?? "" },
            set: { wrappedValue = $0.isEmpty ? nil : $0 }
        )
    }
}

extension Binding where Value == Double? {
    /// 숫자 입력칸용. 빈칸이면 nil, 숫자가 아니면 바꾸지 않는다
    var asText: Binding<String> {
        Binding<String>(
            get: {
                guard let value = wrappedValue else { return "" }
                return value == value.rounded() && abs(value) < 1e9 ? String(Int(value)) : String(value)
            },
            set: { text in
                let trimmed = text.trimmingCharacters(in: .whitespaces)
                if trimmed.isEmpty { wrappedValue = nil }
                else if let number = Double(trimmed) { wrappedValue = number }
            }
        )
    }
}

enum HexColor {
    static func string(from color: Color) -> String? {
        guard let rgb = NSColor(color).usingColorSpace(.sRGB) else { return nil }
        let r = Int((rgb.redComponent * 255).rounded())
        let g = Int((rgb.greenComponent * 255).rounded())
        let b = Int((rgb.blueComponent * 255).rounded())
        let a = Int((rgb.alphaComponent * 255).rounded())
        return a >= 255 ? String(format: "#%02X%02X%02X", r, g, b) : String(format: "#%02X%02X%02X%02X", r, g, b, a)
    }
}

/// 색 고르기 + "기본" 버튼 (기본이면 키를 지운다)
struct ColorField: View {
    let label: String
    @Binding var hex: String?
    var fallback: NSColor = .white

    var body: some View {
        HStack {
            ColorPicker(label, selection: Binding(
                get: { Color(nsColor: NSColor.fromHex(hex) ?? fallback) },
                set: { hex = HexColor.string(from: $0) }
            ), supportsOpacity: true)
            if hex != nil {
                Text(hex ?? "").font(.caption.monospaced()).foregroundStyle(.secondary)
                Button("기본") { hex = nil }.controlSize(.small)
            } else {
                Text("기본").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - 아이템 속성

struct ItemInspector: View {
    @Binding var item: ItemConfig
    /// 왼쪽 영역 목록인지 (구독 한도 기본 모양 안내에 씀)
    let isLeftArea: Bool
    /// 처음 열 때 이 구역으로 스크롤 ("action", "longAction") — 화면 캡처용
    var scrollTarget: String? = nil

    private var kind: ItemCatalog.Kind? { ItemCatalog.Kind.from(item.type) }

    var body: some View {
        ScrollViewReader { proxy in
            form
                .onAppear {
                    guard let scrollTarget else { return }
                    DispatchQueue.main.async { proxy.scrollTo(scrollTarget, anchor: .top) }
                }
        }
    }

    private var form: some View {
        Form {
            Section {
                HStack {
                    Image(systemName: kind?.symbol ?? "questionmark.square")
                    Text(kind?.title ?? "알 수 없는 종류 (\(item.type))").font(.headline)
                }
            }

            switch kind {
            case .usage: usageSection
            case .nowPlaying:
                nowPlayingSection
                Section("눌렀을 때") {
                    ActionEditor(action: $item.action, emptyHint: "기본: 재생 / 일시정지")
                }
                .id("action")
                Section("길게 눌렀을 때") {
                    ActionEditor(action: $item.longAction, emptyHint: "기본: 다음 곡")
                }
                .id("longAction")
                sizeSection(font: true, icon: false)
                lookSection
            case .app:
                appSection
                Section("눌렀을 때") {
                    ActionEditor(action: $item.action, emptyHint: "기본: 이 앱 실행")
                }
                .id("action")
                sizeSection(font: item.title != nil, icon: true)
                lookSection
            case .button, .label:
                contentSection(titleLabel: "글자")
                actionSection
                sizeSection(font: true, icon: (item.symbol ?? "").isEmpty == false || (item.image ?? "").isEmpty == false)
                lookSection
            case .clock:
                Section("시계") {
                    TextField("형식", text: $item.format.orEmpty, prompt: Text("HH:mm"))
                    Text("예: HH:mm → 14:05, M/d E HH:mm → 12/1 월 14:05").font(.caption).foregroundStyle(.secondary)
                }
                sizeSection(font: true, icon: false)
                lookSection
            case .battery, .cpu, .memory:
                Section("표시") {
                    TextField("앞에 붙일 글자", text: $item.title.orEmpty)
                    TextField("갱신 주기(초)", text: $item.interval.asText, prompt: Text("기본값"))
                }
                sizeSection(font: true, icon: false)
                lookSection
            case .weather:
                Section("날씨 (open-meteo)") {
                    TextField("위도", text: $item.latitude.asText)
                    TextField("경도", text: $item.longitude.asText)
                    TextField("갱신 주기(초)", text: $item.interval.asText, prompt: Text("900"))
                    TextField("앞에 붙일 글자", text: $item.title.orEmpty)
                }
                sizeSection(font: true, icon: false)
                lookSection
            case .stock:
                Section("주식 (야후 파이낸스)") {
                    TextField("종목 코드", text: $item.ticker.orEmpty, prompt: Text("005930.KS, AAPL"))
                    TextField("표시 이름", text: $item.name.orEmpty)
                    TextField("갱신 주기(초)", text: $item.interval.asText, prompt: Text("300"))
                }
                sizeSection(font: true, icon: false)
                lookSection
            case .shell:
                Section("셸 명령") {
                    TextField("명령", text: $item.command.orEmpty, prompt: Text("date +%H:%M"))
                        .font(.body.monospaced())
                    TextField("갱신 주기(초)", text: $item.interval.asText, prompt: Text("10"))
                    TextField("앞에 붙일 글자", text: $item.title.orEmpty)
                }
                actionSection
                sizeSection(font: true, icon: false)
                lookSection
            case .image:
                Section("이미지 · GIF") {
                    HStack {
                        TextField("파일 경로", text: $item.image.orEmpty, prompt: Text("~/Pictures/a.gif"))
                        Button("고르기…") { if let path = AppInfo.chooseImage() { item.image = path } }
                    }
                    Text("~/… 경로, 절대 경로, 또는 설정 폴더 기준 상대 경로(sample.gif)").font(.caption).foregroundStyle(.secondary)
                }
                sizeSection(font: false, icon: false)
                actionSection
            case .marquee:
                Section("흐르는 글자") {
                    TextField("내용", text: $item.text.orEmpty)
                    TextField("속도(초당 pt)", text: $item.speed.asText, prompt: Text("30"))
                }
                actionSection
                sizeSection(font: true, icon: false)
                lookSection
            case .space:
                Section("빈 칸") {
                    SliderRow(title: "폭", value: $item.width, defaultValue: 16, range: 4...200, unit: "pt", allowsAuto: false)
                }
            case .flexibleSpace:
                Section { Text("남는 폭을 모두 채워요. 뒤에 오는 아이템이 오른쪽 끝으로 밀려나요.").foregroundStyle(.secondary) }
            case .close:
                Section { Text("누르면 TouchForge 터치바를 접고, 앞에 있는 앱의 원래 터치바를 보여줘요.").foregroundStyle(.secondary) }
            case .escape:
                Section { Text("esc 키를 보내요. (손쉬운 사용 권한 필요)").foregroundStyle(.secondary) }
            case .defaults:
                Section { Text("이 자리에 \"기본(왼쪽)\" 구성의 아이템들이 그대로 들어가요. 기본 구성을 바꾸면 여기도 같이 바뀌어요.").foregroundStyle(.secondary) }
            case .none:
                Section {
                    Text("설정 화면에서 지원하지 않는 종류예요. config.json 에서 직접 고칠 수 있어요.").foregroundStyle(.secondary)
                    TextField("type", text: $item.type)
                }
            }
        }
        .formStyle(.grouped)
    }

    // MARK: 재생 중인 음악

    @ViewBuilder private var nowPlayingSection: some View {
        Section("지금 감지된 음악") {
            NowPlayingStatusRow(onlyApp: item.app)
        }
        .id("nowPlaying")
        Section("모양") {
            Picker("표시", selection: Binding(
                get: { (item.style ?? "full").lowercased() },
                set: { item.style = $0 }
            )) {
                Text("앨범 아트 + 곡 이름").tag("full")
                Text("곡 이름만").tag("text")
                Text("앨범 아트만 (좁은 칸용)").tag("icon")
            }
            .pickerStyle(.radioGroup)
            TextField("표시 형식", text: $item.format.orEmpty, prompt: Text("{title} · {artist}"))
            Text("{title} 곡 이름, {artist} 가수, {album} 앨범, {app} 재생하는 앱. 예: {artist} - {title}")
                .font(.caption).foregroundStyle(.secondary)
            TextField("재생 중인 곡이 없을 때", text: Binding(
                get: { item.text ?? "재생 중인 음악 없음" },
                set: { item.text = $0 == "재생 중인 음악 없음" ? nil : $0 }
            ))
            TextField("흐르는 속도(초당 pt, 0 이면 멈춤)", text: $item.speed.asText, prompt: Text("30"))
        }
        .id("nowPlayingLook")
        Section("어느 앱의 음악") {
            Picker("앱", selection: Binding(
                get: { item.app ?? "" },
                set: { item.app = $0.isEmpty ? nil : $0 }
            )) {
                Text("모든 앱 (맨 먼저 잡힌 것)").tag("")
                ForEach(NowPlayingCenter.scriptableApps) { app in
                    Text(app.name).tag(app.id)
                }
                if let app = item.app, !NowPlayingCenter.scriptableApps.contains(where: { $0.id == app }) {
                    Text(NowPlayingInfo.appName(app)).tag(app)
                }
            }
            HStack {
                TextField("번들 ID 직접 입력", text: $item.app.orEmpty, prompt: Text("예: com.naver.Whale"))
                Button("앱 고르기…") { if let id = AppInfo.chooseApp() { item.app = id } }
            }
            Text("음악 앱 · Spotify 는 직접 물어봐서 항상 잡혀요(처음 한 번 \"자동화\" 허용). 유튜브 · 유튜브 뮤직 · 사운드클라우드 같은 웹사이트에서 트는 음악도 잡혀요(앨범 그림 대신 브라우저 아이콘).")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    // MARK: 구독 한도

    @ViewBuilder private var usageSection: some View {
        Section("모양") {
            Picker("표시", selection: Binding(
                get: { (item.style ?? "bars").lowercased() },
                set: { item.style = $0 }
            )) {
                Text("넓게 — Claude 42% · 2:10").tag("wide")
                Text("미니 막대 — C 42").tag("bars")
                Text("글자만 — C42 X73").tag("text")
            }
            .pickerStyle(.radioGroup)
            Text(isLeftArea ? "왼쪽 빈 칸에는 '넓게'가 잘 맞아요." : "컨트롤 스트립은 좁아서 '미니 막대'나 '글자만'이 맞아요.")
                .font(.caption).foregroundStyle(.secondary)
        }
        Section("크기") {
            SliderRow(title: "폭", value: $item.width, defaultValue: 390, range: 60...700, unit: "pt", allowsAuto: true)
            Text("폭을 정하면 서비스 칸들이 그 폭을 나눠 써요.").font(.caption).foregroundStyle(.secondary)
        }
        Section("보여줄 서비스") {
            ForEach(ItemCatalog.usageProviders) { provider in
                Toggle(provider.title, isOn: providerBinding(provider.id))
            }
            Text("모두 켜 두면 연결된 서비스가 다 나와요. 연결 안 된 서비스는 칸이 생기지 않아요.")
                .font(.caption).foregroundStyle(.secondary)
        }
        Section("눌렀을 때") {
            ActionEditor(action: $item.action, emptyHint: "기본: 구독 한도 펼치기")
        }
    }

    private func providerBinding(_ id: String) -> Binding<Bool> {
        Binding(
            get: { item.providers.map { $0.map { $0.lowercased() }.contains(id) } ?? true },
            set: { isOn in
                var current = Set((item.providers ?? ItemCatalog.usageProviders.map(\.id)).map { $0.lowercased() })
                if isOn { current.insert(id) } else { current.remove(id) }
                let all = Set(ItemCatalog.usageProviders.map(\.id))
                // 전부 켜져 있으면 키를 지운다 (= 모두)
                item.providers = current == all ? nil : ItemCatalog.usageProviders.map(\.id).filter { current.contains($0) }
            }
        )
    }

    // MARK: 글자 · 모양

    @ViewBuilder private func contentSection(titleLabel: String) -> some View {
        Section("내용") {
            TextField(titleLabel, text: $item.title.orEmpty)
            HStack {
                TextField("SF Symbol 아이콘", text: $item.symbol.orEmpty, prompt: Text("예: safari, terminal"))
                if let symbol = item.symbol, !symbol.isEmpty { Image(systemName: symbol) }
            }
            HStack {
                TextField("아이콘 이미지", text: $item.image.orEmpty, prompt: Text("선택 사항"))
                Button("고르기…") { if let path = AppInfo.chooseImage() { item.image = path } }
            }
        }
    }

    @ViewBuilder private var lookSection: some View {
        Section("모양") {
            ColorField(label: "글자 색", hex: $item.color)
            ColorField(label: "배경 색", hex: $item.bg, fallback: NSColor(white: 0.23, alpha: 1))
            if kind == .button || kind == .label || kind == .app {
                Toggle("키 모양 테두리", isOn: Binding(
                    get: { item.bordered ?? (kind == .button || kind == .app) },
                    set: { item.bordered = $0 }
                ))
            }
        }
    }

    // MARK: 앱 바로가기

    @ViewBuilder private var appSection: some View {
        Section("앱") {
            HStack(spacing: 10) {
                if let app = item.app, let icon = AppInfo.icon(for: app, size: 32) {
                    Image(nsImage: icon)
                } else {
                    Image(systemName: "questionmark.app").font(.title)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.app.map { $0.contains("/") ? ($0 as NSString).lastPathComponent : AppInfo.name(for: $0) } ?? "앱을 골라 주세요")
                        .font(.headline)
                    if let app = item.app, !app.contains("/"), AppInfo.url(for: app) == nil {
                        Text("이 맥에서 찾을 수 없는 앱이에요").font(.caption).foregroundStyle(Color.orange)
                    }
                }
                Spacer()
                Menu("바꾸기") {
                    let installed = ItemCatalog.installedDevApps()
                    if !installed.isEmpty {
                        Section("개발 도구") {
                            ForEach(installed) { app in
                                Button(app.title) { item.app = app.id }
                            }
                        }
                    }
                    Button("다른 앱 선택…") { if let id = AppInfo.chooseApp() { item.app = id } }
                }
                .fixedSize()
            }
            TextField("번들 ID 또는 .app 경로", text: $item.app.orEmpty, prompt: Text("com.microsoft.VSCode"))
                .font(.body.monospaced())
            Toggle("앱 이름도 표시", isOn: Binding(
                get: { item.title != nil },
                set: { item.title = $0 ? (item.app.map { AppInfo.name(for: $0) } ?? "") : nil }
            ))
            if item.title != nil {
                TextField("표시할 이름", text: Binding(get: { item.title ?? "" }, set: { item.title = $0 }))
            }
        }
    }

    // MARK: 크기

    /// 폭 · 글자 크기 · 아이콘 크기 + 작게/보통/크게
    @ViewBuilder private func sizeSection(font: Bool, icon: Bool) -> some View {
        Section("크기") {
            SliderRow(title: "폭", value: $item.width, defaultValue: 80, range: 20...500, unit: "pt", allowsAuto: true)
            if font {
                SliderRow(title: "글자 크기", value: $item.fontSize, defaultValue: 15, range: 8...26, unit: "pt", allowsAuto: true)
            }
            if icon {
                SliderRow(title: "아이콘 크기", value: $item.iconSize, defaultValue: 24, range: 12...30, unit: "pt", allowsAuto: true)
            }
            if font || icon {
                HStack {
                    Text("한 번에 맞추기")
                    Spacer()
                    Picker("", selection: Binding(
                        get: { currentPreset },
                        set: { preset in
                            if font { item.fontSize = preset.fontSize }
                            if icon { item.iconSize = preset.iconSize }
                        }
                    )) {
                        ForEach(ItemCatalog.SizePreset.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                }
            }
            Text("터치바 높이는 30pt 로 정해져 있어요. 아이콘은 30pt 까지 커져요.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .id("size")
    }

    private var currentPreset: ItemCatalog.SizePreset {
        ItemCatalog.SizePreset.allCases.first { $0.fontSize == item.fontSize && $0.iconSize == item.iconSize } ?? .normal
    }

    @ViewBuilder private var actionSection: some View {
        Section("눌렀을 때") {
            ActionEditor(action: $item.action)
        }
        .id("action")
        Section("길게 눌렀을 때") {
            ActionEditor(action: $item.longAction)
        }
        .id("longAction")
    }
}

// MARK: - 동작 편집

struct ActionEditor: View {
    @Binding var action: ActionConfig?
    var emptyHint: String? = nil

    private var kind: ItemCatalog.ActionKind { ItemCatalog.ActionKind.from(action) }

    var body: some View {
        Picker("동작", selection: Binding(
            get: { kind },
            set: { newKind in
                guard newKind != kind else { return }
                action = newKind == .none ? nil : ActionConfig(type: newKind.rawValue)
                if newKind == .key { action?.key = "a"; action?.modifiers = ["cmd"] }
                if newKind == .media { action?.key = "playPause" }
            }
        )) {
            ForEach(ItemCatalog.ActionKind.allCases) { kind in
                Text(kind == .none ? (emptyHint ?? kind.title) : kind.title).tag(kind)
            }
        }

        switch kind {
        case .launch:
            HStack {
                TextField("번들 ID 또는 .app 경로", text: field(\.app), prompt: Text("com.apple.Safari"))
                Button("앱 고르기…") { if let id = AppInfo.chooseApp() { action?.app = id } }
            }
            if let app = action?.app, !app.isEmpty, !app.contains("/") {
                Text(AppInfo.url(for: app) == nil ? "이 맥에서 찾을 수 없는 앱이에요" : AppInfo.name(for: app))
                    .font(.caption).foregroundStyle(AppInfo.url(for: app) == nil ? Color.orange : Color.secondary)
            }
        case .key:
            Picker("키", selection: field(\.key)) {
                ForEach(ItemCatalog.keyNames, id: \.self) { Text($0).tag($0) }
            }
            HStack {
                Text("보조 키")
                Spacer()
                ForEach(ItemCatalog.modifiers) { modifier in
                    Toggle(modifier.title, isOn: modifierBinding(modifier.id)).toggleStyle(.button)
                }
            }
            Text("다른 앱에 키를 보내려면 손쉬운 사용 권한이 필요해요.").font(.caption).foregroundStyle(.secondary)
        case .media:
            Picker("키", selection: Binding(
                get: { (action?.key ?? "").lowercased() },
                set: { action?.key = $0 }
            )) {
                ForEach(ItemCatalog.mediaKeys) { Text($0.title).tag($0.id.lowercased()) }
            }
        case .url:
            TextField("주소 또는 파일 경로", text: field(\.url), prompt: Text("https://claude.ai"))
        case .shell:
            TextField("명령", text: field(\.command), prompt: Text("open -a Calculator"))
                .font(.body.monospaced())
        case .applescript:
            TextEditor(text: field(\.source))
                .font(.body.monospaced())
                .frame(minHeight: 60)
        case .none, .minimize, .usage, .usageRefresh:
            EmptyView()
        }
    }

    private func field(_ keyPath: WritableKeyPath<ActionConfig, String?>) -> Binding<String> {
        Binding(
            get: { action?[keyPath: keyPath] ?? "" },
            set: { value in action?[keyPath: keyPath] = value.isEmpty ? nil : value }
        )
    }

    private func modifierBinding(_ id: String) -> Binding<Bool> {
        Binding(
            get: { (action?.modifiers ?? []).map { $0.lowercased() }.contains(id) },
            set: { isOn in
                var list = (action?.modifiers ?? []).map { $0.lowercased() }.filter { $0 != id }
                if isOn { list.append(id) }
                let order = ItemCatalog.modifiers.map(\.id)
                list.sort { (order.firstIndex(of: $0) ?? 9) < (order.firstIndex(of: $1) ?? 9) }
                action?.modifiers = list.isEmpty ? nil : list
            }
        )
    }
}

// MARK: - 슬라이더 한 줄

/// "자동"(키 없음) 또는 슬라이더 값. 자동을 끄면 기본값에서 시작한다
struct SliderRow: View {
    let title: String
    @Binding var value: Double?
    let defaultValue: Double
    let range: ClosedRange<Double>
    var unit: String = ""
    var allowsAuto = true

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                Spacer()
                if let value {
                    Text("\(Int(value.rounded()))\(unit)")
                        .font(.body.monospacedDigit())
                } else if !allowsAuto {
                    Text("\(Int(defaultValue.rounded()))\(unit)")
                        .font(.body.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                if allowsAuto {
                    Toggle("자동", isOn: Binding(
                        get: { value == nil },
                        set: { value = $0 ? nil : defaultValue }
                    ))
                    .toggleStyle(.checkbox)
                }
            }
            Slider(
                value: Binding(
                    get: { min(max(value ?? defaultValue, range.lowerBound), range.upperBound) },
                    set: { value = $0.rounded() }
                ),
                in: range
            )
            .disabled(allowsAuto && value == nil)
        }
    }
}


// MARK: - 지금 감지된 음악 (설정 창에서 바로 확인)

final class NowPlayingStatus: ObservableObject {
    @Published var info: NowPlayingInfo?
    @Published var checked = false
    private var observer: UUID?

    func start() {
        guard observer == nil else { return }
        observer = NowPlayingCenter.shared.observe { [weak self] info in
            self?.info = info
            self?.checked = true
        }
    }

    func stop() {
        if let observer { NowPlayingCenter.shared.remove(observer) }
        observer = nil
    }

    deinit { stop() }
}

struct NowPlayingStatusRow: View {
    let onlyApp: String?
    @StateObject private var status = NowPlayingStatus()

    var body: some View {
        HStack(spacing: 10) {
            artwork
                .frame(width: 36, height: 36)
                .clipShape(RoundedRectangle(cornerRadius: 6))
            VStack(alignment: .leading, spacing: 2) {
                if let info = shown {
                    Text(info.title.isEmpty ? "(제목 없음)" : info.title).font(.headline).lineLimit(1)
                    Text([info.artist, info.album].filter { !$0.isEmpty }.joined(separator: " · ")).lineLimit(1)
                        .foregroundStyle(.secondary)
                    Text("\(info.isPlaying ? "▶︎ 재생 중" : "⏸ 일시정지") · \(NowPlayingInfo.appName(info.source).isEmpty ? "앱 모름" : NowPlayingInfo.appName(info.source))")
                        .font(.caption).foregroundStyle(info.isPlaying ? Color.green : Color.secondary)
                } else {
                    Text(status.checked ? "재생 중인 음악이 없어요" : "찾는 중…").font(.headline)
                    Text(onlyApp.map { NowPlayingInfo.appName($0) + " 에서 재생하면 여기 바로 나와요." } ?? "음악 앱 · Spotify · 브라우저에서 재생하면 여기 바로 나와요.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            Button {
                NowPlayingCenter.shared.refresh()
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .buttonStyle(.borderless)
            .help("다시 찾기")
        }
        .onAppear { status.start() }
        .onDisappear { status.stop() }
    }

    private var shown: NowPlayingInfo? {
        guard let info = status.info else { return nil }
        if let onlyApp, !onlyApp.isEmpty, info.source.lowercased() != onlyApp.lowercased() { return nil }
        return info
    }

    @ViewBuilder private var artwork: some View {
        if let image = shown?.artwork {
            Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
        } else if let source = shown?.source, let icon = AppInfo.icon(for: source, size: 36) {
            Image(nsImage: icon).resizable()
        } else {
            ZStack {
                Color(white: 0.3)
                Image(systemName: "music.note").foregroundStyle(.white)
            }
        }
    }
}
