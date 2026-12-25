# Privacy architecture

Pandi is local-first by construction.

## Allowed data flow

```text
On-screen UI → macOS Accessibility APIs → in-memory diagnostic result
On-screen UI → bounded or user-selected ScreenCaptureKit image → local Vision OCR → in-memory text result
Recognized text → clipboard (Shift–Command–2 only)
Clipboard text → learning card (Learn Clipboard only, when chosen from the menu or inspector)
Recognized text → on-device language detection, pinyin, glossary lookup → learning card
Highlighted text + bounded surrounding sentence → on-device Foundation Models (macOS 26+) → contextual word suggestion
Learn Screen Region → exact user-selected ROI → optional bounded same-window ROI → local Vision OCR → contextual word suggestion
Recognized text → Apple Translation framework (on device, macOS 15+) → learning card
Clicked Han character → installed macOS Mandarin voice → local audio playback
Clicked Han character → bundled stroke graphics → native stroke-order animation
```

Pandi makes no network requests. It does not use cloud AI, analytics, telemetry, accounts, or a server. Apple's Translation framework translates on device; if a language pair is not installed, the card offers a download, and macOS (not Pandi) fetches the language model only after the user confirms.

## Screen capture constraints

- Capture occurs only after an explicit shortcut/action.
- Learn Selection first reads an existing highlighted span and a bounded text range through Accessibility when the frontmost app exposes them; this path does not need Screen Recording.
- If native selection context is unavailable, Learn Selection can capture the exact user-drawn region, then optionally one bounded neighboring ROI in the same identified app window to find a Chinese sentence. Pandi reads no other screen area; the bounded sentence stays in memory for the active learning card and is released when that card closes.
- The automatic region is 600 × 220 points, positioned primarily above the pointer. Dragged selections capture exactly the selected rectangle.
- The automatic region is clamped to the current display and constrained to the window under the pointer when that window can be identified safely.
- macOS 14 and newer use ScreenCaptureKit single-frame capture; a CoreGraphics compatibility path is retained for macOS 13 only.
- The image is passed directly to Vision and kept only in memory. The debug UI may hold the last image while the app is running; it is never written to disk by Pandi.
- There is no continuous capture and no screenshot archive. Selected text and sentence context stay in memory for the active card and are never persisted.

While a learning card is open, Pandi watches key presses only to notice Escape and close the card. Keys are not recorded, and they still reach the app you are typing in. Automatic captures around the pointer leave Pandi's own windows out, so the card is never read back as on-screen text.

## Logging

Debug logging is off by default. When enabled, AX/OCR diagnostics go to the unified log (subsystem `com.pandi.inspector`) and all recognized text is marked `privacy: .private`, so it is redacted unless a developer enables private data on their own machine. Pandi does not persist activity logs or inspected text.

## Future boundary

Any future Max for Live bridge must use localhost only. Additional model integrations must remain optional and must not turn local screen context into a cloud upload.
