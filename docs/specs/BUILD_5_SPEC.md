You are working on **Pandi**, a privacy-first macOS utility written in Swift/Xcode.

The current starting point is **Pandi v04 / Build 4**.

Build 4 has a working perception system:

- Accessibility-first cursor context extraction
- bounded OCR fallback
- Target Mode / screenshot-style text selection
- structured `CursorContext`
- OCR block grouping
- display-value resolution
- Chinese/English/French OCR handling
- diagnostics
- global keyboard shortcuts
- local-only operation
- no network dependency

Real-world Ableton Live testing is now sufficiently successful:

- normal cursor mode usually works
- some edge cases remain imperfect
- Target Mode is reliable enough to recover difficult text
- therefore **do not spend this build trying to perfect Ableton OCR**

The goal of Build 5 is to turn Pandi from an Ableton-specific prototype into a **general screen-aware language-learning platform with modular domain knowledge**.

The architecture should support:

- Music Production / Ableton now
- Magic: The Gathering later
- arbitrary future learning domains
- global screenshot-to-text functionality independent of any application

This is primarily an architectural groundwork build.

Do not attempt to implement every future learning feature now.

The most important outcome is that the architecture after Build 5 can support those future features cleanly without another major rewrite.

---

# 0. Product direction

Pandi should now be considered:

> A private, on-device, screen-aware language-learning companion for macOS, with reusable perception tools and installable domain-specific learning modules.

Pandi is **not an Ableton-only application**.

Ableton Live / Music Production is the first specialised domain.

Future domains include at least:

- Magic: The Gathering
- other games
- MRI / NMR
- windsurfing
- cinema
- cooking
- other user-created topics

The architecture must therefore clearly separate:

```text
PERCEPTION

from

LANGUAGE / LEARNING

from

DOMAIN KNOWLEDGE

from

APPLICATION-SPECIFIC INTEGRATIONS
```

---

# 1. High-level architecture

Refactor toward approximately:

```text
Pandi
│
├── App Core
│   ├── app lifecycle
│   ├── menu bar
│   ├── settings
│   ├── launch at login
│   └── global commands
│
├── Perception Core
│   ├── AX capture
│   ├── OCR capture
│   ├── Text Sniper
│   ├── Target Mode
│   ├── cursor context
│   └── diagnostics
│
├── Capture Pipeline
│   ├── capture request
│   ├── capture source
│   ├── OCR
│   ├── structured result
│   └── result actions
│
├── Clipboard Service
│
├── Learning Core
│   ├── currently mostly interfaces / models
│   ├── future translation
│   ├── future pinyin
│   ├── future explanations
│   ├── future vocabulary memory
│   └── future spaced repetition
│
├── Module System
│   ├── ModuleManager
│   ├── module manifests
│   ├── glossary
│   ├── contextual knowledge
│   ├── module persistence
│   └── module validation
│
├── Built-in Modules
│   ├── General
│   └── Music Production
│
└── Future Integrations
    ├── Ableton semantic bridge
    ├── Max for Live
    ├── Magic card parser
    └── etc.
```

Exact filenames/types may differ.

The important requirement is **separation of responsibility**.

Do not create one giant controller.

---

# 2. Preserve Build 4 functionality

Do not regress:

- normal cursor capture
- Accessibility-first lookup
- OCR fallback
- Target Mode
- screenshot-region selection
- `CursorContext`
- OCR confidence
- OCR bounds
- display-value resolution
- raw AX value preservation including `0`
- diagnostic information
- OCR language support
- existing shortcuts
- privacy behaviour

Build 5 is an incremental refactor and expansion.

Before changing architecture, understand the existing code.

Move working code only when there is a clear architectural reason.

Do not rewrite stable algorithms unnecessarily.

---

# 3. Global Text Sniper

This is a major Build 5 requirement.

Target Mode currently behaves similarly to screenshot-based text selection.

Generalise the selection/capture mechanism into a reusable **Text Sniper** feature.

Text Sniper must work:

- when Ableton Live is not running
- inside any normal macOS application
- on websites
- in Finder
- in PDFs visible on screen
- in images visible on screen
- in non-selectable UI
- anywhere Screen Recording permission allows Pandi to capture

The feature must be application-agnostic.

---

# 4. Text Sniper interaction

Provide a global shortcut for something equivalent to:

```text
Shift–Command–2
```

Preserve existing shortcuts if already assigned differently unless migration is straightforward.

Interaction:

```text
Hotkey
↓
crosshair / region-selection overlay
↓
user drags rectangle
↓
Pandi captures selected screen region
↓
local Vision OCR
↓
recognised text
↓
macOS clipboard
↓
optional small unobtrusive confirmation
```

The clipboard operation is mandatory.

Example:

```text
User selects:

振荡器频率

Clipboard becomes:

振荡器频率
```

No additional formatting should be inserted unless explicitly configured later.

---

# 5. Text Sniper and Target Mode must share infrastructure

Do NOT maintain two unrelated screenshot-region systems.

Create one reusable region-selection/capture pipeline.

Conceptually:

```swift
enum CaptureIntent {
    case clipboard
    case cursorContext
    case learning
}
```

Exact API is up to you.

Possible conceptual flow:

```text
RegionSelectionController
        ↓
ScreenCaptureService
        ↓
OCRService
        ↓
OCRCaptureResult
        ↓
CaptureIntent handler
```

Then:

```text
Text Sniper:
OCRCaptureResult → ClipboardService

Target Mode:
OCRCaptureResult → CursorContext pipeline

Future Learn Selection:
OCRCaptureResult → LearningEngine
```

Avoid duplicated OCR logic.

---

# 6. Introduce a generic CaptureRequest

