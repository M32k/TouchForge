import AppKit
import Combine
import SwiftUI
import UniformTypeIdentifiers

/// config.json ↔ 데이터 변환 (설정 화면 저장과 자체 검사에서 같이 쓴다)
enum ConfigCodec {
    static func encode(_ config: TouchForgeConfig) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        var data = try encoder.encode(config)
        data.append(0x0A)   // 끝 줄바꿈
        return data
    }

    static func decode(_ data: Data) throws -> TouchForgeConfig {
        try JSONDecoder().decode(TouchForgeConfig.self, from: data)
    }

    static var defaultConfig: TouchForgeConfig? {
        try? decode(Data(DefaultConfig.json.utf8))
    }
}

/// 설정 화면에서 편집하는 터치바 목록 하나
enum BarListKey: Hashable {
    case leftDefault          // 기본(왼쪽 영역) — JSON "default"
    case fullBar              // 터치바 전체 덮기 — JSON "fullBar"
    case passthroughStrip     // 예외 앱일 때 컨트롤 스트립 — JSON "passthroughStrip"
    case strip                // 컨트롤 스트립 — JSON "strip"
    case app(String)          // 앱별 프리셋 — JSON "apps"[번들 ID]
}

/// 목록 안의 아이템 한 칸. 편집 중 순서가 바뀌어도 선택이 유지되도록 고유 ID 를 붙인다
struct BarSlot: Identifiable {
    let id = UUID()
    var item: ItemConfig
}

/// 터치바 표시 방식 (mode + hideControlStrip 조합)
enum DisplayMode: String, CaseIterable, Identifiable {
    case leftArea     // full + hideControlStrip false
    case stripOnly    // strip
    case fullBar      // full + hideControlStrip true

    var id: String { rawValue }

    var title: String {
        switch self {
        case .leftArea: return "왼쪽 빈 칸에 표시 (추천)"
        case .stripOnly: return "컨트롤 스트립에만 추가"
        case .fullBar: return "터치바 전체를 덮기"
        }
    }

    var detail: String {
        switch self {
        case .leftArea:
            return "오른쪽 애플 컨트롤 스트립(밝기·볼륨 등)은 그대로 두고, 왼쪽 빈 칸에 TouchForge 를 띄워요. 예외 앱에서는 애플 터치바가 나와요. 「왼쪽 빈 칸」 구성을 써요."
        case .stripOnly:
            return "애플 터치바를 항상 유지하고, 오른쪽 컨트롤 스트립 안에 작은 아이템만 끼워 넣어요(「컨트롤 스트립」 구성). TouchForge 아이콘을 누르면 「전체 덮기」 구성이 열려요."
        case .fullBar:
            return "오른쪽 컨트롤 스트립까지 덮고 터치바 전체를 써요. 볼륨·밝기 버튼이 필요하면 직접 넣어야 해요. 「전체 덮기」 구성을 써요(비어 있으면 왼쪽 빈 칸 구성)."
        }
    }
}

@MainActor
final class SettingsModel: ObservableObject {
    // 목록이 아닌 값들 (mode, hideControlStrip, passthrough)
    @Published var config: TouchForgeConfig
    // 편집 중인 목록들
    @Published var lists: [BarListKey: [BarSlot]] = [:]
    // 앱별 프리셋 번들 ID (사이드바 순서)
    @Published var presetApps: [String] = []
    /// 마지막 저장 결과 (화면 아래에 표시)
    @Published var status: String?
    @Published var statusIsError = false

    /// nil 이면 저장하지 않는다 (화면 캡처·자체 검사용)
    let fileURL: URL?
    /// 저장한 뒤 앱에 알린다
    var onSaved: (() -> Void)?

    private var lastWritten: Data?
    private var saveWork: DispatchWorkItem?
    private var suppressSave = false
    private var changeObserver: AnyCancellable?

    init(config: TouchForgeConfig, fileURL: URL?) {
        self.config = config
        self.fileURL = fileURL
        load(config)
        changeObserver = objectWillChange.sink { [weak self] _ in
            guard let self, !self.suppressSave else { return }
            self.scheduleSave()
        }
    }

