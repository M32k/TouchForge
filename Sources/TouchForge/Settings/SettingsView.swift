import AppKit
import SwiftUI

enum SettingsTab: String, CaseIterable, Identifiable {
    case general, layout, exceptions, usage
    var id: String { rawValue }
}

/// 지금 보고 있는 탭 (메뉴에서 특정 탭으로 바로 열 때 바꾼다)
final class SettingsTabState: ObservableObject {
    @Published var tab: SettingsTab
    init(_ tab: SettingsTab) { self.tab = tab }
}

/// TouchForge 설정 창 (탭 네 개)
struct SettingsView: View {
    @ObservedObject var model: SettingsModel
    @ObservedObject var tabState: SettingsTabState
    /// 구독 한도 탭 내용 (기존 화면을 그대로 넣는다)
    let usageContent: AnyView
    /// 편집 중인 구성을 실제 터치바에 띄운다
    var onPreviewOnTouchBar: (([ItemConfig]) -> Void)?

    // 캡처·검사용 초기 선택
    var initialList: BarListKey = .leftDefault
    var initialItemIndex: Int? = nil
    var initialInspectorScroll: String? = nil

    var body: some View {
        VStack(spacing: 0) {
            TabView(selection: $tabState.tab) {
                GeneralTab(model: model)
                    .tabItem { Label("일반", systemImage: "gearshape") }
                    .tag(SettingsTab.general)
                LayoutEditorView(model: model, selectedList: initialList, initialItemIndex: initialItemIndex,
                                 onPreviewOnTouchBar: onPreviewOnTouchBar, inspectorScroll: initialInspectorScroll)
                    .tabItem { Label("터치바 구성", systemImage: "rectangle.split.3x1") }
                    .tag(SettingsTab.layout)
                ExceptionsTab(model: model)
                    .tabItem { Label("예외 앱", systemImage: "hand.raised") }
                    .tag(SettingsTab.exceptions)
                usageContent
                    .tabItem { Label("구독 한도", systemImage: "chart.bar") }
                    .tag(SettingsTab.usage)
            }
            .padding([.horizontal, .top], 12)

            StatusBar(model: model)
        }
        .frame(minWidth: 900, minHeight: 620)
    }
}

/// 창 아래 저장 상태 줄
private struct StatusBar: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: model.statusIsError ? "exclamationmark.triangle.fill" : "checkmark.circle")
                .foregroundStyle(model.statusIsError ? Color.orange : Color.secondary)
            Text(model.status ?? "바꾸는 즉시 config.json 에 저장되고 터치바에 반영돼요.")
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer()
        }
        .font(.caption)
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }
}

// MARK: - 일반

/// 부팅 시 자동 실행 켜고 끄기
struct LoginItemRow: View {
    @State private var state = LoginItem.state
    @State private var error: String?

