<h1 align="center">
  <img src="docs/screenshots/hero-ko.jpg" alt="TunePresence — 지금 듣는 음악을 Discord에." width="100%">
</h1>

<p align="center">
  <a href="https://github.com/yakisoba0728/TunePresence/releases/latest"><strong>Mac용&nbsp;다운로드</strong></a>
  &nbsp; · &nbsp; <a href="README.md">English</a>
  &nbsp; · &nbsp; <a href="docs/screenshots/README.md">스크린샷</a>
  &nbsp; · &nbsp; <a href="docs/guide.md">가이드</a>
</p>

**TunePresence**로 Mac 메뉴 막대에서 음악을 제어하고 지금 듣는 곡을 Discord 프로필에 표시하세요. 혼자 듣고 싶은 순간에는 음악을 멈추지 않고 공유만 끌 수 있습니다.

## 설치

**macOS 15 이상**이 설치된 **Apple Silicon Mac**에서 사용할 수 있습니다. 곡을 공유할 때는 Discord 데스크톱 앱을 실행해 주세요.

```sh
brew tap yakisoba0728/tap
brew trust --cask \
  yakisoba0728/tap/tunepresence
brew install --cask tunepresence
```

이미 설치했다면 `brew upgrade --cask tunepresence`로 업데이트하세요. 직접 설치하려면 [최신 릴리스](https://github.com/yakisoba0728/TunePresence/releases/latest)에서 앱 ZIP 파일을 받아 압축을 풀고 응용 프로그램 폴더로 옮기세요.

> 배포본은 임시 서명되어 있으며 Apple 공증을 받지 않았습니다. 처음 실행할 때 시스템 설정 → 개인정보 보호 및 보안에서 앱 실행을 허용해야 할 수 있습니다. 업데이트 후 자동화 권한을 다시 요청할 수도 있습니다.

## 메뉴 막대에서 듣기

![왼쪽부터 Spotify 다크 모드, 공유를 끈 Apple Music, 재생 위치가 표시되는 YouTube Music](docs/screenshots/players-ko.jpg)

**음악 앱을 선택하세요.** 처음 실행할 때 사용하는 앱을 고릅니다. 음악을 틀고 메뉴 막대에서 레코드 아이콘을 클릭하면 현재 곡을 다시 확인합니다. 커버에 맞춰 플레이어의 배경과 물결 색도 달라집니다.

**Apple Music 커버를 더 빨리 보세요.** 곡이 바뀌면 음악 앱에서 제공하는 커버를 미리 준비합니다. 음악 앱에 커버가 없는 곡도 미리 받으려면 **설정 → 앨범 아트 → Apple Music 앨범 아트 미리 불러오기**를 켜세요. 카탈로그에서 이미 찾은 커버만 Apple에서 내려받으며, 기본값은 꺼짐입니다.

**원하는 구간으로 이동하세요.** 이미 들은 구간에는 다섯 가닥의 가느다란 물결이 흐릅니다. 재생 위치를 드래그하거나 일시 정지하면 선이 곧게 펴집니다. 저전력 모드나 동작 줄이기를 켜면 물결이 움직이지 않습니다. [물결 미리보기](docs/screenshots/wave.png)

**공유 범위를 정하세요.** **설정 → 프레즌스**에서 Discord에 표시할 문구와 링크를 미리 볼 수 있습니다. 플레이어에서 **Discord에 공유**를 끄면 프로필에서 곡이 사라집니다. 앱을 다시 열어도 선택한 설정이 유지됩니다.

| 음악 앱 | 지원 기능 |
| --- | --- |
| Apple Music | 재생, 일시 정지, 곡 넘기기, 구간 이동, AirPlay 기기 선택 |
| Spotify 데스크톱 | 재생 제어, 지원되는 곡의 링크 복사 |
| Tidal 데스크톱과 기타 음악 앱 | macOS ‘지금 재생 중’에서 지원하는 제어 기능 |
| YouTube Music, Spotify Web, Tidal Web | [확장 프로그램](#웹에서-듣기)으로 재생 위치 확인, 사이트 열기 |

플레이어에서 <kbd>Space</kbd>로 재생하거나 멈추고, <kbd>⌘ ←</kbd>와 <kbd>⌘ →</kbd>로 곡을 바꿉니다. <kbd>⌘ ,</kbd>로 설정을 열고 **•••** 메뉴에서 곡 제목과 아티스트 또는 링크를 복사할 수 있습니다.

## 웹에서 듣기

1. [브라우저 확장 프로그램](https://github.com/yakisoba0728/TunePresence/releases/latest/download/TunePresence-Connector.tar.gz)을 내려받아 압축을 풉니다.
2. TunePresence의 **설정 → 소스**에서 브라우저 확장 프로그램과 사용할 음악 서비스를 켭니다.
3. Chrome, Edge, Brave 또는 Arc의 확장 프로그램 페이지에서 개발자 모드를 켭니다. **압축해제된 확장 프로그램을 로드합니다**를 선택해 `manifest.json`이 들어 있는 `extension` 폴더를 지정합니다.
4. 음악 탭을 새로고침하세요. 웹에서 듣는 곡은 해당 사이트에서 제어합니다. Homebrew로 앱을 업데이트해도 확장 프로그램은 따로 교체하고 다시 로드해야 합니다.

## 개인정보와 네트워크

공유를 끄면 Discord 상태 전송과 카탈로그 검색, 원격 커버 요청이 중단됩니다. 로컬 커버 업로드와 움직이는 앨범 아트는 처음에 꺼져 있습니다. 브라우저 연결과 GitHub 업데이트 확인은 각각 끌 수 있습니다. [기능별 데이터 처리](docs/guide.md#privacy--network)에서 자세히 확인하세요.

SwiftUI와 AppKit으로 만들었으며 [한국어를 포함한 21개 언어](docs/guide.md#languages)를 지원합니다.

[소스에서 빌드하기](CONTRIBUTING.md) · [리소스 사용량](docs/guide.md#resource-usage) · [문제 신고](https://github.com/yakisoba0728/TunePresence/issues/new/choose) · [MIT 라이선스](LICENSE)