Design a reusable request model so future features do not need to know capture implementation details.

For example:

```swift
struct CaptureRequest {
    let source: CaptureSource
    let intent: CaptureIntent
    let moduleID: ModuleID?
}
```

Possible sources:

```swift
enum CaptureSource {
    case cursor
    case selectedRegion
    case accessibility
}
```

Do not overengineer this exact API.

The architectural goal is:

> Capture mechanism and capture purpose should be decoupled.

---

# 7. Generic capture result

Introduce a reusable capture result rather than passing raw strings everywhere.

Conceptually:

```swift
struct TextCaptureResult {
    let text: String
    let confidence: Float?
    let bounds: CGRect?
    let source: CaptureSource
    let timestamp: Date
    let applicationContext: ApplicationContext?
    let diagnostics: CaptureDiagnostics?
}
```

Potential future fields may include:

- OCR blocks
- language hints
- selected module
- screen
- frontmost application
- semantic AX information

Do not fill models with speculative properties that are not useful yet.

But design them so future extension is straightforward.

---

# 8. ClipboardService

Create an explicit clipboard abstraction.

For example:

```swift
protocol ClipboardProviding {
    func copy(_ text: String) throws
}
```

Production implementation uses `NSPasteboard.general`.

Benefits:

- testability
- separation from capture
- future clipboard history if desired
- no hard-coded pasteboard calls throughout the codebase

Text Sniper should use this service.

---

# 9. Clipboard behaviour

Text Sniper should:

1. OCR the selected area.
2. Trim obvious leading/trailing whitespace.
3. Preserve internal line breaks when OCR detects multiple lines.
4. Copy the result.
5. Avoid modifying the clipboard when OCR finds no usable text.
6. Report failure unobtrusively.

Do not:

- save screenshot files
- upload screenshots
- add rich text
- automatically translate
- alter original text
- insert pinyin

Text Sniper is a simple:

```text
SCREEN → OCR → CLIPBOARD
```

tool.

---

# 10. Text Sniper confirmation HUD

Add a small optional visual confirmation.

Examples:

```text
Copied: 振荡器频率
```

or:

```text
Text copied
```

Requirements:

- disappears automatically
- does not steal keyboard focus
- does not interrupt the user's current application
- should not become the active application if avoidable
- should not block another capture
- long OCR text should be truncated visually, not in the clipboard
- no modal alert

Make confirmation configurable eventually.

For this build, default ON is reasonable.

---

# 11. Failure feedback

Possible failures:

```text
No text detected
Capture permission unavailable
OCR failed
Shortcut unavailable
Clipboard write failed
```

Present them unobtrusively.

Do not use modal alerts for normal capture failures.

Diagnostics can contain more detail.

---

# 12. Pandi as a menu-bar application

Pandi should now behave naturally as a persistent utility.

Add / improve a macOS menu-bar item.

Suggested menu structure:

```text
🐼 Pandi

Current Module
  ✓ 🐼 General
    🎛 Music Production

────────────

Capture
  Learn Under Cursor
  Text Sniper…

────────────

Modules…
Settings…
Diagnostics…

────────────

Launch at Login     ✓
Quit Pandi
```

Exact layout can be adjusted for macOS conventions.

Do not overload the menu.

---

# 13. Pandi must keep working with no normal window open

The application should function as a utility:

```text
launch
↓
menu-bar icon remains active
↓
global shortcuts available
↓
no main window required
```

Opening Inspector / Settings should be optional.

Closing those windows must NOT quit Pandi.

---

# 14. Launch at Login

Add native macOS Launch at Login support.

Use the current appropriate Apple API supported by the project's deployment target.

Avoid legacy hacks such as manually creating LaunchAgents unless genuinely required by deployment constraints.

Expose:

```text
Launch Pandi at Login
```

in Settings and/or menu bar.

Persist the user's choice using the system mechanism.

Handle errors visibly in diagnostics.

---

# 15. Learning Module architecture

Implement the groundwork for Pandi **Learning Modules**.

Do not hard-code application modes such as:

```swift
if mode == "Ableton" ...
else if mode == "Magic" ...
```

Create a scalable module system instead.

Initial built-in modules:

```text
🐼 General
🎛 Music Production
```

Future:

```text
🃏 Magic: The Gathering
```

Later arbitrary additional modules.

---

# 16. Terminology

Use:

**Learning Module**

rather than:

- Mode
- Profile
- Plugin

internally and in UI unless another term is required technically.

A module defines the knowledge context used to interpret language.

---

# 17. Module identity

Use stable identifiers.

For example:

```swift
struct ModuleID: Hashable, Codable, Sendable {
    let rawValue: String
}
```

Examples:

```text
general
music-production
magic-the-gathering
```

Avoid identifying modules only by display name.

Display names may change or be localised.

---

# 18. LearningModule model

Create a clear domain model.

Something conceptually similar to:

```swift
struct LearningModule: Identifiable, Codable {
    let id: ModuleID
    let name: String
    let icon: String
    let version: String
    let description: String

    let glossary: [GlossaryEntry]
    let context: ModuleContext?

    let isBuiltIn: Bool
}
```

Exact representation is your choice.

Avoid coupling the pure data model directly to SwiftUI.

---

# 19. Module manifest

Design modules around a manifest.

For example:

```json
{
    "schemaVersion": 1,
    "id": "music-production",
    "name": "Music Production",
    "version": "1.0.0",
    "icon": "🎛",
    "description": "Music production, synthesis, mixing and Ableton terminology.",
    "supportedSourceLanguages": [
        "en",
        "zh-Hans",
        "zh-Hant",
        "fr"
    ],
    "targetLanguage": "zh-Hans"
}
```

Do not consider this exact schema mandatory.

