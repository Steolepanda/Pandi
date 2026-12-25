# Development notes

## Workflow

Build the Xcode project, grant permissions, and run the manual Ableton matrix in the findings documents. Use the debug UI to record actual observed behavior; do not fill findings from assumptions.

The app is intentionally a diagnostic prototype. Keep responsibilities small and preserve explicit coordinate conversions. The perception layer (confidence-aware bilingual OCR ranking, CJK-aware joining, AX normalization, parameter-value resolution, provenance, diagnostics) is unchanged from Build 4. Build 5 adds the learning loop on top of it using only on-device frameworks. Do not add a Max for Live device, cloud AI, or network service without revisiting `PRIVACY_ARCHITECTURE.md`.

Platform access goes through `AccessibilityProviding`, `ScreenCapturing`, and `TextRecognizing`. `PerceptionFlowTests` drives `CursorContextResolver` and the capture pipeline with fakes; add a test there with the recorded snapshot/observations whenever a real Ableton case misbehaves. The project builds in the Swift 6 language mode with complete concurrency checking and should stay warning-free.

The main result model is `CursorContext`. It keeps semantic fields separate: `primaryText`, `displayValue`, `helpText`, `rawValueDescription`, source/provenance, confidence, and diagnostics. `CursorContextResolver` is AX-first, falls back to bounded OCR for generic or empty AX results, and uses micro OCR only for parameter-like controls with usable bounds.

Run the deterministic logic tests with:

```sh
xcodebuild -project Pandi.xcodeproj -scheme PandiLogicTests -configuration Debug \
  -derivedDataPath build/DerivedData \
  -destination 'platform=macOS,arch=arm64' \
  CODE_SIGNING_ALLOWED=NO test
```

## Manual test sequence

1. Launch Pandi and confirm the Accessibility badge becomes green after permission is granted.
2. Confirm Screen Recording is requested only when OCR is needed; Target Mode reports a useful permission state if it is unavailable.
3. With Ableton frontmost, move over an exposed control and press Option–Space.
4. Verify the inspector separates primary text, display value, help text, raw AX value, and source.
5. Move over Info View text, menus, context menus, tooltips, browser labels, device labels, parameter labels, status text, and dialogs.
6. Compare the returned text with the red OCR boxes and grouped OCR blocks in the diagnostic image.
7. Press Shift–Command–2, drag a rectangle around one line, several lines, and an entire paragraph, then verify the clipboard text, that the inspector source is `targetOCR`, and that the selection bounds are visible in diagnostics.
8. Repeat on a secondary display and press Escape before releasing the mouse.
9. Highlight `ice-cream` in `我很喜欢吃ice-cream。` in TextEdit and a browser editor, then press Shift–Command–1. Check the selected word, Chinese context, pinyin, completed-sentence preview, and both copy actions. Verify that native selection works without Screen Recording and unsupported AX editors fall back to the region overlay.
10. On macOS 26 with Apple Intelligence available, verify both meanings of `bank` and `light`, the ambiguous `我喜欢light。` case, an instruction-like sentence, and actual response latency. Record model availability and live semantic results separately from mocked tests. On older macOS, verify the card explains the unavailable contextual provider and offers word-only translation.
11. Drag the card by its header (the grip next to the module badge) and confirm it follows the pointer, stays on screen, and keeps the position you chose when the next result arrives in the same card.
12. Point at a character in the card's **Characters** row and confirm the detail panel shows a short English meaning; characters that belong to a glossary match should also show the module's definition.
13. Repeatedly learn the same text (Option–Space twice) and confirm the on-device translation appears without leaving "Translating on device…" on screen. If it does stall, confirm the card reports it and the **Try Again** button recovers.
14. With a learning card open over Live (or TextEdit), type and press Space: the keys must reach the app, not the card, including after clicking a chip. Escape closes the card when Accessibility is granted.
15. Learn text with polyphonic characters (音乐制作, 调制, 银行, 长度) and confirm the pinyin line, the chips, and the "in 银行 · alone: xíng" detail line. Clicking 行 should speak 银行.
16. Without Accessibility, press Option–Space; without Screen Recording, press Shift–Command–2: each shows a short message at the bottom of the screen even with the inspector closed. Choose **Learn Clipboard** with Chinese text on the clipboard and with an empty clipboard.
17. Leave a card open, point at text just below it, and press Option–Space: the OCR result must come from the app, never from the card.
18. Click a character chip and confirm Mandarin pronunciation and stroke order. Click the same character again, quickly switch characters, replay the animation, and close the card during playback. Confirm speech stops on dismissal and a new learning result clears the previous selection. Check simplified and traditional characters, a character outside the stroke dataset, and Reduce Motion.
19. Record the exact Ableton version, macOS version, display arrangement, scaling, and result in the findings documents.

## Coordinate testing

Test the primary display, a display arranged above/below the primary display, Retina and non-Retina scaling, and a pointer near each display edge. Verify that the bounded ROI remains on the intended display and that OCR boxes align with the visible text.

## Known prototype limitations

- Shortcuts are Option–Space (learn under cursor), Shift–Command–1 (learn highlighted text or a region), and Shift–Command–2 (capture text); they are defined in `ShortcutDefinition.defaults`. **Learn Screen Region…** is available from the menu and inspector without a default shortcut. Learn Under Cursor can be moved to Control–Option–Space or Shift–Option–Space (`LearnUnderCursorShortcut`, persisted in `PandiSettings`); a free-form shortcut recorder does not exist yet.
- OCR recognition languages default to English (`en-US`), French (`fr-FR`), Simplified Chinese (`zh-Hans`), and Traditional Chinese (`zh-Hant`) with Vision language detection enabled; there is not yet a preferences UI.
- Pinyin comes from `CFStringTokenizer`'s word segmentation (`kCFStringTokenizerAttributeLatinTranscription`), with the zh-Hans or zh-Hant dictionary chosen by `HanVariant`. A segmentation mistake can still produce a wrong reading. A character that appears more than once in the breakdown keeps the reading of its first occurrence, and a word whose reading cannot be split unambiguously falls back to isolated readings for its chips.
- Option–Space is also the default shortcut of ChatGPT, Raycast, and Alfred. Carbon hot keys do not report a conflict with another app, so the inspector can show "registered" while both apps respond; the inspector's Learn Under Cursor picker is the way out.
- The debug window retains the most recent in-memory capture while open so the boxes can be inspected.
- Shared builds use ad-hoc signing; an ignored local configuration can select your Apple Development certificate. CI builds with `CODE_SIGNING_ALLOWED=NO`.

## Offline stroke resources

`Tools/generate_han_strokes.py` verifies the upstream graphics SHA-256, copies the source unchanged, and builds a byte-offset index. `HanStrokeStore` performs indexed reads on an actor and decodes only the selected character; `HanStrokeAnimationView` clips animated median paths to their stroke outlines. The data adds about 30 MB to the app. See `THIRD_PARTY_NOTICES.md` and the bundled `ARPHICPL.txt` for attribution and redistribution terms.

## Local code signing

`Config/Signing.xcconfig` supplies portable ad-hoc signing defaults for the app
and tests. For a stable development signature, create
`Config/LocalSigning.xcconfig` (ignored by Git) with:

```xcconfig
CODE_SIGN_IDENTITY = Apple Development
CODE_SIGN_STYLE = Automatic
DEVELOPMENT_TEAM = YOUR_TEAM_ID
```

Replace the placeholder with your own team identifier. Keep signing overrides,
certificates, provisioning profiles, and account details out of source control.
