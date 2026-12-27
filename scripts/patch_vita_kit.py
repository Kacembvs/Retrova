#!/usr/bin/env python3
"""Adapte les sources de Hinoki (PS Vita, basé sur Vita3K) pour Rétrova : la cible CMake devient une bibliothèque
sans l'interface de l'app. Chaque remplacement doit trouver exactement son texte, sinon la construction s'arrête."""
import pathlib
import sys

root = pathlib.Path(sys.argv[1])


def replace(name, old, new, count=1):
    path = root / name
    text = path.read_text(encoding="utf-8")
    found = text.count(old)
    if found != count:
        sys.exit(f"{name} : texte attendu {count} fois, trouvé {found} fois :\n{old}")
    path.write_text(text.replace(old, new), encoding="utf-8")


cmake = "vita3k/CMakeLists.txt"
replace(cmake, "\tinclude(${CMAKE_CURRENT_SOURCE_DIR}/ios/ios_target.cmake)\n",
        '\tinclude("${RETROVA_VITAKIT}/retrova_target.cmake")\n')
replace(cmake, "\tinclude(${CMAKE_CURRENT_SOURCE_DIR}/ios/ios_bundle.cmake)\n",
        "\t# Rétrova assemble le framework elle-même (scripts/build_vita_kit.sh)\n")
print("Hinoki adapté pour Rétrova")