Define a schema that can evolve.

Include an explicit:

```text
schemaVersion
```

from the beginning.

---

# 20. External module package format

Prepare for modules that are not compiled into the app.

Use a package/folder format such as:

```text
Music Production.pandi-module/
    manifest.json
    glossary.json
    context.md
```

Potential future:

```text
examples.json
rules.json
assets/
```

Do not implement arbitrary executable code inside modules.

Modules should be **data packages**, not dynamically loaded executable binaries.

This is important for:

- security
- maintainability
- privacy
- future sharing
- sandbox compatibility

---

# 21. Module security

Imported modules must NEVER be allowed to:

- execute arbitrary code
- launch shell commands
- access arbitrary files
- perform networking
- modify the application binary
- load unsigned native plugins

Treat modules strictly as validated data.

Reject malformed modules gracefully.

---

# 22. ModuleManager

Introduce a central module manager.

Responsibilities:

```text
load built-in modules
discover installed modules
validate manifests
activate module
disable module
delete removable modules
import module
persist active module
provide module metadata
```

Possible API:

```swift
@MainActor
final class ModuleManager: ObservableObject {
    var modules: [LearningModule]
    var activeModuleID: ModuleID

    func activate(_ id: ModuleID)
    func importModule(...)
    func deleteModule(...)
}
```

Exact architecture is your choice.

Business logic should still be unit-testable.

---

# 23. General module

Create an undeletable built-in module:

```text
🐼 General
```

Properties:

- always available
- always enabled
- cannot be deleted
- fallback if selected module disappears
- no specialist domain assumptions

General will later provide generic Chinese learning.

At this build it can mainly supply metadata/context infrastructure.

---

# 24. Music Production module

Create:

```text
🎛 Music Production
```

as a module built on top of General.

It represents:

- Ableton Live
- synthesis
- audio
- MIDI
- mixing
- effects
- production terminology

Do NOT move Ableton-specific perception logic into the module unless that logic genuinely belongs to domain interpretation.

The distinction is important:

```text
Reading Ableton UI
    = Perception

Understanding what "Attack" means in a synth
    = Music Production module
```

---

# 25. Module inheritance / base context

Do not build a complex inheritance engine.

But architect modules so specialised knowledge can conceptually extend General.

For example:

```text
General
   ↑
Music Production
```

Future:

```text
General
   ↑
Magic: The Gathering
```

This can simply mean:

```text
General learning behaviour
+
active module context
```

rather than true class inheritance.

---

# 26. Glossary model

Introduce a future-ready glossary model.

For example:

```swift
struct GlossaryEntry: Codable, Identifiable {
    let id: String

    let term: String
    let language: String

    let translations: [LocalizedText]

    let definition: String?
    let domainDefinition: String?

    let aliases: [String]
    let tags: [String]
}
```

Do not overpopulate content yet.

The architecture matters more than building a large glossary.

---

# 27. Domain meaning vs literal meaning

The glossary architecture must support cases where ordinary meaning differs from specialist meaning.

Example Music:

```text
attack

ordinary:
攻击

synth domain:
包络开始阶段
```

Example Magic:

```text
battlefield

ordinary:
战场

Magic-specific:
the game zone containing permanents
```

Future Learning Engine must be able to distinguish:

```text
literal meaning
```

from:

```text
domain meaning
```

Design the glossary model accordingly.

---

# 28. Context file

Allow modules to contain domain context.

For example:

```text
context.md
```

Music module might eventually explain:

```text
This module concerns electronic music production, Ableton Live,
synthesis, MIDI, audio effects, mixing and live performance.
```

Magic module might eventually describe:

```text
Magic: The Gathering rules terminology and card-language conventions.
```

Build 5 does not need to feed this into an LLM yet.

Just make it loadable and accessible.

---

# 29. Module installation location

Choose an appropriate app-support location.

Conceptually:

```text
~/Library/Application Support/Pandi/Modules/
```

or sandbox-equivalent container location if sandboxed.

Do not scatter module files across the filesystem.

Built-in modules may remain inside the app bundle.

Imported modules should live in the app's writable support directory.

---

# 30. Module import

Provide initial support for:

```text
Add Module…
```

The user selects a `.pandi-module` package/folder/archive according to the format you choose.

Workflow:

```text
select module
↓
validate
↓
copy into Pandi module storage
↓
reload ModuleManager
↓
module becomes selectable
```

If invalid:

```text
Invalid Pandi module
```

plus useful details in diagnostics.

---

# 31. Module deletion

Provide:

```text
Delete Module
```

for imported/removable modules.

Rules:

```text
General
→ never deletable

Built-in Music Production
→ preferably not deletable in Build 5
→ can be disabled if architecture supports it

Imported modules
→ deletable
```

If deleting active module:

```text
active module automatically becomes General
```

Never leave a dangling module ID.

---

# 32. Module enable/disable

Support an enabled state.

For example:

```text
General             Always On
Music Production    On
Magic                Off
```

Disabled modules should not appear in the quick active-module selector.

They remain installed.

This makes future module management easier.

---

# 33. Active module persistence

Remember the selected module between application launches.

Use simple reliable app preferences.

On startup:

```text
saved module exists and enabled
→ restore it

otherwise
→ General
```

---

# 34. Module management UI

Create a simple Modules management view.

Suggested structure:

```text
Learning Modules

🐼 General
Always available

🎛 Music Production
Enabled
Built-in

────────────

+ Add Module

[future installed modules]
```

Each removable module may expose:

```text
Enable / Disable
Delete
```

Do not make this look like a full App Store.

Keep it simple.

---

# 35. Fast module selector

Provide module switching from the menu bar.

Example:

