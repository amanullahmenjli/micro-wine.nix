"""Writes HKLM Fonts registry entries for a folder of .ttf and .ttc files (JSON object)."""
import json, sys
from pathlib import Path

from fontTools.ttLib import TTCollection, TTFont


def face_names(path: Path):
    if path.suffix.lower() == ".ttc":
        for font in TTCollection(str(path)).fonts:
            yield font["name"].getDebugName(4)
    else:
        yield TTFont(path, lazy=True)["name"].getDebugName(4)


out = {}
root = Path(sys.argv[1])
for path in sorted(list(root.glob("*.ttf")) + list(root.glob("*.ttc"))):
    for full in face_names(path):
        out[f"{full} (TrueType)"] = path.name
json.dump(out, sys.stdout, indent=2, sort_keys=True)
print()