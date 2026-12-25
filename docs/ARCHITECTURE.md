# Pandi Build 5 architecture

Pandi is a small native macOS menu-bar utility. Perception (AX + OCR), capture, learning, and module knowledge are separate layers; platform access sits behind protocols so the decision logic is unit-tested with recorded snapshots and OCR observations.

```text
AppDelegate (menu bar, inspector window, StatusHUD)
    ├─ ShortcutManager ── Option–Space / Shift–Command–1 / Shift–Command–2
    │                     (Learn Clipboard is menu-only)
    └─ InspectionCoordinator (orchestration only)
           ├─ PandiSettings      (observed directly by views)
           ├─ ModuleManager      (observed directly by views)
           ├─ CursorContextResolver ─┐
           ├─ CaptureCoordinator ────┤  AccessibilityProviding
           │     └─ OCRCapturePipeline ─ ScreenCapturing / TextRecognizing
           ├─ TargetOCRResolver
           ├─ LearningEngine (LocalLearningEngine)
           └─ LearningPanelController → LearningCardView (+ on-device Translation)

Option–Space
    ↓ current Quartz mouse position
    ├─ Accessibility element lookup → AX snapshot → semantic normalization
    └─ bounded capture when AX semantics are generic/empty
           └─ Vision OCR → blocks → cursor-relative selection / display values
    ↓ CursorContext → InspectionRecord (inspector) + learning card

Shift–Command–1
    ↓ snapshot frontmost app and active module
    ├─ Accessibility selected-text/range read on the focused element
    │     └─ bounded AX text range → exact focus + sentence → contextual plan
    └─ no usable AX selection → Shift–Command–1 screen-region overlay
          ├─ exact target ROI → local OCR
          └─ Learn-only bounded same-window ROI → unique target match → sentence context
    ↓ contextual intent → on-device Foundation Models (macOS 26+) → Chinese suggestion
    ↓ card preview + pinyin + explicit word/sentence copy

Learn Screen Region…
    ↓ existing per-display screen-region selection and OCR learning path

Shift–Command–2
    ↓ per-display AppKit selection overlay (Escape cancels)
    ↓ exact Quartz region → single-frame capture → Vision OCR → reading order
    ↓ TextCaptureResult
    ├─ TargetOCRResolver → CursorContext(source: targetOCR) → inspector
    ├─ ⇧⌘2: ClipboardService + copy confirmation HUD
    └─ ⇧⌘1: LearningRequest(text + ModuleKnowledge) → LearningResponse → card

Learn Clipboard
    ↓ ClipboardService.text() (no capture, no AX)
    ↓ LearningRequest(source: clipboard) → LearningResponse → card at the pointer
```

## Components

