#!/usr/bin/env python3
"""Rétrova — es_systems.xml d'ES-DE avec TOUTES ses consoles (comme sur Android). Noms, descriptions, extensions
et plateformes restent ceux d'ES-DE ; la commande de lancement devient « Rétrova » (le jeu part dans Rétrova).
Une console sans moteur dans Rétrova s'affiche quand même (jeux visibles et scrapables) ; au lancement, ES-DE
affiche « pas encore de moteur pour cette console dans Rétrova »."""
import sys, re, pathlib

src, dst = pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2])
# Consoles que Rétrova sait lancer (pour information dans le journal de construction)
WANTED = set("""dreamcast psx ps2 ps3 psp psvita xbox360 gc wii n64 nds snes sfc nes famicom fds megadrive genesis segacd megacd
sega32x mastersystem gamegear pcengine tg16 supergrafx pcenginecd tg-cd gba gbc gb ngp ngpc neogeo cps1 cps2 cps3
naomi atomiswave arcade""".split())
# Consoles où Rétrova a plusieurs moteurs : ES-DE les propose dans « émulateurs alternatifs » (par console) et
# dans la fiche du jeu. Première ligne = choix par défaut d'ES-DE = le moteur réglé dans Rétrova. Le jeton
# « retrova-core:… » est lu par Rétrova au lancement (identifiant d'EmulatorCore, Console.swift).
ENGINES = {
    "psx": [("Beetle PSX HW", "beetlePSX"), ("PCSX ReARMed", "pcsxRearmed")],
    "ps2": [("ARMSX2", "armsx2"), ("Play!", "play")],
    "segacd": [("Genesis Plus GX", "genesisPlusGX"), ("PicoDrive", "picodrive")],
    "megacd": [("Genesis Plus GX", "genesisPlusGX"), ("PicoDrive", "picodrive")],
    "ngp": [("RACE", "race"), ("Beetle NeoPop", "beetleNGP")],
    "ngpc": [("RACE", "race"), ("Beetle NeoPop", "beetleNGP")],
}

# Formats lus par Rétrova (Console.swift) quand ils diffèrent de ceux d'ES-DE. « …dir » : jeu en dossier, dont le lien
# montré à ES-DE porte cette extension (ESDE.relativePath) ; sans elle, ES-DE ouvrirait le dossier au lieu de lancer.
EXTENSIONS = {
    "ps3": "iso chd pkg ps3dir",
    "psvita": "vpk zip pkg psvitadir",
    "xbox360": "iso zar xex xbox360dir",
}

def commands(name):
    lines = ['        <command label="Rétrova (moteur réglé)">%ROM%</command>\n']
    for label, core in ENGINES.get(name, []):
        lines.append(f'        <command label="{label}">%ROM% retrova-core:{core}</command>\n')
    return "".join(lines)

text = src.read_text()
head, rest = text.split("<systemList>", 1)
blocks = re.findall(r"    <system>.*?</system>\n", rest, re.S)
kept = []
for b in blocks:
    name = re.search(r"<name>(.*?)</name>", b).group(1)
    b = re.sub(r"        <command[^>]*>.*?</command>\n", "", b, flags=re.S)
    b = b.replace("        <platform>", commands(name) + "        <platform>", 1)
    if name in EXTENSIONS:
        listed = " ".join(f".{e} .{e.upper()}" for e in EXTENSIONS[name].split())
        b, count = re.subn(r"<extension>.*?</extension>", f"<extension>{listed}</extension>", b)
        assert count == 1, name
    kept.append(b)
dst.parent.mkdir(parents=True, exist_ok=True)
dst.write_text(head + "<systemList>\n" + "".join(kept) + "</systemList>\n")
missing = WANTED - {re.search(r"<name>(.*?)</name>", b).group(1) for b in kept}
print(f"es_systems.xml : {len(kept)} systèmes, dont {len(WANTED) - len(missing)} avec un moteur de Rétrova"
      + (f" (absents d'ES-DE : {' '.join(sorted(missing))})" if missing else ""))