```text
Current Module

✓ 🎛 Music Production
  🐼 General
```

Switching should be immediate.

No restart.

---

# 36. Future Magic module requirements

Do NOT implement the Magic module now.

However, ensure architecture can later support:

```text
🃏 Magic: The Gathering
```

It will eventually need domain data such as:

- card names
- card types
- keyword abilities
- rules terminology
- zones
- mana terminology
- reminder text
- translated official terminology
- potentially card-layout parsing

Do not bake assumptions into ModuleManager that modules only contain simple word dictionaries.

Allow domain metadata to grow later.

---

# 37. Future structured domain interpreters

Eventually some modules may need something more sophisticated than a glossary.

Examples:

```text
Music Production
→ Ableton semantic context

Magic
→ card structure parser

MRI
→ technical terminology
```

Do NOT make module data execute arbitrary Swift.

Instead prepare for app-owned interpreters selected by known capability identifiers.

Potential future concept:

```swift
enum ModuleCapability: String, Codable {
    case glossary
    case technicalVocabulary
    case applicationContext
    case structuredDocumentRecognition
}
```

Build 5 need not implement all capabilities.

But avoid architecture that assumes every module is just a flat glossary.

---

# 38. Separate application context from learning module

This distinction is critical.

The active application may be:

```text
Ableton Live
Safari
Preview
Finder
Magic Arena
```

The active Learning Module may independently be:

```text
Music Production
Magic
General
```

Do not make them the same concept.

For example:

```text
Safari + Music Production
```

is valid because the user may be reading an Ableton tutorial.

And:

```text
YouTube + Magic
```

is valid because the user may be watching Magic content.

---

# 39. ApplicationContext model

Create a lightweight reusable application context model if one does not already exist.

Potential fields:

```swift
struct ApplicationContext {
    let bundleIdentifier: String?
    let applicationName: String?
}
```

Potential future:

```text
window title
document title
```

Do not collect unnecessary information.

This context can eventually assist module suggestions.

---

# 40. Do not automatically switch modules yet

Do not implement aggressive automatic switching such as:

```text
Ableton opens
→ force Music Production
```

That can be surprising.

In the future Pandi may suggest:

```text
Ableton Live detected.
Switch to Music Production?
```

Build 5 should retain manual user authority.

You may create architecture to support module suggestions later.

Do not implement automatic module changes unless extremely unobtrusive and clearly optional.

---

# 41. Learning Core interfaces

Build groundwork for the future learning engine.

Do NOT implement a large AI system yet.

Create clean abstractions/models that future builds can use.

Potential pipeline:

```text
TextCaptureResult
      ↓
LearningRequest
      ↓
LearningEngine
      ↓
LearningResponse
```

---

# 42. LearningRequest

A future-ready model may contain:

```swift
struct LearningRequest {
    let text: String
    let moduleID: ModuleID
    let applicationContext: ApplicationContext?
    let source: LearningSource
}
```

Possible sources:

```text
cursor
targetSelection
clipboard
manual
```

Do not overcomplicate it.

---

# 43. LearningResponse

Create only what is useful as groundwork.

Potential future fields:

```text
originalText
detectedLanguage
translation
pinyin
domainMeaning
explanation
characterBreakdown
examples
```

These can initially be optional.

The goal is to prevent future UI directly depending on raw OCR output.

---

# 44. LearningEngine abstraction

Introduce an abstraction, possibly:

```swift
protocol LearningEngine {
    func process(_ request: LearningRequest) async throws -> LearningResponse
}
```

Do not implement remote AI.

A placeholder / local stub is acceptable for Build 5 if no learning engine is ready yet.

The architecture must support later composition of:

```text
Apple Translation
+
Pinyin conversion
+
local Apple Foundation Model
+
module glossary
```

without rewriting capture infrastructure.

---

# 45. Future learning pipeline

Prepare for this future sequence:

```text
Captured text
↓
language detection
↓
module glossary lookup
↓
translation
↓
pinyin
↓
character decomposition
↓
domain explanation
↓
small learning card
↓
optional vocabulary memory
```

Build 5 only establishes interfaces and data flow.

Do not implement all of this prematurely.

---

# 46. Future deterministic vs AI responsibilities

Architect so deterministic/local services can remain distinct.

Future likely services:

```text
TranslationService
PinyinService
GlossaryService
DomainContextService
ExplanationService
```

Do not place all language functionality inside one monolithic "AIService".

This will matter because some operations should be deterministic.

---

# 47. Future Apple Foundation Models

Pandi is intended to eventually leverage Apple's local/on-device AI on compatible macOS systems.

Prepare the architecture for:

```text
Foundation Models framework
```

but Build 5 should not depend on it unless already justified.

Requirements:

- local-first
- graceful fallback when unavailable
- do not make basic OCR/Text Sniper dependent on AI availability
- Text Sniper must continue working even if no language model exists

---

# 48. Future translation

Prepare for local translation service integration.

Do not tie modules directly to Apple's translation API.

Use an abstraction so the Learning Engine can request translation.

Conceptually:

```swift
protocol TranslationProviding {
    func translate(...)
}
```

Again, groundwork only if translation isn't being implemented in Build 5.

---

# 49. Future pinyin

Pinyin will eventually be deterministic rather than LLM-generated.

Prepare a separate transliteration layer.

The future UI should be able to obtain:

```text
频率
pín lǜ
```

independently from domain explanation.

Do not make pinyin part of a generic AI response string.

---

# 50. Future vocabulary memory

Pandi will eventually remember what the user encounters.

Possible future model:

```swift
VocabularyItem {
    text
    translation
    pinyin
    moduleID
    firstSeen
    lastSeen
    encounterCount
    learningStatus
}
```

