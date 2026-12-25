# Pandi for iOS architecture

Pandi for iOS adds a SwiftUI containing app, a UIKit custom keyboard extension, and a shared `PandiCore` target to the existing macOS project. The shared core contains glossary and module models, the built-in General and Music Production modules, Pinyin transliteration helpers, the offline typing-context analyzer, learning history, shared settings, and a conservative replacement planner. It contains no AppKit, Accessibility, ScreenCaptureKit, or UIKit types.

## Xcode targets

| Target | Product | Purpose |
|---|---|---|
| `Pandi` | macOS app | Existing macOS experience, including highlighted-text learning |
| `PandiLogicTests` | macOS test bundle | Existing logic tests plus shared iOS/core acceptance tests |
| `PandiCore` | static framework | Shared platform-independent Swift logic |
| `PandiIOS` | iPhone/iPad app | Keyboard setup, playground, review, settings, module import, privacy/status |
| `PandiKeyboard` | app extension | Typing, bounded Pinyin composition, learning suggestions, safe replacement |

The iOS deployment target is iOS 18. The shared project has schemes for `PandiIOS`, `PandiKeyboard`, and `PandiCore`, in addition to the pre-existing macOS schemes. `PandiIOS` embeds the keyboard extension. Both iOS products link the static `PandiCore` product.

The Mac app's highlighted-text feature remains in its macOS Accessibility and learning-card layers. The selection reader does not use the clipboard, rejects secure fields, bounds context, and rechecks the focused element and selection before making a contextual suggestion. The app previews a replacement and leaves the final copy action to the user. The selection and contextual model files remain macOS-only; reusable glossary and learning models now compile from `PandiCore`.

## iOS flow

```text
PandiIOS settings / imported modules / local review ledger
       │ optional App Group file (only after Full Access)
       ▼
PandiKeyboard ── UITextDocumentProxy snapshot ── PandiCore analyzer
       │                                             │
       ├── local keyboard UserDefaults               ├── exact offline glossary match
       ├── read optional App Group file              └── validated replacement plan
       ├── marked Pinyin composition
       └── explicit user action → insert/delete
```

The keyboard owns its local settings and vocabulary ledger in the extension's own `UserDefaults`. This works without Open Access. The containing app has its own persistence and can import the existing data-only `.pandi-module` package format. When the user enables sharing in Pandi, the keyboard can read the App Group file for settings and modules without Full Access; writing keyboard progress back to that file requires **Allow Full Access**.

## Input and suggestions

The keyboard is a `UIInputViewController` with a UIKit-built QWERTY keyboard. English letters, shift, punctuation, space, return, backspace repeat, the globe control, an English/Pinyin mode switch, a compact vocabulary panel, and a small dictionary-backed Pinyin composition interface are implemented. Pinyin is intentionally bounded; it is not a production IME and does not bundle Rime or another third-party engine.

Suggestions run after a short cancellable debounce on a detached task. An analysis generation token prevents an old result from replacing a newer one. The analyzer uses only the proxy snapshot, searches exact glossary forms and aliases before a small deterministic inflection normalizer, favors a longer phrase on a distance tie, and returns only known vocabulary. It does not synthesize translations. The active module's glossary precedes its inherited base module and General entries.

`SafeTextReplacementPlanner` is pure logic. It requires the same document identifier and exact bounded snapshot that produced the suggestion, checks the candidate's UTF-16 range against the current text, and returns a plan only for a still-selected phrase or a verified phrase in the accessible context. For a non-selected phrase, the keyboard first moves the insertion point, re-reads the proxy, checks the document identifier and surrounding text, then deletes exactly the original grapheme count and inserts the replacement. A mismatch dismisses the suggestion without changing host text.

## Translation framework decision

The macOS learning card's SwiftUI Translation presentation/session flow is not reused in the keyboard. Apple's Translation framework offers SwiftUI presentation modifiers and `translationTask` sessions attached to a view, and also documents direct `TranslationSession` construction for contexts without UI. That does not establish that a session is supported or suitable in an iOS keyboard extension, so the extension currently uses the offline curated dictionary only. The app can host richer translation work in a future build without blocking typing or making the keyboard depend on a session. See [Apple Translation](https://developer.apple.com/documentation/translation) and [TranslationSession](https://developer.apple.com/documentation/translation/translationsession).

## Build

```sh
xcodebuild -project Pandi.xcodeproj -scheme PandiIOS -configuration Debug \
  -destination 'generic/platform=iOS Simulator' \
  -derivedDataPath build/DerivedData CODE_SIGNING_ALLOWED=NO build
```

Device installation requires an Apple Development signing team and provisioning profile. The App Group identifier `group.com.pandi.ios` must be registered for that team before signing an App Group-enabled device build. Simulator builds can disable signing.
