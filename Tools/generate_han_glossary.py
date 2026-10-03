#!/usr/bin/env python3
"""Regenerate Pandi's bundled Han character glossary.

The learning card shows a short meaning when the pointer rests on a character
chip. That meaning comes from the Unicode Han Database's ``kDefinition`` field,
which is short enough to fit in the card and covers every character Vision OCR
can return.

Usage::

    curl -O https://www.unicode.org/Public/UCD/latest/ucd/Unihan.zip
    unzip Unihan.zip Unihan_Readings.txt
    python3 Tools/generate_han_glossary.py Unihan_Readings.txt \
        macOS/Pandi/Resources/HanCharacterGlosses.tsv

The output is a tab-separated ``character<TAB>gloss`` file with a short comment
header. Unihan is distributed under the Unicode License v3; see
docs/THIRD_PARTY_NOTICES.md.
"""

import re
import sys

HEADER = """\
# Pandi Han character glossary
# Derived from the Unicode Han Database (Unihan) kDefinition field,
# Unicode Character Database. Unicode License v3; see docs/THIRD_PARTY_NOTICES.md.
# Format: one character, a tab, then a short English gloss. Lines starting
# with '#' are comments. Regenerate with Tools/generate_han_glossary.py.
"""

# Unihan often appends a Kangxi radical cross-reference that is not a meaning.
KANGXI = re.compile(r"[;,]\s*Kangxi radical \d+")


def main() -> int:
    if len(sys.argv) != 3:
        print(__doc__)
        return 2
    source, destination = sys.argv[1], sys.argv[2]

    definitions = {}
    with open(source, encoding="utf-8") as handle:
        for line in handle:
            if line.startswith("#") or not line.strip():
                continue
            parts = line.rstrip("\n").split("\t")
            if len(parts) < 3 or parts[1] != "kDefinition":
                continue
            code, value = parts[0], parts[2].strip()
            if not code.startswith("U+"):
                continue
            try:
                character = chr(int(code[2:], 16))
            except ValueError:
                continue
            gloss = KANGXI.sub("", value).strip(" ;,")
            if gloss and character not in definitions:
                definitions[character] = gloss

    with open(destination, "w", encoding="utf-8") as handle:
        handle.write(HEADER)
        for character in sorted(definitions):
            handle.write(f"{character}\t{definitions[character]}\n")

    print(f"Wrote {len(definitions)} definitions to {destination}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
