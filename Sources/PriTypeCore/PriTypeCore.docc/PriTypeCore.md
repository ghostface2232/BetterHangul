# ``PriTypeCore``

macOS용 한글 입력기 핵심 라이브러리

## Overview

PriTypeCore는 macOS 한글 입력기 엔진입니다. InputMethodKit(IMK)과 통합되어 모든 macOS 앱에서 한글 입력을 지원합니다.

### 주요 기능

- **한글 조합**: 표준 두벌식 자동자(`DubeolsikEngine`)
- **모드 전환**: 사용자가 지정한 전환키(기본값 우측 Command)로 즉시 전환
- **Finder 지원**: 데스크톱 환경에서도 안정적인 입력
- **보안**: 릴리즈 빌드에서 로깅 완전 제거

## Topics

### 핵심 컴포넌트

- ``HangulComposer``
- ``HangulComposerDelegate``
- ``InputMode``

### 키 이벤트 처리

- ``RightCommandSuppressor``
- ``IOKitManager``
- ``InputModeCoordinator``
- ``KeyCode``

### 사용자 설정

- ``ConfigurationManager``
- ``KeyBinding``
- ``ToggleKey``
- ``SettingsWindowController``

### 한자

- ``HanjaManager``

### 업데이트

- ``UpdateChecker``

### 유틸리티

- ``CompositionHelpers``
- ``TextConvenienceHandler``
- ``DebugLogger``

### 시스템 통합

- ``InputSourceManager``
- ``PriTypeInputController``