    /// 디스크의 config.json 으로 만든다. 읽을 수 없으면 기본 설정으로 시작한다
    static func fromDisk() -> SettingsModel {
        let url = ConfigPaths.file
        if let data = try? Data(contentsOf: url), let config = try? ConfigCodec.decode(data) {
            let model = SettingsModel(config: config, fileURL: url)
            model.lastWritten = data
            return model
        }
        let fallback = ConfigCodec.defaultConfig ?? TouchForgeConfig(defaultItems: [])
        let model = SettingsModel(config: fallback, fileURL: url)
        model.status = "config.json 을 읽지 못해 기본 설정을 보여주고 있어요. 바꾸면 이 내용으로 저장돼요."
        model.statusIsError = true
        return model
    }

    private func load(_ config: TouchForgeConfig) {
        suppressSave = true
        defer { suppressSave = false }
        self.config = config
        var newLists: [BarListKey: [BarSlot]] = [
            .leftDefault: config.defaultItems.map { BarSlot(item: $0) },
            .fullBar: (config.fullBarItems ?? []).map { BarSlot(item: $0) },
            .passthroughStrip: config.effectivePassthroughStrip.map { BarSlot(item: $0) },
            .strip: (config.strip ?? []).map { BarSlot(item: $0) },
        ]
        let apps = config.apps ?? [:]
        for (bundleID, items) in apps {
            newLists[.app(bundleID)] = items.map { BarSlot(item: $0) }
        }
        lists = newLists
        presetApps = apps.keys.sorted { AppInfo.name(for: $0).localizedCompare(AppInfo.name(for: $1)) == .orderedAscending }
    }

    // MARK: 저장

    /// 편집 내용 → config
    func buildConfig() -> TouchForgeConfig {
        var result = config
        result.defaultItems = (lists[.leftDefault] ?? []).map(\.item)
        let fullBar = (lists[.fullBar] ?? []).map(\.item)
        result.fullBarItems = fullBar.isEmpty ? nil : fullBar
        // 빈 목록이면 "넣지 않기" 로 저장 (nil 은 기본값이라 다시 음악 칸이 생긴다)
        result.passthroughStrip = (lists[.passthroughStrip] ?? []).map(\.item)
        let strip = (lists[.strip] ?? []).map(\.item)
        result.strip = strip
        var apps: [String: [ItemConfig]] = [:]
        for bundleID in presetApps {
            apps[bundleID] = (lists[.app(bundleID)] ?? []).map(\.item)
        }
        result.apps = apps
        return result
    }

