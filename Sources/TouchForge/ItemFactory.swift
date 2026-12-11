import AppKit

/// ItemConfig → 실제 NSTouchBarItem
enum ItemFactory {
    struct Built {
        let item: NSTouchBarItem
        let widget: BarWidget?
    }

    static let barHeight: CGFloat = 30

    static func make(_ config: ItemConfig, identifier: NSTouchBarItem.Identifier) -> Built {
        let type = config.type.lowercased()
        switch type {
        case "button":
            return wrap(makeButton(config, bordered: true), identifier, config)

        case "label":
            return wrap(makeButton(config, bordered: false), identifier, config)

        case "app", "launcher":
            // 앱 바로가기: 앱 아이콘 + 누르면 그 앱 실행 (동작을 따로 정하면 그걸 따른다)
            var appConfig = config
            if appConfig.action == nil, let app = appConfig.app {
                appConfig.action = ActionConfig(type: "launch", app: app)
            }
            return wrap(makeButton(appConfig, bordered: true), identifier, appConfig)

        case "escape", "esc":
            var c = config
            if c.title == nil && c.symbol == nil { c.title = "esc" }
            if c.action == nil { c.action = ActionConfig(type: "key", key: "esc") }
            return wrap(makeButton(c, bordered: true), identifier, c)

        case "close", "minimize":
            var c = config
            if c.title == nil && c.symbol == nil { c.symbol = "chevron.left.2" }
            c.action = ActionConfig(type: "minimize")
            let built = wrap(makeButton(c, bordered: true), identifier, c)
            // 자리가 모자라도 닫기 버튼은 끝까지 남긴다
            built.item.visibilityPriority = .high
            return built

        case "clock":
            let button = makeButton(config, bordered: false, monospaced: true, useTitle: false)
            return wrap(button, identifier, config, widget: ClockWidget(button: button, format: config.format, prefix: config.title))

        // 숫자가 바뀌어도 폭이 흔들리지 않게, 가장 긴 글자에 맞춘 폭으로 고정한다.
        // (폭이 바뀌면 터치바가 자리를 다시 나누면서 칸이 숨었다 나타났다 한다)
        case "battery":
            let button = makeButton(config, bordered: false, monospaced: true, useTitle: false)
            let prefix = config.title.map { $0 + " " } ?? ""
            return wrap(button, identifier, config, widget: BatteryWidget(button: button, interval: config.interval ?? 30, prefix: config.title),
                        defaultWidth: stableWidth(button, "\(prefix)⚡︎100%"))

        case "cpu":
            let button = makeButton(config, bordered: false, monospaced: true, useTitle: false)
            let prefix = config.title ?? "CPU"
            return wrap(button, identifier, config, widget: CPUWidget(button: button, interval: config.interval ?? 2, prefix: prefix),
                        defaultWidth: stableWidth(button, prefix.isEmpty ? "100%" : "\(prefix) 100%"))

        case "memory", "ram":
            let button = makeButton(config, bordered: false, monospaced: true, useTitle: false)
            let prefix = config.title ?? "RAM"
            let totalGB = Int((Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824).rounded())
            let sample = "\(totalGB).9/\(totalGB)G"
            return wrap(button, identifier, config, widget: MemoryWidget(button: button, interval: config.interval ?? 5, prefix: prefix),
                        defaultWidth: stableWidth(button, prefix.isEmpty ? sample : "\(prefix) \(sample)"))

        case "weather":
            let button = makeButton(config, bordered: false, monospaced: false, useTitle: false)
            let widget = WeatherWidget(
                button: button,
                latitude: config.latitude ?? 37.5665,
                longitude: config.longitude ?? 126.9780,
                interval: config.interval ?? 900,
                prefix: config.title
            )
            return wrap(button, identifier, config, widget: widget)

        case "stock":
            let button = makeButton(config, bordered: false, monospaced: true, useTitle: false)
            let widget = StockWidget(
                button: button,
                ticker: config.ticker ?? "005930.KS",
                name: config.name,
                interval: config.interval ?? 60,
                prefix: config.title
            )
            return wrap(button, identifier, config, widget: widget)

        case "usage", "limitlens":
            // 구독 한도. 기본은 서비스별 미니 막대, style: "text" 면 C42 X73 G12 글자.
            // 누르면 서비스별 상세 터치바가 열린다
            var c = config
            if c.action == nil { c.action = ActionConfig(type: "usage") }
            let style = (config.style ?? "bars").lowercased()
            if style != "text" {
                // "wide": 터치바 왼쪽 영역용으로 넓게 (이름 · % · 리셋까지 남은 시간)
                let view = UsageStripView(frame: .zero)
                view.wide = style == "wide"
                view.providers = config.providers.map { Set($0.map { $0.lowercased() }) }
                if let action = c.action {
                    view.onTap = { ActionRunner.run(action) }
                }
                let count = max(1, config.providers?.count ?? 3)
                return wrap(view, identifier, c, widget: view, defaultWidth: CGFloat(count) * (view.wide ? 130 : 44))
            }
            let button = makeButton(c, bordered: false, monospaced: true, useTitle: false)
            let widget = UsageBarWidget(
                button: button,
                providers: config.providers,
                interval: config.interval ?? 5,
                prefix: config.title
            )
            return wrap(button, identifier, c, widget: widget)

        case "shell":
            let button = makeButton(config, bordered: false, monospaced: false, useTitle: false)
            let widget = ShellWidget(button: button, command: config.command ?? "echo 'command 없음'", interval: config.interval ?? 10, prefix: config.title)
            return wrap(button, identifier, config, widget: widget)

        case "image", "gif":
            return makeImage(config, identifier: identifier)

        case "marquee":
            return makeMarquee(config, identifier: identifier)

        case "nowplaying", "music", "now-playing":
            return makeNowPlaying(config, identifier: identifier)

        case "space":
            let view = NSView(frame: .zero)
            return wrap(view, identifier, config, defaultWidth: 16)

        default:
            return wrap(makeButton(.label("알 수 없는 type: \(config.type)", color: "#FF453A"), bordered: false), identifier, config)
        }
    }

