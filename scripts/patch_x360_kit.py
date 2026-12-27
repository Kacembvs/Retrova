#!/usr/bin/env python3
"""Adapte les sources de XeniOS (Xbox 360, basé sur Xenia) pour Rétrova. Chaque remplacement doit trouver exactement
son texte, sinon la construction s'arrête."""
import pathlib
import shutil
import sys

root, kit = pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2])


def replace(name, old, new, count=1):
    path = root / name
    text = path.read_text(encoding="utf-8")
    found = text.count(old)
    if found != count:
        sys.exit(f"{name} : texte attendu {count} fois, trouvé {found} fois :\n{old}")
    path.write_text(text.replace(old, new), encoding="utf-8")


# La bibliothèque de Rétrova à la place de l'app XeniOS (et de son interface, jamais construite)
replace("src/xenia/app/CMakeLists.txt", "  include(${PROJECT_SOURCE_DIR}/cmake/ios/App.cmake)\n",
        '  include("${RETROVA_X360KIT}/retrova_target.cmake")\n')
# Contexte réduit : messages, clavier et succès des jeux, sans les écrans de XeniOS
shutil.copy(kit / "windowed_app_context_ios.h", root / "src/xenia/ui/ios/app/windowed_app_context_ios.h")
# XeniOS est construit avec Xcode 27, Rétrova avec Xcode 26 : un avertissement nouveau ne doit pas tout arrêter
replace("cmake/XeniaHelpers.cmake", "    target_compile_options(${target} PRIVATE -Werror)\n", "")
# Le script JIT de Rétrova prépare aussi les zones situées au-delà de 8 Go (la PS3 s'en sert) : sans place plus bas,
# XeniOS fermait l'app ici
replace("src/xenia/cpu/backend/jit_memory_ios.cc",
        "      // whatever heap pages are there.\n      xe::FatalError(\n",
        "      // whatever heap pages are there.\n      XELOGW(\n")
# Le compilateur de Xcode 26 ne déduit pas la taille de ce tableau quand il sert avant d'être instancié
replace("src/xenia/cpu/backend/interpreter_pieces.h",
        "static constexpr Instruction kInstructions[] = {", "static constexpr Instruction kInstructions[kCount] = {")
print("XeniOS adapté pour Rétrova")
