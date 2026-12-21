import Foundation

/// Tiny two-language (English / Korean) localization helper.
struct L10n {
    let language: AppLanguage

    var resolved: AppLanguage {
        switch language {
        case .english, .korean:
            return language
        case .system:
            let preferred = Locale.preferredLanguages.first ?? "en"
            return preferred.lowercased().hasPrefix("ko") ? .korean : .english
        }
    }

    /// Returns the localized string for `key`.
    func t(_ key: String) -> String {
        guard let entry = Self.table[key] else { return key }
        switch resolved {
        case .korean:
            return entry.ko
        default:
            return entry.en
        }
    }

    private struct Entry {
        let en: String
        let ko: String
    }

    private static let table: [String: Entry] = [
        // App / header
        "app.tagline": .init(en: "Apple Music on your Discord profile", ko: "Apple Music를 Discord 프로필에"),
        "header.connected": .init(en: "Connected", ko: "연결됨"),
        "header.connecting": .init(en: "Connecting…", ko: "연결 중…"),
        "header.waiting": .init(en: "Waiting for Discord", ko: "Discord 대기 중"),
        "header.failed": .init(en: "Connection issue", ko: "연결 문제"),
        "header.off": .init(en: "Off", ko: "꺼짐"),
        "popover.settings": .init(en: "Settings", ko: "설정"),

        // Popover
        "popover.notPlaying": .init(en: "Not playing", ko: "재생 중인 곡 없음"),
        "popover.notPlayingHint": .init(en: "Play something in Apple Music and it will appear on your Discord profile.", ko: "Apple Music에서 곡을 재생하면 Discord 프로필에 자동으로 표시됩니다."),
        "popover.openMusic": .init(en: "Open Apple Music", ko: "Apple Music 열기"),
        "popover.listen": .init(en: "Listen on Apple Music", ko: "Apple Music에서 듣기"),
        "popover.showing": .init(en: "Showing on Discord", ko: "Discord에 표시 중"),
        "popover.pausedHidden": .init(en: "Paused — hidden from Discord", ko: "일시정지됨 — Discord에서 숨김"),
        "popover.pausedShown": .init(en: "Paused — still showing", ko: "일시정지됨 — 계속 표시"),
        "popover.discordNotRunning": .init(en: "Start Discord to share your music", ko: "Discord를 실행하면 음악이 공유됩니다"),
        "popover.musicNotRunning": .init(en: "Apple Music is not open", ko: "Apple Music이 실행되어 있지 않습니다"),
        "popover.connecting": .init(en: "Connecting to Discord…", ko: "Discord에 연결 중…"),
        "popover.synced": .init(en: "Synced", ko: "동기화됨"),
        "popover.play": .init(en: "Play", ko: "재생"),
        "popover.pause": .init(en: "Pause", ko: "일시정지"),
        "popover.next": .init(en: "Next track", ko: "다음 곡"),
        "popover.previous": .init(en: "Previous track", ko: "이전 곡"),
        "popover.quit": .init(en: "Quit TunePresence", ko: "TunePresence 종료"),

        // Settings
        "settings.title": .init(en: "Settings", ko: "설정"),
        "settings.section.presence": .init(en: "Discord Presence", ko: "Discord 프레즌스"),
        "settings.activityKind": .init(en: "Show as", ko: "표시 방식"),
        "settings.kind.listening": .init(en: "Listening", ko: "듣는 중"),
        "settings.kind.playing": .init(en: "Playing", ko: "재생 중"),
        "settings.statusDisplay": .init(en: "Status name", ko: "상태 이름"),
        "settings.status.name": .init(en: "App name", ko: "앱 이름"),
        "settings.status.details": .init(en: "Track title", ko: "곡 제목"),
        "settings.status.state": .init(en: "Second line", ko: "아티스트/앨범"),
        "settings.secondLine": .init(en: "Second line", ko: "두 번째 줄"),
        "settings.second.artist": .init(en: "Artist", ko: "아티스트"),
        "settings.second.artistAndAlbum": .init(en: "Artist • Album", ko: "아티스트 • 앨범"),
        "settings.second.album": .init(en: "Album", ko: "앨범"),
        "settings.showProgress": .init(en: "Show playback progress", ko: "재생 진행률 표시"),
        "settings.showWhenPaused": .init(en: "Keep showing while paused", ko: "일시정지 중에도 표시"),
        "settings.buttons": .init(en: "Link buttons", ko: "링크 버튼"),
        "settings.buttons.none": .init(en: "None", ko: "없음"),
        "settings.buttons.appleMusic": .init(en: "Apple Music", ko: "Apple Music"),
        "settings.buttons.spotify": .init(en: "Spotify", ko: "Spotify"),
        "settings.buttons.both": .init(en: "Both", ko: "둘 다"),
        "settings.section.artwork": .init(en: "Artwork", ko: "앨범 아트"),
        "settings.catalogArtwork": .init(en: "Match artwork from Apple Music catalog", ko: "Apple Music 카탈로그에서 앨범 아트 매칭"),
        "settings.catalogArtwork.footnote": .init(en: "Uses the public iTunes Search API to find the official cover and track link.", ko: "공개 iTunes Search API로 공식 커버와 곡 링크를 찾습니다."),
        "settings.localArtwork": .init(en: "Upload local artwork when there is no match", ko: "매칭 실패 시 로컬 앨범 아트 업로드"),
        "settings.localArtwork.footnote": .init(en: "Sends the cover image from Music to litterbox.catbox.moe (expires after 1 hour). Useful for local files.", ko: "Music의 커버 이미지를 litterbox.catbox.moe에 업로드합니다(1시간 후 만료). 로컬 파일에 유용합니다."),
        "settings.section.general": .init(en: "General", ko: "일반"),
        "settings.launchAtLogin": .init(en: "Launch at login", ko: "로그인 시 자동 실행"),
        "settings.refresh": .init(en: "Check for changes", ko: "변경 확인 주기"),
        "settings.language": .init(en: "Language", ko: "언어"),
        "settings.language.system": .init(en: "System", ko: "시스템"),
        "settings.section.advanced": .init(en: "Advanced", ko: "고급"),
        "settings.clientID": .init(en: "Discord Application ID", ko: "Discord 애플리케이션 ID"),
        "settings.clientID.footnote": .init(en: "Used for Rich Presence. Defaults to a public Apple Music RPC app ID; you can use your own from the Discord Developer Portal.", ko: "Rich Presence에 사용됩니다. 기본값은 공개 Apple Music RPC 앱 ID이며, Discord Developer Portal에서 만든 본인 ID로 바꿀 수 있습니다."),
        "settings.reset": .init(en: "Reset", ko: "초기화"),
        "settings.reconnect": .init(en: "Reconnect", ko: "다시 연결"),
        "settings.clearCache": .init(en: "Clear caches", ko: "캐시 지우기"),
        "settings.cacheCleared": .init(en: "Caches cleared", ko: "캐시를 지웠습니다"),
        "settings.about": .init(en: "About", ko: "정보"),
        "settings.disclaimer": .init(en: "Not affiliated with Apple or Discord.", ko: "Apple 및 Discord와 무관한 비공식 앱입니다."),
        "settings.quit": .init(en: "Quit TunePresence", ko: "TunePresence 종료"),

        // Welcome
        "welcome.title": .init(en: "Welcome to TunePresence", ko: "TunePresence에 오신 것을 환영합니다"),
        "welcome.subtitle": .init(en: "Share what you're listening to in Apple Music on your Discord profile — automatically.", ko: "Apple Music에서 듣고 있는 곡을 Discord 프로필에 자동으로 공유하세요."),
        "welcome.feature1.title": .init(en: "Lives in your menu bar", ko: "메뉴 바에서 조용히 동작"),
        "welcome.feature1.body": .init(en: "No Dock icon, no clutter. Starts with your Mac if you want.", ko: "Dock 아이콘 없이 깔끔하게. 원하면 로그인 시 자동으로 시작합니다."),
        "welcome.feature2.title": .init(en: "Real album artwork", ko: "정확한 앨범 아트"),
        "welcome.feature2.body": .init(en: "Shows the cover, title, artist and live progress.", ko: "커버, 제목, 아티스트와 실시간 진행률을 표시합니다."),
        "welcome.feature3.title": .init(en: "Private by design", ko: "개인정보 보호 중심 설계"),
        "welcome.feature3.body": .init(en: "Only the track that's playing is sent to your local Discord client.", ko: "재생 중인 곡 정보만 로컬 Discord 클라이언트로 전송됩니다."),
        "welcome.permission.title": .init(en: "Allow access to Apple Music", ko: "Apple Music 접근 허용"),
        "welcome.permission.body": .init(en: "macOS will ask for Automation access. TunePresence needs it to read the current track and control playback.", ko: "macOS가 자동화 접근 권한을 요청합니다. 현재 곡을 읽고 재생을 제어하려면 필요합니다."),
        "welcome.permission.button": .init(en: "Grant access", ko: "권한 허용"),
        "welcome.permission.granted": .init(en: "Access granted", ko: "권한 허용됨"),
        "welcome.permission.grantedBody": .init(en: "TunePresence can now read what's playing in Apple Music.", ko: "이제 TunePresence가 Apple Music에서 재생 중인 곡을 읽을 수 있습니다."),
        "welcome.permission.denied": .init(en: "Access denied", ko: "권한이 거부됨"),
        "welcome.permission.deniedBody": .init(en: "You can enable it later in System Settings → Privacy & Security → Automation → TunePresence.", ko: "시스템 설정 → 개인정보 보호 및 보안 → 자동화 → TunePresence에서 나중에 켤 수 있습니다."),
        "welcome.note": .init(en: "The Discord desktop app must be running to show your status.", ko: "상태를 표시하려면 Discord 데스크톱 앱이 실행 중이어야 합니다."),
        "welcome.start": .init(en: "Get started", ko: "시작하기"),
        "welcome.skip": .init(en: "Continue without access", ko: "권한 없이 계속"),
    ]
}