Do NOT build spaced repetition in Build 5.

But ensure current architecture does not make future vocabulary storage difficult.

---

# 51. Future module-scoped vocabulary

Vocabulary must eventually know its domain.

Example:

```text
Attack
```

could appear in:

```text
General
Music Production
Magic
```

with different relevant meanings.

Therefore future vocabulary identity cannot naïvely be:

```text
string only
```

Consider:

```text
term + language + module/context
```

when designing future IDs.

No need to fully implement vocabulary persistence now.

---

# 52. Global shortcut management

Build 4 already improved shortcut diagnostics.

Now centralise shortcuts cleanly.

Possible commands:

```text
Learn Under Cursor
Target Learn Selection
Text Sniper
```

Avoid each feature independently registering its own Carbon event logic.

Create something conceptually like:

```swift
enum PandiCommand {
    case learnUnderCursor
    case targetMode
    case textSniper
}
```

and:

```swift
ShortcutManager
```

Responsibilities:

- register
- unregister
- report conflicts
- invoke command
- expose status to Settings/Diagnostics

---

# 53. Shortcut collisions

If two Pandi actions accidentally share a shortcut:

- detect the conflict
- do not silently overwrite
- report it

If macOS rejects registration:

- record status
- keep rest of Pandi functional

---

# 54. Future configurable shortcuts

Build 5 does not necessarily need a full shortcut editor.

However, do not hard-code shortcut handling in a way that makes future user-configurable shortcuts difficult.

Store shortcut definitions as data.

---

# 55. Permissions

Pandi may need:

- Accessibility
- Screen Recording

Centralise permission state.

Create something conceptually like:

```swift
PermissionManager
```

It should report:

```text
Accessibility       Granted
Screen Recording    Granted
```

Do not repeatedly prompt unnecessarily.

Do not confuse the two permissions.

---

# 56. Graceful capability degradation

Example:

```text
Accessibility unavailable
→ Target Mode / Text Sniper may still work with Screen Recording

Screen Recording unavailable
→ AX-only functionality may still work

Both unavailable
→ show clear onboarding guidance
```

Do not make every Pandi feature fail because one permission is missing.

---

# 57. Settings architecture

Introduce a proper central app settings model.

Potential settings:

```text
Active Learning Module
Launch at Login
Show Text Sniper confirmation
Future shortcut assignments
Future preferred target language
```

Use standard persistent macOS preferences.

Do not scatter `UserDefaults` keys throughout the code.

Define keys/settings centrally.

---

# 58. Settings UI

Create a simple settings window.

Possible sections:

```text
General
Modules
Shortcuts
Permissions
Advanced / Diagnostics
```

Do not overdesign.

Keep UI native.

---

# 59. Diagnostics

Preserve existing perception diagnostics.

Expand architecture so diagnostics can report:

```text
Pandi version
active module
loaded modules
module validation errors

Accessibility permission
Screen Recording permission

shortcut registration states

last capture source
last OCR result
OCR confidence

clipboard result

frontmost app context

launch-at-login state
```

Do not collect a long persistent user activity history.

Diagnostics should primarily describe current/recent state.

---

# 60. Privacy constraints

Pandi remains privacy-first.

Build 5 must NOT add:

- analytics
- telemetry
- crash-reporting SaaS
- tracking
- external OCR
- cloud AI
- automatic screenshot uploads
- remote translation APIs
- usage profiling
- advertising
- remote module downloads
- background network requests

Everything in this build should remain local.

---

# 61. Screenshot privacy

Screenshots should remain transient.

Unless explicitly needed for a user-requested debugging feature:

```text
capture
↓
OCR
↓
discard image
```

Do not automatically persist screenshots to disk.

Do not create hidden screenshot history.

---

# 62. Text history

Text Sniper should copy text to clipboard.

Do NOT automatically create a Pandi text history database in this build.

Future vocabulary history is different and will be explicitly designed later.

---

# 63. Module privacy

Imported learning modules are local files.

Build 5 should not:

```text
contact a module marketplace
check remote versions
download updates
phone home
```

Future module distribution can be considered later.

---

# 64. Module schema versioning

Start with explicit module format versioning.

Example:

```text
schemaVersion: 1
```

When reading:

```text
supported version
→ load

future unsupported version
→ reject gracefully with explanation

malformed
→ reject gracefully
```

Do not crash because of bad module data.

---

# 65. Module validation

Validate at minimum:

```text
manifest exists
valid JSON
valid schemaVersion
valid module ID
non-empty name
valid version
required referenced files exist
glossary decodes
```

Module IDs should reject unsafe path-like values.

For example reject:

```text
../../Something
```

Do not permit directory traversal.

---

# 66. Module replacement / duplicate IDs

If importing a module with an existing module ID:

Do not silently overwrite.

For Build 5, either:

```text
reject duplicate
```

or:

```text
ask user to replace
```

Keep behaviour safe and explicit.

Unit test it.

---

# 67. Atomic module installation

Avoid leaving half-installed modules.

Conceptual flow:

```text
validate source
↓
copy to temporary staging location
↓
validate staged copy
↓
move into Modules directory atomically
```

If anything fails:

```text
existing modules remain untouched
```

---

# 68. Module deletion safety

Deleting a module should only remove the Pandi-owned installed copy.

Never delete the user's original source package selected during import.

Ensure path checks guarantee deletion stays inside Pandi's module directory.

---

# 69. Codable models

Prefer strongly typed Codable models for:

```text
manifest
glossary
module metadata
```

Avoid loose `[String: Any]` dictionaries for primary data.

This makes module validation safer.

---

# 70. Concurrency

OCR/capture may be asynchronous.

Module loading may involve disk access.