    // MARK: - 버튼

    static func makeButton(_ config: ItemConfig, bordered defaultBordered: Bool, monospaced: Bool = false, useTitle: Bool = true) -> ActionButton {
        let button = ActionButton(title: "", target: nil, action: nil)
        button.configureTarget()

        let size = CGFloat(config.fontSize ?? 15)
        button.textFont = monospaced ? .monospacedDigitSystemFont(ofSize: size, weight: .regular) : .systemFont(ofSize: size)
        button.textColor = NSColor.fromHex(config.color)

        let title = useTitle ? (config.title ?? "") : ""
        if let image = loadImage(config, maxHeight: 22) {
            button.image = image
            // 정한 크기 그대로 보이게(기본값은 버튼 높이에 맞춰 줄여 버림)
            if config.iconSize != nil { button.imageScaling = .scaleNone }
            button.imagePosition = title.isEmpty ? .imageOnly : .imageLeading
            if let color = button.textColor { button.contentTintColor = color }
        }

        let background = NSColor.fromHex(config.bg)
        button.isBordered = config.bordered ?? (background != nil ? true : defaultBordered)
        if let background { button.bezelColor = background }

        button.setText(title)

        if let action = config.action {
            button.onTap = { ActionRunner.run(action) }
        }
        if let longAction = config.longAction {
            button.onLongPress = { ActionRunner.run(longAction) }
            button.installLongPress()
        }
        return button
    }

