# Pandi learning module packages

Build 5 modules are data-only directories. Pandi never loads executable code from a module package.

```text
My Topic.pandi-module/
    manifest.json       required
    glossary.json       optional
    context.md          optional
```

## `manifest.json`

```json
{
  "schemaVersion": 1,
  "id": "my-topic",
  "name": "My Topic",
  "version": "1.0.0",
  "icon": "📘",
  "description": "A short learning context description.",
  "supportedSourceLanguages": ["en", "zh-Hans", "zh-Hant", "fr"],
  "targetLanguage": "zh-Hans",
  "baseModuleID": "general"
}
```

`id` is a stable identifier and must contain only lowercase letters, numbers, and hyphens. Display names and icons can change without changing identity. `schemaVersion` is required so the package format can evolve safely. Chinese languages should be script-qualified (`zh-Hans` for Simplified, `zh-Hant` for Traditional); a bare `zh` is treated as Simplified Chinese.

## `glossary.json`

The glossary is an array of entries. Specialist meaning is separate from ordinary definition; the learning card prefers `domainDefinition` and falls back to `definition`. `translations`, `aliases`, and `tags` may be omitted. The term, its aliases, and every translation are all matched against captured text (Latin forms as whole words, Chinese forms as substrings), so a module works on both English and Chinese UI. Entries from the `baseModuleID` chain are matched too, after the module's own entries.

```json
[
  {
    "id": "attack",
    "term": "attack",
    "language": "en",
    "translations": [
      { "language": "zh-Hans", "text": "起音" }
    ],
    "definition": "The beginning of a sound or event.",
    "domainDefinition": "The time an envelope takes to reach its peak level.",
    "aliases": [],
    "tags": ["synthesis"]
  }
]
```

## Installation and privacy

The user chooses a package directory from the menu bar. Pandi validates the manifest and optional data files, copies the package atomically into the managed application-support directory, and makes it selectable. Invalid packages leave no staging directory behind. Imported modules cannot execute shell commands, access arbitrary files, use networking, load native plug-ins, or modify Pandi.
