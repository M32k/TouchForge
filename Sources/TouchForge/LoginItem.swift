import AppKit
import ServiceManagement

/// 부팅(로그인)할 때 자동 실행 + 앱이 비정상 종료되면 다시 띄우기.
///
/// 앱 안의 Contents/Library/LaunchAgents/com.m32k.TouchForge.agent.plist 를 맥의 launchd 에 등록한다.
/// - RunAtLoad: 로그인하면 바로 실행
/// - KeepAlive.SuccessfulExit = false: 오류로 꺼지면 다시 실행, 메뉴의 "종료" 로 끄면 그대로 둠
/// launchd 에 맡길 수 없으면 예전 방식(로그인 항목, SMAppService.mainApp)으로 등록한다.
enum LoginItem {
    static let agentLabel = "com.m32k.TouchForge.agent"
    static let agentPlistName = "\(agentLabel).plist"
    private static let firstRunKey = "loginItemFirstRunDone"

    static var agent: SMAppService { SMAppService.agent(plistName: agentPlistName) }

    enum State {
        case enabled          // 로그인 시 실행 + 꺼지면 다시 실행
        case enabledBasic     // 로그인 시 실행만 (예전 방식)
        case needsApproval    // 시스템 설정 → 로그인 항목에서 허용 필요
        case disabled
    }

    static var state: State {
        switch agent.status {
        case .enabled: return .enabled
        case .requiresApproval: return .needsApproval
        default: return SMAppService.mainApp.status == .enabled ? .enabledBasic : .disabled
        }
    }

    static var isEnabled: Bool { state == .enabled || state == .enabledBasic }

    /// 지금 이 프로세스가 launchd(에이전트)로 실행됐는지
    static var launchedByAgent: Bool {
        ProcessInfo.processInfo.environment["XPC_SERVICE_NAME"] == agentLabel
    }

    /// 응용 프로그램 폴더(/Applications 또는 ~/Applications)에 있는지
    static var isInApplicationsFolder: Bool {
        let path = Bundle.main.bundleURL.resolvingSymlinksInPath().path
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return path.hasPrefix("/Applications/") || path.hasPrefix(home + "/Applications/")
    }

    /// 앱 안에 에이전트 설정 파일이 들어 있는지
    static var bundledAgentPlist: URL {
        Bundle.main.bundleURL.appendingPathComponent("Contents/Library/LaunchAgents/\(agentPlistName)")
    }

    // MARK: 켜고 끄기

    static func enable() throws {
        do {
            try agent.register()
            // 예전 방식으로 등록돼 있으면 두 번 뜨지 않게 지운다
            if SMAppService.mainApp.status == .enabled { try? SMAppService.mainApp.unregister() }
        } catch {
            Log.error("launchd 에이전트 등록 실패, 로그인 항목으로 등록: \(error.localizedDescription)")
            try SMAppService.mainApp.register()
        }
    }

    /// 끄기. launchd 가 띄운 이 앱은 에이전트를 지우는 순간 같이 꺼지므로,
    /// 그 경우에는 잠시 뒤 앱을 다시 열어 둔다 (plist 의 AbandonProcessGroup 덕분에 살아남는다)
    static func disable() throws {
        if agent.status == .enabled || agent.status == .requiresApproval {
            if launchedByAgent { relaunchAfterDelay() }
            try agent.unregister()
        }
        if SMAppService.mainApp.status == .enabled {
            try SMAppService.mainApp.unregister()
        }
    }

    static func openSystemSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }

    private static func relaunchAfterDelay() {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", "sleep 1; /usr/bin/open \"$0\"", Bundle.main.bundlePath]
        try? process.run()
    }

    // MARK: 시작할 때

    /// 같은 앱이 이미 떠 있으면 하나만 남긴다.
    /// launchd 가 띄운 쪽(다시 띄워 주는 쪽)을 남기고, 직접 연 쪽은 조용히 끝낸다.
    /// 돌려준 값이 false 면 이 프로세스는 바로 끝내야 한다
    static func ensureSingleInstance() -> Bool {
        let me = NSRunningApplication.current
        guard let bundleID = me.bundleIdentifier else { return true }
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            .filter { $0.processIdentifier != me.processIdentifier }
        guard !others.isEmpty else { return true }
        if launchedByAgent {
            for other in others { other.terminate() }
            return true
        }
        return false
    }

    /// 처음 실행할 때 한 번: 응용 프로그램 폴더에 있으면 자동 실행을 켠다.
    /// 예전 방식(로그인 항목)으로 켜져 있었으면 "꺼지면 다시 실행" 되는 방식으로 바꾼다
    static func setUpOnLaunch() {
        guard isInApplicationsFolder else { return }
        let defaults = UserDefaults.standard
        if !defaults.bool(forKey: firstRunKey) {
            defaults.set(true, forKey: firstRunKey)
            if !isEnabled, state != .needsApproval {
                do {
                    try enable()
                    Log.info("처음 실행: 로그인 시 자동 실행을 켰어요")
                } catch {
                    Log.error("자동 실행 켜기 실패: \(error.localizedDescription)")
                }
                return
            }
        }
        if state == .enabledBasic, FileManager.default.fileExists(atPath: bundledAgentPlist.path) {
            try? enable()
        }
    }

    // MARK: 응용 프로그램 폴더로 옮기기

    private static let moveAskedKey = "askedMoveToApplications"

    /// 다운로드 폴더 등에서 실행했으면 한 번 물어보고 응용 프로그램 폴더로 옮긴다
    @MainActor
    static func offerMoveToApplications() {
        guard !isInApplicationsFolder else { return }
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: moveAskedKey) else { return }
        defaults.set(true, forKey: moveAskedKey)

        let alert = NSAlert()
        alert.messageText = "TouchForge 를 응용 프로그램 폴더로 옮길까요?"
        alert.informativeText = "응용 프로그램 폴더에 있어야 부팅할 때 자동으로 뜨고, 꺼져도 다시 실행돼요. 옮긴 뒤 바로 다시 열어요."
        alert.addButton(withTitle: "옮기기")
        alert.addButton(withTitle: "나중에")
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        let target = URL(fileURLWithPath: "/Applications/TouchForge.app")
        do {
            let fileManager = FileManager.default
            if fileManager.fileExists(atPath: target.path) {
                try fileManager.trashItem(at: target, resultingItemURL: nil)
            }
            try fileManager.copyItem(at: Bundle.main.bundleURL, to: target)
            // 내려받은 파일 표시를 지워 "손상되었다" 경고가 다시 뜨지 않게 한다
            let clean = Process()
            clean.executableURL = URL(fileURLWithPath: "/usr/bin/xattr")
            clean.arguments = ["-dr", "com.apple.quarantine", target.path]
            try? clean.run()
            clean.waitUntilExit()

            let relaunch = Process()
            relaunch.executableURL = URL(fileURLWithPath: "/bin/sh")
            relaunch.arguments = ["-c", "sleep 1; /usr/bin/open \"$0\"", target.path]
            try relaunch.run()
            NSApp.terminate(nil)
        } catch {
            let failed = NSAlert()
            failed.messageText = "옮기지 못했어요"
            failed.informativeText = "\(error.localizedDescription)\n\nFinder 에서 TouchForge 를 응용 프로그램 폴더로 직접 끌어다 놓아 주세요."
            failed.runModal()
        }
    }
}
