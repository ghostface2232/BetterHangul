<p align="center">
  <img width="256" alt="BetterHangul 아이콘" src="https://github.com/user-attachments/assets/55f6d84e-5bbf-478b-8106-9c8359256ef7">
</p>

<h1 align="center">BetterHangul</h1>

<p align="center">
  <strong>macOS 기본 입력 흐름에 맞춘 빠른 한글 입력기</strong><br>
  한글은 BetterHangul이 조합하고, 영어는 ABC 자판 그대로. 전환은 빠르게, 조합은 가볍게.
</p>

<p align="center">
  <a href="https://github.com/ghostface2232/BetterHangul/releases/latest"><img alt="Latest release" src="https://img.shields.io/github/v/release/ghostface2232/BetterHangul?label=release"></a>
  <img alt="macOS" src="https://img.shields.io/badge/macOS-14.0%2B-111111">
  <img alt="Apple silicon" src="https://img.shields.io/badge/Apple%20silicon-arm64-111111">
  <img alt="Swift" src="https://img.shields.io/badge/Swift-6.2-F05138">
  <img alt="License" src="https://img.shields.io/badge/license-MIT-blue">
</p>

<p align="center">
  <a href="#설치">설치</a> ·
  <a href="#한영-전환">한/영 전환</a> ·
  <a href="#한자와-특수문자">한자와 특수문자</a> ·
  <a href="#문제-해결">문제 해결</a> ·
  <a href="#개발">개발</a>
</p>

BetterHangul은 Swift와 InputMethodKit으로 만든 macOS용 한글 입력기입니다. 하나의 입력기로 한글과 영문 두 모드를 함께 관리하며, 한글 조합은 표준 두벌식을 직접 구현한 작은 엔진(`DubeolsikEngine`)이 맡습니다.

PriType을 포크해 만들었으며, 2.10.x까지는 PriType이라는 이름으로 배포했습니다.

## 특징

- **빠르고 안정적인 한/영 전환**<br>
  전환키는 실제 `ABC` 입력 소스를 선택하지 않고 BetterHangul 안에서 모드만 바꿉니다. 전환 직후 첫 글자가 씹히거나 한/영 상태가 어긋나는 일을 줄여 줍니다.

- **영문은 ABC 자판 그대로**<br>
  영어 모드에서는 BetterHangul이 문자를 직접 입력하지 않습니다. macOS `ABC`/`US` 키보드 레이아웃을 요청한 뒤 사용 중인 앱의 기본 입력 흐름으로 키를 그대로 넘깁니다.

- **가벼운 한글 조합**<br>
  두벌식 표준 자판을 지원하며, 키 하나를 글자로 바꾸는 데 수 마이크로초밖에 걸리지 않습니다([측정 결과](BENCHMARK.md)).

- **한자와 특수문자**<br>
  한자키로 커서 앞 단어의 한자 후보를 고르고, 자음 뒤에서는 `♥`, `★` 같은 특수문자를 입력할 수 있습니다.

- **원하는 전환키**<br>
  우측 Command를 비롯해 원하는 키를 전환키로 지정하거나, macOS의 Caps Lock 전환을 그대로 쓸 수 있습니다.

- **원격 데스크톱·가상 머신과 함께**<br>
  원격 데스크톱이나 가상 머신을 제외 앱으로 지정하면, 그 앱에서는 전환키와 한자키를 앱에 그대로 넘깁니다. Windows에서 이 Mac에 원격 접속했을 때는 Chrome 원격 데스크톱에서는 한/영 키로, Parsec에서는 Ctrl만 눌렀다 떼서(Ctrl↔Cmd 치환 시) 한/영을 바꿀 수 있습니다.

- **설정 창에서 바로 업데이트**<br>
  새 버전을 내려받아 서명을 확인한 뒤 바로 설치할 수 있습니다.

## 설치

macOS 14.0 Sonoma 이상이 설치된 Apple silicon Mac이 필요합니다.

