# Pandi extension modules

## Magic: The Gathering · 简体中文

[`magic-the-gathering-zh-hans.pandi-module`](magic-the-gathering-zh-hans.pandi-module/)
is a ready-to-import extension with 154 English–Simplified Chinese terms and
bilingual explanations. It targets `zh-Hans`; Pandi supplies Mandarin pinyin,
pronunciation, and character stroke order through its existing learning card.

### Install

1. Open Pandi's 🐼 menu and choose **Add Module…**.
2. Select the **magic-the-gathering-zh-hans.pandi-module** folder in this directory
   (select the folder itself, not one of its JSON files).
3. Choose **Current Module → 🃏 Magic: The Gathering · 简体中文**.
4. Hover over text and press **Option–Space**, or use **Shift–Command–1** to select
   a region.

Importing copies the package into Pandi's managed module storage, so it remains
available between launches. No rebuild is needed to import this extension.
For a replacement version with the same module ID, delete the old imported
module in **Modules / Inspector…** before importing the replacement.

安装：打开 Pandi 的 🐼 菜单，选择 **Add Module…**，导入上述文件夹，然后在
**Current Module** 中选择万智牌模块。指向文字并按 **Option–Space**，或按
**Shift–Command–1** 框选文字，即可查看中文术语与学习卡。

### Try it

Capture one of these examples at a time:

```text
Flying, vigilance, lifelink
Counter target spell.
Put a +1/+1 counter on target creature.
At the beginning of your upkeep, draw a card.
飞行、警戒、系命
反击目标咒语。
在目标生物上放置一个+1/+1指示物。
在你的维持开始时，抓一张牌。
```

The package covers card types, mana, zones, turns, actions, common abilities,
token types, formats, and rarity. It matches English terms, selected inflected
forms and abbreviations, and Simplified Chinese equivalents. Sources and reading
notes are included in [context.md](magic-the-gathering-zh-hans.pandi-module/context.md).

Packages follow [the module format](../docs/MODULE_FORMAT.md) and contain only
`manifest.json`, `glossary.json`, and `context.md`.
