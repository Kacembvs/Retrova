#!/usr/bin/env python3
"""Commandes de chaque borne Naomi / Atomiswave, lues dans Flycast → Retrova/Resources/naomi_controls.tsv.

La manette tactile n'affiche ainsi que les boutons du jeu, avec leur vrai nom, et des pédales pour les jeux de course.
Usage : make_naomi_controls.py <flycast>/core/hw/naomi      (préprocesseur seul : rien n'est compilé)
Colonnes : jeu, boutons « touche:nom », axes « touche:nom » (séparés par |)."""
import pathlib, re, subprocess, sys

root = pathlib.Path(sys.argv[1])
source = re.sub(r"^\s*#(include|pragma)[^\n]*", "", (root / "naomi_roms_input.h").read_text(encoding="utf-8"), flags=re.M)
out = subprocess.run(["gcc", "-E", "-P", "-x", "c++", "-"], input=source, capture_output=True, text=True, check=True).stdout

# Touche du moteur → bouton de Rétrova (nao_joymap et aw_joymap dans shell/libretro/libretro.cpp)
KEYS = {f"{p}_BTN{i}_KEY": k for p in ("NAOMI", "AWAVE") for i, k in enumerate(["b", "a", "y", "x", "r", "l", "r2", "l2"])}
MOVES = {f"{p}_{d}_KEY": d.lower() for p in ("NAOMI", "AWAVE") for d in ("UP", "DOWN", "LEFT", "RIGHT")}
AXES = {("Full", 0): "steer", ("Half", 4): "r2", ("Half", 5): "l2"}

tables = {}
for m in re.finditer(r"InputDescriptors\s+(\w+)\s*=\s*\{(.*?)\}\s*;", out, flags=re.S):
    buttons, axes = [], []
    for key, label in re.findall(r"\{\s*(\w+_KEY)\s*,\s*\"([^\"]*)\"", m[2]):
        name = KEYS.get(key) or (MOVES.get(key) if label.strip() else None)
        if name: buttons.append(f"{name}:{label.strip().upper()}")
    for label, kind, index in re.findall(r"\{\s*\"([^\"]*)\"\s*,\s*(Full|Half)\s*,\s*(\d+)", m[2]):
        axes.append(f"{AXES.get((kind, int(index)), kind.lower() + index)}:{label.strip().upper()}")
    tables[m[1]] = ("|".join(buttons), "|".join(axes))

text = (root / "naomi_roms.cpp").read_text(encoding="utf-8")
text = re.sub(r"//[^\n]*", "", re.sub(r"/\*.*?\*/", "", text, flags=re.S))
text = text[text.index("const Game Games[]"):]
head = list(re.finditer(r'\{\s*"([a-z0-9_]+)",\s*(?:nullptr|NULL|"[^"]*"),\s*"(?:[^"\\]|\\.)*",\s*0x[0-9a-fA-F]+,', text))
rows = []
for i, m in enumerate(head):
    body = text[m.end():head[i + 1].start() if i + 1 < len(head) else len(text)]
    used = re.search(r"&(\w+_inputs)", body)
    if used and used[1] in tables: rows.append((m[1],) + tables[used[1]])
pathlib.Path("Retrova/Resources/naomi_controls.tsv").write_text("".join("\t".join(r) + "\n" for r in rows), encoding="utf-8")
print(len(head), "jeux,", len(rows), "avec leurs commandes")
