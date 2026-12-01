import AppKit
import SwiftUI

/// 터치바 모양 미리보기 (실제 터치바 1085 × 30pt 비율).
/// 정확한 모양은 저장하는 순간 실제 터치바에 나오고, 이건 배치를 빠르게 보는 용도다.
struct BarPreview: View {
    enum Layout {
        case leftArea(controlStrip: Bool)   // esc + 왼쪽 영역 (+ 오른쪽 애플 컨트롤 스트립)
        case controlStrip                   // 애플 앱 영역 + 컨트롤 스트립 안에 우리 아이템
    }

    let items: [ItemConfig]
    let layout: Layout
    var selectedIndex: Int?
    var onSelect: ((Int) -> Void)?

    private static let barWidth: CGFloat = 1085
    private static let barHeight: CGFloat = 30

    var body: some View {
        GeometryReader { geo in
            let scale = geo.size.width / Self.barWidth
            HStack(spacing: 6) {
                switch layout {
                case .leftArea(let controlStrip):
                    key("esc", width: 62)
                    HStack(spacing: 6) { itemRow }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if controlStrip { appleControlStrip(collapsed: true) }
                case .controlStrip:
                    key("esc", width: 62)
                    RoundedRectangle(cornerRadius: 5)
                        .strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                        .foregroundStyle(Color.white.opacity(0.25))
                        .overlay(Text("앞에 있는 앱의 애플 터치바").font(.system(size: 11)).foregroundStyle(.white.opacity(0.4)))
                        .frame(maxWidth: .infinity)
                    HStack(spacing: 6) { itemRow }
                    appleControlStrip(collapsed: true)
                }
            }
            .padding(.horizontal, 4)
            .frame(width: Self.barWidth, height: Self.barHeight)
            .background(Color.black)
            .clipShape(RoundedRectangle(cornerRadius: 5))
            .scaleEffect(scale, anchor: .topLeading)
            .frame(width: geo.size.width, height: Self.barHeight * scale, alignment: .topLeading)
        }
        .aspectRatio(Self.barWidth / Self.barHeight, contentMode: .fit)
        .padding(4)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color(white: 0.17)))
        .environment(\.colorScheme, .dark)
    }

    @ViewBuilder private var itemRow: some View {
        if items.isEmpty {
            Text("아이템이 없어요 — 아래에서 추가하세요")
                .font(.system(size: 12))
                .foregroundStyle(.white.opacity(0.45))
                .padding(.leading, 8)
        }
        ForEach(Array(items.enumerated()), id: \.offset) { index, item in
            PreviewChip(item: item)
                .overlay(
                    RoundedRectangle(cornerRadius: 5)
                        .stroke(Color.accentColor, lineWidth: index == selectedIndex ? 2 : 0)
                )
                .contentShape(Rectangle())
                .onTapGesture { onSelect?(index) }
        }
    }

    private func key(_ text: String, width: CGFloat) -> some View {
        Text(text)
            .font(.system(size: 12))
            .foregroundStyle(.white)
            .frame(width: width, height: 30)
            .background(RoundedRectangle(cornerRadius: 5).fill(Color(white: 0.23)))
    }

    private func appleControlStrip(collapsed: Bool) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "chevron.left").font(.system(size: 13)).foregroundStyle(.secondary).frame(width: 24)
            ForEach(["sun.max", "speaker.wave.2.fill", "speaker.slash.fill", "mic.fill"], id: \.self) { symbol in
                Image(systemName: symbol)
                    .font(.system(size: 13))
                    .foregroundStyle(.white)
                    .frame(width: 56, height: 30)
                    .background(RoundedRectangle(cornerRadius: 5).fill(Color(white: 0.23)))
            }
        }
    }
}

/// 미리보기용 아이템 한 칸 (실제 위젯 값 대신 예시 값을 보여준다)
struct PreviewChip: View {
    let item: ItemConfig