Use modern Swift concurrency where appropriate.

Do not:

- block the main thread for OCR
- block the main thread while reading large module files
- update SwiftUI state off the main actor

Avoid unnecessary actor complexity.

---

# 71. Main-actor discipline

UI state managers such as:

```text
ModuleManager
SettingsModel
DiagnosticsModel
```

may reasonably be `@MainActor`.

Pure services should remain testable outside SwiftUI.

---

# 72. Dependency injection

Make important services injectable where useful.

Examples:

```text
ClipboardProviding
ModuleStore
ShortcutRegistrar
CaptureProviding
```

This will allow unit tests without:

- modifying the actual clipboard
- registering actual global shortcuts
- writing to production module directories

Do not build a giant dependency injection framework.

Simple initializer injection is enough.

---

# 73. File structure

Refactor to a coherent layout if Build 4 currently has everything together.

Suggested direction:

```text
Pandi/

App/
    PandiApp.swift
    AppCoordinator.swift

Core/
    Settings/
    Permissions/
    Shortcuts/
    Clipboard/

Perception/
    Accessibility/
    OCR/
    Capture/
    TargetMode/
    TextSniper/
    CursorContext/

Learning/
    LearningEngine.swift
    Models/
    Services/

Modules/
    ModuleManager.swift
    ModuleStore.swift
    Models/
    Validation/
    BuiltIn/

UI/
    MenuBar/
    Settings/
    Modules/
    Diagnostics/
    HUD/

Resources/
    Modules/
        General/
        MusicProduction/

Tests/
```

Do not force this exact structure if it conflicts with the current project.

Use it as architectural guidance.

---

# 74. Keep pure logic outside views

SwiftUI views should not perform:

```text
OCR
filesystem module loading
JSON parsing
clipboard operations
shortcut registration
permission logic
```

Views should consume models/services.

---

# 75. Avoid singleton proliferation

Some macOS APIs are effectively global.

That does not mean every Pandi service should become:

```swift
static let shared
```

Prefer explicit ownership from a root application/coordinator/container.

Use singletons only when justified.

---

# 76. AppState / AppCoordinator

Consider introducing one high-level app coordinator.

Its job may include wiring:

```text
ShortcutManager
CaptureCoordinator
ModuleManager
Settings
Diagnostics
```

It should orchestrate, not contain all business logic.

Avoid a "God object".

---

# 77. CaptureCoordinator

Consider a dedicated coordinator for:

```text
Learn Under Cursor
Target Selection
Text Sniper
```

For example:

```swift
final class CaptureCoordinator {
    func execute(_ command: PandiCommand)
}
```

It decides intent, but delegates:

```text
selection
capture
OCR
clipboard
learning
```

to specialised services.

---

# 78. Text Sniper output correctness

Unit-test post-processing.

Examples:

Input OCR:

```text

  频率响应

```

Clipboard:

```text
频率响应
```

Multiple lines:

```text
攻击
每当这个生物攻击时
抽一张牌
```

should remain multiple lines.

Do not flatten everything into one line.

---

# 79. OCR ordering

Text Sniper should reconstruct selected-region text in human reading order.

Preserve Build 4 paragraph grouping improvements.

If existing OCR infrastructure already does this, reuse it.

Do not write a second OCR parser.

---

# 80. Cancellation

Region selection should support:

```text
Escape
```

to cancel.

Cancellation should:

- not change clipboard
- not show an error
- release overlays
- restore normal state

---

# 81. Repeated capture

Text Sniper must support repeated use.

Test:

```text
capture
capture
capture
capture
```

without:

- stale overlay
- orphaned window
- memory growth
- duplicated hotkey handlers
- stuck cursor
- clipboard failures

---

# 82. Multi-display support

Preserve or improve region capture across macOS multi-monitor setups.

Correctly handle:

- Retina scaling
- different display scale factors
- negative global display coordinates
- screen selection
- menu-bar display vs secondary display

Do not assume main screen origin `(0,0)`.

Add pure coordinate-transform tests where possible.

---

# 83. Spaces / fullscreen applications

Do not deliberately break:

- fullscreen Ableton
- fullscreen browser
- different macOS Spaces

The selection overlay should appear appropriately for the active screen/Space.

If a known limitation remains, document it.

---

# 84. Escape / focus behaviour

Text Sniper should feel like a screenshot utility.

It should:

- appear instantly
- not leave a normal window focused afterward
- return focus to the previous app
- not steal subsequent keyboard input

---

# 85. Menu-bar state

Menu bar may show useful temporary state:

```text
Current Module: 🎛 Music Production
```

but avoid excessive live status text.

The icon should remain simple.

---

# 86. Future floating Learning Card

Do not fully implement the learning card unless trivial.

But design capture/learning result flow so Build 6 can display something like:

```text
频率

pín lǜ

frequency

🎛 Music Production:
The rate of an oscillation or filter cutoff.
```

without changing the Perception layer.

---

# 87. Future Learning Card positioning

Eventually card placement may depend on:

```text
cursor location
captured bounds
selected region
```

Therefore retain useful geometry in capture results.

Do not throw away capture bounds prematurely.

---

# 88. Future command distinction

Ultimately Pandi may have:

```text
Copy Text
Learn This
Translate This
Explain This
```

Build the command pipeline so multiple result intents are possible.

Do not hard-wire OCR completion directly to one UI.

---

# 89. Future manual text input

The Learning Engine should not require screen capture.

Later the user may paste/type text into Pandi.

Therefore:

```text
LearningRequest
```

must accept arbitrary text independent of `CursorContext`.

---

# 90. Future clipboard learning

Potential future command:

```text
Learn Clipboard
```

Do not implement unless simple.

But architecture should permit:

