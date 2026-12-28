#!/usr/bin/env python3
"""Empreintes (CRC) des jeux Naomi / Naomi 2 / Atomiswave que Flycast connaît → Retrova/Resources/naomi_roms.tsv.

Rétrova reconnaît ainsi un jeu à son contenu, quel que soit le nom de son archive.
Usage : make_naomi_roms.py <flycast>/core/hw/naomi/naomi_roms.cpp
Colonnes : nom, jeu parent, image GD-ROM, empreintes séparées par des espaces."""
import pathlib, re, sys

text = pathlib.Path(sys.argv[1]).read_text(encoding="utf-8")
text = re.sub(r"/\*.*?\*/", "", text, flags=re.S)
text = re.sub(r"//[^\n]*", "", text)
text = text[text.index("const Game Games[]"):]
known = {l.split("\t")[0] for l in pathlib.Path("Retrova/Resources/naomi_titles.tsv").read_text(encoding="utf-8").splitlines() if l}

head = re.compile(r'\{\s*"([a-z0-9_]+)",\s*(nullptr|NULL|"[^"]*"),\s*"((?:[^"\\]|\\.)*)",\s*0x[0-9a-fA-F]+,')
blob = re.compile(r'\{\s*"([^"]+)",\s*(0x[0-9a-fA-F]+|\d+),\s*(0x[0-9a-fA-F]+|\d+)(?:,\s*(0x[0-9a-fA-F]+|\d+))?(?:,\s*(\w+))?[^}]*\}')
starts = list(head.finditer(text))
rows = []
for i, m in enumerate(starts):
    body = text[m.end():starts[i + 1].start() if i + 1 < len(starts) else len(text)]
    last, crcs = 0, []
    for b in blob.finditer(body):
        last = b.end()
        crc = int(b[4], 0) if b[4] else 0
        if crc and b[5] not in ("Copy", "Eeprom"):
            value = f"{crc:08x}"
            if value not in crcs: crcs.append(value)
    gd = re.search(r'"([^"]+)"', body[last:])
    parent = "" if m[2] in ("nullptr", "NULL") else m[2].strip('"')
    if crcs: rows.append((m[1], parent, gd[1] if gd else "", " ".join(crcs)))
missing = known - {r[0] for r in rows}
print(len(rows), "jeux,", sum(1 for r in rows if r[2]), "sur GD-ROM ; sans empreinte :", sorted(missing))
pathlib.Path("Retrova/Resources/naomi_roms.tsv").write_text("".join("\t".join(r) + "\n" for r in rows), encoding="utf-8")
