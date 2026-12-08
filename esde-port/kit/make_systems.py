#!/usr/bin/env python3
"""Rétrova — es_systems.xml d'ES-DE réduit aux consoles de Rétrova. Noms, descriptions, extensions et
plateformes restent ceux d'ES-DE ; la commande de lancement devient « Rétrova » (le jeu part dans Rétrova)."""
import sys, re, pathlib

src, dst = pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2])
WANTED = set("""dreamcast psx ps2 psp gc wii n64 nds snes sfc nes famicom fds megadrive genesis segacd megacd
sega32x mastersystem gamegear pcengine tg16 supergrafx pcenginecd tg-cd gba gbc gb neogeo cps1 cps2 cps3
naomi atomiswave arcade""".split())
text = src.read_text()
head, rest = text.split("<systemList>", 1)
blocks = re.findall(r"    <system>.*?</system>\n", rest, re.S)
kept = []
for b in blocks:
    name = re.search(r"<name>(.*?)</name>", b).group(1)
    if name not in WANTED:
        continue
    b = re.sub(r"        <command[^>]*>.*?</command>\n", "", b, flags=re.S)
    b = b.replace("        <platform>", '        <command label="Rétrova">%ROM%</command>\n        <platform>', 1)
    kept.append(b)
dst.parent.mkdir(parents=True, exist_ok=True)
dst.write_text(head + "<systemList>\n" + "".join(kept) + "</systemList>\n")
missing = WANTED - {re.search(r"<name>(.*?)</name>", b).group(1) for b in kept}
print(f"es_systems.xml : {len(kept)} systèmes" + (f" (absents d'ES-DE : {' '.join(sorted(missing))})" if missing else ""))