```text
clipboard text
→ LearningRequest
```

without using OCR.

---

# 91. Future module creation

Eventually Pandi could expose:

```text
Create New Learning Module
```

where a user provides:

```text
name
emoji
topic description
glossary
```

Build 5 does NOT need a module editor.

But module format should be understandable enough that modules can eventually be generated externally or by Pandi itself.

---

# 92. Documentation

Add developer documentation explaining the new architecture.

Create something like:

```text
ARCHITECTURE.md
```

It should explain:

```text
Pandi Core
Perception
Capture pipeline
Text Sniper
Learning Core
Learning Modules
Module package format
privacy boundaries
future extension points
```

Keep it practical.

---

# 93. Module format documentation

Create:

```text
MODULE_FORMAT.md
```

Document:

- package layout
- manifest schema
- required fields
- glossary schema
- schema version
- ID rules
- validation rules

Include one minimal example.

---

# 94. Built-in test module

Use the real Music Production module as the first specialised example.

Avoid creating unnecessary fake production modules.

Unit tests can use temporary fixture modules.

---

# 95. Tests — mandatory

Expand `PandiLogicTests` substantially.

Do not reduce existing coverage.

---

# 96. Text Sniper tests

Test pure parts of:

```text
OCR result post-processing
whitespace trimming
multiline preservation
empty OCR
cancelled selection
clipboard action decision
```

Use fake clipboard service.

---

# 97. Capture intent tests

Verify:

```text
clipboard intent
→ clipboard called

learning intent
→ learning pipeline called

cancel
→ neither called
```

No actual screen capture required for pure routing tests.

---

# 98. Module manifest tests

Test:

```text
valid manifest
missing required field
bad JSON
unsupported schema version
invalid ID
empty ID
path traversal ID
duplicate module ID
```

---

# 99. Module manager tests

Test:

```text
General always available
General cannot be deleted
active module restored
missing active module falls back to General
disabled active module falls back to General
import module
delete imported module
disable module
enable module
```

---

# 100. Module filesystem tests

Use temporary directories.

Verify:

```text
import copies module
bad module leaves nothing behind
delete stays inside managed directory
source module remains untouched
duplicate doesn't silently overwrite
```

---

# 101. Settings tests

Test:

```text
active module persistence
launch-at-login state abstraction if testable
confirmation HUD preference
```

Avoid tests that modify the real user's settings.

---

# 102. Shortcut tests

Preserve previous shortcut status tests.

Add command routing tests for:

```text
Text Sniper
Learn Under Cursor
Target Mode
```

Actual Carbon/system shortcut registration can remain integration/manual testing if necessary.

---

# 103. Permission tests

Where permission APIs are difficult to unit test, abstract state querying so behaviour can be tested with:

```text
Accessibility yes/no
Screen Recording yes/no
```

Verify graceful capability degradation.

---

# 104. Regression tests

All Build 4 regression tests must remain passing.

Especially preserve tests around:

```text
Chinese OCR candidate ranking
CJK spacing
display values
raw AX 0
units
aspect-fit diagnostics
```

---

# 105. Build warnings

At the end:

```text
0 new warnings caused by Build 5 work
```

Do not silence legitimate warnings just to achieve this.

Fix their causes.

---

# 106. Manual validation checklist

After implementation, provide exact manual tests.

At minimum:

### Test 1 — Global Text Sniper outside Ableton

Open Safari or TextEdit.

Use Text Sniper on visible text.

Paste into TextEdit.

Expected:

```text
captured text is clipboard content
```

### Test 2 — Chinese

Capture:

```text
振荡器频率
```

Paste.

Ensure characters match.

### Test 3 — Multiple lines

Capture a short paragraph.

Paste.

Ensure logical line structure remains.

### Test 4 — Cancel

Activate Text Sniper.

Press Escape.

Clipboard remains unchanged.

### Test 5 — Ableton normal mode

Verify previous normal cursor mode still works.

### Test 6 — Ableton Target Mode

Verify selection mode still works.

### Test 7 — Ableton closed

Quit Ableton completely.

Text Sniper still works.

### Test 8 — Module selector

Switch:

```text
General
↔
Music Production
```

Verify persistence after restarting Pandi.

### Test 9 — Disable module

Disable Music Production.

It should disappear from quick selection.

### Test 10 — Invalid module

Attempt importing malformed package.

Pandi rejects it without crashing.

### Test 11 — Launch at Login

Toggle setting.

Restart/login test where practical.

### Test 12 — Shortcut conflict

Where testable, ensure failed registration appears in diagnostics.

### Test 13 — Multiple displays

Capture text from each display if available.

### Test 14 — Repeated captures

Run Text Sniper at least 10 times consecutively.

Verify no stuck overlays or failure.

---

# 107. Do not add these yet

Avoid scope creep.

Do NOT implement in Build 5:

- full Chinese translation
- full pinyin learning UI
- spaced repetition
- vocabulary database
- Apple Foundation Model explanations
- Max for Live bridge
- Magic card recognition
- MTG database
- module marketplace
- remote module downloads
- cloud sync
- account system
- telemetry
- collaboration
- speech recognition
- speech synthesis unless already trivial and isolated

This build is the groundwork.

---

# 108. Priority order

If implementation time/complexity becomes significant, prioritise in this order:

```text
P0
Preserve Build 4 behaviour

P0
Global Text Sniper

P0
Clipboard output

P0
Shared capture pipeline

P0
Pandi remains active without Ableton

P0
Module data model + ModuleManager

P0
General + Music Production built-in modules

P1
Menu-bar module switching

P1
Module enable/disable

P1
Module import/delete

P1
Settings architecture

P1
Launch at Login

P1
Tests

P2
HUD polish

P2
extra module metadata

P2
future capability scaffolding
```

