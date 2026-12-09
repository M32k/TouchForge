import AppKit

// 자체 검사 (CI 에서 사용)
//   TouchForge --selftest          설정 저장·불러오기와 설정 화면 동작 검사
//   TouchForge --snapshot <폴더>   설정 창을 실제로 그려 PNG 로 저장
//   TouchForge --render-bar <폴더> 터치바 아이템을 실제 위젯 코드로 그려 PNG 로 저장
let arguments = CommandLine.arguments
if arguments.contains("--selftest") {
    exit(MainActor.assumeIsolated { SelfTest.run() })
}
if let index = arguments.firstIndex(of: "--snapshot"), index + 1 < arguments.count {
    exit(MainActor.assumeIsolated { SelfTest.snapshot(to: arguments[index + 1]) })
}
if let index = arguments.firstIndex(of: "--render-bar"), index + 1 < arguments.count {
    exit(MainActor.assumeIsolated { SelfTest.renderBars(to: arguments[index + 1]) })
}

// 이미 떠 있으면 하나만 남긴다 (launchd 가 띄운 쪽이 남는다)
if !LoginItem.ensureSingleInstance() {
    exit(0)
}

// 메뉴바 전용 앱 (Dock 아이콘 없음). Info.plist 의 LSUIElement 와 같은 효과.
let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