    /// symbol(SF Symbol) 또는 image(파일) 로 아이콘을 만든다
    static func loadImage(_ config: ItemConfig, maxHeight: CGFloat) -> NSImage? {
        let iconSize = config.iconSize.map { CGFloat(min(max($0, 8), 30)) }
        if let symbol = config.symbol, !symbol.isEmpty {
            guard let image = NSImage(systemSymbolName: symbol, accessibilityDescription: symbol) else {
                Log.error("SF Symbol 을 찾지 못함: \(symbol)")
                return nil
            }
            if let iconSize, let sized = image.withSymbolConfiguration(.init(pointSize: iconSize, weight: .regular)) {
                return sized
            }
            return image
        }
        if let app = config.app, !app.isEmpty, (config.image ?? "").isEmpty {
            let url = app.contains("/") ? ConfigPaths.resolve(app) : NSWorkspace.shared.urlForApplication(withBundleIdentifier: app)
            guard let url, FileManager.default.fileExists(atPath: url.path) else {
                Log.error("앱을 찾지 못함: \(app)")
                return NSImage(systemSymbolName: "questionmark.app", accessibilityDescription: app)
            }
            // 아이콘을 정한 크기의 그림 한 장으로 다시 그린다(버튼이 제멋대로 늘리거나 줄이지 않게)
            let source = NSWorkspace.shared.icon(forFile: url.path)
            let side = iconSize ?? 24
            let icon = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
                source.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1)
                return true
            }
            return icon
        }
        if let path = config.image {
            guard let image = NSImage(contentsOf: ConfigPaths.resolve(path)) else {
                Log.error("이미지를 열지 못함: \(path)")
                return nil
            }
            let limit = iconSize ?? maxHeight
            if image.size.height > limit || iconSize != nil, image.size.height > 0 {
                image.size = NSSize(width: image.size.width * limit / image.size.height, height: limit)
            }
            return image
        }
        return nil
    }

    // MARK: - 이미지 / GIF

    static func makeImage(_ config: ItemConfig, identifier: NSTouchBarItem.Identifier) -> Built {
        guard let path = config.image, let image = NSImage(contentsOf: ConfigPaths.resolve(path)) else {
            let button = makeButton(.label("이미지 없음: \(config.image ?? "-")", color: "#FF453A"), bordered: false)
            return wrap(button, identifier, config)
        }
        let view = TapImageView(frame: .zero)
        view.image = image
        view.imageScaling = .scaleProportionallyUpOrDown
        view.animates = true
        view.wantsLayer = true
        if let background = NSColor.fromHex(config.bg) {
            view.layer?.backgroundColor = background.cgColor
            view.layer?.cornerRadius = 6
        }
        if let action = config.action {
            view.onTap = { ActionRunner.run(action) }
        }
        let aspect = image.size.height > 0 ? image.size.width / image.size.height : 1
        return wrap(view, identifier, config, defaultWidth: barHeight * aspect)
    }

    // MARK: - 전광판

    static func makeMarquee(_ config: ItemConfig, identifier: NSTouchBarItem.Identifier) -> Built {
        let view = MarqueeView(frame: .zero)
        let size = CGFloat(config.fontSize ?? 15)
        view.attributes = [
            .font: NSFont.systemFont(ofSize: size, weight: .medium),
            .foregroundColor: NSColor.fromHex(config.color) ?? .white,
        ]
        view.text = config.text ?? config.title ?? ""
        view.speed = CGFloat(config.speed ?? 40)
        view.backgroundColor = NSColor.fromHex(config.bg)
        if let action = config.action {
            view.onTap = { ActionRunner.run(action) }
        }
        return wrap(view, identifier, config, widget: view, defaultWidth: 200)
    }

    // MARK: - 재생 중인 음악

    static func makeNowPlaying(_ config: ItemConfig, identifier: NSTouchBarItem.Identifier) -> Built {
        let view = NowPlayingView(frame: .zero)
        view.style = NowPlayingView.Style(rawValue: (config.style ?? "full").lowercased()) ?? .full
        view.format = config.format
        if let text = config.text { view.placeholder = text }
        view.onlyApp = config.app
        view.speed = CGFloat(config.speed ?? 30)
        view.font = .systemFont(ofSize: CGFloat(config.fontSize ?? 13), weight: .medium)
        if let color = NSColor.fromHex(config.color) { view.textColor = color }
        view.backgroundColor = NSColor.fromHex(config.bg)
        // 기본: 누르면 재생/일시정지, 길게 누르면 다음 곡
        let tap = config.action ?? ActionConfig(type: "media", key: "playPause")
        let long = config.longAction ?? ActionConfig(type: "media", key: "next")
        view.onTap = { ActionRunner.run(tap) }
        view.onLongPress = { ActionRunner.run(long) }
        let defaultWidth: CGFloat = view.style == .icon ? 32 : 220
        return wrap(view, identifier, config, widget: view, defaultWidth: defaultWidth)
    }

    // MARK: - 공통

    /// 이 버튼 글꼴로 가장 긴 글자를 그렸을 때의 폭 (+ 좌우 여백)
    static func stableWidth(_ button: ActionButton, _ longest: String) -> CGFloat {
        let width = (longest as NSString).size(withAttributes: [.font: button.textFont]).width
        return ceil(width) + 16
    }

    private static func wrap(
        _ view: NSView,
        _ identifier: NSTouchBarItem.Identifier,
        _ config: ItemConfig,
        widget: BarWidget? = nil,
        defaultWidth: CGFloat? = nil
    ) -> Built {
        let item = NSCustomTouchBarItem(identifier: identifier)
        if let width = config.width.map({ CGFloat($0) }) ?? defaultWidth {
            view.translatesAutoresizingMaskIntoConstraints = false
            view.widthAnchor.constraint(equalToConstant: width).isActive = true
        }
        item.view = view
        return Built(item: item, widget: widget)
    }
}
