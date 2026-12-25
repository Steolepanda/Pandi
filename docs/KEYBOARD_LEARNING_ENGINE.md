# Keyboard learning engine

## Input contract

`TypingContextSnapshot` contains `documentContextBeforeInput`, `documentContextAfterInput`, `selectedText`, and `documentIdentifier`. It is a short-lived value passed to `TypingContextAnalyzer`; the core has no API that persists source sentences. The analyzer bounds context to a recent window, requires Han text in the same available context, skips a small list of common Pinyin syllables, rejects likely URL/email boundaries, and returns only an exact active-module, inherited-module, or curated General glossary match.

The implementation ranks candidates near the cursor and prefers the longer phrase when two matches end at the same position. Exact phrase lookup runs before common inflection normalization. It returns the original expression, a UTF-16 replacement range, dictionary meaning, a short in-context example, Pinyin from the existing Foundation transliterator, alternatives, confidence, source module, and the source snapshot. Confidence is a deterministic lookup/rule score; it is not a calibrated probability.

The starter General vocabulary is a small manually curated list in `BuiltInGlossaries.general`, not a machine-generated corpus. It covers the supplied acceptance examples and a few everyday terms and verbs. It includes common ambiguous alternatives such as 海滩 / 海边 and 中文 / 汉语. The music module continues to own specialist entries such as `track`; its glossary is preferred over inherited General entries. Grammatical phrases such as `went to` → `去了` include an explanation that the suggestion is contextual and not a universal word-for-word correction.

## User control and modes

- **Assist** is the default and immediately shows the Chinese expression, Pinyin, and meaning.
- **Challenge** conceals the answer after a word has been encountered more than once. Reveal records help; **I knew it** records a recall event separately.
- **Adaptive** uses deterministic history: words with sufficient recall/mastery may be concealed, while words whose help requests outnumber successful recalls remain visible for additional exposure.

Suggestions never change host text automatically. Learn & Replace, Reveal, Save, Ignore, alternatives, and recall actions are explicit. Acceptance does not count as successful recall. The review queue stores saved vocabulary and event counts, not sentences. The simple review interval schedule is a local hint, not a validated spaced-repetition algorithm.

## Pinyin input

Pinyin composition is a small exact lookup table for common syllables and phrases (`wo`, `hen`, `xihuan`, `chi`, `ni`, `xuexi`, and similar). Composition is shown as marked text; the user selects a candidate to commit. Unknown romanization can be committed as Latin text. Add vocabulary through the focused `PinyinCompositionEngine` interface rather than expanding the keyboard view. A later production IME can replace this provider behind the same UI boundary.

## Replacement guard

The planner compares the complete bounded snapshot and document ID with the suggestion snapshot and validates the original range using `NSString`/UTF-16 indexing. A selected replacement is allowed only while the exact phrase remains selected. Otherwise the keyboard calculates a cursor move using Swift `Character` boundaries, moves the proxy cursor, and verifies the target suffix and available following context before deleting. The original expression's grapheme count bounds deletion. If the proxy returns incomplete context or changes while the keyboard moves, replacement is disabled or cancelled. There is no Undo operation because the extension cannot reliably verify arbitrary later host edits.

The platform does not promise identical text-proxy behavior in every host app. `UITextDocumentProxy` exposes limited context around the insertion point, and hosts can return nil or change behavior by field type. Pandi therefore suppresses a suggestion if the necessary context, identifier, selection, or post-move verification is unavailable. See Apple's [text interaction guidance](https://developer.apple.com/documentation/uikit/handling-text-interactions-in-custom-keyboards) and [`UITextDocumentProxy`](https://developer.apple.com/documentation/uikit/uitextdocumentproxy).

## Current scope

The engine is offline and deterministic. It does not translate unknown phrases, perform semantic language-model ranking, infer general grammar, or distinguish every proper name. It handles a small set of known phrases and aliases, with URL/email filtering and a compact Pinyin exclusion list. French is represented in settings as a future source language; current lexical data and code-switch detection are English-first. Punctuation and surrounding text remain outside the replacement range.
