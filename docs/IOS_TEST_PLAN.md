# iOS test and device plan

## Automated logic coverage

`Tests/IOSCoreTests.swift` exercises the shared offline engine and replacement planner in the existing `PandiLogicTests` bundle. It covers the supplied food/drink/technology/music examples, longest phrase selection (`iced coffee`), contextual `went to`, Chinese-language vocabulary, Pinyin candidates, brand/URL suppression, no-suggestion cases, music-module priority, emoji and punctuation range safety, stale text and document identifiers, selected-text validation, and the distinction between accepting a suggestion and recalling a word.

Run the logic tests with:

```sh
xcodebuild -project Pandi.xcodeproj -scheme PandiLogicTests -configuration Debug \
  -destination 'platform=macOS,arch=arm64' \
  -derivedDataPath build/DerivedData CODE_SIGNING_ALLOWED=NO test
```

Build all iOS targets without signing:

```sh
xcodebuild -project Pandi.xcodeproj -scheme PandiIOS -configuration Debug \
  -destination 'generic/platform=iOS Simulator' \
  -derivedDataPath build/DerivedData CODE_SIGNING_ALLOWED=NO build
```

The simulator can compile the app and extension without launching a simulator runtime. A successful build does not validate real host-app proxy behavior.

## Installing on a device

Set `DEVELOPMENT_TEAM` in the Git-ignored `Config/LocalSigning.xcconfig`, connect and unlock the iPhone, then run `Tools/install_ios_device.sh`. If Xcode cannot reach the developer portal (for example, after a Program License Agreement update), `Tools/install_ios_device.sh --local-profile` signs the build with the team's existing wildcard profile instead. That build has no App Group, so check 11 below does not apply to it.

## Manual device checks

1. Build and sign the `PandiIOS` scheme with an Apple Development team. Register `group.com.pandi.ios` for the team if testing shared progress.
2. Install Pandi on an iPhone or iPad, then open **Settings → General → Keyboard → Keyboards → Add New Keyboard… → Pandi**.
3. In a text editor, hold the globe key and choose Pandi. Confirm English typing, shift, punctuation, space, return, backspace repeat, globe switching, and English/Pinyin mode.
4. In Pinyin mode enter `wo`, `hen`, `xihuan`, and `chi`; choose each displayed Chinese candidate. Check unknown Pinyin can be committed as Latin text.
5. Type `我很喜欢吃ice cream`. Confirm the suggestion shows 冰淇淋, `bīng qí lín`, its meaning, and a Chinese in-context example. Tap Learn & Replace and confirm only `ice cream` changes.
6. Repeat with coffee, chocolate, computer, iced coffee, music, and `我昨天went to海边`. Confirm the longer phrase wins and that the explanation for 去了 states its contextual use.
7. Move the cursor away, edit the candidate, select a different phrase, or switch to another document before accepting. Confirm a stale suggestion disappears or replacement is disabled and unrelated text remains unchanged.
8. Test a sentence containing an emoji, Chinese punctuation, pasted text, an unknown English phrase, a URL, a brand name, and Pinyin. Confirm only known English gaps receive suggestions.
9. Switch between General and Music Production and verify `track` is only suggested with its domain module active.
10. Exercise Assist, Challenge, Adaptive, Save, Reveal, I knew it, Ignore, both review directions, and app relaunch persistence.
11. Leave Full Access off and confirm typing, local lookup, Pinyin, and extension-local history work. Enable optional sharing in Pandi and confirm the keyboard can read settings/modules. Then enable Full Access in Settings, save a word on the keyboard, and refresh the app's review list.
12. Test supported host fields, secure fields, iPhone portrait/landscape, iPad docked and floating sizes, and keyboard switching. Record any host-specific text-proxy limitations.

## Environment limits

Automated tests cannot simulate the separate keyboard extension's interactions with arbitrary host apps. Real-device testing is needed for cursor movement, partial/nil proxy context, host autocorrection, secure fields, extension memory pressure, iPad floating size, and the exact App Group entitlement behavior. Record OS/device/host-app versions and results when completing manual checks.
