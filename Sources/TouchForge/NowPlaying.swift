import AppKit

/// 지금 재생 중인 곡 정보
struct NowPlayingInfo {
    var title: String
    var artist: String
    var album: String = ""
    var isPlaying: Bool
    /// 소리를 내는 앱의 번들 ID (모르면 빈 글자)
    var source: String = ""
    var artwork: NSImage? = nil

    var isEmpty: Bool { title.isEmpty && artist.isEmpty }

    /// "{title} · {artist}" 같은 형식에 값을 채운다. 비어 있는 칸 때문에 생긴 구분자는 지운다
    func formatted(_ format: String?) -> String {
        let template = (format?.isEmpty == false ? format! : "{title} · {artist}")
        var text = template
            .replacingOccurrences(of: "{title}", with: title)
            .replacingOccurrences(of: "{artist}", with: artist)
            .replacingOccurrences(of: "{album}", with: album)
            .replacingOccurrences(of: "{app}", with: NowPlayingInfo.appName(source))
        for separator in [" · ", " - ", " — ", " / "] {
            while text.hasPrefix(separator) { text.removeFirst(separator.count) }
            while text.hasSuffix(separator) { text.removeLast(separator.count) }
            text = text.replacingOccurrences(of: separator + separator, with: separator)
        }
        return text.trimmingCharacters(in: .whitespaces)
    }

    static func appName(_ bundleID: String) -> String {
        guard !bundleID.isEmpty else { return "" }
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
        }
        return bundleID
    }

    /// 브라우저 도우미 프로세스(예: com.google.Chrome.helper)면 본 앱 번들 ID 로 바꾼다
    static func appBundleID(_ id: String) -> String {
        var parts = id.split(separator: ".").map(String.init)
        while parts.count > 2 {
            let candidate = parts.joined(separator: ".")
            if NSWorkspace.shared.urlForApplication(withBundleIdentifier: candidate) != nil { return candidate }
            parts.removeLast()
        }
        return id
    }

    /// osascript 가 돌려준 "상태\n제목\n가수\n앨범" 을 읽는다
    static func parseScriptOutput(_ output: String, source: String) -> NowPlayingInfo? {
        let lines = output.components(separatedBy: "\n")
        guard let state = lines.first?.trimmingCharacters(in: .whitespaces).lowercased(),
              state == "playing" || state == "paused", lines.count >= 3 else { return nil }
        let info = NowPlayingInfo(
            title: lines[1].trimmingCharacters(in: .whitespaces),
            artist: lines[2].trimmingCharacters(in: .whitespaces),
            album: lines.count > 3 ? lines[3].trimmingCharacters(in: .whitespaces) : "",
            isPlaying: state == "playing",
            source: lines.count > 4 && !lines[4].trimmingCharacters(in: .whitespaces).isEmpty
                ? appBundleID(lines[4].trimmingCharacters(in: .whitespaces)) : source
        )
        return info.isEmpty ? nil : info
    }
}

/// 재생 중인 곡을 찾아 위젯들에 알려 준다. 앞에서 찾으면 뒤는 묻지 않는다
/// 1) macOS 의 "지금 재생 중"(MediaRemote)을 직접 읽기 — macOS 15.3 까지
/// 2) 같은 정보를 osascript(JavaScript)로 읽기 — 15.4 부터 다른 앱은 막혔지만 시스템 osascript 는 읽을 수 있다.
///    브라우저(유튜브 · 유튜브 뮤직 · 사운드클라우드 · 멜론 웹 등)에서 나오는 소리도 잡힌다
/// 3) 음악 앱 · Spotify 에 AppleScript 로 직접 물어보기 — 켜져 있을 때만, 처음 한 번 "자동화" 허용 필요
final class NowPlayingCenter {
    static let shared = NowPlayingCenter()

    /// 음악 정보를 물어볼 수 있는 앱 (AppleScript)
    struct ScriptableApp: Identifiable {
        let id: String
        let name: String
    }

    static let scriptableApps = [
        ScriptableApp(id: "com.apple.Music", name: "음악"),
        ScriptableApp(id: "com.spotify.client", name: "Spotify"),
    ]

    /// 화면 캡처·자체 점검용 예시 값. 넣어 두면 실제 감지 대신 이 값을 쓴다
    var demo: NowPlayingInfo? {
        didSet { publish(demo) }
    }

    private(set) var current: NowPlayingInfo?
    private var observers: [UUID: (NowPlayingInfo?) -> Void] = [:]
    private var timer: Timer?
    private var busy = false
    private let queue = DispatchQueue(label: "TouchForge.NowPlaying")

