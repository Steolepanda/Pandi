# Contextual English → Chinese word learning

Implementation specification for contextual English-to-Chinese word learning.

## Intended behavior

The user is composing Chinese but does not know one word. They type the English word temporarily, highlight it in their editor, and press **⌘⇧1**. Pandi should use the surrounding Chinese sentence to suggest the right Chinese word or short phrase.

Example:

```text
Editor:       我很喜欢吃ice-cream。
Highlighted:         ice-cream

Learning card:
  ice-cream → 冰淇淋
  bīngqílín
  我很喜欢吃冰淇淋。
  [Copy word]  [Copy sentence]
```

The sentence provides meaning; the highlighted span identifies exactly what needs translating. This is a suggestion for a missing word, not a request to rewrite the sentence. Preserve every character outside the selected span. Accept equivalent natural translations such as 冰激凌 as well as 冰淇淋.

V1 shows a learning card and lets the user copy the suggestion. Automatic replacement in the original application is a later feature: it requires a separate design for stale selections, editor changes, and undo. Keep the existing non-activating card behavior so the user can continue typing.

## Repository findings

| Existing code | Relevant behavior / required extension |
| --- | --- |
| `macOS/Pandi/Overlay/InspectionCoordinator.swift` | `learnSelection()` always opens a rectangle overlay, then OCRs exactly that rectangle. It never reads a native highlighted selection. `learn(...)` passes only one text string into the engine. |
| `macOS/Pandi/Accessibility/AccessibilityManager.swift` | `AccessibilityProviding` supports pointer snapshots, but not the focused editor's selected text, selected range, or surrounding sentence. `AXElementSnapshot.selected` is a Boolean control state, not a text range. |
| `macOS/Pandi/Models/LearningModels.swift` | `LearningRequest` has no separate focus/context fields. `LearningSource` has no native-selection case. |
| `macOS/Pandi/Learning/LocalLearningEngine.swift` | Detects the language of the entire input. Han-containing mixed text can be classified as Chinese and translated into the user's native language—the wrong direction for filling an English gap in Chinese. Keep this behavior for ordinary learning; add a separate contextual intent. |
| `macOS/Pandi/Learning/LearningCardView.swift` | Executes `TranslationPlan` through SwiftUI's `.translationTask`. Currently returns a whole translated string; translation output does not feed the main character-learning section. |
| `macOS/Pandi/Models/ModuleModels.swift`, `macOS/Pandi/App/ModuleManager.swift` | `ModuleKnowledge` carries glossary entries, but does not carry the module's existing `context.md` text. Add bounded domain context to the immutable knowledge snapshot if used by the new provider. |
| `macOS/Pandi/Capture/ScreenCaptureService.swift` | Already separates exact dragged captures from bounded automatic captures that exclude Pandi windows. Reuse this distinction for an optional neighboring-context capture. |
| `Pandi.xcodeproj/project.pbxproj` | Uses explicit file/source entries; new Swift files must be added to the appropriate targets. Deployment target is macOS 13; Translation is weak-linked. |

Preserve Pandi's existing on-device processing, explicit invocation, in-memory context, and private logging. This feature does not authorize a cloud translation service or continuous editor monitoring.

## Technical decision: separate context acquisition from meaning selection

Implement two independent pieces:

1. A selection/context provider obtains the exact highlighted span and a bounded surrounding sentence.
2. A contextual translation provider receives both and suggests the Chinese replacement.

Passing only `ice-cream` to the current Translation framework cannot distinguish meanings of words such as `bank` or `light`. Concatenating a Chinese sentence with an English word and calling the current `session.translate(plan.text)` is not a reliable focus-aware algorithm either: it provides no separate context argument or selected-word result in the installed SDK. Do not translate a whole sentence and guess the replacement by diffing the output.

