# Pandi

## [⬇️ Download Pandi for Mac](https://github.com/Steolepanda/Pandi/releases/latest/download/Pandi.dmg)

Free, for Apple silicon and Intel Macs with macOS 13 or newer. [How to install](#install)

![Meet Pandi: learn Chinese from whatever’s on your screen](Demo/Meet%20Pandi%20-%20slide%201.jpg)

Pandi is a private, local-first, screen-aware language-learning companion for macOS. Ableton / Music Production is the first learning module; the perception and capture layers are application-agnostic.

## Install

1. **[Download Pandi.dmg](https://github.com/Steolepanda/Pandi/releases/latest/download/Pandi.dmg)**, open it, and drag **Pandi** onto **Applications**.
2. Open Pandi from Applications. macOS blocks it the first time, because this build is not notarized by Apple:
   - **macOS 15 or newer:** close the warning, go to **System Settings → Privacy & Security**, scroll down and click **Open Anyway**.
   - **macOS 13 or 14:** Control-click Pandi in Applications, choose **Open**, then **Open** again.
3. Allow **Accessibility** and **Screen Recording** when Pandi asks, so it can read the text you point at ([why](#required-permissions)). Then look for 🐼 in the menu bar.

Try it: point at some Chinese text and press **Option–Space**. See [all shortcuts](#use).

The iPhone app is not available as a download yet; it has to be [built with Xcode](#ios-keyboard).

## V0 goal

Phase 1 establishes whether Ableton UI context and arbitrary visible text can be obtained reliably using:

```text
macOS Accessibility + targeted local Vision OCR
```

This repository currently contains Phase 1A (Accessibility inspection), Phase 1B (cursor-relative text recognition), Build 2 of the perception layer, Build 3's manual Target Mode, Build 4's hardening pass, and Build 5. Build 5 adds a shared selected-region OCR pipeline, global text capture to the clipboard, a persistent menu-bar utility surface, data-only Learning Modules, and the first on-device learning loop: pinyin, module glossary lookup, and translation through Apple's on-device Translation framework, shown in a card next to the text. Contextual English-to-Chinese gap suggestions use Apple Foundation Models when available. Max for Live, cloud services, telemetry, and Clicky integration remain intentionally out of scope.

## Build from source

Requirements:

- macOS 13 or newer (on-device translation needs macOS 15 or newer; contextual word suggestions need macOS 26 and Apple Intelligence enabled)
- Xcode 26 or newer (the project uses the Swift 6 language mode)
- Ableton Live for manual integration testing

Build the app from the repository root:

```sh
xcodebuild -project Pandi.xcodeproj -scheme Pandi -configuration Debug \
  -derivedDataPath build/DerivedData build
open build/DerivedData/Build/Products/Debug/Pandi.app
```

Alternatively open `Pandi.xcodeproj` in Xcode, select the `Pandi` scheme, and Run.

The shared project uses ad-hoc signing and has no developer-team identifier. For a stable Apple Development signature, create the Git-ignored `Config/LocalSigning.xcconfig` with your own settings; see [Development notes](docs/DEVELOPMENT.md#local-code-signing). Unsigned builds can use `CODE_SIGNING_ALLOWED=NO`. macOS privacy permissions may need to be granted again after rebuilding.

Run the perception logic tests from the repository root:

```sh
xcodebuild -project Pandi.xcodeproj -scheme PandiLogicTests -configuration Debug \
  -derivedDataPath build/DerivedData \
  -destination 'platform=macOS,arch=arm64' \
  CODE_SIGNING_ALLOWED=NO test
```

The same tests run in GitHub Actions (`.github/workflows/tests.yml`).

## iOS keyboard

The repository also includes an iOS 18 SwiftUI app, a custom keyboard extension, and shared `PandiCore` logic. Build the app and keyboard for the simulator with:

```sh
xcodebuild -project Pandi.xcodeproj -scheme PandiIOS -configuration Debug \
  -destination 'generic/platform=iOS Simulator' \
  -derivedDataPath build/DerivedData CODE_SIGNING_ALLOWED=NO build
```

On an iPhone or iPad, install the signed app, then open **Settings → General → Keyboard → Keyboards → Add New Keyboard… → Pandi**. In a text field, hold the globe key and select Pandi. Typing, offline lookup, Pinyin composition, and extension-local progress work without Full Access. Optional progress sharing can read app settings/modules through the App Group; writing keyboard learning events back requires the user to enable **Allow Full Access**. See [iOS architecture](docs/IOS_ARCHITECTURE.md), [keyboard engine](docs/KEYBOARD_LEARNING_ENGINE.md), [privacy](docs/IOS_PRIVACY.md), and [device test plan](docs/IOS_TEST_PLAN.md).

## Required permissions

### Accessibility

Pandi asks for Accessibility access so it can inspect the Accessibility object under the pointer and read attributes such as role, title, description, help, value, position, size, and parent hierarchy. Enable Pandi in **System Settings → Privacy & Security → Accessibility**.

### Screen Recording

Pandi asks for Screen Recording access only when OCR is needed. It captures either a bounded region around the pointer (primarily above it) or the exact rectangle you drag; it never records the screen continuously. Enable Pandi in **System Settings → Privacy & Security → Screen Recording**.

After changing either permission, use Refresh or relaunch Pandi.

## Use

| Shortcut | Command | What it does |
|---|---|---|
| **Option–Space** | Learn Under Cursor | Reads the element under the pointer (Accessibility first, OCR fallback) and shows a learning card. |
| **Shift–Command–1** | Learn Highlighted Text | Uses a highlighted word and its surrounding sentence when the app exposes them through Accessibility; otherwise starts screen-region selection. For a Chinese sentence with one English gap, Pandi suggests a context-matched Chinese word. |
| — | Learn Screen Region | Opens screen-region selection directly, even when an editor selection is available. |
| **Shift–Command–2** | Capture Text | Drag a rectangle; the recognized text is copied to the clipboard and recorded in the inspector as a `targetOCR` result. Works in any app. |
| **Option–Shift–Command–2** | Capture With Text to Speech | Capture Text, then read the text aloud in a voice for its language (Mandarin for Chinese). |
| — | Learn Clipboard | Shows a learning card for the text on the clipboard, without screen capture. Available from the 🐼 menu and the inspector. |
| — | Capture Last Selection | Captures the most recently dragged region again, without dragging. |
| — | Capture Without / With Line Breaks | Capture Text with its lines joined into one paragraph (Chinese lines are joined without spaces), or with the line breaks kept, regardless of the default. |
| — | Read QR/Bar Code | Drag a rectangle; the payload of each QR code or barcode in it is copied. |
| — | Stop Speaking, Toggle Additive Clipboard, Clear Additive Clipboard History | As named. |

Every command can be given any shortcut under **Settings → Shortcuts** (🐼 menu → Settings…, or **Settings…** in the inspector); click a field and press the keys, press Delete to remove a shortcut, or Escape to cancel. While the Capture Text selection is showing, **Command–L** toggles Keep Line Breaks, **Command–H** Additive Clipboard, and **Command–S** Text to Speech; the current state is shown at the top of the screen, and these keys can be changed too.

Shift–Command–3/4/5 are left free for macOS screenshots. Press Escape to cancel a selection. The same commands are in the 🐼 menu-bar menu and the inspector. Option–Space is also the default shortcut of ChatGPT, Raycast, and Alfred, and macOS lets both apps respond. If you use one of them, give Learn Under Cursor other keys under **Settings → Shortcuts**; the change applies immediately and is remembered.

**Settings → General** also has: Launch at Login; Show in Menu Bar (open Pandi again to bring a hidden icon back); a sound and a confirmation after each capture; opening a capture that is exactly one web address; the primary recognition language and automatic language detection; the Capture Text defaults (Keep Line Breaks, read aloud); **Additive Clipboard**, which adds each capture to the text collected so far instead of replacing the clipboard, optionally starting over after each Command–V (this uses Accessibility access to notice the paste); and the text-to-speech rate. **Settings → Custom Words** takes a comma-separated list of terms that Vision's language correction should prefer, such as plug-in or instrument names.

Pandi starts quietly in the menu bar. The inspector opens on the first launch, whenever Accessibility access is missing, and when you open Pandi again while it is running. If a command cannot run (a missing permission, no text in a selection), a short message appears at the bottom of the screen, so a shortcut never fails silently with the inspector closed.

The learning card shows the text, its pinyin, an on-device translation, matching terms from the active module's glossary, and a character-by-character reading. Pinyin is read word by word with the system's Chinese word segmentation, so polyphonic characters take the reading of their word (音乐 yīnyuè, 调制 tiáozhì, 银行 yínháng) and is written in standard form (lǜ, xī'ān). Text in the module's target language (Simplified Chinese for the built-ins) is translated into your system language; other text is translated into the target language. The first translation for a language pair offers to download Apple's on-device model. If on-device translation stalls, the card reports it and offers **Try Again** instead of showing the spinner indefinitely. The card never takes the keyboard from the app you are working in, so Live's Space (play/stop) and other shortcuts keep working while it is open. Close the card with Escape, the close button, or by clicking elsewhere (Escape relies on the Accessibility access that Learn Under Cursor already needs).

When you highlight an English word inside a Chinese sentence and press **Shift–Command–1**, Pandi uses the exact selection and nearby sentence to suggest a Chinese word. The card shows pinyin, a sentence preview, and **Copy word** / **Copy sentence** actions; it does not replace text in the editor. This contextual suggestion requires macOS 26, Apple Intelligence availability, and English plus the module's Chinese variant. On older or unsupported systems the card explains why context matching is unavailable and offers the existing **Translate word only** flow. Native selections use Accessibility; the screen-region fallback needs Screen Recording.

Drag the card by its header (the grip next to the module badge) to move it out of the way; once you move it, later results keep your placement until the card is closed. Point at a character in the **Characters** row to see what that character means: a short offline English gloss from the bundled Unihan table, plus the module's own definition when the character belongs to a glossary term. The gloss lookup is local and does not use the translation framework. When a character's reading depends on its word, the detail line shows both (行 háng · in 银行 · alone: xíng). Click a character chip to hear it in Mandarin and watch its strokes appear in writing order; a polyphonic character is spoken in its word so the voice uses the right reading. Click again to repeat both, or use **Replay** to repeat only the animation. The stroke viewer covers 9,574 simplified and traditional characters using bundled Make Me a Hanzi graphics (PRC stroke order). Pronunciation uses an installed macOS Mandarin voice; if one is missing, the card explains how to add it in System Settings. Reduced Motion shows the completed character; **Play strokes** lets you explicitly request an animation.

Accessibility text is preferred. If it is missing or empty, Pandi captures a small ROI (nominally 600 × 220 points) and runs local Vision OCR, expanding once only when the selected prose block is visibly clipped at the ROI edge. Parameter-like AX controls receive a smaller micro-capture for display values. OCR observations retain bounding boxes, are grouped into spatially coherent blocks, and are ranked by their relationship to the pointer and control bounds. A dragged selection is used as the semantic intent: Pandi captures exactly that region and returns its full OCR reading order.

## Character notifications (iOS and macOS)

Pandi can teach characters through notifications. Turn it on in the iOS **Characters** tab or the macOS **Settings → Characters** tab. Pandi then shows a character with its pinyin and English meaning at a regular interval (every 20 minutes by default, 9:00–22:00). Once an hour it sends a quiz instead, such as “What does 猫 mean?”. On iPhone, touch and hold the quiz and tap **Answer**; on the Mac, hover over it and click **Answer**. Type the English meaning and Pandi replies with a notification saying whether you were right. Any meaning listed in the Unihan gloss counts, and small typos and plurals are accepted. **I know this** removes a character from the rotation, and three correct answers in a row retire it.

New characters come first from your saved words (iOS), then from common characters in approximate frequency order. You can skip the 100–1,000 most common ones and set how many new characters to introduce each day. Notifications are local and planned ahead. iOS allows at most 64 pending, so the plan is refilled whenever Pandi opens, a quiz is answered, or settings change; the Mac app also refills every 30 minutes and after the Mac wakes. If you go a day or two without opening the iOS app, notifications stop until you open it again. Progress is stored in the app's preferences and leaves the device only through local-network sync (below). The logic is in `PandiCore/CharacterDrill.swift` (planner and answer checker) and `PandiCore/CharacterDrillController.swift` (notifications).

### Syncing progress on the local network

Progress can sync between your iPhone and Mac (or two iPhones) over the local network, with no server or account, using the same design as Pandaw. Turn on **Sync on local network** under **Characters → Sync with other devices** (iOS) or **Settings → Characters → Sync** (macOS) on both devices. With that screen open on both, tap **Pair** and confirm that both show the same six-digit code. After that, paired devices find each other with Bonjour (`_pandi-sync._tcp`) and sync whenever Pandi is open on both. Pairing uses a Curve25519 key agreement checked by the code; traffic is encrypted with ChaCha20-Poly1305, and pair keys are kept in the keychain. Pairing requests are refused unless the sync screen is open.

Progress is stored as a log of events (shown, quizzed, correct, incorrect, known, reset), and devices merge their logs, so answers given on two devices while apart are combined rather than overwritten. Notification settings stay separate on each device. On the Mac, Bonjour advertising needs the app to run from `/Applications`; a development build run from DerivedData can browse but other devices may not see it. The code is in `PandiCore/ProgressSyncCore.swift` (pairing, encryption, messages), `ProgressSyncTransport.swift` (Bonjour, keychain) and `ProgressSyncCenter.swift` (sessions and merging).

## Learning modules

Pandi ships with two built-in modules: **🐼 General** and **🎛 Music Production** (a starter glossary of about 60 synthesis, mixing, and Live terms with Chinese equivalents). The active module is independent from the frontmost application and is persisted between launches. Data-only external packages use this layout:

```text
My Topic.pandi-module/
    manifest.json
    glossary.json       # optional
    context.md          # optional
```

Modules are validated before installation and cannot execute code, access the network, or load native plugins. Imported modules are stored under `~/Library/Application Support/Pandi/Modules/` (or the platform's application-support equivalent).

A ready-to-import **🃏 Magic: The Gathering · 简体中文** extension is included in [`Modules/`](Modules/README.md), with 154 English–Simplified Chinese terms and bilingual explanations. Choose **Add Module…** from the 🐼 menu, select `Modules/magic-the-gathering-zh-hans.pandi-module`, then choose it under **Current Module**.

## Privacy

- Processing is local: OCR (Vision), language detection and pinyin (Foundation/NaturalLanguage), translation (Apple's on-device Translation framework), pronunciation (macOS speech synthesis), and stroke animation (bundled vector data).
- There is no cloud backend, account, telemetry, or analytics.
- OCR screenshots exist only in memory for the recognition/debugging operation.
- Pandi does not maintain a screenshot archive or text history.
- Pandi itself makes no internet requests. The only network traffic it creates is optional, encrypted progress sync with devices you paired on the local network. Translation language models are downloaded by macOS, only when you confirm the download.

See [docs/PRIVACY_ARCHITECTURE.md](docs/PRIVACY_ARCHITECTURE.md) and [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md).

## GitHub upload

See [GitHub upload instructions](docs/GITHUB_UPLOAD.md) for creating a clean source snapshot with fresh Git history before the first upload.