    // MARK: 구독

    @discardableResult
    func observe(_ handler: @escaping (NowPlayingInfo?) -> Void) -> UUID {
        let id = UUID()
        observers[id] = handler
        handler(demo ?? current)
        startIfNeeded()
        return id
    }

    func remove(_ id: UUID) {
        observers[id] = nil
        if observers.isEmpty {
            timer?.invalidate()
            timer = nil
        }
    }

    private func startIfNeeded() {
        guard timer == nil else { return }
        refresh()
        let timer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in self?.refresh() }
        timer.tolerance = 0.3
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func publish(_ info: NowPlayingInfo?) {
        current = info
        for handler in observers.values { handler(info) }
    }

    // MARK: 찾기

    func refresh() {
        if let demo { publish(demo); return }
        guard !busy else { return }
        busy = true
        detect { [weak self] info in
            self?.busy = false
            self?.publish(info)
        }
    }

    /// 한 번 찾아서 main 스레드로 돌려준다
    func detect(_ completion: @escaping (NowPlayingInfo?) -> Void) {
        MediaRemote.nowPlaying { [weak self] remote in
            if let remote, !remote.isEmpty {
                completion(remote)
                return
            }
            self?.queue.async {
                let found = NowPlayingCenter.askSystemNowPlaying() ?? NowPlayingCenter.askScriptableApps()
                DispatchQueue.main.async { completion(found) }
            }
        }
    }

    /// macOS "지금 재생 중" 정보를 시스템 osascript 로 읽는다 (macOS 15.4 이후에도 됨).
    /// 앨범 아트는 이 방법으로는 안 와서 재생하는 앱 아이콘을 쓴다
    static let systemNowPlayingScript = """
    function run() {
        $.NSBundle.bundleWithPath('/System/Library/PrivateFrameworks/MediaRemote.framework/').load;
        const request = $.NSClassFromString('MRNowPlayingRequest');
        if (!request || request.isNil()) return '';
        const item = request.localNowPlayingItem;
        if (!item || item.isNil()) return '';
        const info = item.nowPlayingInfo;
        if (!info || info.isNil()) return '';
        const read = (key) => {
            const value = info.valueForKey(key);
            if (!value || value.isNil()) return '';
            const plain = ObjC.unwrap(value);
            return plain === undefined || plain === null ? '' : String(plain).replace(/\\n/g, ' ');
        };
        let playing = Number(read('kMRMediaRemoteNowPlayingInfoPlaybackRate')) > 0;
        try { if (read('kMRMediaRemoteNowPlayingInfoPlaybackRate') === '') playing = !!request.localIsPlaying; } catch (e) {}
        let app = '';
        try {
            const client = request.localNowPlayingPlayerPath.client;
            if (client && !client.isNil()) app = String(ObjC.unwrap(client.bundleIdentifier) || '');
        } catch (e) {}
        return [playing ? 'playing' : 'paused',
                read('kMRMediaRemoteNowPlayingInfoTitle'),
                read('kMRMediaRemoteNowPlayingInfoArtist'),
                read('kMRMediaRemoteNowPlayingInfoAlbum'),
                app].join('\\n');
    }
    """

    /// 자체 점검용: 스크립트가 오류 없이 도는지
    static func systemScriptRuns() -> Bool {
        runOsascript(systemNowPlayingScript, language: "JavaScript") != nil
    }

    private static func askSystemNowPlaying() -> NowPlayingInfo? {
        guard let output = runOsascript(systemNowPlayingScript, language: "JavaScript"), !output.isEmpty else { return nil }
        return NowPlayingInfo.parseScriptOutput(output, source: "")
    }

    /// 켜져 있는 음악 앱 · Spotify 에 물어본다. 재생 중인 앱을 일시정지된 앱보다 앞에 둔다
    private static func askScriptableApps() -> NowPlayingInfo? {
        var paused: NowPlayingInfo?
        for app in scriptableApps {
            guard !NSRunningApplication.runningApplications(withBundleIdentifier: app.id).isEmpty else { continue }
            let script = """
            tell application id "\(app.id)"
                set s to (player state as string)
                if s is "stopped" then return "stopped"
                set t to current track
                return s & linefeed & (name of t) & linefeed & (artist of t) & linefeed & (album of t)
            end tell
            """
            guard let output = runOsascript(script),
                  let info = NowPlayingInfo.parseScriptOutput(output, source: app.id) else { continue }
            if info.isPlaying { return info }
            if paused == nil { paused = info }
        }
        return paused
    }