    var body: some View {
        let kind = ItemCatalog.Kind.from(item.type)
        Group {
            switch kind {
            case .flexibleSpace:
                Color.clear.frame(minWidth: 8, maxWidth: .infinity).frame(height: 30)
                    .overlay(Rectangle().strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [3, 3])).foregroundStyle(.white.opacity(0.15)))
            case .space:
                Color.clear.frame(width: width(16), height: 30)
                    .overlay(Rectangle().strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [3, 3])).foregroundStyle(.white.opacity(0.15)))
            case .nowPlaying:
                NowPlayingPreview(item: item)
            case .usage:
                UsagePreview(style: (item.style ?? "bars").lowercased(), providers: item.providers)
                    .frame(width: item.width.map { CGFloat($0) })
            case .image where loadedImage != nil:
                Image(nsImage: loadedImage!)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: item.width.map { CGFloat($0) }, height: 30)
            default:
                chip(kind)
            }
        }
    }

    private func width(_ fallback: CGFloat) -> CGFloat { item.width.map { CGFloat($0) } ?? fallback }

    /// 이미지 · GIF 파일 (없으면 nil → 파일 이름만 보여준다)
    private var loadedImage: NSImage? {
        guard let path = item.image, !path.isEmpty else { return nil }
        return NSImage(contentsOf: ConfigPaths.resolve(path))
    }

    private var textColor: Color { Color(nsColor: NSColor.fromHex(item.color) ?? .white) }

    @ViewBuilder private func chip(_ kind: ItemCatalog.Kind?) -> some View {
        let bordered = item.bordered ?? (kind == .button || kind == .escape || kind == .app)
        let background: Color? = NSColor.fromHex(item.bg).map { Color(nsColor: $0) } ?? (bordered ? Color(white: 0.23) : nil)
        HStack(spacing: 4) {
            if let symbol = item.symbol, !symbol.isEmpty {
                Image(systemName: symbol)
                    .font(.system(size: CGFloat(item.iconSize ?? item.fontSize ?? 13)))
            } else if let app = item.app, !app.isEmpty, (item.image ?? "").isEmpty {
                let side = CGFloat(min(item.iconSize ?? 24, 30))
                if let icon = AppInfo.icon(for: app, size: side) {
                    Image(nsImage: icon).frame(width: side, height: side)
                } else {
                    Image(systemName: "questionmark.app")
                }
            } else if kind == .image {
                Image(systemName: "photo")
            }
            if let text = content(kind), !text.isEmpty {
                Text(text).lineLimit(1)
            }
        }
        .font(.system(size: CGFloat(item.fontSize ?? 13)).monospacedDigit())
        .minimumScaleFactor(0.7)
        .foregroundStyle(kind == nil ? Color.red : textColor)
        .padding(.horizontal, item.width == nil ? 10 : 4)
        .frame(height: 30)
        .frame(minWidth: item.width == nil ? 30 : nil)
        .frame(width: item.width.map { CGFloat($0) })
        .background(background.map { RoundedRectangle(cornerRadius: 5).fill($0) })
    }

    private func content(_ kind: ItemCatalog.Kind?) -> String? {
        let prefix = item.title.map { $0.isEmpty ? "" : $0 + " " } ?? ""
        switch kind {
        case .button, .label, .app: return item.title ?? ""
        case .clock:
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "ko_KR")
            formatter.dateFormat = item.format ?? "HH:mm"
            return formatter.string(from: Date())
        case .battery: return prefix + "🔋 86%"
        case .cpu: return prefix + "CPU 12%"
        case .memory: return prefix + "MEM 48%"
        case .weather: return prefix + "☀️ 3°"
        case .stock: return prefix + (item.name ?? item.ticker ?? "주식") + " ▲0.8%"
        case .shell: return prefix + "(명령 결과)"
        case .image: return item.image.map { ($0 as NSString).lastPathComponent }
        case .marquee: return item.text ?? ""
        case .close: return "«"
        case .escape: return "esc"
        case .defaults: return "＋ 기본 구성"
        case .none: return "알 수 없는 type: \(item.type)"
        default: return nil
        }
    }
}

/// 구독 한도 위젯 미리보기 (예시 값)
struct UsagePreview: View {
    let style: String
    let providers: [String]?

