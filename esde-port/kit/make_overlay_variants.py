#!/usr/bin/env python3
"""Rétrova — manette tactile d'ES-DE aux couleurs du « type de manette » choisi dans ES-DE.

ES-DE n'a qu'un jeu de dessins pour sa manette tactile (graphics/overlay, style Xbox). Pour les autres manettes,
ce script assemble des variantes avec les dessins d'ES-DE uniquement (MIT) :
- boutons A/B/X/Y : le rond transparent de la manette tactile + le symbole de l'icône d'aide d'ES-DE
  (graphics/help/button_<a|b|x|y>_<PS|switch|SNES>.svg, sans son disque plein) ;
- Select/Start : le rectangle arrondi transparent de la manette tactile + l'icône d'aide d'ES-DE au centre.
Fichiers écrits dans graphics/overlay/ : button_a_PS.svg, button_back_PS5.svg, etc.

Usage : make_overlay_variants.py <dossier resources d'ES-DE> <dossier graphics/overlay de sortie>
"""
import re
import sys
import pathlib

src = pathlib.Path(sys.argv[1]) / "graphics" / "help"
dst = pathlib.Path(sys.argv[2])
dst.mkdir(parents=True, exist_ok=True)

FACE_STYLES = ["PS", "switch", "SNES"]
PILL_STYLES = ["PS123", "PS4", "PS5", "XBOX360", "switch", "SNES"]

# Style des dessins de la manette tactile d'ES-DE (overlay/button_a.svg, button_start.svg).
SHAPE = ("fill:#ffffff;fill-opacity:0.25;fill-rule:evenodd;stroke:#ffffff;stroke-width:{w};"
         "stroke-linecap:square;stroke-miterlimit:4")
HEAD = '<?xml version="1.0" encoding="UTF-8" standalone="no"?>\n<svg width="{w}" height="{h}" version="1.1" ' \
       'viewBox="0 0 {w} {h}" xmlns="http://www.w3.org/2000/svg">\n'


def symbol_path(text):
    """Chemin du symbole d'une icône d'aide : on retire le premier sous-chemin (le disque plein de rayon 28)."""
    paths = re.findall(r'<path\b[^>]*?\sd="([^"]+)"', text, re.S)
    assert paths, "aucun chemin"
    d = paths[0].strip()
    start = re.match(r'[Mm]\s*([-\d.]+)[\s,]+([-\d.]+)', d)
    assert start, "début de chemin inattendu : " + d[:30]
    end = re.search(r'[zZ]', d)
    assert end, "disque non fermé"
    first = d[:end.end()]
    # Le disque d'ES-DE commence en haut du cercle (32,4) : on le vérifie pour ne jamais retirer autre chose.
    assert abs(float(start.group(1)) - 32) < 0.01 and abs(float(start.group(2)) - 4) < 0.01, first[:40]
    rest = d[end.end():].strip()
    assert rest, "symbole vide"
    # Après « z », un « m » relatif part du début du sous-chemin retiré : on garde ce point de départ.
    return "M 32,4 " + rest


def face(style, letter):
    text = (src / f"button_{letter}_{style}.svg").read_text()
    d = symbol_path(text)
    # Même proportions que la manette tactile : rond de 52 (contour 1,735) ; symbole agrandi de 64 à 52 de cadre.
    k = 25.13261 / 28.0 * 1.1  # symbole un peu plus grand dans le rond, comme les lettres d'ES-DE
    t = 26.0 - 32.0 * k
    out = HEAD.format(w=52, h=52)
    out += f'  <circle style="{SHAPE.format(w=1.735)}" cx="26" cy="26" r="25.13261" />\n'
    out += (f'  <path style="{SHAPE.format(w=1.735 / k)}" transform="matrix({k:.6f},0,0,{k:.6f},{t:.6f},{t:.6f})" '
            f'd="{d}" />\n')
    out += "</svg>\n"
    (dst / f"button_{letter}_{style}.svg").write_text(out)


def pill(style, which):
    text = (src / f"button_{which}_{style}.svg").read_text()
    body = re.search(r'<svg\b[^>]*>(.*)</svg>', text, re.S).group(1)
    body = re.sub(r'<metadata\b.*?</metadata>', "", body, flags=re.S)
    body = re.sub(r'<defs\b[^>]*/>|<defs\b.*?</defs>', "", body, flags=re.S)
    # Restes d'Inkscape (espaces de noms non déclarés ici) : inutiles au dessin.
    body = re.sub(r'<(sodipodi|inkscape):\w+\b[^>]*/>|<(sodipodi|inkscape):(\w+)\b.*?</\2:\3>', "", body,
                  flags=re.S)
    body = re.sub(r'\s(sodipodi|inkscape):[\w-]+="[^"]*"', "", body)
    # Icône d'aide (64 × 64) centrée dans le rectangle de la manette tactile (52 × 38).
    k = 30.0 / 64.0
    tx, ty = 26.0 - 32.0 * k, 19.0 - 32.0 * k
    out = HEAD.format(w=52, h=38)
    out += (f'  <rect style="{SHAPE.format(w=1.7269)}" width="50.273098" height="36.273098" x="0.863451" '
            f'y="0.863451" rx="8.8424253" ry="8.8422565" />\n')
    out += f'  <g transform="matrix({k:.6f},0,0,{k:.6f},{tx:.6f},{ty:.6f})">{body}</g>\n'
    out += "</svg>\n"
    (dst / f"button_{which}_{style}.svg").write_text(out)


count = 0
for style in FACE_STYLES:
    for letter in "abxy":
        face(style, letter)
        count += 1
for style in PILL_STYLES:
    for which in ("back", "start"):
        pill(style, which)
        count += 1
print(f"Manette tactile : {count} dessins pour les autres types de manette")