    var body: some View {
        Toggle(isOn: Binding(get: { state == .enabled || state == .enabledBasic }, set: { apply($0) })) {
            VStack(alignment: .leading, spacing: 2) {
                Text("부팅(로그인)할 때 자동 실행")
                Text(detail).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        if state == .needsApproval {
            HStack {
                Text("시스템 설정 → 일반 → 로그인 항목에서 TouchForge 를 허용해 주세요.").font(.caption)
                Spacer()
                Button("시스템 설정 열기") { LoginItem.openSystemSettings() }
            }
        }
        if !LoginItem.isInApplicationsFolder {
            Text("앱이 응용 프로그램 폴더에 없어요. 옮겨야 자동 실행이 제대로 돼요.").font(.caption).foregroundStyle(.orange)
        }
        if let error {
            Text(error).font(.caption).foregroundStyle(.red)
        }
    }

    private var detail: String {
        switch state {
        case .enabled: return "켜져 있어요. 메뉴의 「종료」 말고 오류로 꺼지면 맥이 바로 다시 실행해요."
        case .enabledBasic: return "켜져 있어요 (로그인할 때만 실행)."
        case .needsApproval: return "맥의 허용을 기다리고 있어요."
        case .disabled: return "꺼져 있어요. 켜면 부팅할 때마다 뒤에서 자동으로 돌아요."
        }
    }

    private func apply(_ on: Bool) {
        do {
            if on { try LoginItem.enable() } else { try LoginItem.disable() }
            error = nil
        } catch {
            self.error = "바꾸지 못했어요: \(error.localizedDescription)"
        }
        state = LoginItem.state
        if state == .needsApproval { LoginItem.openSystemSettings() }
    }
}

struct GeneralTab: View {
    @ObservedObject var model: SettingsModel
    @State private var confirmReset = false

    var body: some View {
        Form {
            Section("표시 방식") {
                Picker("표시 방식", selection: Binding(get: { model.displayMode }, set: { model.displayMode = $0 })) {
                    ForEach(DisplayMode.allCases) { mode in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(mode.title)
                            Text(mode.detail).font(.caption).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(.vertical, 3)
                        .tag(mode)
                    }
                }
                .pickerStyle(.radioGroup)
                .labelsHidden()
            }

            Section("시작") {
                LoginItemRow()
            }

            Section("어디를 바꾸면 되나요") {
                guide("터치바 구성", "표시 방식별 구성(왼쪽 빈 칸 · 전체 덮기 · 컨트롤 스트립)과 앱별 프리셋에 넣을 아이템, 순서, 버튼 동작")
                guide("예외 앱", "애플 터치바를 그대로 보여줄 앱 (웨일·Safari처럼 자기 버튼이 있는 앱)")
                guide("구독 한도", "Claude · Codex · Gemini 연결 방법, 새로고침 간격, 메뉴바 표시")
            }

            Section("설정 파일") {
                LabeledContent("위치") {
                    Text("~/Library/Application Support/TouchForge/config.json")
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                }
                HStack {
                    Button("config.json 열기") { NSWorkspace.shared.open(ConfigPaths.file) }
                    Button("Finder 에서 보기") { NSWorkspace.shared.activateFileViewerSelecting([ConfigPaths.file]) }
                    Spacer()
                    Button("기본 설정으로 초기화…", role: .destructive) { confirmReset = true }
                }
                Text("config.json 을 직접 고쳐도 이 창이 바로 다시 읽어요.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .confirmationDialog("기본 설정으로 초기화할까요?", isPresented: $confirmReset) {
            Button("초기화", role: .destructive) { model.resetToDefault() }
            Button("취소", role: .cancel) {}
        } message: {
            Text("지금 설정은 config.backup.json 으로 보관돼요.")
        }
    }

    private func guide(_ title: String, _ detail: String) -> some View {
        LabeledContent(title) {
            Text(detail).foregroundStyle(.secondary).multilineTextAlignment(.trailing)
        }
    }
}

// MARK: - 터치바 구성

struct LayoutEditorView: View {
    @ObservedObject var model: SettingsModel
    @State var selectedList: BarListKey?
    @State private var selectedItem: BarSlot.ID? = nil
    var initialItemIndex: Int?
    var onPreviewOnTouchBar: (([ItemConfig]) -> Void)?
    var inspectorScroll: String?

    init(model: SettingsModel, selectedList: BarListKey, initialItemIndex: Int?,
         onPreviewOnTouchBar: (([ItemConfig]) -> Void)?, inspectorScroll: String? = nil) {
        self._model = ObservedObject(wrappedValue: model)
        self.inspectorScroll = inspectorScroll
        self._selectedList = State(initialValue: selectedList)
        self.initialItemIndex = initialItemIndex
        self.onPreviewOnTouchBar = onPreviewOnTouchBar
        if let index = initialItemIndex {
            let slots = model.slots(selectedList)
            self._selectedItem = State(initialValue: slots.indices.contains(index) ? slots[index].id : nil)
        }
    }

    private var list: BarListKey { selectedList ?? .leftDefault }

    var body: some View {
        HStack(spacing: 0) {
            sidebar.frame(width: 210)
            Divider()
            detail.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .onChange(of: selectedList) { _, _ in selectedItem = nil }
    }

    // MARK: 사이드바

    private var sidebar: some View {
        VStack(spacing: 0) {
            List(selection: $selectedList) {
                Section("표시 방식별 구성") {
                    listLabel("왼쪽 빈 칸", "rectangle.lefthalf.inset.filled", .leftDefault)
                    listLabel("전체 덮기", "rectangle.inset.filled", .fullBar)
                    listLabel("컨트롤 스트립", "rectangle.righthalf.inset.filled", .strip)
                    listLabel("예외 앱일 때", "music.note", .passthroughStrip)
                }
                Section("앱별 프리셋") {
                    if model.presetApps.isEmpty {
                        Text("없음").foregroundStyle(.secondary)
                    }
                    ForEach(model.presetApps, id: \.self) { bundleID in
                        AppLabel(bundleID: bundleID).tag(BarListKey.app(bundleID))
                    }
                }
            }
            .listStyle(.sidebar)

            HStack(spacing: 4) {
                Menu {
                    let running = AppInfo.runningApps().filter { !model.presetApps.contains($0.id) }
                    if !running.isEmpty {
                        Section("실행 중인 앱") {
                            ForEach(running) { app in
                                Button(app.name) { addPreset(app.id) }
                            }
                        }
                    }
                    Button("다른 앱 선택…") { if let id = AppInfo.chooseApp() { addPreset(id) } }
                } label: {
                    Label("앱 프리셋 추가", systemImage: "plus")
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                Spacer()
                if case .app(let bundleID) = list {
                    Button {
                        model.removePreset(bundleID)
                        selectedList = .leftDefault
                    } label: { Image(systemName: "minus") }
                    .buttonStyle(.borderless)
                    .help("이 앱 프리셋 삭제")
                }
            }
            .padding(8)
        }
    }

    /// 지금 표시 방식에서 쓰이는 구성에는 "사용 중" 표시
    private func listLabel(_ title: String, _ symbol: String, _ key: BarListKey) -> some View {
        let inUse: Bool
        switch key {
        case .strip: inUse = model.displayMode == .stripOnly
        case .passthroughStrip: inUse = model.displayMode != .stripOnly && !model.passthrough.isEmpty && !model.slots(.passthroughStrip).isEmpty
        default: inUse = model.activeList == key
        }
        return HStack {
            Label(title, systemImage: symbol)
            Spacer()
            if inUse {
                Text("사용 중").font(.caption2.bold()).foregroundStyle(.white)
                    .padding(.horizontal, 5).padding(.vertical, 1)
                    .background(Capsule().fill(Color.accentColor))
            }
        }
        .tag(key)
    }

    private func addPreset(_ bundleID: String) {
        model.addPreset(bundleID)
        selectedList = .app(bundleID)
    }

    // MARK: 오른쪽

    private var detail: some View {
        let slots = model.slots(list)
        let selectedIndex = slots.firstIndex { $0.id == selectedItem }
        return VStack(alignment: .leading, spacing: 10) {
            header
            notice

            BarPreview(
                items: isStripList ? slots.map(\.item) : slots.map(\.item).flatMap(expandDefaults),
                layout: previewLayout,
                selectedIndex: (isStripList || !containsDefaults(slots)) ? selectedIndex : nil,
                onSelect: { index in if slots.indices.contains(index), !containsDefaults(slots) || isStripList { selectedItem = slots[index].id } }
            )

            HStack {
                addMenu
                Spacer()
                if !isStripList, let onPreviewOnTouchBar {
                    Button {
                        onPreviewOnTouchBar(model.expandedItems(list))
                    } label: {
                        Label("실제 터치바에서 보기", systemImage: "rectangle.on.rectangle")
                    }
                    .help("지금 편집 중인 구성을 실제 터치바에 띄워요. 다른 앱으로 넘어가면 원래대로 돌아가요.")
                }
            }

            HStack(alignment: .top, spacing: 12) {
                itemList(slots).frame(width: 270)
                inspector.frame(maxWidth: .infinity)
            }
            .frame(maxHeight: .infinity)
        }
        .padding(14)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 3) {
            switch list {
            case .leftDefault:
                Text("왼쪽 빈 칸").font(.title3.bold())
                Text("표시 방식이 「왼쪽 빈 칸」일 때, 오른쪽 애플 컨트롤 스트립 옆에 띄울 구성이에요.").foregroundStyle(.secondary)
            case .fullBar:
                Text("전체 덮기").font(.title3.bold())
                Text("표시 방식이 「전체 덮기」일 때, 또는 「컨트롤 스트립」 방식에서 아이콘을 눌러 열었을 때 터치바 전체에 띄울 구성이에요. 볼륨 · 밝기 버튼도 직접 넣을 수 있어요.").foregroundStyle(.secondary)
            case .passthroughStrip:
                Text("예외 앱일 때").font(.title3.bold())
                Text("웨일 · Safari 같은 예외 앱이 앞에 있어 애플 터치바가 나오는 동안, 오른쪽 애플 컨트롤 스트립 안에 넣어 둘 작은 아이템이에요. 기본은 재생 중인 곡 이름 한 칸(누르면 재생/일시정지, 길게 누르면 다음 곡)이에요. 다 지우면 아무것도 넣지 않아요.").foregroundStyle(.secondary)
            case .strip:
                Text("컨트롤 스트립").font(.title3.bold())
                Text("오른쪽 애플 컨트롤 스트립 안에 끼워 넣을 작은 아이템이에요. 자리가 좁아서 2~3개가 알맞아요.").foregroundStyle(.secondary)
            case .app(let bundleID):
                Text(AppInfo.name(for: bundleID)).font(.title3.bold())
                Text("\(bundleID) 이(가) 앞에 있을 때 띄울 구성이에요. '기본 구성 넣기' 칸에는 지금 표시 방식의 구성이 그대로 들어가요.")
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private var notice: some View {
        switch list {
        case .fullBar where model.slots(.fullBar).isEmpty:
            NoticeView(text: "비어 있으면 「왼쪽 빈 칸」 구성을 그대로 써요. 전체 덮기용으로 따로 꾸미려면 아이템을 추가하거나 복사해 오세요.",
                       actionTitle: "왼쪽 빈 칸 구성 복사해 오기") { model.copyItems(from: .leftDefault, to: .fullBar) }
        case .leftDefault, .fullBar, .strip:
            if let mode = model.displayMode(for: list), mode != model.displayMode {
                NoticeView(text: "지금 표시 방식(\(model.displayMode.title))에서는 이 구성이 쓰이지 않아요.",
                           actionTitle: "이 방식으로 바꾸기") { model.displayMode = mode }
            }
        case .passthroughStrip where model.displayMode == .stripOnly:
            NoticeView(text: "「컨트롤 스트립에만」 방식에서는 항상 「컨트롤 스트립」 구성이 들어가서 이 구성은 쓰이지 않아요.")
        case .passthroughStrip where model.passthrough.isEmpty:
            NoticeView(text: "예외 앱이 하나도 없어서 지금은 쓰이지 않아요. 예외 앱 탭에서 웨일 · Safari 같은 앱을 넣으면 쓰여요.")
        case .app(let bundleID) where model.passthrough.contains(bundleID):
            NoticeView(text: "이 앱은 예외 앱 목록에 있어서 이 프리셋 대신 애플 터치바가 나와요.",
                       actionTitle: "예외 목록에서 빼기") { model.removePassthrough(bundleID) }
        default:
            EmptyView()
        }
    }

    private var previewLayout: BarPreview.Layout {
        switch list {
        case .strip, .passthroughStrip: return .controlStrip
        case .leftDefault: return .leftArea(controlStrip: true)
        case .fullBar: return .leftArea(controlStrip: false)
        case .app:
            return model.activeList == .fullBar || model.displayMode == .fullBar
                ? .leftArea(controlStrip: false) : .leftArea(controlStrip: true)
        }
    }

    /// 컨트롤 스트립 안에 들어가는 좁은 목록
    private var isStripList: Bool { list == .strip || list == .passthroughStrip }

    private func containsDefaults(_ slots: [BarSlot]) -> Bool {
        slots.contains { $0.item.type.lowercased() == "defaults" }
    }

    private func expandDefaults(_ item: ItemConfig) -> [ItemConfig] {
        guard case .app = list, item.type.lowercased() == "defaults" else { return [item] }
        return model.baseItems
    }

    private var addMenu: some View {
        Menu {
            Section("앱 바로가기") {
                let installed = ItemCatalog.installedDevApps()
                Menu {
                    if installed.isEmpty {
                        Text("목록에 있는 개발 도구가 설치돼 있지 않아요")
                    }
                    ForEach(installed) { app in
                        Button {
                            selectedItem = model.insertItems([ItemCatalog.appItem(app.id)], to: list, after: selectedItem)
                        } label: {
                            if let icon = AppInfo.icon(for: app.id, size: 16) {
                                Label { Text(app.title) } icon: { Image(nsImage: icon) }
                            } else {
                                Text(app.title)
                            }
                        }
                    }
                    if installed.count > 1 {
                        Divider()
                        Button("설치된 개발 도구 모두 넣기 (\(installed.count)개)") {
                            selectedItem = model.insertItems(installed.map { ItemCatalog.appItem($0.id) }, to: list, after: selectedItem)
                        }
                    }
                } label: {
                    Label("개발 도구", systemImage: "hammer")
                }
                Button {
                    if let id = AppInfo.chooseApp() {
                        selectedItem = model.insertItems([ItemCatalog.appItem(id)], to: list, after: selectedItem)
                    }
                } label: {
                    Label("다른 앱 선택…", systemImage: "folder")
                }
            }
            if !isStripList {
                Section("예시") {
                    Button {
                        selectedItem = model.addExamples(to: list)
                    } label: {
                        Label("예시 모음 넣기 — 시계 · 날씨 · 주식 · GIF · 흐르는 글자 · 버튼", systemImage: "sparkles")
                    }
                    Button {
                        selectedItem = model.insertItems(ItemCatalog.musicItems(), to: list, after: selectedItem)
                    } label: {
                        Label("음악 세트 넣기 — 재생 중인 곡 · ⏮ ⏯ ⏭", systemImage: "music.note.list")
                    }
                }
            }
            ForEach(0..<ItemCatalog.Kind.groupTitles.count, id: \.self) { group in
                Section(ItemCatalog.Kind.groupTitles[group]) {
                    ForEach(ItemCatalog.Kind.allCases.filter { $0.group == group && ($0 != .defaults || isAppList) }) { kind in
                        Button {
                            selectedItem = model.addItem(kind, to: list, after: selectedItem)
                        } label: {
                            Label(kind.title, systemImage: kind.symbol)
                        }
                    }
                }
            }
        } label: {
            Label("아이템 추가", systemImage: "plus")
        }
        .fixedSize()
    }

    private var isAppList: Bool {
        if case .app = list { return true }
        return false
    }

    // MARK: 아이템 목록

    private func itemList(_ slots: [BarSlot]) -> some View {
        VStack(spacing: 0) {
            List(selection: $selectedItem) {
                ForEach(slots) { slot in
                    ItemRow(item: slot.item)
                        .tag(slot.id)
                        .contextMenu {
                            Button("복제") { selectedItem = model.duplicateItem(slot.id, in: list) }
                            Button("삭제", role: .destructive) { delete(slot.id) }
                        }
                }
                .onMove { model.moveItems(in: list, from: $0, to: $1) }
                .onDelete { offsets in
                    for index in offsets where slots.indices.contains(index) { model.removeItem(slots[index].id, from: list) }
                }
            }
            .listStyle(.bordered(alternatesRowBackgrounds: false))

            HStack(spacing: 2) {
                Button { if let id = selectedItem { delete(id) } } label: { Image(systemName: "minus") }
                    .help("삭제")
                Button { if let id = selectedItem { model.moveItem(id, in: list, by: -1) } } label: { Image(systemName: "arrow.up") }
                    .help("앞으로")
                Button { if let id = selectedItem { model.moveItem(id, in: list, by: 1) } } label: { Image(systemName: "arrow.down") }
                    .help("뒤로")
                Button { if let id = selectedItem { selectedItem = model.duplicateItem(id, in: list) } } label: { Image(systemName: "plus.square.on.square") }
                    .help("복제")
                Spacer()
                Text("끌어서 순서 바꾸기").font(.caption2).foregroundStyle(.tertiary)
            }
            .buttonStyle(.borderless)
            .disabled(selectedItem == nil)
            .padding(.vertical, 5)
            .padding(.horizontal, 4)
        }
    }

    private func delete(_ id: BarSlot.ID) {
        let slots = model.slots(list)
        let index = slots.firstIndex { $0.id == id }
        model.removeItem(id, from: list)
        let remaining = model.slots(list)
        if let index, !remaining.isEmpty {
            selectedItem = remaining[min(index, remaining.count - 1)].id
        } else {
            selectedItem = nil
        }
    }

    @ViewBuilder private var inspector: some View {
        if let id = selectedItem, let binding = model.binding(for: id, in: list) {
            ItemInspector(item: binding, isLeftArea: !isStripList, scrollTarget: inspectorScroll)
                .id(id)
        } else {
            VStack(spacing: 8) {
                Image(systemName: "hand.point.left").font(.largeTitle).foregroundStyle(.tertiary)
                Text("왼쪽 목록에서 아이템을 고르면\n여기서 내용과 동작을 바꿀 수 있어요.")
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .controlBackgroundColor)))
        }
    }
}

/// 아이템 목록 한 줄
struct ItemRow: View {
    let item: ItemConfig

    var body: some View {
        let kind = ItemCatalog.Kind.from(item.type)
        HStack(spacing: 8) {
            Image(systemName: kind?.symbol ?? "questionmark.square")
                .frame(width: 18)
                .foregroundStyle(kind == nil ? Color.red : Color.accentColor)
            VStack(alignment: .leading, spacing: 1) {
                Text(kind?.title ?? item.type)
                if let summary = summary(kind), !summary.isEmpty {
                    Text(summary).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
        }
        .padding(.vertical, 2)
    }

    private func summary(_ kind: ItemCatalog.Kind?) -> String? {
        let actionText: String? = item.action.map { action in
            let kind = ItemCatalog.ActionKind.from(action)
            switch kind {
            case .launch: return "→ " + AppInfo.name(for: action.app ?? "")
            case .key: return "→ " + ((action.modifiers ?? []).compactMap { m in ItemCatalog.modifiers.first { $0.id == m.lowercased() }?.title }.joined()) + (action.key ?? "")
            case .url: return "→ " + (action.url ?? "")
            case .media:
                let key = (action.key ?? "").lowercased()
                return "→ " + (ItemCatalog.mediaKeys.first { $0.id.lowercased() == key }?.title ?? kind.title)
            default: return "→ " + kind.title
            }
        }
        switch kind {
        case .app:
            let name = item.app.map { $0.contains("/") ? ($0 as NSString).lastPathComponent : AppInfo.name(for: $0) } ?? "앱 없음"
            let size = item.iconSize.map { " · 아이콘 \(Int($0))pt" } ?? ""
            return name + size
        case .nowPlaying:
            let style = ["full": "앨범 아트 + 곡", "text": "곡 이름만", "icon": "앨범 아트만"][(item.style ?? "full").lowercased()] ?? "앨범 아트 + 곡"
            let only = item.app.map { " · " + NowPlayingInfo.appName($0) + "만" } ?? ""
            return style + only
        case .usage:
            let style = ["wide": "넓게", "bars": "미니 막대", "text": "글자만"][(item.style ?? "bars").lowercased()] ?? "미니 막대"
            let providers = item.providers.map { $0.joined(separator: ", ") } ?? "모든 서비스"
            return "\(style) · \(providers)"
        case .button, .label:
            return [item.title, actionText].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " ")
        case .clock: return item.format ?? "HH:mm"
        case .weather: return [item.latitude, item.longitude].compactMap { $0 }.map { String($0) }.joined(separator: ", ")
        case .stock: return [item.name, item.ticker].compactMap { $0 }.joined(separator: " · ")
        case .shell: return item.command
        case .image: return item.image
        case .marquee: return item.text
        case .space: return item.width.map { "\(Int($0))pt" }
        default: return nil
        }
    }
}

/// 노란 안내 상자
struct NoticeView: View {
    let text: String
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "info.circle.fill").foregroundStyle(.orange)
            Text(text).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if let actionTitle, let action {
                Button(actionTitle, action: action).controlSize(.small)
            }
        }
        .font(.callout)
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.orange.opacity(0.12)))
    }
}

/// 앱 아이콘 + 이름
struct AppLabel: View {
    let bundleID: String
    var showID = false

    var body: some View {
        HStack(spacing: 8) {
            if let icon = AppInfo.icon(for: bundleID) {
                Image(nsImage: icon).resizable().frame(width: 18, height: 18)
            } else {
                Image(systemName: "app.dashed").frame(width: 18, height: 18)
            }
            VStack(alignment: .leading, spacing: 0) {
                Text(AppInfo.name(for: bundleID))
                if showID {
                    Text(bundleID).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }
}

// MARK: - 예외 앱

struct ExceptionsTab: View {
    @ObservedObject var model: SettingsModel
    @State private var selection: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("예외 앱").font(.title3.bold())
            Text("여기 있는 앱이 앞에 있으면 TouchForge 가 물러나고 애플 터치바가 그대로 나와요. 웨일 · Safari 처럼 자기 터치바 버튼이 있는 앱을 넣어 두세요. (표시 방식이 '왼쪽 빈 칸' 이나 '전체 덮기' 일 때 쓰여요) 그동안에도 오른쪽 컨트롤 스트립 안에는 재생 중인 곡 칸이 들어가요 — 터치바 구성 → 「예외 앱일 때」 에서 바꿀 수 있어요.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            List(selection: $selection) {
                ForEach(model.passthrough, id: \.self) { bundleID in
                    HStack {
                        AppLabel(bundleID: bundleID, showID: true)
                        Spacer()
                        if AppInfo.url(for: bundleID) == nil {
                            Text("설치 안 됨").font(.caption).foregroundStyle(.tertiary)
                        }
                    }
                    .tag(bundleID)
                    .contextMenu {
                        Button("목록에서 빼기", role: .destructive) { model.removePassthrough(bundleID) }
                    }
                }
            }
            .listStyle(.bordered(alternatesRowBackgrounds: true))

            HStack {
                Menu {
                    let running = AppInfo.runningApps().filter { !model.passthrough.contains($0.id) }
                    if !running.isEmpty {
                        Section("실행 중인 앱") {
                            ForEach(running) { app in
                                Button(app.name) { model.addPassthrough(app.id) }
                            }
                        }
                    }
                    Button("다른 앱 선택…") { if let id = AppInfo.chooseApp() { model.addPassthrough(id) } }
                } label: {
                    Label("앱 추가", systemImage: "plus")
                }
                .fixedSize()

                Button {
                    if let selection { model.removePassthrough(selection) }
                    selection = nil
                } label: {
                    Label("빼기", systemImage: "minus")
                }
                .disabled(selection == nil)

                Spacer()
                Button("기본 목록 다시 넣기") { model.restoreDefaultPassthrough() }
                    .help("처음 목록(Safari, 웨일, 크롬 등) 중 빠진 앱을 다시 넣어요")
            }
        }
        .padding(14)
    }
}
