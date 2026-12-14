# TouchForge

인텔 맥북 프로의 **터치바를 시스템 전체에서 내 마음대로** 바꾸는 macOS 메뉴바 앱.
어떤 앱을 쓰든 내가 만든 터치바가 뜨고, 앞에 있는 앱에 따라 구성이 자동으로 바뀝니다.

> 📝 개발기: [인텔 맥북 터치바에 Claude · Codex 구독 한도 띄우기 — TouchForge 개발기](https://velog.io/@m32k/%EC%9D%B8%ED%85%94-%EB%A7%A5%EB%B6%81-%ED%84%B0%EC%B9%98%EB%B0%94%EC%97%90-Claude-Codex-%EA%B5%AC%EB%8F%85-%ED%95%9C%EB%8F%84-%EB%9D%84%EC%9A%B0%EA%B8%B0-TouchForge-%EA%B0%9C%EB%B0%9C%EA%B8%B0)

- **커스텀 버튼**: 앱 실행, 단축키 입력, 셸 명령, URL 열기, AppleScript, 볼륨/밝기/재생 키
- **정보 위젯**: 시계, 배터리, CPU, 메모리, 날씨(open-meteo), 주식(야후 파이낸스), 셸 명령 결과
- **이미지·애니메이션**: PNG/JPG, 움직이는 GIF, 흐르는 글자(전광판)
- **앱별 프리셋**: 번들 ID 마다 다른 터치바, 앱을 바꾸면 자동 전환
- **AI 구독 한도**: Claude · ChatGPT(Codex) · Gemini CLI 의 5시간/주간 한도 % 를 터치바, 메뉴바, 바탕화면 위젯에서 확인
- `config.json` 을 저장하는 순간 바로 반영 (재시작 필요 없음)

## 모드

| 모드 | 동작 |
|---|---|
| **왼쪽 빈 칸에 표시** (기본) `"mode": "full"` + `"hideControlStrip": false` | 오른쪽 **애플 컨트롤 스트립(밝기·볼륨 등)은 그대로** 두고, 그 **왼쪽 빈 칸에 구독 한도**를 넓게 띄워요 (`Claude 42% · 2:10` + 막대). 자기 터치바 버튼이 있는 앱(Safari, 음악, 사진, Xcode, Chrome·웨일 등 브라우저 — `passthrough`)에서는 애플 터치바가 그대로 나와요. « 를 누르면 그 앱의 원래 터치바가 보여요. |
| `"strip"` | 애플 터치바를 항상 유지하고, 오른쪽 컨트롤 스트립 안에 작은 위젯(`strip`)만 끼워 넣어요. TouchForge 아이콘을 누르면 커스텀 터치바가 열려요. |
| `"full"` + `"hideControlStrip": true` | 오른쪽 컨트롤 스트립까지 덮고 터치바 전체를 TouchForge 로 써요. |

> 왼쪽 영역은 앞에 있는 앱의 자리라서, macOS 는 "지금 비어 있는지"를 알려 주지 않아요.
> 그래서 자기 버튼이 있는 앱은 `passthrough` 목록으로 구분해요. 목록에 없는 앱인데 원래 버튼이 가려지면
> 메뉴바의 **번들 ID 복사** 로 ID 를 복사해 `passthrough` 에 넣으면 돼요.
>
> 이전 버전을 쓰던 중이라면 설정 파일이 그대로 남아 있어서 메뉴바의 **기본 설정으로 초기화…** 를 눌러야 새 기본값이 적용돼요.

> ⚠️ 시스템 전체 터치바는 Apple **비공개 API**(DFRFoundation)를 씁니다. MTMR, Pock 과 같은 방식이라
> 앱스토어 배포는 안 되고, macOS 업데이트로 막힐 수 있어요.

## 요구 사항

- 터치바가 있는 MacBook Pro (인텔 2016~2020) — 터치바가 없는 Mac 에서도 구독 한도(메뉴바·위젯)는 동작
- macOS 14 Sonoma 이상 (Tahoe 26 대상으로 작성)
- 빌드하려면 Xcode 와 XcodeGen (`brew install xcodegen`)

## 설치

### 방법 1: 내려받기 (가장 쉬움)

**[⬇️ TouchForge.zip 내려받기](https://github.com/M32k/TouchForge/releases/latest/download/TouchForge.zip)** (인텔 · 애플 실리콘 공용, macOS 14 이상)
— 지난 버전은 [Releases](https://github.com/M32k/TouchForge/releases) 에 있어요.

받은 zip 을 풀고, 개발자 서명이 없는 앱이라 처음 한 번은 격리 속성을 지워야 열려요.
(안 지우면 "손상되었기 때문에 열 수 없습니다" 가 뜹니다.)

```bash
xattr -cr ~/Downloads/TouchForge.app
mv ~/Downloads/TouchForge.app /Applications/
open /Applications/TouchForge.app
```

### 방법 2: 맥북에서 직접 빌드

```bash
brew install xcodegen
git clone https://github.com/M32k/TouchForge.git
cd TouchForge
bash scripts/build-app.sh
mv build/TouchForge.app /Applications/
open /Applications/TouchForge.app
```

바탕화면 위젯 목록에 TouchForge 가 안 보이면 `xcodegen generate` 후 `TouchForge.xcodeproj` 를 Xcode 로 열고,
두 타깃(TouchForge, TouchForgeWidget)의 Signing & Capabilities 에서 Team 을 내 Apple ID(Personal Team)로 고른 뒤 ▶︎ 실행하세요.

### 방법 3: 최신 개발 빌드

릴리스 전 최신 코드는 **Actions → Build → 최신 실행 → Artifacts → TouchForge** 에서 받을 수 있어요
(깃허브 로그인 필요, 90일 보관). 여는 방법은 방법 1 과 같습니다.

### 처음 실행 후 할 일

1. **손쉬운 사용 권한**: 단축키 버튼(예: ⌘T)을 누르면 권한을 물어봅니다.
   시스템 설정 → 개인정보 보호 및 보안 → 손쉬운 사용 에서 TouchForge 를 켜 주세요.
   (다시 빌드하면 서명이 바뀌어서 권한을 껐다 켜야 할 수 있어요.)
2. **터치바 설정**: 시스템 설정 → 키보드 → 터치바 설정 → "터치바에 표시"를 **앱 제어**로 두세요.
3. 응용 프로그램 폴더에서 처음 실행하면 **부팅(로그인) 시 자동 실행** 이 저절로 켜져요. macOS 의 launchd 에 등록돼서 뒤에서 계속 돌고, 오류로 꺼지면 바로 다시 실행돼요(메뉴의 「종료」로 끈 건 그대로 둬요). 다운로드 폴더 등에서 실행하면 응용 프로그램 폴더로 옮길지 물어봐요. 끄고 켜기는 설정 → 일반 → 시작, 또는 메뉴바 아이콘 오른쪽 클릭. "로그인 항목에서 허용 필요" 가 뜨면 시스템 설정 → 일반 → 로그인 항목에서 TouchForge 를 켜 주세요.
4. **구독 한도**: Claude Code 를 쓰면 처음에 "TouchForge 가 키체인의 Claude Code-credentials 를 사용하려고 합니다" 가 떠요. **항상 허용** 을 눌러 주세요.

## 구독 한도 (Claude · Codex · Gemini)

서비스마다 맞는 방법으로 연결해서 구독 한도 % 를 5분마다 읽어요. "자동" 으로 두면 아래 순서대로 시도해요.

| 서비스 | 연결 방법 | 보이는 한도 |
|---|---|---|
| **Claude** (Pro/Max) | ① CLI 계정 — Claude Code 로그인 정보 (키체인)<br>② 웹 로그인 — 앱 안에서 claude.ai 공식 로그인 | 5시간, 주간, 모델별 주간 |
| **ChatGPT · Codex** (Plus/Pro) | ① CLI 계정 — `~/.codex/auth.json`<br>② 웹 로그인 — chatgpt.com 공식 로그인<br>③ 로컬 기록 — `~/.codex/sessions` | 5시간, 주간 |
| **Gemini** (무료 · AI Plus/Pro/Ultra) | ① CLI 계정 — `~/.gemini/oauth_creds.json`<br>② 웹 로그인 — gemini.google.com 사용량 페이지 (브라우저의 Google 로그인 가져오기) | 5시간, 주간 (CLI 는 모델별 일일 한도) |

보는 곳:

- **터치바**: 애플 기본 터치바는 그대로, 컨트롤 스트립에 서비스별 미니 막대 (윗줄 `C 42`, 굵은 막대 5시간, 얇은 막대 주간, 70%↑ 주황, 90%↑ 빨강). 누르면 서비스별 5시간·주간 % 와 리셋까지 남은 시간이 터치바에 펼쳐져요.
- **메뉴바**: 아이콘 옆에 `C 42%  X 73%`, 왼쪽 클릭하면 서비스별 카드가 있는 팝오버.
- **바탕화면 위젯**: 바탕화면 우클릭 → 위젯 편집 → TouchForge (작게·중간·크게).
- **알림**: 80% · 95% 를 넘으면 알려줘요.

비밀번호는 TouchForge 가 받지 않아요. 웹 로그인은 공식 로그인 페이지를 그대로 띄우고, 로그인 쿠키는 macOS WebKit 저장소에만 남아요.
한도 값은 `~/Library/Application Support/TouchForge/usage.json` 에 저장돼요 (바탕화면 위젯이 읽는 파일).

### 웹 로그인이 안 될 때 (Claude)

claude.ai 는 이제 비밀번호 대신 Google 로그인이나 메일 링크를 써서, 앱 안 로그인 창에서 막힐 수 있어요. 순서대로 시도해 보세요.

1. **CLI 계정이 가장 쉬워요.** 터미널에서 `claude` 한 번 실행해 로그인해 두면, TouchForge 가 키체인의 로그인 정보를 읽어요. 처음에 뜨는 키체인 허용 창에서 **항상 허용** 을 누르세요. (「거부」를 눌렀으면 다음 새로고침 때 다시 떠요.)
2. **Google 로그인** 은 로그인 창에서 팝업으로 열려요.
3. **메일 로그인** 은 메일 속 버튼을 클릭하지 말고 **오른쪽 클릭 → 링크 복사** 한 뒤, 로그인 창 위쪽 칸에 붙여넣어 **열기** 를 누르세요. (다른 기기에서 열면 6자리 코드가 나오니, 그 코드를 넣어도 돼요.)
4. 그래도 안 되면 **「세션 키 직접 붙여넣기」**: Chrome 에서 claude.ai 로그인 → 개발자 도구(⌥⌘I) → Application → Cookies → `https://claude.ai` → `sessionKey` 값(`sk-ant-sid…`)을 복사해 붙여넣으세요. `Cookie:` 헤더 전체를 붙여넣어도 돼요.

ChatGPT·Codex 도 똑같이 CLI 계정(`codex login`) → 웹 로그인(Google 팝업) → 세션 키 붙여넣기 순서로 돼요.

**Gemini** 는 웨일 · 크롬 · Safari 에서 gemini.google.com 에 로그인해 둔 뒤, 설정 → 구독 한도 → Gemini → 웹 로그인 → **「브라우저에서 가져오기」** 를 누르세요. Google 계정 쿠키(.google.com)만 가져와 숨은 창에서 `gemini.google.com/usage` 를 열고 "현재 사용량"(5시간) · "주간 한도" 를 읽어요. Google 은 앱 안 창에서 로그인을 막는 일이 많아서 이 방법이 가장 확실해요.

> ⚠️ 세 서비스 모두 사용량 API 가 **비공개** 라 사이트가 바뀌면 깨질 수 있어요.
> Claude 는 2026년 2월 약관에서 구독 OAuth 토큰을 Claude.ai·Claude Code 전용으로 정했어요. TouchForge 는 사용량을 읽기만 하지만 공식 허용 방식은 아니에요.
> Gemini CLI 는 Google 이 2026-06-18 부터 개인·AI Pro·Ultra 계정 로그인을 끝내서 Workspace·Standard 계정만 한도가 나와요. 개인 계정은 웹 로그인을 쓰세요. 웹 사용량 페이지는 API 가 아니라 화면 글자를 읽는 방식이라, 페이지가 바뀌면 깨질 수 있어요.

## 사용법

메뉴바 아이콘을 **왼쪽 클릭** 하면 구독 한도 팝오버, **오른쪽 클릭** 하면 TouchForge 메뉴가 열려요.

### 설정 창 (⌘,)

메뉴의 **설정…** 을 누르면 `config.json` 을 직접 고치지 않고도 터치바를 바꿀 수 있어요.
바꾸는 즉시 저장되고 터치바에 반영돼요. (`config.json` 을 직접 고쳐도 설정 창이 바로 다시 읽어요)

| 탭 | 할 수 있는 것 |
|---|---|
| 일반 | 표시 방식(왼쪽 빈 칸 / 컨트롤 스트립에만 / 전체 덮기), 설정 파일 열기, 초기화 |
| 터치바 구성 | 표시 방식마다 구성을 따로 둘 수 있어요 — **왼쪽 빈 칸 · 전체 덮기 · 컨트롤 스트립 · 예외 앱일 때** (지금 쓰이는 구성에 「사용 중」 표시). 웨일 같은 예외 앱을 쓰는 동안에도 컨트롤 스트립 안의 음악 칸으로 곡을 넘길 수 있어요. **아이템 추가 → 앱 바로가기 → 개발 도구** 로 이 맥에 설치된 개발 도구(터미널 · iTerm · VS Code · Cursor · Xcode · IntelliJ · Claude · ChatGPT · Docker · Postman 등) 아이콘을 넣거나 한 번에 다 넣을 수 있어요. **음악 세트 넣기** 로 재생 중인 곡과 ⏮ ⏯ ⏭ 버튼을, **예시 모음 넣기** 로 시계 · 날씨 · 주식 · GIF · 흐르는 글자 · 버튼도 한 번에 넣어 볼 수 있어요. 아이템마다 **크기**(폭 · 글자 크기 · 아이콘 크기 슬라이더, 작게 · 보통 · 크게)를 바꿀 수 있어요. 왼쪽 기본 구성 · 컨트롤 스트립 · 앱별 프리셋에 아이템 추가 · 삭제 · 복제 · 순서 바꾸기(끌기), 터치바 모양 미리보기, 아이템별 글자 · 아이콘 · 색 · 폭과 누르기 / 길게 누르기 동작, **실제 터치바에서 보기** |
| 예외 앱 | 애플 터치바를 그대로 보여줄 앱을 실행 중인 앱 목록이나 응용 프로그램 폴더에서 골라 추가 · 빼기 |
| 구독 한도 | 서비스 켜고 끄기, 연결 방법, 웹 로그인, 새로고침 간격, 메뉴바 표시, 알림 |

버튼 동작은 앱 실행, 단축키(⌘⇧⌥⌃fn 조합), 미디어 · 밝기 키, URL · 파일 열기, 셸 명령, AppleScript, 터치바 접기, 구독 한도 펼치기 · 새로고침 중에서 고를 수 있어요.

| 메뉴 | 설명 |
|---|---|
| 터치바에 구독 한도 펼치기 | 터치바에 서비스별 한도 상세 표시 |
| 구독 한도 새로고침 / 구독 한도 설정… | 설정 창의 구독 한도 탭 |
| 설정… (⌘,) | 설정 창 (터치바 구성 · 예외 앱 · 표시 방식) |

| 메뉴 | 설명 |
|---|---|
| 터치바 보이기 / 접기 | 접으면 원래 시스템 터치바, 컨트롤 스트립의 TouchForge 아이콘으로 다시 열기 |
| 설정 다시 불러오기 (⌘R) | 강제로 다시 읽기 (보통은 저장만 해도 자동 반영) |
| 설정 파일 열기 | `~/Library/Application Support/TouchForge/config.json` |
| 번들 ID 복사 | 방금 쓰던 앱의 번들 ID 를 복사 → 앱별 프리셋 만들 때 사용 |
| 기본 설정으로 초기화 | 지금 설정은 `config.backup.json` 으로 보관 |

설정에 오류가 있으면 터치바에 **빨간 글씨로 어디가 틀렸는지** 표시됩니다.

## 설정 파일

```json
{
  "mode": "full",
  "hideControlStrip": false,
  "default": [ { "type": "usage", "style": "wide" }, { "type": "flexibleSpace" }, { "type": "close" } ],
  "fullBar": [ { "type": "usage", "style": "wide" }, { "type": "flexibleSpace" }, { "type": "clock" }, { "type": "close" } ],
  "passthrough": [ "com.apple.Safari", "com.apple.Music", "com.google.Chrome", ... ],
  "strip": [ { "type": "usage" }, { "type": "battery", "width": 58 }, { "type": "clock", "format": "HH:mm", "width": 50 } ],
  "apps": {
    "com.microsoft.VSCode": [ 아이템, ... ],
    "com.apple.Terminal":  [ { "type": "defaults" }, 아이템 ]
  }
}
```

- `mode`: `"full"`(왼쪽 영역에 TouchForge 바) 또는 `"strip"`(애플 터치바 유지, 컨트롤 스트립에만 추가)
- `hideControlStrip`: `false` 면 오른쪽 애플 컨트롤 스트립을 그대로 두고 왼쪽만 씀(기본), `true` 면 터치바 전체를 씀 (볼륨 버튼 등을 직접 넣어야 함)
- `default`: **왼쪽 빈 칸** 구성. 프리셋이 없는 앱에서 왼쪽에 띄울 아이템 (기본: 구독 한도)
- `fullBar`: **전체 덮기** 구성. `hideControlStrip: true` 일 때(그리고 strip 모드에서 아이콘을 눌러 열었을 때) 쓰여요. 없거나 비어 있으면 `default` 를 그대로 써요
- `passthrough`: 애플 터치바를 그대로 보여줄 앱의 번들 ID 목록 (자기 터치바 버튼이 있는 앱)
- `passthroughStrip`: 예외 앱이 앞에 있는 동안 오른쪽 애플 컨트롤 스트립 안에 넣을 작은 아이템. 없으면 재생 중인 곡 이름 한 칸(누르면 재생/일시정지, 길게 누르면 다음 곡), `[]` 이면 넣지 않음
- `strip`: strip 모드에서 컨트롤 스트립에 붙일 작은 아이템
- `apps`: 번들 ID 별 구성. 안에 `{ "type": "defaults" }` 를 넣으면 그 자리에 지금 표시 방식의 구성(`default` 또는 `fullBar`)이 들어감
- 이미지 경로는 `~/...`, 절대경로, 또는 설정 폴더 기준 상대경로 (`sample.gif`)

버튼·GIF·앱별 프리셋까지 넣은 예시는 [`examples/config.json`](examples/config.json) 을 보세요.

### 공통 옵션

| 키 | 설명 | 예 |
|---|---|---|
| `title` | 글자 (위젯에서는 앞에 붙는 접두어) | `"새 탭"` |
| `symbol` | SF Symbol 이름 | `"safari"` |
| `image` | 버튼 아이콘 이미지 경로 | `"~/icons/a.png"` |
| `width` | 폭(pt). 터치바 전체 폭은 약 1000pt | `120` |
| `iconSize` | 아이콘 크기(pt, 8~30). 앱 아이콘 기본 24 | `28` |
| `bg` | 배경색 | `"#20C997"` |
| `color` | 글자/아이콘 색 | `"#FFD60A"` |
| `fontSize` | 글자 크기 (기본 15) | `13` |
| `bordered` | 버튼 테두리(키 모양) 표시 | `false` |
| `action` | 탭했을 때 동작 | 아래 참고 |
| `longAction` | 길게 눌렀을 때 동작 (버튼만) | |
| `interval` | 위젯 갱신 주기(초) | `60` |

### 아이템 종류 (`type`)

| type | 설명 | 전용 옵션 |
|---|---|---|
| `app` | 앱 바로가기. 그 앱 아이콘을 보여주고 누르면 실행 (`action` 을 주면 그걸 따름) | `app` (번들 ID 또는 .app 경로), `title`(이름도 표시), `iconSize` |
| `button` | 버튼 | |
| `label` | 테두리 없는 글자 | |
| `escape` | esc 키 버튼 | |
| `close` | 우리 터치바를 접고 시스템 터치바 보이기 | |
| `clock` | 시계 | `format` (기본 `"HH:mm"`, 예 `"M/d(E) HH:mm"`) |
| `battery` | 배터리 % (20% 이하 빨강) | |
| `cpu` | CPU 사용률. 숫자가 바뀌어도 칸 폭이 그대로인 고정 폭(`CPU 100%` 기준) | `title`(앞 글자, 기본 `CPU`), `interval`(초, 기본 2) |
| `memory` | 메모리 사용량 | |
| `weather` | 현재 날씨·기온 | `latitude`, `longitude` |
| `stock` | 주가·등락률 (상승 빨강/하락 파랑) | `ticker` (`"005930.KS"`, `"AAPL"`), `name` |
| `shell` | 셸 명령 결과 첫 줄 | `command` |
| `nowPlaying` (`music`) | 재생 중인 곡: 앨범 아트(없으면 재생하는 앱 아이콘) + `곡 · 가수`, 길면 흘러가고 일시정지면 흐리게 ⏸. 누르면 재생/일시정지, 길게 누르면 다음 곡 (`action` · `longAction` 으로 바꾸기 가능) | `style` (`"full"` 기본 / `"text"` 글자만 / `"icon"` 아트만), `format` (`"{title} · {artist}"` 기본, `{album}` `{app}` 도 가능), `text` (곡이 없을 때 글자), `app` (이 앱의 음악만, 예 `"com.spotify.client"`), `speed` (0 이면 안 흐름) |
| `usage` | 구독 한도. 기본은 서비스별 미니 막대(윗줄 `C 42` = 5시간 %, 굵은 막대 = 5시간, 얇은 막대 = 주간), 70%↑ 주황·90%↑ 빨강, 누르면 터치바에 상세 | `providers` (예: `["claude", "codex"]`), `style` (`"bars"` 기본 / `"wide"` 는 왼쪽 영역용으로 넓게 `Claude 42% · 2:10` / `"text"` 는 `C42 X73 G12` 글자만) |
| `image` / `gif` | 이미지·움직이는 GIF | `image` |
| `marquee` | 흐르는 글자 | `text`, `speed` (초당 pt, 기본 40) |
| `space` | 빈칸 | `width` |
| `flexibleSpace` | 남는 공간 채우기 | |
| `smallSpace` / `largeSpace` | 시스템 기본 간격 | |
| `defaults` | (앱 프리셋 안에서) 기본 아이템 펼치기 | |

### 동작 종류 (`action.type`)

| type | 예 |
|---|---|
| `launch` | `{ "type": "launch", "app": "com.apple.Terminal" }` (번들 ID 또는 `.app` 경로) |
| `key` | `{ "type": "key", "key": "t", "modifiers": ["cmd", "shift"] }` |
| `media` | `{ "type": "media", "key": "volumeUp" }` |
| `shell` | `{ "type": "shell", "command": "open ~/Downloads" }` |
| `url` | `{ "type": "url", "url": "https://velog.io" }` — `mailto:…`, `x-apple.systempreferences:…` 처럼 `://` 없는 주소와 `~/Desktop` 같은 파일 · 폴더 경로도 돼요 |
| `applescript` | `{ "type": "applescript", "source": "tell application \"Music\" to playpause" }` |
| `minimize` | 우리 터치바 접기 |
| `usage` | 터치바에 구독 한도 상세 펼치기 |
| `usageRefresh` | 구독 한도 지금 새로고침 |

- `key` 이름: `a`~`z`, `0`~`9`, `esc`, `return`, `tab`, `space`, `delete`, `left`/`right`/`up`/`down`, `f1`~`f12`, `[`, `]`, `` ` `` 등. 목록에 없으면 `"keyCode": 53` 처럼 가상 키코드 직접 지정
- `modifiers`: `cmd`, `shift`, `option`, `control`, `fn`
- `media` 키: `volumeUp`, `volumeDown`, `mute`, `brightnessUp`, `brightnessDown`, `playPause`, `next`, `previous`, `illuminationUp`, `illuminationDown`

## 문제 해결

- **URL · 파일 열기 버튼이 `mailto:` 나 시스템 설정 주소를 못 엶**: v0.6.3 까지는 `://` 가 없는 주소를 파일 경로로 착각했어요. v0.6.4 에서 고쳤어요
- **CPU 칸이 "CPU —" · "CPU" 로만 뜨거나 숨었다 나타남**: v0.6.2 까지는 숫자 길이에 따라 칸 폭이 바뀌어, 자리가 빠듯하면 칸이 숨거나 숫자가 잘렸고, 터치바를 다시 그릴 때마다 2초 동안 "—" 가 떴어요. v0.6.3 부터 CPU · 메모리 · 배터리 칸은 폭을 고정하고, CPU 값은 이어 써서 다시 그려도 바로 숫자가 나와요
- **터치바 열기를 눌러야 커스텀이 보임 / 컨트롤 스트립에 시계만 보임**: 예전 버전의 기본값인 "컨트롤 스트립에만" 모드예요. v0.5.1 부터는 처음 실행할 때 한 번 "왼쪽 빈 칸" 모드로 저절로 바꿔요(예전 설정은 `config.backup.json`). 직접 바꾸려면 설정 → 일반 → 표시 방식
- **터치바가 안 바뀜**: 메뉴바 아이콘 → 터치바 보이기. 그래도 안 되면 앱 종료 후 다시 실행
- **터치바가 까맣게 됨 (Tahoe)**: macOS 26 자체 버그로 보고된 증상이 있어요. 재시동하면 대부분 돌아옵니다
- **단축키 버튼이 안 먹힘**: 손쉬운 사용 권한 확인 (다시 빌드했다면 목록에서 지웠다가 다시 추가)
- **음악 위젯이 비어 있음**: 음악 앱 · Spotify 는 처음 한 번 "TouchForge 가 음악을 제어하려고 합니다" 를 허용해야 해요(시스템 설정 → 개인정보 보호 및 보안 → 자동화). 유튜브 · 유튜브 뮤직 같은 웹사이트 음악은 macOS 의 "지금 재생 중" 정보로 잡아요. macOS 15.4 부터 애플이 이 정보를 다른 앱에 막아 두었지만, 시스템의 `osascript` 로 읽어서 Sequoia · Tahoe 에서도 잡혀요(앨범 그림은 안 오고 브라우저 아이콘이 나와요). 설정 창에서 음악 아이템을 고르면 **지금 감지된 음악** 칸에서 바로 확인할 수 있어요
- 로그 보기: `log stream --predicate 'eventMessage CONTAINS "[TouchForge]"'`

## 구조

```
project.yml                  XcodeGen 설정 (앱 + 위젯 확장)
Sources/TouchForge/          터치바 앱 — 메뉴바, 프리셋, 비공개 API, 버튼·위젯
Sources/TouchForge/Settings/ 설정 창 — 터치바 구성 편집, 미리보기, 예외 앱, 자체 검사
Sources/Usage/               구독 한도 — Claude·Codex·Gemini 연결, 웹 로그인, 팝오버·설정 화면
Sources/Shared/              앱·위젯 공용 모델과 저장소
Sources/Widget/              바탕화면 위젯 (WidgetKit)
Support/Info.plist           앱 Info.plist
scripts/build-app.sh         빌드 스크립트
```

### 자체 검사

빌드할 때마다 GitHub Actions 의 인텔 맥(`macos-15-intel`, 터치바 맥북과 같은 x86_64)에서 아래를 돌려요.

- `TouchForge --selftest` — 설정 창에서 바꾼 값을 `config.json` 에 저장했다 다시 읽어도 모든 항목(버튼 동작, 보조 키, 색, 예외 앱 순서, 앱 프리셋 등)이 그대로인지, 추가 · 삭제 · 순서 바꾸기 · 표시 방식 전환이 맞게 저장되는지 검사. 아이템 추가 메뉴의 **모든 종류를 실제 터치바 아이템으로 만들어 보고**, 버튼 동작은 **실제로 실행**(계산기 열기, 셸 명령, AppleScript, 주소 해석, 터치바 접기 · 구독 한도)해요. 단축키 · 미디어 키는 손쉬운 사용 권한이 필요해 목록의 모든 키가 키코드로 바뀌는지까지 봐요. 하나라도 틀리면 빌드 실패(지금 179개).
- `TouchForge --snapshot <폴더>` — 설정 창을 실제로 그려 PNG 로 저장.
- `TouchForge --render-bar <폴더>` — 터치바 아이템(구독 한도, 시계, 배터리, CPU, 메모리, 날씨, 주식, 셸 명령, 버튼, GIF, 흐르는 글자)을 실제 위젯 코드로 만들어 터치바 크기로 그려 저장. 구독 한도만 예시 값이에요.

최신 캡처는 [`ci-snapshots` 브랜치](../../tree/ci-snapshots)에 올라가요.