    func scheduleSave() {
        guard fileURL != nil else { return }
        saveWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.saveNow() }
        }
        saveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
    }

    func saveNow() {
        guard let fileURL else { return }
        saveWork?.cancel()
        saveWork = nil
        do {
            let data = try ConfigCodec.encode(buildConfig())
            guard data != lastWritten else { return }
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: fileURL, options: .atomic)
            lastWritten = data
            setStatus("저장됨 · 터치바에 바로 반영했어요", error: false)
            onSaved?()
        } catch {
            setStatus("저장 실패: \(error.localizedDescription)", error: true)
        }
    }

    private func setStatus(_ text: String, error: Bool) {
        suppressSave = true
        status = text
        statusIsError = error
        suppressSave = false
    }

    /// 누군가 config.json 을 직접 고쳤으면 화면을 다시 읽는다 (저장 대기 중이면 건너뜀)
    func reloadIfChangedOnDisk() {
        guard let fileURL, saveWork == nil,
              let data = try? Data(contentsOf: fileURL), data != lastWritten,
              let config = try? ConfigCodec.decode(data) else { return }
        lastWritten = data
        load(config)
        setStatus("config.json 이 바뀌어서 다시 불러왔어요", error: false)
    }

    /// 기본 설정으로 초기화 (기존 파일은 config.backup.json 으로 보관)
    func resetToDefault() {
        do {
            try ConfigStore().resetToDefault()
            if let fileURL, let data = try? Data(contentsOf: fileURL), let config = try? ConfigCodec.decode(data) {
                lastWritten = data
                load(config)
            }
            setStatus("기본 설정으로 초기화했어요 (이전 설정은 config.backup.json)", error: false)
            onSaved?()
        } catch {
            setStatus("초기화 실패: \(error.localizedDescription)", error: true)
        }
    }

    // MARK: 표시 방식

    var displayMode: DisplayMode {
        get {
            if config.isStripMode { return .stripOnly }
            return (config.hideControlStrip ?? true) ? .fullBar : .leftArea
        }
        set {
            switch newValue {
            case .leftArea:
                config.mode = "full"
                config.hideControlStrip = false
            case .stripOnly:
                config.mode = "strip"
            case .fullBar:
                config.mode = "full"
                config.hideControlStrip = true
            }
        }
    }

    /// 지금 표시 방식에서 실제로 쓰이는 구성
    var activeList: BarListKey {
        switch displayMode {
        case .leftArea: return .leftDefault
        case .fullBar, .stripOnly:
            return slots(.fullBar).isEmpty ? .leftDefault : .fullBar
        }
    }

    /// 지금 표시 방식의 기본 구성 (앱 프리셋의 "기본 구성 넣기" 가 펼쳐지는 내용)
    var baseItems: [ItemConfig] { slots(activeList).map(\.item) }

    /// 이 구성을 쓰는 표시 방식
    func displayMode(for key: BarListKey) -> DisplayMode? {
        switch key {
        case .leftDefault: return .leftArea
        case .fullBar: return .fullBar
        case .strip: return .stripOnly
        case .passthroughStrip, .app: return nil
        }
    }

    /// 다른 구성의 아이템을 통째로 복사해 온다
    func copyItems(from source: BarListKey, to target: BarListKey) {
        lists[target] = slots(source).map { BarSlot(item: $0.item) }
    }

    // MARK: 목록 편집

    func slots(_ key: BarListKey) -> [BarSlot] { lists[key] ?? [] }

    func binding(for id: BarSlot.ID, in key: BarListKey) -> Binding<ItemConfig>? {
        guard slots(key).contains(where: { $0.id == id }) else { return nil }
        return Binding(
            get: { [weak self] in
                self?.slots(key).first(where: { $0.id == id })?.item ?? ItemConfig(type: "space")
            },
            set: { [weak self] newValue in
                guard let self, var list = self.lists[key],
                      let index = list.firstIndex(where: { $0.id == id }) else { return }
                list[index].item = newValue
                self.lists[key] = list
            }
        )
    }

    @discardableResult
    func addItem(_ type: ItemCatalog.Kind, to key: BarListKey, after selected: BarSlot.ID? = nil) -> BarSlot.ID {
        let slot = BarSlot(item: type.makeItem(forLeftArea: key != .strip && key != .passthroughStrip))
        var list = lists[key] ?? []
        if let selected, let index = list.firstIndex(where: { $0.id == selected }) {
            list.insert(slot, at: index + 1)
        } else {
            list.insert(slot, at: Self.appendIndex(list))
        }
        lists[key] = list
        return slot.id
    }

    /// 예시 모음(시계·날씨·주식·GIF·흐르는 글자·버튼)을 한 번에 넣는다. 첫 아이템 ID 를 돌려준다
    @discardableResult
    func addExamples(to key: BarListKey) -> BarSlot.ID? {
        insertItems(ItemCatalog.exampleItems(), to: key)
    }

    /// 아이템 여러 개를 넣는다 (선택한 아이템 뒤, 없으면 빈 칸·« 앞). 첫 아이템 ID 를 돌려준다
    @discardableResult
    func insertItems(_ items: [ItemConfig], to key: BarListKey, after selected: BarSlot.ID? = nil) -> BarSlot.ID? {
        guard !items.isEmpty else { return nil }
        let slots = items.map { BarSlot(item: $0) }
        var list = lists[key] ?? []
        if let selected, let index = list.firstIndex(where: { $0.id == selected }) {
            list.insert(contentsOf: slots, at: index + 1)
        } else {
            list.insert(contentsOf: slots, at: Self.appendIndex(list))
        }
        lists[key] = list
        return slots.first?.id
    }

    /// 새 아이템을 넣을 자리: 맨 끝의 « 접기 버튼과 그 앞의 '남는 폭 채우기' 빈 칸보다 앞
    private static func appendIndex(_ list: [BarSlot]) -> Int {
        var index = list.count
        if index > 0, ["close", "minimize"].contains(list[index - 1].item.type.lowercased()) { index -= 1 }
        if index > 0, ["flexiblespace", "flexible"].contains(list[index - 1].item.type.lowercased()) { index -= 1 }
        return index
    }

    func removeItem(_ id: BarSlot.ID, from key: BarListKey) {
        lists[key]?.removeAll { $0.id == id }
    }

    func duplicateItem(_ id: BarSlot.ID, in key: BarListKey) -> BarSlot.ID? {
        guard var list = lists[key], let index = list.firstIndex(where: { $0.id == id }) else { return nil }
        let copy = BarSlot(item: list[index].item)
        list.insert(copy, at: index + 1)
        lists[key] = list
        return copy.id
    }

    func moveItems(in key: BarListKey, from source: IndexSet, to destination: Int) {
        guard var list = lists[key] else { return }
        list.move(fromOffsets: source, toOffset: destination)
        lists[key] = list
    }

    func moveItem(_ id: BarSlot.ID, in key: BarListKey, by offset: Int) {
        guard var list = lists[key], let index = list.firstIndex(where: { $0.id == id }) else { return }
        let target = index + offset
        guard target >= 0, target < list.count else { return }
        list.swapAt(index, target)
        lists[key] = list
    }

    // MARK: 예외 앱 (passthrough)

    var passthrough: [String] { config.passthrough ?? [] }

    func addPassthrough(_ bundleID: String) {
        var list = config.passthrough ?? []
        guard !list.contains(bundleID) else { return }
        list.append(bundleID)
        config.passthrough = list
    }

    func removePassthrough(_ bundleID: String) {
        config.passthrough = (config.passthrough ?? []).filter { $0 != bundleID }
    }

    func restoreDefaultPassthrough() {
        for bundleID in ConfigCodec.defaultConfig?.passthrough ?? [] { addPassthrough(bundleID) }
    }

    // MARK: 앱별 프리셋

    func addPreset(_ bundleID: String) {
        guard !presetApps.contains(bundleID) else { return }
        lists[.app(bundleID)] = [BarSlot(item: ItemConfig(type: "defaults"))]
        presetApps.append(bundleID)
    }

    func removePreset(_ bundleID: String) {
        presetApps.removeAll { $0 == bundleID }
        lists[.app(bundleID)] = nil
    }

    /// 프리셋 안의 "defaults" 를 기본 아이템으로 펼친 목록 (미리보기·실제 터치바 미리보기용)
    func expandedItems(_ key: BarListKey) -> [ItemConfig] {
        let items = slots(key).map(\.item)
        guard case .app = key else { return items }
        let defaults = baseItems
        return items.flatMap { $0.type.lowercased() == "defaults" ? defaults : [$0] }
    }
}

