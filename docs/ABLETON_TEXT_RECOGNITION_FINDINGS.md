# Ableton text recognition findings

This document is intentionally a test log, not a claim of OCR support. Pandi OCR was not exercised against Live during the 2026-09-25 session because the debug app could not be inspected after launch.

## Environment

| Field | Value |
|---|---|
| macOS | 15.7.7 |
| Ableton Live version | Live 12.4.6 Suite |
| Pandi build | Build 5 baseline `e11ae9a` |
| Displays/scaling | Not tested |

## Test matrix

| UI element | AX text available | OCR required | OCR accuracy | Target isolation quality | Typical capture region | Notes |
|---|---:|---:|---|---|---|---|
| Info View | — | — | Not tested | Not tested | 600 × 220 above pointer | |
| Menus | — | — | Not tested | Not tested | 600 × 220 above pointer | |
| Context menus | — | — | Not tested | Not tested | 600 × 220 above pointer | |
| Tooltips | — | — | Not tested | Not tested | 600 × 220 above pointer | |
| Browser labels | — | — | Not tested | Not tested | 600 × 220 above pointer | |
| Device labels | — | — | Not tested | Not tested | 600 × 220 above pointer | |
| Parameter labels | — | — | Not tested | Not tested | 600 × 220 above pointer | |
| Status/help text | — | — | Not tested | Not tested | 600 × 220 above pointer | |
| Dialog boxes | — | — | Not tested | Not tested | 600 × 220 above pointer | |

## What to record

Record the visible text, pointer location relative to the text, the selected text, the observation boxes, and whether unrelated nearby labels were included. Note Retina scale, display placement, and whether the ROI was clamped by the display or Ableton window.

## Test session notes — 2026-09-25

- No OCR capture, Text Sniper capture, or Target Mode selection was performed in Live. All recognition rows above remain untested.
- The open Live Set was titled `Untitled`; it was not saved, and no library items were changed.
- Pandi's debug app appeared in the running-app list after launch from Finder, but its window could not be attached to or inspected by the UI automation session. This blocks the end-to-end OCR checks; it does not indicate an OCR failure.