Use **Apple Foundation Models** as the proposed local contextual provider on macOS 26+, behind a small injectable protocol. Its availability and support for English and the requested Chinese variant must be checked at runtime. This is a design recommendation, not a claim that contextual Chinese quality has been verified. The first implementation step below tests that assumption. Apple's documentation describes availability checks and multilingual support; the installed SDK exposes `SystemLanguageModel.availability`, `supportedLanguages`, `supportsLocale(_:)`, and guided structured generation. See [SystemLanguageModel](https://developer.apple.com/documentation/foundationmodels/systemlanguagemodel) and [language/locale support](https://developer.apple.com/documentation/foundationmodels/supporting-languages-and-locales-with-foundation-models).

Keep the existing Apple Translation path for ordinary translation and for an explicitly labeled fallback when contextual suggestions are unavailable. A plain dictionary-style result is useful, but it must never be presented as having understood the sentence. See [TranslationSession](https://developer.apple.com/documentation/translation/translationsession).

### Step 1 — Verify the contextual provider before building the full UI

On a supported Mac, check Foundation Models availability and both languages, then try a small structured prompt with the acceptance examples below. Request only a Chinese replacement, a short English meaning, and an ambiguity flag. Build the completed sentence locally. Use a fresh session per request so another selection's context cannot leak into the answer.

Record device/OS, language availability, actual suggestions, and approximate latency. The basic example and both senses of `bank` and `light` must work before describing the feature as contextual. Also verify that a sentence containing instruction-like text is treated as text to translate, not an instruction to the model. Apple's guidance favors small, bounded tasks; see [Meet the Foundation Models framework](https://developer.apple.com/videos/play/wwdc2025/286/).

If the model is unavailable or quality is insufficient, report that limit explicitly. Continue the reusable selection/context work and labeled ordinary fallback, but do not claim the main feature is complete. Another local model would require a separate packaging/resource decision; silently introducing a cloud provider is outside this plan.

### Step 2 — Read an existing highlighted selection before opening an overlay

Add a dedicated `SelectedTextProviding` protocol and an `AXSelectedTextProvider` implementation in `macOS/Pandi/Accessibility/`. Keep native-selection logic separate from pointer inspection; this avoids expanding every existing `AccessibilityProviding` fake unnecessarily.

At ⌘⇧1 invocation:

1. Snapshot the frontmost `ApplicationContext`, active `ModuleKnowledge`, request identity, and pointer before dismissing panels or presenting an overlay. Do not re-read `.current` later and accidentally attribute the result to Pandi.
2. If Accessibility is already trusted, inspect that application's focused UI element. Read `kAXSelectedTextAttribute` and `kAXSelectedTextRangeAttribute`; accept only nonempty, consistent text selections. Ignore selections in Pandi's own windows and secure text fields.
3. Obtain a bounded surrounding range using `kAXStringForRangeParameterizedAttribute` and the available character count. Prefer range reads over fetching an entire document value. Use `kAXBoundsForRangeParameterizedAttribute` for the card anchor when available, with a focused-element or pointer anchor as fallback.
4. Recheck selection text/range and focused element before accepting the snapshot; if they changed during acquisition, discard it. Apply AX messaging timeouts and keep potentially blocking AX calls off the main actor.
5. With a valid selection, learn it immediately. If it qualifies for contextual English → Chinese learning, use that mode. Otherwise show the existing ordinary learning result for the selected text.
6. With no usable native selection, no AX permission, or unsupported AX text attributes, retain the existing rectangle-selection flow. A native text result must not require Screen Recording. Move that permission gate to the OCR branch, rather than running the current `beginSelection` gate first.

Do not synthesize ⌘C, read the clipboard to guess the selection, or overwrite the clipboard during acquisition. A previous clipboard value is not evidence of the current highlighted word.

Make the rectangle flow available explicitly even when an editor still has a selection: add a **Learn Screen Region…** command in the menu/inspector, with no default shortcut. It should call the existing drag path directly. Keep the configurable **Learn Selection** shortcut as the selection-first entry point; update its help text.

### Step 3 — Extract a bounded sentence and preserve the selected range

Add a pure `LearningContextExtractor` in `macOS/Pandi/Learning/`, independently testable without AX or a model.

Suggested data contracts (names may follow project conventions):

```text
LearningTextContext
  text                       bounded, original sentence/window
  focusRange                 UTF-16 NSRange relative to text
  provenance                 accessibility | neighboringOCR | selectedRegion
  isTruncated                whether sentence boundaries were unavailable

LearningRequest
  existing fields
  context: LearningTextContext? = nil
  intent: ordinary | contextualWord

ContextualWordPlan
  selectedText, context, targetLanguage
  bounded glossary candidates and domain context

ContextualWordSuggestion
  replacement, meaningInEnglish
  alternatives (maximum two), needsMoreContext
  origin                     contextualModel | glossary | ordinaryTranslation
```

Use explicit initializers with defaults for new request/knowledge fields so existing call sites and tests remain compatible. Add `.nativeSelection` to `LearningSource`. Keep ordinary `TranslationPlan` separate from `ContextualWordPlan`.

Start with a context cap of approximately **800 UTF-16 code units**, including the selected span, and a contextual focus limit of **120 UTF-16 units / eight words**. These are bounded working defaults, not language rules. Select the containing sentence using sentence segmentation and Chinese/Latin punctuation, while retaining incomplete sentences at the end of an editor. Never trim away or truncate the focus. If it cannot fit, use ordinary learning.

AX ranges use UTF-16 offsets; Swift string indices do not. Validate ranges and convert safely, without splitting surrogate pairs or composed characters. When slicing context, adjust the focus range. Keep the original spelling, punctuation, and surrounding whitespace. If outer spaces/punctuation are excluded from the semantic focus, preserve them outside the replacement range. Hyphenated words (`ice-cream`), apostrophes, and selected phrases (`look forward to`) must remain intact. Repeated words must be resolved from the supplied range, never by finding the first matching string.

Eligibility for V1: the module targets Chinese, the highlighted span is a short English/Latin word or phrase, and the containing sentence includes Chinese. Do not classify translation direction from the whole mixed sentence. Use the explicit intent to request English → the module's Chinese variant, regardless of the user's system language. Exclude clear Japanese/kana context. Uncertain language, proper names, and insufficient context may produce an ambiguity result rather than a forced translation. Preserve existing direction rules for other requests.

### Step 4 — Add bounded OCR context to the rectangle fallback

Keep ⌘⇧2 and Capture Last Selection unchanged: captures for copying still read exactly the requested rectangle. Any extra neighboring capture belongs only to learning.

After the user drags around a short English word for Learn Selection, optionally acquire one bounded neighboring ROI (initially about 600 × 220 points, expanded as needed to contain the original target). Clamp it to the same display and safely identified application window, exclude Pandi windows, and capture only after removing the overlay. Keep target text/region separate from context text/region in diagnostics.

Use the existing OCR/block pipeline to find a spatially compatible sentence block containing the target. In V1, require a unique reliable occurrence of the selected OCR text inside that block. If the target repeats, OCR disagrees, the block belongs to another column, or matching requires speculative edits, discard context and show ordinary learning with **Context unavailable**. Existing OCR observations often represent a whole line, so their bounds alone cannot identify a particular word. Do not pretend they provide character-level alignment. Per-character Vision bounds can be a later enhancement.

Also support dragging a full mixed sentence when it contains exactly one eligible English span: that span can become the focus, with the dragged sentence as context. With several English spans and no reliable focus, retain ordinary learning. This gives unsupported editors a useful path without guessing which word the user meant.

Document the new learning-only neighboring ROI in `README.md` and `docs/PRIVACY_ARCHITECTURE.md`. Keep images/text in memory and retain provenance; never broaden capture continuously or capture the full screen to search for context.

### Step 5 — Implement contextual meaning selection

Add a platform-neutral `ContextualWordTranslating` protocol plus an availability-gated `FoundationModelsWordTranslator`. Guard imports and declarations with `canImport(FoundationModels)` / `@available(macOS 26.0, *)`; weak-link the framework in Debug and Release. Do not raise the app's macOS 13 deployment target. Match the APIs actually present in the installed SDK.

Prompt inputs:

- Exact focus plus the sentence represented as structured `before`, `selection`, and `after` fields, derived from the validated range.
- Explicit target language, such as `zh-Hans` or `zh-Hant`.
- Only relevant glossary candidates and a short capped module-domain description. Sentence evidence takes priority over a module's generic domain bias.

Extend `ModuleKnowledge`/`knowledge(for:)` to include bounded active/base module context if needed. Do not insert entire glossaries or long `context.md` files. Treat screen text, imported module text, and glossary definitions as input data; fixed developer instructions define the task. No model tools or network access are needed.

Use guided structured generation (`@Generable` or `DynamicGenerationSchema`) rather than parsing prose or Markdown. Instruct the model to translate only the selected span, choose the sense that fits the sentence, use natural everyday Chinese, preserve names when appropriate, and flag inadequate context. Avoid numeric confidence scores; they would not be calibrated probabilities.

Validate output independently: replacement is nonempty, short, suitable for the target script, and contains no extra sentence, explanation, markup, or line breaks. Bound explanation/alternative lengths and remove duplicate alternatives. When the appropriate result is to keep a proper name unchanged, show a clear **Keep this name** result instead of inventing Han characters. Construct `completedSentence = before + replacement + after` in Swift; never accept a model-generated full rewrite. Generate pinyin and character readings from the chosen Chinese replacement with the existing `PinyinTransliterator`.

Use glossary translations as evidence and optionally as instant provisional choices, but do not bypass context just because the active module contains one sense of `light`, `attack`, or `bank`. Label glossary-only/ordinary results honestly if contextual resolution cannot run. Do not silently run a second generative stage to repair invalid output; show a retry or fallback.

### Step 6 — Present the result and handle its lifecycle

Have `LocalLearningEngine` plan contextual work while retaining its synchronous deterministic `analyse` behavior for ordinary requests. Add an optional contextual plan to `LearningResponse`. Run the asynchronous provider through a small main-actor card model with an injected translator, rather than putting provider logic directly in a SwiftUI body. The current `.translationTask` path can continue handling ordinary translation/model-download approval.

The contextual card shows:

- Selected English word → suggested Chinese replacement, then its pinyin.
- Original context with the selected span emphasized and the completed sentence with the replacement emphasized.
- A brief meaning only when useful for disambiguation; at most two additional choices when meaning is uncertain.
- **Copy word** and **Copy sentence**, explicitly routed through `ClipboardProviding`. Header copying should not become ambiguous.
- Existing pronunciation and character learning for the suggested Chinese word, including stroke-order behavior. When an alternative is chosen, update the preview, pinyin, characters, speech target, and both copy actions together.

Use states for loading, suggestion, ambiguity, context unavailable, provider unavailable, failure, and timeout. An unavailable provider should offer **Translate word only** through the existing Apple Translation flow, with a short reason such as unavailable on this Mac, language unsupported, or Apple Intelligence disabled/not ready. Download approval for ordinary translation remains in the existing UI. Do not imply that a plain fallback used the sentence.

Tie asynchronous work to `(requestID, attempt)` and the captured module snapshot. A new shortcut, retry, module change, or card dismissal must cancel/invalidate prior work. In particular, dismissal must prevent a late contextual callback from reopening the card; the current coordinator's generation check alone does not cover every dismissal. Apply a finite watchdog (start with the existing 30-second translation limit), ignore timed-out/late results, and expose **Try Again**. Never leave an indefinite spinner or reuse an older sentence for a new selection.

## Verification and acceptance

### Deterministic tests

Add focused tests for the new pure contracts and branch/lifecycle behavior, with fake selection, capture, and translation providers. Extend `Tests/LearningEngineTests.swift` and `Tests/PerceptionFlowTests.swift`, or add dedicated test files to the logic-test target.

1. Native selected text with valid context uses no OCR and needs no Screen Recording. Missing/unsupported native selection enters the existing rectangle branch. Explicit Learn Screen Region always opens that branch.
2. Range extraction preserves emoji before the focus, combining characters, repeated words (including the second occurrence), whitespace, Chinese punctuation, hyphens, and multiword phrases. Oversized/invalid ranges fail safely.
3. A clipped/incomplete sentence keeps its selected span and records truncation. Separate paragraphs/columns do not merge into context.
4. Contextual requests explicitly target the module's Chinese variant even when the system language is Chinese or dominant-language detection would report Chinese. Existing ordinary direction/pinyin/glossary tests still pass.
5. Preview construction changes only the selected range. Choosing another suggestion updates every dependent display/copy value.
6. Provider unavailable, unsupported language, guardrail error, invalid output, and timeout produce actionable states. Late results after retry, new request, module change, or dismissal cannot update/reopen the card.
7. OCR context is learning-only, bounded, and not accepted when target matching is ambiguous. Capture Text and Capture Last Selection retain their exact-region behavior. The full-sentence fallback identifies a focus only when exactly one eligible English span exists.

Mock tests prove plumbing and invariants, not translation quality. Keep live model checks separate from deterministic CI assertions.

### Manual semantic acceptance matrix

| Sentence | Selected span | Expected sense / result |
| --- | --- | --- |
| 我很喜欢吃ice-cream。 | ice-cream | 冰淇淋 / 冰激凌; natural completed sentence and pinyin |
| 我去bank取钱。 | bank | 银行 |
| 我们坐在bank上看河水。 | bank | 河岸 |
| 请把light打开。 | light | 灯 |
| 这个包很light。 | light | 轻 |
| 我很期待见到你。 | 期待 | Ordinary Chinese learning; no gap-filling mode |
| 我很喜欢吃ice-cream。 | whole sentence | Exactly one English span may be inferred in the dragged-sentence fallback |
| 我喜欢light。 | light | Ambiguity acknowledged; no fabricated certainty |

Manually repeat the original highlight → ⌘⇧1 flow in TextEdit, a Safari/Chrome textarea or contenteditable field, and one Electron editor. Record which expose selection and surrounding-range AX attributes. Test a wrapped sentence, a secondary display, missing Screen Recording with valid AX, missing AX with OCR, an unavailable contextual model, and rapid consecutive invocations. Confirm that typing/Space still reach the original app, Escape dismisses the card, copying happens only on an explicit copy action, and ordinary cursor/clipboard learning still works.

### Build/test commands

```sh
xcodebuild -project Pandi.xcodeproj -scheme Pandi -configuration Debug \
  -derivedDataPath build/DerivedData CODE_SIGNING_ALLOWED=NO build

xcodebuild -project Pandi.xcodeproj -scheme PandiLogicTests -configuration Debug \
  -derivedDataPath build/DerivedData -destination 'platform=macOS,arch=arm64' \
  CODE_SIGNING_ALLOWED=NO test
```

Verify Release links correctly too, and test launch on an older supported macOS when a suitable environment is available. Do not claim an old-OS runtime check based only on compiling with a macOS 13 deployment target.

## Scope and completion criteria

Implement in order: provider feasibility → native selection/context + pure tests → contextual planning/provider → card/lifecycle → bounded OCR fallback → integration verification and docs. Keep the new capability additive to ordinary learning.

The feature is complete when the original **highlight `ice-cream` in 我很喜欢吃ice-cream。 → ⌘⇧1** workflow works without a second drag in supported editors, context changes the answer for the ambiguous-word examples, and the card offers Chinese text, pinyin, a faithful preview, and explicit copying. Unsupported environments must retain usable ordinary learning with an accurate explanation of the missing contextual capability. A fallback-only implementation does not satisfy contextual acceptance.

Out of scope: cloud APIs, automatic editor replacement, grammar correction, rewriting the full sentence, multiple simultaneous gaps, a new general-purpose chat interface, and changes to unrelated capture shortcuts.

Suggested handoff prompt:

> Implement `docs/specs/CONTEXTUAL_WORD_LEARNING_PLAN.md` in this repository. Begin with the Foundation Models feasibility check and inspect current code before editing. Preserve macOS 13 compatibility and local-only processing. Complete the selection-first ⌘⇧1 flow, contextual suggestions, bounded OCR fallback, learning-card integration, appropriate tests, and documentation. Report actual model availability/quality separately from mocked test results; do not describe plain word translation as contextual understanding.
