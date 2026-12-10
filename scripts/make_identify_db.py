#!/usr/bin/env python3
"""Base d'identification des jeux : CRC32 → nom propre, d'après les DAT No-Intro de libretro-database.

    python3 -I scripts/make_identify_db.py <dossier libretro-database> assets/identify

Un fichier par système (assets/identify/<clé>.tsv) : « CRC32 (hex)\ttaille\tnom du jeu ».
Données : libretro-database (CC BY-SA 4.0), issues des DAT de No-Intro (mentions dans assets/CREDITS.txt)."""
import os, re, sys

DATS = {
    "gb": "Nintendo - Game Boy", "gbc": "Nintendo - Game Boy Color", "gba": "Nintendo - Game Boy Advance",
    "nes": "Nintendo - Nintendo Entertainment System", "fds": "Nintendo - Family Computer Disk System",
    "snes": "Nintendo - Super Nintendo Entertainment System", "md": "Sega - Mega Drive - Genesis",
    "sms": "Sega - Master System - Mark III", "gg": "Sega - Game Gear",
    "pce": "NEC - PC Engine - TurboGrafx 16", "sgx": "NEC - PC Engine SuperGrafx",
    "ngp": "SNK - Neo Geo Pocket", "ngpc": "SNK - Neo Geo Pocket Color",
}
GAME = re.compile(r'^game \(\s*$')
NAME = re.compile(r'^\s*name "(.*)"\s*$')
ROM = re.compile(r'^\s*rom \( name "(.*?)" size (\d+) crc ([0-9A-Fa-f]{8})')

def main(src, out):
    os.makedirs(out, exist_ok=True)
    for key, dat in sorted(DATS.items()):
        path = os.path.join(src, "metadat", "no-intro", dat + ".dat")
        seen, rows, game = set(), [], None
        in_game = False
        with open(path, encoding="utf-8", errors="replace") as f:
            for line in f:
                if GAME.match(line):
                    in_game, game = True, None
                    continue
                if not in_game:
                    continue
                if game is None:
                    m = NAME.match(line)
                    if m:
                        game = m.group(1)
                    continue
                m = ROM.match(line)
                if m and game:
                    crc = m.group(3).upper()
                    if crc not in seen:
                        seen.add(crc)
                        rows.append(f"{crc}\t{m.group(2)}\t{game}")
        with open(os.path.join(out, key + ".tsv"), "w", encoding="utf-8") as f:
            f.write("\n".join(rows) + "\n")
        print(f"{key}: {len(rows)} jeux")

if __name__ == "__main__":
    main(sys.argv[1], sys.argv[2])
