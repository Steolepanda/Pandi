# Pandi

Pandi is a private, local-first, screen-aware language-learning companion for macOS. Ableton / Music Production is the first learning module; the perception and capture layers are application-agnostic.

## V0 goal

Phase 1 establishes whether Ableton UI context and arbitrary visible text can be obtained reliably using:

```text
macOS Accessibility + targeted local Vision OCR
```

This repository currently contains Phase 1A (Accessibility inspection), Phase 1B (cursor-relative text recognition), Build 2 of the perception layer, Build 3's manual Target Mode, Build 4's hardening pass, and Build 5. Build 5 adds a shared selected-region OCR pipeline, global text capture to the clipboard, a persistent menu-bar utility surface, data-only Learning Modules, and the first on-device learning loop: pinyin, module glossary lookup, and translation through Apple's on-device Translation framework, shown in a card next to the text. Max for Live, cloud services, telemetry, and Clicky integration remain intentionally out of scope.

## Build and run

Requirements:

- macOS 13 or newer (on-device translation needs macOS 15 or newer)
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
| **Shift–Command–1** | Learn Selection | Drag a rectangle around text; Pandi shows a learning card for it. |
| **Shift–Command–2** | Capture Text | Drag a rectangle; the recognized text is copied to the clipboard and recorded in the inspector as a `targetOCR` result. Works in any app. |
| — | Learn Clipboard | Shows a learning card for the text on the clipboard, without screen capture. Available from the 🐼 menu and the inspector. |

Shift–Command–3/4/5 are left free for macOS screenshots. Press Escape to cancel a selection. The same commands are in the 🐼 menu-bar menu and the inspector. Option–Space is also the default shortcut of ChatGPT, Raycast, and Alfred, and macOS lets both apps respond. If you use one of them, move Learn Under Cursor to Control–Option–Space or Shift–Option–Space under **Global shortcuts** in the inspector; the choice applies immediately and is remembered.

Pandi starts quietly in the menu bar. The inspector opens on the first launch, whenever Accessibility access is missing, and when you open Pandi again while it is running. If a command cannot run (a missing permission, no text in a selection), a short message appears at the bottom of the screen, so a shortcut never fails silently with the inspector closed.

The learning card shows the text, its pinyin, an on-device translation, matching terms from the active module's glossary, and a character-by-character reading. Pinyin is read word by word with the system's Chinese word segmentation, so polyphonic characters take the reading of their word (音乐 yīnyuè, 调制 tiáozhì, 银行 yínháng) and is written in standard form (lǜ, xī'ān). Text in the module's target language (Simplified Chinese for the built-ins) is translated into your system language; other text is translated into the target language. The first translation for a language pair offers to download Apple's on-device model. If on-device translation stalls, the card reports it and offers **Try Again** instead of showing the spinner indefinitely. The card never takes the keyboard from the app you are working in, so Live's Space (play/stop) and other shortcuts keep working while it is open. Close the card with Escape, the close button, or by clicking elsewhere (Escape relies on the Accessibility access that Learn Under Cursor already needs).

Drag the card by its header (the grip next to the module badge) to move it out of the way; once you move it, later results keep your placement until the card is closed. Point at a character in the **Characters** row to see what that character means: a short offline English gloss from the bundled Unihan table, plus the module's own definition when the character belongs to a glossary term. The gloss lookup is local and does not use the translation framework. When a character's reading depends on its word, the detail line shows both (行 háng · in 银行 · alone: xíng). Click a character chip to hear it in Mandarin and watch its strokes appear in writing order; a polyphonic character is spoken in its word so the voice uses the right reading. Click again to repeat both, or use **Replay** to repeat only the animation. The stroke viewer covers 9,574 simplified and traditional characters using bundled Make Me a Hanzi graphics (PRC stroke order). Pronunciation uses an installed macOS Mandarin voice; if one is missing, the card explains how to add it in System Settings. Reduced Motion shows the completed character; **Play strokes** lets you explicitly request an animation.

Accessibility text is preferred. If it is missing or empty, Pandi captures a small ROI (nominally 600 × 220 points) and runs local Vision OCR, expanding once only when the selected prose block is visibly clipped at the ROI edge. Parameter-like AX controls receive a smaller micro-capture for display values. OCR observations retain bounding boxes, are grouped into spatially coherent blocks, and are ranked by their relationship to the pointer and control bounds. A dragged selection is used as the semantic intent: Pandi captures exactly that region and returns its full OCR reading order.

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
- Pandi itself makes no network requests. Translation language models are downloaded by macOS, only when you confirm the download.

See [docs/PRIVACY_ARCHITECTURE.md](docs/PRIVACY_ARCHITECTURE.md) and [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md).

## GitHub upload

See [GitHub upload instructions](docs/GITHUB_UPLOAD.md) for creating a clean source snapshot with fresh Git history before the first upload.