Do not sacrifice reliable core functionality for cosmetic work.

---

# 109. Migration strategy

This is an existing project.

Do not make an unnecessary new Xcode project.

Refactor Build 4 incrementally.

Existing user preferences should survive where practical.

If preference keys must change:

- migrate them
- or provide safe defaults

Do not crash because old preferences exist.

---

# 110. Source-control hygiene

Keep the project suitable for GitHub.

Do not commit:

```text
DerivedData
xcuserdata
.DS_Store
build output
screenshots
temporary module staging directories
personal filesystem paths
signing data
credentials
```

Update `.gitignore` if necessary.

Do not embed:

```text
/Users/<developer>/
```

paths.

---

# 111. Privacy audit

Before finishing, search the complete project for:

```text
http://
https://
URLSession
API keys
tokens
email addresses
/Users/
analytics
telemetry
```

Do not blindly remove legitimate Apple documentation comments or harmless identifiers.

The goal is to confirm Build 5 remains local.

Report the audit result.

---

# 112. Performance

Pandi is intended to run continuously.

Idle resource consumption should remain low.

When idle:

- do not continuously OCR
- do not continuously screenshot
- do not poll aggressively
- do not run timers without reason
- do not load large module data repeatedly

Text Sniper and learning capture are event-driven.

---

# 113. Memory

Screenshots can be large.

Ensure image buffers are released after OCR.

Do not retain historical screenshot images through diagnostics accidentally.

Repeated Text Sniper use should not continually increase memory.

---

# 114. Error architecture

Avoid swallowing errors.

Use typed errors where useful:

```swift
enum ModuleError: Error { ... }

enum CaptureError: Error { ... }
```

User-facing UI can simplify them.

Diagnostics should retain useful detail.

---

# 115. Logging

Use Apple's local logging facilities where useful.

Do not log sensitive screenshot content or long OCR text unnecessarily.

Potentially log:

```text
capture succeeded
module loaded
shortcut failed
```

Avoid:

```text
full captured private document text
```

unless explicitly displayed in diagnostics.

---

# 116. Naming

Prefer clear concepts:

```text
TextSniper
CaptureCoordinator
CaptureIntent
TextCaptureResult
ModuleManager
LearningModule
ModuleManifest
LearningRequest
LearningResponse
ClipboardService
ShortcutManager
PermissionManager
```

Exact naming may vary.

Avoid names tied specifically to Ableton for generic infrastructure.

---

# 117. Definition of Build 5 success

Build 5 is successful when:

### Scenario A

Ableton is closed.

User presses Text Sniper shortcut.

User selects text from Safari.

OCR result is copied to clipboard.

User pastes it successfully.

### Scenario B

User opens Ableton.

Existing Pandi cursor extraction works as before.

Difficult cases remain solvable through Target Mode.

### Scenario C

User switches active module from:

```text
🎛 Music Production
```

to:

```text
🐼 General
```

without restarting.

### Scenario D

The selected module persists after relaunch.

### Scenario E

ModuleManager architecture can accept a future:

```text
🃏 Magic: The Gathering
```

module without rewriting Pandi core.

### Scenario F

A future Learning Engine can consume:

```text
TextCaptureResult
+
ModuleID
+
ApplicationContext
```

without modifying OCR or capture code.

That last requirement is especially important.

---

# 118. Final validation

Before reporting completion:

1. Build the project.
2. Run all tests.
3. Fix compile errors.
4. Fix test failures.
5. Review new warnings.
6. Verify old Build 4 functionality.
7. Perform available manual Text Sniper testing.
8. Verify no accidental network dependency was introduced.
9. Verify no screenshots are saved persistently.
10. Verify module directories cannot escape the controlled storage path.

Do not claim success for anything you did not actually verify.

---

# 119. Final report

At completion, return a structured report:

```text
BUILD 5 SUMMARY

ARCHITECTURE CHANGES

FILES ADDED

FILES MODIFIED

TEXT SNIPER IMPLEMENTATION

CAPTURE PIPELINE

MODULE SYSTEM

BUILT-IN MODULES

MENU BAR / SETTINGS

LAUNCH AT LOGIN

PRIVACY AUDIT

TESTS ADDED

TEST RESULTS

KNOWN LIMITATIONS

DEFERRED TO BUILD 6

MANUAL TESTS FOR DEVELOPERS
```

For `MANUAL TESTS FOR DEVELOPERS`, provide concise numbered instructions I can perform on the Mac.

Also explicitly state whether each of these is working:

```text
[ ] Text Sniper without Ableton
[ ] clipboard copy
[ ] cancellation
[ ] repeated captures
[ ] existing normal cursor mode
[ ] existing Target Mode
[ ] General module
[ ] Music Production module
[ ] module switching
[ ] module persistence
[ ] module import
[ ] module deletion
[ ] module validation
[ ] launch at login
[ ] shortcut diagnostics
```

Do not hide remaining limitations.

---

# 120. Architectural principle to keep throughout the implementation

When deciding where code belongs, use this rule:

```text
"How do I read something on screen?"
→ Perception Core

"What should happen with captured text?"
→ Capture intent / coordinator

"What does this word mean in Chinese?"
→ Learning Core

"What does this word mean specifically in music production?"
→ Learning Module

"What does Ableton itself know about this control?"
→ Future Ableton integration

"What does this Magic card structure mean?"
→ Future Magic integration
```

Keep these boundaries clean.

The objective of Build 5 is not merely to add another feature.

The objective is to establish the architecture on which **Pandi can evolve from an Ableton Chinese-learning experiment into a modular, private, screen-aware language-learning platform without needing another fundamental redesign.**