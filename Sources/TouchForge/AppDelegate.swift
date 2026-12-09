import AppKit
import Combine
import ServiceManagement
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let controller = TouchBarController()
    private let store = ConfigStore()
    private var statusItem: NSStatusItem?

    private var config: TouchForgeConfig?
    private var configError: String?
    private var frontmostBundleID: String?
    private var currentPresetKey: String?

    // 구독 한도 (메뉴바 팝오버 · 설정 창)
    private let statusMenu = NSMenu()
    private var popover: NSPopover?
    private var settingsWindow: NSWindow?
    private var settingsModel: SettingsModel?
    private let settingsTab = SettingsTabState(.general)
    private var usageObserver: AnyCancellable?

    // MARK: - 앱 생명주기

    func applicationDidFinishLaunching(_ notification: Notification) {
        // 부팅 시 자동 실행 · 꺼지면 다시 실행 준비, 응용 프로그램 폴더 밖이면 옮기기 안내
        LoginItem.setUpOnLaunch()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            MainActor.assumeIsolated { LoginItem.offerMoveToApplications() }
        }
        setupStatusItem()
        startUsage()
        ActionRunner.minimizeHandler = { [weak self] in
            self?.controller.minimize()
            self?.restorePresetAfterUsage()
        }
        ActionRunner.usageHandler = { [weak self] in
            self?.showUsageTouchBar()
        }
        ActionRunner.usageRefreshHandler = { [weak self] in
            Task { @MainActor in
                await UsageStore.shared.refresh()
                if self?.currentPresetKey == "usage" { self?.showUsageTouchBar() }
            }
        }

        // 터치바가 없는 Mac 에서도 구독 한도(메뉴바·위젯)는 동작한다
        guard PrivateTouchBar.isAvailable else {
            Log.error("시스템 터치바 API 를 찾지 못했어요. 구독 한도 기능만 동작합니다.")
            return
        }
        controller.installTrayItem()

        do {
            try store.ensureConfigExists()
        } catch {
            configError = "설정 폴더를 만들지 못함: \(error.localizedDescription)"
        }
        store.onChange = { [weak self] in
            self?.reloadConfig()
        }
        store.startWatching()

        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(activeApplicationChanged(_:)),
            name: NSWorkspace.didActivateApplicationNotification,
            object: nil
        )
        frontmostBundleID = NSWorkspace.shared.frontmostApplication?.bundleIdentifier

        // 잠자기에서 깨거나 잠금을 풀면 macOS 가 우리 터치바를 내려 버리는 일이 있어서 다시 띄운다
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(systemCameBack(_:)), name: name, object: nil)
        }
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(systemCameBack(_:)),
            name: NSNotification.Name("com.apple.screenIsUnlocked"), object: nil
        )

        reloadConfig()
        Log.info("시작 완료. 설정 파일: \(ConfigPaths.file.path)")
    }

    func applicationWillTerminate(_ notification: Notification) {
        controller.shutdown()
    }

    // MARK: - 설정 / 프리셋

    /// 예외 앱용 컨트롤 스트립 아이템을 지금 넣어 두었는지
    private var passthroughStripInstalled = false

    /// 예전 "컨트롤 스트립에만" 설정을 "왼쪽 빈 칸" 으로 한 번만 옮겼는지
    static let leftAreaMigrationKey = "migratedStripToLeftArea"

    private func reloadConfig() {
        do {
            var loaded = try store.load()
            // 업데이트해도 config.json 은 그대로 남아서, 예전 기본값(컨트롤 스트립에만)이면
            // 터치바 열기를 눌러야 커스텀이 보였다. 처음 한 번만 왼쪽 빈 칸 모드로 옮긴다
            // (그 뒤에 사용자가 설정에서 다시 고르면 그대로 둔다)
            if !UserDefaults.standard.bool(forKey: Self.leftAreaMigrationKey) {
                UserDefaults.standard.set(true, forKey: Self.leftAreaMigrationKey)
                if loaded.isStripMode {
                    loaded = loaded.migratedToLeftArea()
                    store.save(loaded)
                    Log.info("컨트롤 스트립 모드 설정을 왼쪽 빈 칸 모드로 옮겼어요. 예전 설정은 config.backup.json")
                }
            }
            config = loaded
            configError = nil
            // 애플 터치바 유지 모드: 자동으로 덮지 않고, 컨트롤 스트립에 아이템만 붙인다
            controller.autoPresent = !loaded.isStripMode
            passthroughStripInstalled = false
            controller.installStripItems(loaded.isStripMode ? (loaded.strip ?? []) : [])
            if loaded.isStripMode { controller.hideIfShown() }
        } catch {
            configError = describeConfigError(error)
            Log.error("설정 읽기 실패: \(configError ?? "")")
        }
        applyPreset(reloaded: true)
        // 설정 창이 열려 있으면 config.json 을 직접 고친 내용을 다시 읽는다
        MainActor.assumeIsolated { settingsModel?.reloadIfChangedOnDisk() }
    }

    @objc private func activeApplicationChanged(_ notification: Notification) {
        guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
              app.bundleIdentifier != Bundle.main.bundleIdentifier else {
            return
        }
        frontmostBundleID = app.bundleIdentifier
        applyPreset(reloaded: false)
    }

    @objc private func systemCameBack(_ notification: Notification) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
            guard let self, let config = self.config, !config.isStripMode, self.configError == nil else { return }
            guard !self.controller.isMinimized, self.currentPresetKey?.hasPrefix("passthrough:") != true else { return }
            self.controller.present()
        }
    }

    /// 앞에 있는 앱에 맞는 프리셋을 골라 터치바에 반영
    private func applyPreset(reloaded: Bool) {
        if let configError {
            controller.showError(configError)
            currentPresetKey = nil
            return
        }
        guard let config else { return }

        let key: String
        let items: [ItemConfig]
        if let bundleID = frontmostBundleID, let appItems = config.apps?[bundleID] {
            key = bundleID
            items = expandDefaults(appItems, defaults: config.baseItems)
        } else {
            key = config.usesFullBarLayout && !(config.fullBarItems ?? []).isEmpty ? "fullBar" : "default"
            items = config.baseItems
        }
        let hideStrip = config.hideControlStrip ?? true

        // 애플 터치바 유지 모드: 프리셋은 미리 만들어만 두고(아이콘 누르면 열림),
        // 앱을 바꾸면 애플 터치바로 돌아간다
        if config.isStripMode {
            if reloaded || key != currentPresetKey {
                currentPresetKey = key
                controller.show(items, hideControlStrip: hideStrip, forcePresent: false)
            }
            if !reloaded { controller.hideIfShown() }
            return
        }

        // 전체 모드에서도 passthrough 앱에서는 애플 터치바를 보여준다.
        // 그동안 오른쪽 컨트롤 스트립 안에는 작은 아이템(기본: 재생 중인 음악)을 넣어 둔다
        if let bundleID = frontmostBundleID, config.passthrough?.contains(bundleID) == true {
            currentPresetKey = "passthrough:\(bundleID)"
            controller.hideIfShown()
            if !passthroughStripInstalled {
                controller.installStripItems(config.effectivePassthroughStrip)
                passthroughStripInstalled = true
            }
            return
        }
        if passthroughStripInstalled {
            controller.installStripItems([])
            passthroughStripInstalled = false
        }
        let comingBackFromPassthrough = currentPresetKey?.hasPrefix("passthrough:") == true

        // 같은 프리셋이면 다시 만들지 않고, 접어 둔 게 아니면 다시 띄우기만 한다
        if !reloaded && key == currentPresetKey {
            if !controller.isMinimized { controller.present() }
            return
        }
        currentPresetKey = key
        controller.show(items, hideControlStrip: hideStrip, forcePresent: reloaded || comingBackFromPassthrough)
    }

    /// 앱 프리셋 안의 { "type": "defaults" } 를 기본 아이템들로 펼친다
    private func expandDefaults(_ items: [ItemConfig], defaults: [ItemConfig]) -> [ItemConfig] {
        items.flatMap { item -> [ItemConfig] in
            item.type.lowercased() == "defaults" ? defaults : [item]
        }
    }

    // MARK: - 메뉴바

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            if let image = NSImage(systemSymbolName: "rectangle.grid.1x2", accessibilityDescription: "TouchForge") {
                image.isTemplate = true
                button.image = image
                button.imagePosition = .imageLeading
            } else {
                button.title = "TF"
            }
            // 왼쪽 클릭: 구독 한도 팝오버, 오른쪽 클릭: TouchForge 메뉴
            button.target = self
            button.action = #selector(statusButtonClicked(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        statusMenu.delegate = self
        statusItem = item
    }

    @objc private func statusButtonClicked(_ sender: NSStatusBarButton) {
        if NSApp.currentEvent?.type == .rightMouseUp {
            showStatusMenu()
        } else {
            togglePopover()
        }
    }

    private func showStatusMenu() {
        popover?.performClose(nil)
        guard let statusItem, let button = statusItem.button else { return }
        statusItem.menu = statusMenu
        button.performClick(nil)
        statusItem.menu = nil
    }

    private func togglePopover() {
        guard let button = statusItem?.button else { return }
        if let popover, popover.isShown {
            popover.performClose(nil)
            return
        }
        let view = UsageMenuView(
            onShowTouchBar: { [weak self] in
                self?.popover?.performClose(nil)
                self?.controller.present()
            },
            onOpenSettings: { [weak self] in
                self?.popover?.performClose(nil)
                self?.openSettings(.usage)
            },
            onOpenMoreMenu: { [weak self] in
                self?.showStatusMenu()
            },
            onQuit: {
                NSApp.terminate(nil)
            }
        )
        .environmentObject(UsageStore.shared)
        let popover = NSPopover()
        popover.behavior = .transient
        popover.contentViewController = NSHostingController(rootView: view)
        self.popover = popover
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }

    // MARK: - 구독 한도

    private func startUsage() {
        // 앱 시작은 항상 메인 스레드라서 UsageStore(@MainActor)에 바로 접근해도 안전하다
        MainActor.assumeIsolated {
            _ = UsageStore.shared
            usageObserver = UsageStore.shared.$snapshots.sink { [weak self] _ in
                DispatchQueue.main.async { self?.updateStatusTitle() }
            }
        }
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(defaultsChanged),
            name: UserDefaults.didChangeNotification,
            object: nil
        )
        updateStatusTitle()
    }

    @objc private func defaultsChanged() {
        updateStatusTitle()
    }

    /// 메뉴바 아이콘 옆 글자: "C 42%  X 73%" (한도 설정의 메뉴바 표시 방식에 따라)
    private func updateStatusTitle() {
        guard let button = statusItem?.button else { return }
        let style = UserDefaults.standard.string(forKey: "menuBarStyle") ?? "all"
        let snapshots = MainActor.assumeIsolated { UsageStore.shared.orderedSnapshots }
            .filter { $0.primary != nil }
        var text = ""
        switch style {
        case "icon":
            text = ""
        case "max":
            if let top = snapshots.max(by: { ($0.highestUsed ?? 0) < ($1.highestUsed ?? 0) }), let used = top.highestUsed {
                text = "\(top.provider.shortName) \(Format.percent(used))"
            }
        default:
            text = snapshots
                .compactMap { snapshot in snapshot.primary.map { "\(snapshot.provider.shortName) \(Format.percent($0.usedPercent))" } }
                .joined(separator: "  ")
        }
        let title = text.isEmpty ? "" : " " + text
        if button.title != title { button.title = title }
    }

    /// 설정 창 (일반 · 터치바 구성 · 예외 앱 · 구독 한도)
    private func openSettings(_ tab: SettingsTab) {
        MainActor.assumeIsolated { showSettingsWindow(tab) }
    }

    @MainActor
    private func showSettingsWindow(_ tab: SettingsTab) {
        settingsTab.tab = tab
        if let window = settingsWindow {
            settingsModel?.reloadIfChangedOnDisk()
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        let model = SettingsModel.fromDisk()
        settingsModel = model
        let root = SettingsView(
            model: model,
            tabState: settingsTab,
            usageContent: AnyView(UsageSettingsView().environmentObject(UsageStore.shared)),
            onPreviewOnTouchBar: { [weak self] items in self?.previewOnTouchBar(items) }
        )
        let controller = NSHostingController(rootView: root)
        let window = NSWindow(contentViewController: controller)
        window.title = "TouchForge 설정"
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        window.isReleasedWhenClosed = false
        window.setContentSize(NSSize(width: 980, height: 700))
        window.center()
        window.setFrameAutosaveName("TouchForgeSettings")
        settingsWindow = window
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    /// 설정 창에서 편집 중인 구성을 실제 터치바에 띄운다 (다른 앱으로 넘어가면 원래대로)
    private func previewOnTouchBar(_ items: [ItemConfig]) {
        currentPresetKey = "preview"
        controller.show(items, hideControlStrip: config?.hideControlStrip ?? false, forcePresent: true)
    }

    /// 터치바에 서비스별 한도 상세를 펼친다 (usage 위젯을 누르면)
    private func showUsageTouchBar() {
        currentPresetKey = "usage"
        controller.show(UsageTouchBar.items(), hideControlStrip: config?.hideControlStrip ?? true, forcePresent: true)
    }

    /// 한도 상세를 닫으면 원래 프리셋으로 조용히 되돌려 둔다
    private func restorePresetAfterUsage() {
        guard currentPresetKey == "usage" else { return }
        currentPresetKey = nil
        // 왼쪽 영역 모드(full)에서는 상세를 닫으면 바로 기본(한도) 바로 돌아간다
        applyPreset(reloaded: config?.isStripMode == false)
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev"
        addInfo(menu, "TouchForge \(version)")
        if !PrivateTouchBar.isAvailable {
            addInfo(menu, "⚠️ 시스템 터치바 API 없음")
        }
        if let configError {
            addInfo(menu, "⚠️ " + String(configError.prefix(70)))
        }
        let presetName: String
        if let key = currentPresetKey, key.hasPrefix("passthrough:") {
            presetName = "애플 기본 터치바"
        } else if let key = currentPresetKey, key != "default" {
            presetName = appName(for: key) ?? key
        } else {
            presetName = "기본"
        }
        addInfo(menu, "현재 프리셋: \(presetName)")
        let modeText: String
        if config?.isStripMode == true {
            modeText = "모드: 애플 터치바 유지 (아이콘을 누르면 열림)"
        } else if config?.hideControlStrip == false {
            modeText = "모드: 왼쪽 빈 칸에 표시 (오른쪽 컨트롤 스트립 유지)"
        } else {
            modeText = "모드: 항상 TouchForge 로 덮기"
        }
        addInfo(menu, modeText)
        menu.addItem(.separator())

        addAction(menu, "터치바 보이기", #selector(showBar))
        addAction(menu, "터치바 접기", #selector(hideBar))
        addAction(menu, "터치바에 구독 한도 펼치기", #selector(showUsageFromMenu))
        menu.addItem(.separator())

        addAction(menu, "구독 한도 새로고침", #selector(refreshUsageFromMenu))
        addAction(menu, "구독 한도 설정…", #selector(openUsageSettingsFromMenu))
        addAction(menu, "설정…", #selector(openSettingsFromMenu), key: ",")
        menu.addItem(.separator())

        addAction(menu, "설정 다시 불러오기", #selector(reloadFromMenu), key: "r")
        addAction(menu, "설정 파일 열기", #selector(openConfigFile))
        addAction(menu, "설정 폴더 열기", #selector(openConfigFolder))
        if let bundleID = frontmostBundleID {
            addAction(menu, "번들 ID 복사: \(bundleID)", #selector(copyFrontmostBundleID))
        }
        addAction(menu, "기본 설정으로 초기화…", #selector(resetConfig))
        menu.addItem(.separator())

        let trusted = ActionRunner.ensureAccessibility(prompt: false)
        addAction(menu, trusted ? "손쉬운 사용 권한 ✓" : "손쉬운 사용 권한 요청 (키 입력용)", #selector(requestAccessibility))
        let loginState = LoginItem.state
        let loginTitle = loginState == .needsApproval ? "로그인 시 자동 실행 (시스템 설정에서 허용 필요)" : "로그인 시 자동 실행 · 꺼지면 다시 실행"
        let loginItem = addAction(menu, loginTitle, #selector(toggleLaunchAtLogin))
        loginItem.state = LoginItem.isEnabled ? .on : .off
        menu.addItem(.separator())

        addAction(menu, "종료", #selector(quit), key: "q")
    }

    private func addInfo(_ menu: NSMenu, _ title: String) {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        menu.addItem(item)
    }

    @discardableResult
    private func addAction(_ menu: NSMenu, _ title: String, _ selector: Selector, key: String = "") -> NSMenuItem {
        let item = NSMenuItem(title: title, action: selector, keyEquivalent: key)
        item.target = self
        menu.addItem(item)
        return item
    }

    private func appName(for bundleID: String) -> String? {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return nil }
        return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
    }

    // MARK: - 메뉴 동작

    @objc private func showUsageFromMenu() {
        showUsageTouchBar()
    }

    @objc private func refreshUsageFromMenu() {
        Task { @MainActor in await UsageStore.shared.refresh() }
    }

    @objc private func openUsageSettingsFromMenu() {
        openSettings(.usage)
    }

    @objc private func openSettingsFromMenu() {
        openSettings(.layout)
    }

    @objc private func showBar() {
        controller.present()
    }

    @objc private func hideBar() {
        controller.minimize()
    }

    @objc private func reloadFromMenu() {
        currentPresetKey = nil
        reloadConfig()
    }

    @objc private func openConfigFile() {
        NSWorkspace.shared.open(ConfigPaths.file)
    }

    @objc private func openConfigFolder() {
        NSWorkspace.shared.activateFileViewerSelecting([ConfigPaths.file])
    }

    @objc private func copyFrontmostBundleID() {
        guard let bundleID = frontmostBundleID else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(bundleID, forType: .string)
    }

    @objc private func resetConfig() {
        let alert = NSAlert()
        alert.messageText = "기본 설정으로 초기화할까요?"
        alert.informativeText = "지금 설정은 config.backup.json 으로 보관됩니다."
        alert.addButton(withTitle: "초기화")
        alert.addButton(withTitle: "취소")
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        do {
            try store.resetToDefault()
            reloadFromMenu()
        } catch {
            showAlert(title: "초기화 실패", message: error.localizedDescription)
        }
    }

    @objc private func requestAccessibility() {
        if !ActionRunner.ensureAccessibility(prompt: true) {
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                NSWorkspace.shared.open(url)
            }
        }
    }

    @objc private func toggleLaunchAtLogin() {
        if LoginItem.state == .needsApproval {
            LoginItem.openSystemSettings()
            return
        }
        do {
            if LoginItem.isEnabled {
                try LoginItem.disable()
            } else {
                try LoginItem.enable()
                if LoginItem.state == .needsApproval { LoginItem.openSystemSettings() }
            }
        } catch {
            showAlert(
                title: "로그인 항목 설정 실패",
                message: "\(error.localizedDescription)\n\n앱을 '응용 프로그램' 폴더로 옮긴 뒤 다시 시도해 보세요."
            )
        }
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }

    private func showAlert(title: String, message: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }
}