    private struct Sample: Identifiable {
        let id: String, letter: String, name: String, primary: Double, secondary: Double, reset: String
    }

    private static let samples: [Sample] = [
        Sample(id: "claude", letter: "C", name: "Claude", primary: 42, secondary: 28, reset: "2:10"),
        Sample(id: "codex", letter: "X", name: "Codex", primary: 73, secondary: 51, reset: "1:05"),
        Sample(id: "gemini", letter: "G", name: "Gemini", primary: 92, secondary: 76, reset: "0:38"),
    ]

    var body: some View {
        let shown = Self.samples.filter { providers == nil || providers!.map { $0.lowercased() }.contains($0.id) }
        if style == "text" {
            Text(shown.map { "\($0.letter)\(Int($0.primary))" }.joined(separator: " "))
                .font(.system(size: 13).monospacedDigit())
                .foregroundStyle(.white)
                .padding(.horizontal, 8)
                .frame(height: 30)
        } else {
            let wide = style == "wide"
            HStack(spacing: 6) {
                ForEach(shown) { sample in
                    VStack(spacing: 2) {
                        Text(wide ? "\(sample.name) \(Int(sample.primary))% · \(sample.reset)" : "\(sample.letter) \(Int(sample.primary))")
                            .font(.system(size: wide ? 12 : 11, weight: .medium).monospacedDigit())
                            .foregroundStyle(sample.primary >= 70 ? color(sample.primary) : .white)
                            .lineLimit(1)
                        bar(sample.primary, height: 4)
                        bar(sample.secondary, height: 2)
                    }
                    .frame(width: wide ? 124 : 38)
                }
            }
            .frame(height: 30)
        }
    }

    private func bar(_ used: Double, height: CGFloat) -> some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.18))
                Capsule().fill(color(used)).frame(width: max(height, geo.size.width * used / 100))
            }
        }
        .frame(height: height)
    }

    private func color(_ used: Double) -> Color {
        used >= 90 ? Color(red: 1, green: 0.27, blue: 0.23) : (used >= 70 ? .orange : Color(red: 0.19, green: 0.82, blue: 0.35))
    }
}


/// 재생 중인 음악 미리보기 — 실제로 감지된 곡을 그대로 보여준다
struct NowPlayingPreview: View {
    let item: ItemConfig
    @StateObject private var status = NowPlayingStatus()

    var body: some View {
        let style = (item.style ?? "full").lowercased()
        let info = shown
        HStack(spacing: 6) {
            if style != "text" {
                icon(info)
                    .frame(width: 24, height: 24)
                    .clipShape(RoundedRectangle(cornerRadius: 4))
            }
            if style != "icon" {
                Text(info.map { $0.formatted(item.format) } ?? (item.text ?? "재생 중인 음악 없음"))
                    .font(.system(size: CGFloat(item.fontSize ?? 13), weight: .medium))
                    .foregroundStyle(Color(nsColor: NSColor.fromHex(item.color) ?? .white).opacity(info == nil ? 0.45 : (info!.isPlaying ? 1 : 0.55)))
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, 4)
        .frame(width: item.width.map { CGFloat($0) } ?? (style == "icon" ? 32 : 220), height: 30)
        .background(RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: NSColor.fromHex(item.bg) ?? NSColor(white: 0.16, alpha: 1))))
        .onAppear { status.start() }
        .onDisappear { status.stop() }
    }

    private var shown: NowPlayingInfo? {
        guard let info = status.info else { return nil }
        if let only = item.app, !only.isEmpty, info.source.lowercased() != only.lowercased() { return nil }
        return info
    }

    @ViewBuilder private func icon(_ info: NowPlayingInfo?) -> some View {
        if let image = info?.artwork {
            Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
        } else if let source = info?.source, let image = AppInfo.icon(for: source, size: 24) {
            Image(nsImage: image).resizable()
        } else {
            ZStack {
                Color(white: 0.3)
                Image(systemName: "music.note").font(.system(size: 12, weight: .semibold)).foregroundStyle(.white)
            }
        }
    }
}
