# Ableton Accessibility findings

This document is intentionally a test log, not a list of assumed capabilities. A read-only inspection of Live's Accessibility tree was completed on 2026-09-25. Pandi's own cursor extraction was not verified because the debug app could not be inspected after launch.

## Environment

| Field | Value |
|---|---|
| macOS | 15.7.7 |
| Ableton Live version | Live 12.4.6 Suite |
| Pandi build | Build 5 baseline `e11ae9a` |
| Displays/scaling | Not tested |

## Test matrix

Record one row per UI element after testing with the inspector.

| UI element | AX role | Title available | Value available | Description available | Hierarchy useful | Reliable under pointer | Notes |
|---|---|---:|---:|---:|---:|---:|---|
| Transport controls (Live AX snapshot) | checkbox / slider edit field | Yes | Yes | Yes | Yes | Not tested through Pandi | Link exposes value `0`, ID `Transport.AbletonLink`, and help; Tempo exposes value `120`, details `120.00`, ID `Transport.Tempo`, and help; time-signature fields expose `4`/`4`. |
| Browser and Session headers (Live AX snapshot) | text field / outline / row | Yes | Yes | Yes | Yes | Not tested through Pandi | Search field, Browser Sidebar, sample list, track title-bar fields, and their help text are present in Live's tree. |
| Browser | Not tested | — | — | — | — | — | |
| Track name | Not tested | — | — | — | — | — | |
| Track volume/pan | Not tested | — | — | — | — | — | |
| Mute / Solo / Arm | Not tested | — | — | — | — | — | |
| Clip / Scene | Not tested | — | — | — | — | — | |
| Transport / Tempo | Not tested | — | — | — | — | — | |
| Device title | Not tested | — | — | — | — | — | |
| Device parameter | Not tested | — | — | — | — | — | |
| Arrangement View | Not tested | — | — | — | — | — | |
| Session View | Not tested | — | — | — | — | — | |
| Clip View | Not tested | — | — | — | — | — | |
| Device View | Not tested | — | — | — | — | — | |
| Info View | Not tested | — | — | — | — | — | |
| Menus / context menus | Not tested | — | — | — | — | — | |
| Tooltips | Not tested | — | — | — | — | — | |
| Browser text | Not tested | — | — | — | — | — | |
| Status/help text | Not tested | — | — | — | — | — | |
| Dialogs / preferences | Not tested | — | — | — | — | — | |

## Interpretation rules

Use AX text only when it is visibly the intended target. If AX returns a generic container, empty text, or unrelated hierarchy, mark OCR as required rather than treating the result as support.

## Test session notes — 2026-09-25

- Open Live Set was titled `Untitled`; no clips or library items were changed, and the set was not saved.
- Live 12.4.6 exposes structured Accessibility roles, values, identifiers, and help text for transport controls, browser controls, and track headers.
- This was a direct read-only inspection of Live's Accessibility tree. Pandi's inspector did not remain available through the UI automation session, so cursor-under-pointer extraction and its provenance were not verified.
