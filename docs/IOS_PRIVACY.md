# Pandi iOS privacy

Pandi for iOS is local-first. The keyboard makes no network requests and has no account, telemetry, remote logging, or clipboard monitoring. It does not save full typed messages or surrounding sentences. Learning events contain vocabulary IDs, event types, and timestamps; saved vocabulary contains the term, Chinese answer, Pinyin, meaning, module ID, and alternatives.

## Text access

The keyboard reads only the limited text that the focused host field makes available through Apple's `UITextDocumentProxy`: context before and after the insertion point, selected text, and the current document identifier. This context is held in memory for the current suggestion and then discarded. It does not use private APIs or inspect other fields or apps in the background. A host can return partial or nil context; secure fields and some apps may refuse third-party keyboards altogether. Pandi suppresses analysis or replacement when the required context cannot be verified.

Apple describes custom keyboards as isolated from the host text view and provides `UITextDocumentProxy` as the supported interface for surrounding context and text insertion/deletion. See [Handling text interactions in custom keyboards](https://developer.apple.com/documentation/uikit/handling-text-interactions-in-custom-keyboards) and [Creating a custom keyboard](https://developer.apple.com/documentation/uikit/creating-a-custom-keyboard).

## Open Access and App Group sharing

`iOS/PandiKeyboard/Info.plist` sets `RequestsOpenAccess` to `false`. Translation lookup, normal typing, Pinyin composition, local keyboard settings, and keyboard learning history work without Full Access. The extension stores its own local progress in its own app container.

Apple documents that a keyboard's default sandbox prevents network access and writing to its containing app's shared group container; reading is permitted. Pandi therefore treats App Group synchronization as optional. When the user switches **Share progress with Pandi Keyboard** on, the app prepares a group file. The keyboard can read the user's shared settings and modules without Full Access; writing keyboard events and saved words back requires the user to separately enable **Allow Full Access** for Pandi in iOS Settings. Full Access is not requested in the extension Info.plist and is not required for core keyboard features. See [Configuring open access for a custom keyboard](https://developer.apple.com/documentation/uikit/configuring-open-access-for-a-custom-keyboard).

The App Group identifier in both entitlements is `group.com.pandi.ios`. A device build needs this group registered under the developer's Apple team, plus a matching signing profile. Without that setup, use local extension persistence or configure the team before enabling shared progress.

## Storage and import

The app and extension store compact Codable settings and vocabulary state in their own `UserDefaults`; the app stores imported `.pandi-module` folders in its Application Support directory. The app validates the existing data-only module schema before importing. Shared state files contain module data and learning progress, not source sentences. Users can turn off sharing in Pandi settings; the keyboard remains usable.

## Dictionary licenses

No external dictionary or input-method dependency was added. The General and Music Production terms are hand-curated in this repository, and the Pinyin composition starter list is authored in `PinyinCompositionEngine.swift`. Existing third-party notices for other macOS resources remain in `docs/THIRD_PARTY_NOTICES.md`; they are not new keyboard dictionary dependencies.
