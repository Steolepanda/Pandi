#!/usr/bin/env python3
"""Bundle unchanged Make Me a Hanzi graphics and generate a byte-offset index.

Usage:
    curl -L https://raw.githubusercontent.com/skishore/makemeahanzi/master/graphics.txt -o /tmp/graphics.txt
    python3 Tools/generate_han_strokes.py /tmp/graphics.txt macOS/Pandi/Resources

The source is verified by SHA-256, copied verbatim as HanStrokeData.jsonl, and
indexed as HanStrokeIndex.json. No outlines, medians, or stroke orders change.
The graphics are under the Arphic Public License, distributed as ARPHICPL.txt;
see docs/THIRD_PARTY_NOTICES.md. Pandi performs no downloads at runtime.
"""

import hashlib
import json
from pathlib import Path
import re
import shutil
import sys

SOURCE_SHA256 = "a28c478b5178e98f67f510b2d52fde08a69dc664654ef43498253b9b764d46ee"


def main() -> int:
    if len(sys.argv) != 3:
        print(__doc__)
        return 2
    source = Path(sys.argv[1])
    destination = Path(sys.argv[2])
    if hashlib.sha256(source.read_bytes()).hexdigest() != SOURCE_SHA256:
        raise ValueError("Unexpected graphics.txt version; review the data before updating SOURCE_SHA256")
    index = {}
    with source.open("rb") as handle:
        while True:
            offset = handle.tell()
            line = handle.readline()
            if not line:
                break
            record = json.loads(line)
            character, strokes, medians = record["character"], record["strokes"], record["medians"]
            assert len(character) == 1 and character not in index
            assert strokes and len(strokes) == len(medians)
            assert all(len(median) >= 2 and all(len(p) == 2 for p in median) for median in medians)
            assert all(set(re.findall(r"[A-Za-z]", stroke)) <= set("MLQCZ") for stroke in strokes)
            index[character] = [offset, len(line)]
    destination.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(source, destination / "HanStrokeData.jsonl")
    (destination / "HanStrokeIndex.json").write_text(
        json.dumps(index, ensure_ascii=False, separators=(",", ":")) + "\n", encoding="utf-8"
    )
    print(f"Bundled {len(index)} characters ({source.stat().st_size:,} bytes) with an offline index")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