// MARK: - 앱 정보

enum AppInfo {
    static func url(for bundleID: String) -> URL? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
    }

    static func name(for bundleID: String) -> String {
        if let url = url(for: bundleID) {
            return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
        }
        return bundleID
    }

    static func icon(for bundleID: String) -> NSImage? {
        guard let url = url(for: bundleID) else { return nil }
        return NSWorkspace.shared.icon(forFile: url.path)
    }

    /// 메뉴·미리보기용으로 크기를 맞춘 아이콘 복사본 (번들 ID 또는 .app 경로)
    static func icon(for app: String, size: CGFloat) -> NSImage? {
        let url = app.contains("/") ? ConfigPaths.resolve(app) : self.url(for: app)
        guard let url, FileManager.default.fileExists(atPath: url.path),
              let copy = NSWorkspace.shared.icon(forFile: url.path).copy() as? NSImage else { return nil }
        copy.size = NSSize(width: size, height: size)
        return copy
    }

    struct RunningApp: Identifiable {
        let id: String
        let name: String
    }

    /// 지금 실행 중인 일반 앱 (Dock 에 보이는 앱)
    static func runningApps() -> [RunningApp] {
        var seen = Set<String>()
        return NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular }
            .compactMap { app -> RunningApp? in
                guard let id = app.bundleIdentifier, id != Bundle.main.bundleIdentifier, seen.insert(id).inserted else { return nil }
                return RunningApp(id: id, name: app.localizedName ?? id)
            }
            .sorted { $0.name.localizedCompare($1.name) == .orderedAscending }
    }

    /// 응용 프로그램 폴더에서 앱을 골라 번들 ID 를 돌려준다
    @MainActor
    static func chooseApp() -> String? {
        let panel = NSOpenPanel()
        panel.title = "앱 선택"
        panel.prompt = "선택"
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        return Bundle(url: url)?.bundleIdentifier
    }

    /// 이미지·GIF 파일을 고른다
    @MainActor
    static func chooseImage() -> String? {
        let panel = NSOpenPanel()
        panel.title = "이미지 선택"
        panel.allowedContentTypes = [.image, .gif]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return url.path.hasPrefix(home) ? "~" + url.path.dropFirst(home.count) : url.path
    }
}