1. [최신 릴리즈](https://github.com/ghostface2232/BetterHangul/releases/latest)에서 `BetterHangul.pkg`를 다운로드합니다.
2. PKG를 실행해 설치합니다. macOS가 "Apple이 확인할 수 없음"이라며 막으면, `시스템 설정 > 개인정보 보호 및 보안` 아래쪽의 **그래도 열기**를 누른 뒤 다시 실행합니다.
3. `시스템 설정 > 키보드 > 텍스트 입력 > 입력 소스`에서 BetterHangul `한글` 입력 소스를 추가합니다.
4. 메뉴 막대의 입력 메뉴에서 BetterHangul을 선택합니다. 한/영은 전환키(기본값 우측 Command)로 바꿉니다.

> [!NOTE]
> 릴리즈 PKG는 GitHub Actions의 깨끗한 macOS VM에서 태그 기준으로 빌드합니다. Apple 공증은 받지 않았으므로 처음 설치할 때 한 번 허용해야 합니다.

설정 창은 `응용 프로그램` 폴더(또는 Spotlight, Launchpad)의 BetterHangul을 실행해 엽니다. BetterHangul을 선택한 상태라면 입력 메뉴의 `BetterHangul 설정…`으로도 열 수 있습니다. 입력기 본체는 `/Library/Input Methods/BetterHangul.app`에, 설정을 여는 앱은 `/Applications/BetterHangul.app`에 설치됩니다.

### PriType에서 옮겨 오는 경우

PriType에서 앱 내 업데이트로 설치하거나 PKG로 설치하면 PriType은 지워지고 BetterHangul이 들어갑니다. 설정(전환키, 한자키, 제외 앱 등)은 처음 실행할 때 옮겨 옵니다. 번들 ID가 바뀌어 macOS에는 새 입력기로 보이므로 다음 두 가지를 다시 해야 합니다.

1. `시스템 설정 > 키보드 > 텍스트 입력 > 입력 소스`에서 BetterHangul `한글` 입력 소스를 추가하고, 목록에 남은 PriType은 제거합니다.
2. `시스템 설정 > 개인정보 보호 및 보안`의 `손쉬운 사용`과 `입력 모니터링`에서 BetterHangul을 허용합니다.

## 한/영 전환

한/영 전환에는 macOS의 Caps Lock 전환이나 BetterHangul 전환키 가운데 하나를 사용합니다.

### Caps Lock으로 전환

macOS 설정에서 `Caps Lock 키로 ABC 입력 소스 전환`을 켜면, Caps Lock 전환은 macOS가 직접 관리합니다.

이때 BetterHangul 설정의 전환키는 비활성화됩니다. 전환 경로가 둘로 갈라지지 않도록 macOS 입력 소스 전환을 단일 기준으로 사용합니다.

### 전환키로 전환

Caps Lock 입력 소스 전환을 쓰지 않는다면 BetterHangul 설정에서 전환키를 지정할 수 있습니다. 기본값은 우측 Command입니다.

전환키가 우측 Command 같은 수정키 하나라면 전환 시점을 고를 수 있습니다.

| 전환 시점 | 동작 |
| --- | --- |
| 누르는 순간 | 기본값입니다. 누르자마자 전환합니다. 이 키는 다른 키와 조합되지 않습니다. |
| 단독으로 탭 | 다른 키 없이 눌렀다 떼면 전환합니다. 다른 키와 함께 누르면 원래 수정키로 동작합니다(예: 우측 Command + C로 복사). |

사용할 때 알아 둘 점이 있습니다.

- 전환키와 한자키는 BetterHangul 입력 소스가 선택돼 있을 때만 동작합니다. ABC나 다른 입력기를 선택해 둔 동안에는 BetterHangul이 두 키를 앱에 그대로 넘깁니다.
- F5처럼 수정키 없이 지정한 키는 다른 수정키 없이 눌렀을 때만 동작합니다. ⌘F5처럼 다른 수정키(⌘⌃⌥⇧)와 함께 누르면 BetterHangul이 가로채지 않습니다.
- 지정한 키가 Spotlight, 입력 소스 선택, 스크린샷 같은 macOS 단축키와 겹치면 설정 창에서 알려 줍니다.

### 권한

전환키와 한자키를 감지하려면 `손쉬운 사용` 권한이 필요합니다. 손쉬운 사용 기반의 키 감지가 멈추면 BetterHangul은 대체 경로로 넘어가며, 이 경로에는 `입력 모니터링` 권한이 필요합니다. 두 권한의 상태는 BetterHangul 설정의 권한 패널에서 확인할 수 있습니다.

### 제외 앱

BetterHangul 설정의 제외 앱에 앱을 추가하면, 그 앱의 입력칸에 포커스가 있는 동안 전환키와 한자키가 앱으로 그대로 전달됩니다. 원격 데스크톱이나 가상 머신 안의 입력기로 한/영을 전환할 때 사용합니다.

## 한자와 특수문자

한글 입력 중 한자키(기본값 우측 Option)를 누르면 커서 앞 단어의 한자 후보를 고를 수 있습니다. "대한민국" 뒤에서 누르면 大韓民國부터, 한 글자 뒤에서 누르면 그 글자의 후보가 나옵니다. 자음을 입력한 뒤 한자키를 누르면 `♥`, `★` 같은 특수문자를 입력할 수 있습니다.

한자를 쓰지 않는다면 설정에서 한자 변환을 끌 수 있습니다. 한자 변환을 끄면 사전을 불러오지 않으며, 한자키도 원래 키로 동작합니다.

## 지원 기능

| 영역 | 내용 |
| --- | --- |
| 자판 배열 | 두벌식 표준 |
| 입력 소스 | BetterHangul 입력 소스 하나(한국어·영문 두 모드), 영문은 ABC/US 자판으로 그대로 전달 |
| 전환 | macOS Caps Lock 입력 소스 전환 또는 BetterHangul 사용자 지정 전환키(누르는 순간 / 단독으로 탭) |
| 제외 앱 | 지정한 앱에서는 전환키와 한자키를 앱에 그대로 전달 |
| 한자 | 단어 단위 한자 후보창, 자모 특수문자 입력, 한자 변환 끄기 |
| 텍스트 편의 기능 | 스페이스 두 번으로 마침표 입력. BetterHangul의 별도 설정이 아니라 macOS 텍스트 입력 설정을 따름 |
| 업데이트 | GitHub Releases 확인 후 설정 창에서 바로 내려받아 설치(서명 검증 + 관리자 암호 한 번) |
| 권한·시스템 | 손쉬운 사용·입력 모니터링 권한 상태 표시, ABC 입력 소스 끄기 |
| 실험적 기능 | 윈도우식 직접 입력(조합 중인 글자를 밑줄 없이 입력, 네이티브 앱에만 적용) |

## 문제 해결

- **입력 소스가 중복으로 보일 때**<br>
  최신 버전 설치 후 로그아웃/로그인하거나 재시동해 macOS 입력 소스 캐시를 새로 고쳐 주세요.

- **Caps Lock 전환이 안 될 때**<br>
  macOS 입력 소스 설정에서 Caps Lock 전환 옵션이 켜져 있는지 확인해 주세요. BetterHangul 설정에서 Caps Lock을 직접 전환키로 지정하는 방식은 사용하지 않습니다.

- **우측 Command 전환이 안 될 때**<br>
  아래 순서로 확인해 주세요.
  1. 메뉴 막대의 입력 메뉴에서 BetterHangul이 선택돼 있는지 확인합니다. 다른 입력 소스가 선택돼 있으면 전환키가 동작하지 않습니다.
  2. `시스템 설정 > 개인정보 보호 및 보안 > 손쉬운 사용`에서 BetterHangul 권한이 허용돼 있는지 확인합니다. 필요하면 권한을 껐다 다시 켭니다.
  3. 그래도 해결되지 않으면 BetterHangul을 다시 실행하거나 Mac을 재시동합니다.

## 개발

개발에는 Swift 6.2 이상이 필요합니다.

### 빌드

```bash
# 개발 빌드
swift build

# 릴리즈 PKG 생성 (기본은 ad-hoc 서명, 서명 방식은 스크립트 상단 참고)
./build_release.sh

# 고정 인증서로 서명 (손쉬운 사용·입력 모니터링 권한이 업데이트 뒤에도 유지됨)
APP_SIGN_IDENTITY="PriType Release" ./build_release.sh
```

### 앱 내 업데이트 서명

설정 창에서 바로 설치하려면 릴리스에 `update.json`과 `update.json.sig`를 함께 올려야 합니다. PKG는 서명·공증이 없고 PKG 안의 설치 스크립트는 앱 코드 서명 밖에 있으므로, 앱은 이 매니페스트의 Ed25519 서명으로만 내려받은 파일을 신뢰합니다. PKG와 이 두 파일 가운데 하나라도 없는 릴리스는 릴리스 페이지 링크로 대체됩니다.

```bash
# 키쌍 생성 (한 번만)
swift Tools/sign_update.swift generate-key

# 릴리스 워크플로가 하는 일과 같은 서명·검증
UPDATE_SIGNING_KEY="<개인키>" swift Tools/sign_update.swift sign \
    --pkg BetterHangul.pkg --version 2.10.3 --minimum-system-version 14.0
swift Tools/sign_update.swift verify --pkg BetterHangul.pkg --public-key "<공개키>"
```

개인키는 `UPDATE_SIGNING_KEY` 리포지토리 secret에 넣고 따로 백업합니다. 공개키는 `Sources/PriTypeCore/UpdateSignature.swift`의 `releasePublicKeyBase64`에 있으며, 릴리스 워크플로가 서명 직후 이 값으로 다시 검증해 둘이 어긋난 채 배포되는 일을 막습니다.

### 문서

| 문서 | 내용 |
| --- | --- |
| [ARCHITECTURE.md](ARCHITECTURE.md) | 내부 구조, 입력 처리 흐름, 주요 모듈 |
| [Docs/History.md](Docs/History.md) | 지금의 구조가 왜 이렇게 됐는지에 대한 결정 기록 |
| [Docs/DeviceVerification.md](Docs/DeviceVerification.md) | 설치본을 실제 머신에서 검증하는 방법 |
| [Docs/ReleaseRunnerSecurity.md](Docs/ReleaseRunnerSecurity.md) | CI와 릴리스 실행 환경, 서명에 쓰는 시크릿 |
| [BENCHMARK.md](BENCHMARK.md) | 성능 측정 결과 |
| [CONTRIBUTING.md](CONTRIBUTING.md) | 개발 환경과 기여 절차 |
| [CHANGELOG.md](CHANGELOG.md) | 버전별 변경 사항 |

## 라이선스

MIT License