    private static func runOsascript(_ script: String, language: String = "AppleScript") -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-l", language, "-e", script]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        // 허용 창이 떠 있는 동안 멈추지 않게 3초까지만 기다린다
        let deadline = Date().addingTimeInterval(3)
        while process.isRunning && Date() < deadline { usleep(50_000) }
        if process.isRunning { process.terminate(); return nil }
        guard process.terminationStatus == 0 else { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        return String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// macOS 비공개 MediaRemote 프레임워크 (제어 센터의 "지금 재생 중"과 같은 정보)
enum MediaRemote {
    private typealias GetInfo = @convention(c) (DispatchQueue, @escaping @convention(block) (CFDictionary?) -> Void) -> Void
    private typealias GetPID = @convention(c) (DispatchQueue, @escaping @convention(block) (Int32) -> Void) -> Void

    private static let handle: UnsafeMutableRawPointer? = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_LAZY)

    private static let getInfo: GetInfo? = {
        guard let handle, let symbol = dlsym(handle, "MRMediaRemoteGetNowPlayingInfo") else { return nil }
        return unsafeBitCast(symbol, to: GetInfo.self)
    }()

    private static let getPID: GetPID? = {
        guard let handle, let symbol = dlsym(handle, "MRMediaRemoteGetNowPlayingApplicationPID") else { return nil }
        return unsafeBitCast(symbol, to: GetPID.self)
    }()

    static var isAvailable: Bool { getInfo != nil }

    /// 정보가 없거나 막혀 있으면 nil. 1초 안에 답이 없어도 nil
    static func nowPlaying(_ completion: @escaping (NowPlayingInfo?) -> Void) {
        guard let getInfo else { completion(nil); return }
        var finished = false
        func finish(_ info: NowPlayingInfo?) {
            guard !finished else { return }
            finished = true
            completion(info)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { finish(nil) }
        getInfo(DispatchQueue.main) { dictionary in
            guard let dictionary = dictionary as? [String: Any], !dictionary.isEmpty else { finish(nil); return }
            let title = dictionary["kMRMediaRemoteNowPlayingInfoTitle"] as? String ?? ""
            let artist = dictionary["kMRMediaRemoteNowPlayingInfoArtist"] as? String ?? ""
            let album = dictionary["kMRMediaRemoteNowPlayingInfoAlbum"] as? String ?? ""
            let rate = (dictionary["kMRMediaRemoteNowPlayingInfoPlaybackRate"] as? NSNumber)?.doubleValue ?? 0
            let artwork = (dictionary["kMRMediaRemoteNowPlayingInfoArtworkData"] as? Data).flatMap { NSImage(data: $0) }
            var info = NowPlayingInfo(title: title, artist: artist, album: album, isPlaying: rate > 0, artwork: artwork)
            guard !info.isEmpty else { finish(nil); return }
            guard let getPID else { finish(info); return }
            getPID(DispatchQueue.main) { pid in
                if pid > 0, let app = NSRunningApplication(processIdentifier: pid) {
                    info.source = app.bundleIdentifier ?? ""
                }
                finish(info)
            }
        }
    }
}

// MARK: - 터치바 위젯

/// 재생 중인 곡: [앨범 아트 또는 앱 아이콘] 제목 · 가수 (길면 흐른다)
final class NowPlayingView: NSView, BarWidget {
    enum Style: String { case full, text, icon }

    var style: Style = .full
    var format: String?
    var placeholder = "재생 중인 음악 없음"
    /// 이 앱(번들 ID)에서 나는 소리만 보여준다. nil 이면 모두
    var onlyApp: String?
    var speed: CGFloat = 30
    var font = NSFont.systemFont(ofSize: 13, weight: .medium)
    var textColor = NSColor.white
    var backgroundColor: NSColor?
    var onTap: (() -> Void)?
    var onLongPress: (() -> Void)?

    private(set) var info: NowPlayingInfo?
    private var observer: UUID?
    private var timer: Timer?
    private var offset: CGFloat = 0
    private let gap: CGFloat = 50
    private let fps: Double = 30
    private var lastText = ""

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        let tap = NSClickGestureRecognizer(target: self, action: #selector(handleTap))
        tap.allowedTouchTypes = .direct
        addGestureRecognizer(tap)
        let press = NSPressGestureRecognizer(target: self, action: #selector(handlePress(_:)))
        press.allowedTouchTypes = .direct
        press.minimumPressDuration = 0.5
        addGestureRecognizer(press)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    @objc private func handleTap() { onTap?() }

    @objc private func handlePress(_ recognizer: NSPressGestureRecognizer) {
        if recognizer.state == .began { onLongPress?() }
    }

    func start() {
        stop()
        observer = NowPlayingCenter.shared.observe { [weak self] info in self?.apply(info) }
        let timer = Timer(timeInterval: 1 / fps, target: self, selector: #selector(tick), userInfo: nil, repeats: true)
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stop() {
        if let observer { NowPlayingCenter.shared.remove(observer) }
        observer = nil
        timer?.invalidate()
        timer = nil
    }

    private func apply(_ info: NowPlayingInfo?) {
        var shown = info
        if let onlyApp, !onlyApp.isEmpty, let candidate = info, candidate.source.lowercased() != onlyApp.lowercased() {
            shown = nil
        }
        self.info = shown
        let text = currentText
        if text != lastText {
            lastText = text
            offset = 0
        }
        needsDisplay = true
    }

    private var currentText: String {
        guard let info else { return placeholder }
        return info.formatted(format)
    }

    private var attributes: [NSAttributedString.Key: Any] {
        let color = (info?.isPlaying ?? true) ? textColor : textColor.withAlphaComponent(0.55)
        return [.font: font, .foregroundColor: info == nil ? textColor.withAlphaComponent(0.45) : color]
    }

    private var iconSide: CGFloat { style == .text ? 0 : 24 }

    private var textRect: NSRect {
        let left: CGFloat = style == .text ? 6 : 4 + iconSide + 6
        return NSRect(x: left, y: 0, width: max(0, bounds.width - left - 6), height: bounds.height)
    }

    @objc private func tick() {
        guard style != .icon else { return }
        let width = (currentText as NSString).size(withAttributes: attributes).width
        guard width > textRect.width, speed > 0, info?.isPlaying ?? false else { return }
        offset -= speed / CGFloat(fps)
        if offset <= -(width + gap) { offset += width + gap }
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let background = backgroundColor ?? NSColor(white: 0.16, alpha: 1)
        background.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 6, yRadius: 6).fill()

        if style != .text {
            let iconRect = NSRect(x: 4, y: (bounds.height - iconSide) / 2, width: iconSide, height: iconSide)
            drawIcon(in: iconRect)
        }
        guard style != .icon else { return }

        let text = currentText as NSString
        let attributes = attributes
        let size = text.size(withAttributes: attributes)
        let rect = textRect
        let y = (bounds.height - size.height) / 2
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect: rect).addClip()
        if size.width <= rect.width {
            text.draw(at: NSPoint(x: rect.minX, y: y), withAttributes: attributes)
        } else if speed > 0, info?.isPlaying ?? false {
            var x = rect.minX + offset
            while x < rect.maxX {
                text.draw(at: NSPoint(x: x, y: y), withAttributes: attributes)
                x += size.width + gap
            }
        } else {
            // 흐르지 않을 때는 끝을 … 으로 자른다
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineBreakMode = .byTruncatingTail
            var truncated = attributes
            truncated[.paragraphStyle] = paragraph
            text.draw(with: NSRect(x: rect.minX, y: y, width: rect.width, height: size.height),
                      options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: truncated)
        }
        NSGraphicsContext.restoreGraphicsState()
    }

    private func drawIcon(in rect: NSRect) {
        let path = NSBezierPath(roundedRect: rect, xRadius: 4, yRadius: 4)
        if let artwork = info?.artwork {
            NSGraphicsContext.saveGraphicsState()
            path.addClip()
            artwork.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1)
            NSGraphicsContext.restoreGraphicsState()
        } else if let source = info?.source, !source.isEmpty,
                  let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: source) {
            NSWorkspace.shared.icon(forFile: url.path).draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1)
        } else {
            NSColor(white: 0.3, alpha: 1).setFill()
            path.fill()
            if let note = NSImage(systemSymbolName: "music.note", accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 13, weight: .semibold).applying(.init(hierarchicalColor: .white))) {
                let size = note.size
                note.draw(in: NSRect(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2, width: size.width, height: size.height))
            }
        }
        // 일시정지면 아이콘 위에 ⏸ 표시
        if let info, !info.isPlaying {
            NSColor(white: 0, alpha: 0.45).setFill()
            path.fill()
            if let pause = NSImage(systemSymbolName: "pause.fill", accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 11, weight: .bold).applying(.init(hierarchicalColor: .white))) {
                let size = pause.size
                pause.draw(in: NSRect(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2, width: size.width, height: size.height))
            }
        }
    }
}
