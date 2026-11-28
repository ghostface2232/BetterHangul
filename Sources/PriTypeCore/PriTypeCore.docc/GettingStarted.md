# Getting Started with PriTypeCore

PriTypeCore를 사용하여 한글 입력을 처리하는 방법을 알아봅니다.

## Overview

PriTypeCore는 InputMethodKit 기반 입력기의 핵심 로직을 제공합니다. 
``HangulComposer``가 모든 키 이벤트를 처리하고, ``HangulComposerDelegate``를 통해 결과를 전달합니다.

## Basic Usage

### Step 1: Composer 생성

```swift
let composer = HangulComposer()
```

### Step 2: Delegate 구현

```swift
import AppKit

// Call the composer on the main actor so its delegate may update AppKit.
@MainActor
class MyDelegate: @preconcurrency HangulComposerDelegate {
    let textView: NSTextView
    private let defaultRange = NSRange(location: NSNotFound, length: 0)

    init(textView: NSTextView) {
        self.textView = textView
    }

    func insertText(_ text: String) {
        textView.insertText(text, replacementRange: defaultRange)
    }

    func setMarkedText(_ text: String) {
        textView.setMarkedText(text, selectedRange: NSRange(), replacementRange: defaultRange)
    }

    // This delegate supports composition only and declines edits to committed text.
    func textBeforeCursor(length: Int) -> String? { nil }

    func replaceTextBeforeCursor(length: Int, with text: String, verifying context: String) -> TextReplacementResult {
        .unavailable
    }

    func precomposeSyllableBeforeCursor(followsBackspace: Bool) {}
    func forgetLastPrecomposedSyllable() {}
    func resumePrecomposing() {}
}
```

### Step 3: 이벤트 처리

```swift
func handle(_ event: NSEvent) -> Bool {
    return composer.handle(event, delegate: myDelegate)
}
```

## Mode Switching

제품의 한영 전환은 ``InputModeCoordinator``와 ``PriTypeInputController``가 조율합니다. ``HangulComposer``는 선택된 mode를 적용하고 조합 상태를 관리하는 역할만 맡습니다.

```swift
composer.setInputMode(.english)
composer.setInputMode(.korean)
```

## See Also

- ``HangulComposer``
- ``HangulComposerDelegate``
- ``InputMode``