- `AccessibilityManager` (`AccessibilityProviding`) requests trust and reads AX attributes defensively. Missing attributes are represented as `nil`, while useful raw attributes are retained for diagnostics.
- `AXSemanticNormalizer` classifies menu items, text fields, static text, buttons, parameter-like controls, groups, and unknown roles. It keeps primary text, help, and raw values separate.
- `ScreenCaptureService` (`ScreenCapturing`) computes a display-clamped 600 × 220 point ROI above the pointer. macOS 15.2+ uses ScreenCaptureKit’s direct rectangle capture, macOS 14.0–15.1 uses a ScreenCaptureKit display filter with a source rect, and only macOS 13 falls back to CoreGraphics. When the window under the pointer (owned by the inspected app) is discoverable, the automatic ROI is constrained to it if the intersection remains useful. Automatic captures leave Pandi's own windows out, so an open learning card is never read back as text under the pointer: when one of Pandi's windows overlaps the region, the capture uses a ScreenCaptureKit filter that excludes them (or, on macOS 13, a window-list image without them) instead of the direct rectangle capture. Selections use a separate exact-region path, are never clipped to a window, and capture what the user sees.
- `TargetSelectionController` presents a subtle AppKit dimming overlay per display, converts the local AppKit rectangle into Quartz global coordinates, and removes all overlay windows before capture.
- `OCRService` (`TextRecognizing`) runs `VNRecognizeTextRequest` locally with configurable `en-US`, `zh-Hans`, and `fr-FR` languages and maps Vision’s normalized lower-left boxes to global top-left diagnostic coordinates through `CoordinateSpace`.
- `OCRBlockBuilder` builds visual lines before paragraph-like blocks, avoids short stacked labels, and exposes a shared reading-order reconstruction for Target Mode.
- `DisplayValueResolver` reconstructs only spatially adjacent number/unit and musical-ratio tokens, preserving display strings such as `1.42 kHz`, `-6 dB`, and `1/8T` without numeric conversion.
- `TargetOCRResolver` turns a selected-region `TextCaptureResult` into a normal `CursorContext` with `targetOCR` provenance, selection/capture metadata, bounds, OCR observations, blocks, and confidence. One capture serves both the clipboard and the inspector.
- `CursorContextResolver` owns the AX-first fallback flow and returns a structured `PerceptionResult`. Pandi's own card and inspector are read through Accessibility only; OCR would read whatever is hidden behind them.
- `InspectionCoordinator` runs the four commands and publishes one `InspectionRecord` per result. Problems that do not open a learning card (a missing permission, no text in a Capture Text selection) and copy confirmations are published as `HUDNotice`s, which `StatusHUD` shows at the bottom of the display, because shortcuts usually run with the inspector closed. It does not own settings or modules; views observe `PandiSettings` and `ModuleManager` directly, and `AppDelegate` subscribes to them with Combine.
- `CaptureCoordinator` owns the reusable region-selection lifecycle and delegates selected-region work to `OCRCapturePipeline`. Learn Selection and Capture Text share the same selection controller and OCR pipeline.
- `AXSelectedTextProvider` reads only the focused non-secure element in the snapshotted frontmost app, validates the selection/range, then reads at most 800 UTF-16 units around it off the main actor. It does not copy through the clipboard.
- `LearningContextExtractor` keeps a composed-character-safe focus range, selects a bounded sentence, and rejects ambiguous OCR matches. `ContextualWordPlanner` fixes the English-to-module-language direction and caps glossary/module context.
- `OCRCapturePipeline` owns selected-region capture, OCR, block reconstruction, text normalization, and capture diagnostics. Its separate context method requires a known app-owned window and is only used by Learn Selection; Capture Text and Capture Last Selection remain exact-region operations.
- `ClipboardService` is the only pasteboard writer. Capture Text trims outer whitespace, preserves internal line breaks, and does not touch the clipboard when no usable text is detected.
- `ModuleManager` loads the undeletable General and Music Production built-ins (the latter with the `BuiltInGlossaries.musicProduction` starter glossary), restores the active module, and validates/imports data-only `.pandi-module` directories under Application Support. `knowledge(for:)` returns an immutable `ModuleKnowledge` snapshot of a module plus its `baseModuleID` chain. External packages cannot execute code.
- `LocalLearningEngine` is fully on-device: `NLLanguageRecognizer` constrained to the module's source languages, pinyin via `PinyinTransliterator`, and `GlossaryMatcher` (whole-word Latin matches, substring Han matches, longest match wins). For a separate contextual intent, it returns a `ContextualWordPlan` without changing ordinary language direction. `FoundationModelsWordTranslator` uses a fresh structured, quoted-data session on macOS 26+, after checking model and language availability. `LearningCardView` builds the completed sentence locally from the exact focus range; unsupported systems offer word-only Translation as a labeled fallback.
- `PinyinTransliterator` reads whole words with `CFStringTokenizer` (`kCFStringTokenizerAttributeLatinTranscription`, zh-Hans or zh-Hant dictionary by `HanVariant`), because `CFStringTransform` reads each character on its own and gets polyphonic words wrong (音乐 "yīn lè", 调制 "diào zhì"). The tokenizer's "v" for ü is normalized, syllables starting with a/o/e get an apostrophe (xī'ān), and each word's reading is split into one syllable per character, guided by the isolated readings, so a chip shows the reading in its word (行 háng in 银行) along with the word and the isolated reading. A split that is not unambiguous falls back to isolated readings.
- `LearningPanelController` shows the card in a non-activating floating panel beside the text; the frontmost app stays active and keeps the keyboard. The panel is ordered front without becoming key, and `becomesKeyOnlyIfNeeded` keeps chip and button clicks from making it key, so typing (including Live's Space) still reaches the app being learned. A global key monitor closes the card on Escape while it is open. The card is only shown after capture, so it never appears in captured pixels. The card's header is a drag handle: the controller moves the panel with the drag translation and remembers that the user placed it, so later results in the same card keep that position (clamped on screen) instead of snapping back to the anchor. Closing the card forgets the placement and the next card is anchored to its own text.
- `LearningCardView` executes the translation plan through Apple's Translation framework. Each new phase carries a fresh request id, so re-learning the same text re-runs translation; a watchdog nudges a missed session once and then surfaces a retry instead of leaving the spinner stuck forever. Pointing at a character chip shows its meaning: `HanCharacterGlossary` serves a short offline English gloss from the bundled Unihan `kDefinition` table (parsed once, off the main actor), and the view adds the active module's definition when the character occurs in a glossary term.
- `ShortcutManager` owns the global commands and exposes explicit registration states: Option–Space (learn under cursor), Shift–Command–1 (learn highlighted text or screen region), Shift–Command–2 (capture text). The menu and inspector also expose Learn Screen Region… directly. Shift–Command–3/4/5 stay free for macOS screenshots.

## Explicit limitations

The Build 5 app does not infer semantic Ableton state, continuously monitor the pointer, or identify the Live Object Model object under the pointer. Those are later phases. A selection is constrained to one display, which keeps screen-to-capture coordinate conversion explicit and correct across Retina scaling and display arrangements. ScreenCaptureKit is used on macOS 14 and newer; the CoreGraphics path remains isolated as the macOS 13 compatibility fallback. On macOS 13–14 the learning card shows pinyin and glossary matches but no translation. Launch-at-login uses `SMAppService.mainApp` from the menu-bar item. The inspector remains optional to the capture flow; closing it does not terminate Pandi.
