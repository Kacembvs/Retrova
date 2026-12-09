#!/usr/bin/env python3
"""Rétrova — adapte le code d'ES-DE (MIT) pour qu'il tourne DANS Rétrova au lieu d'être une appli à part.
Chaque modification est petite et vérifiée : si ES-DE change, le script s'arrête au lieu de deviner."""
import sys, pathlib

E = pathlib.Path(sys.argv[1])

def patch(rel, old, new, count=1):
    p = E / rel
    s = p.read_text()
    n = s.count(old)
    if n != count:
        sys.exit(f"patch_esde : « {old[:60]} » trouvé {n} fois dans {rel} (attendu {count})")
    p.write_text(s.replace(old, new))

# 1. main() devient esde_main() : Rétrova l'appelle et reprend la main à la fin (pas de exit(0)).
patch("es-app/src/main.cpp", "int main(int argc, char* argv[])", "int esde_main(int argc, char* argv[])")
patch("es-app/src/main.cpp", "#include <time.h>\n",
      '#include <time.h>\n\nextern "C" int retrova_esde_paused(void);\nextern "C" void retrova_esde_idle(void);\n')
patch("es-app/src/main.cpp", "#if defined(__IOS__)\n    exit(0);\n#endif\n", "")
# 2. En arrière-plan (ou pendant un jeu de Rétrova), ES-DE ne dessine plus : iOS tue une appli qui dessine
#    en OpenGL quand elle n'est pas à l'écran.
patch("es-app/src/main.cpp", "    while (true) {\n",
      "    while (true) {\n"
      "        if (retrova_esde_paused()) {\n"
      "            retrova_esde_idle();\n"
      "            lastTime = static_cast<int>(SDL_GetTicks());\n"
      "            continue;\n"
      "        }\n")
# 3. Données d'ES-DE = dossier Documents de Rétrova : mêmes gamelists, médias (downloaded_media) et thèmes.
patch("es-core/src/utils/FileSystemUtil.cpp", 'return getHomePath() + "/Documents/ES-DE";',
      'return getHomePath() + "/Documents";')
# 4. La fenêtre d'ES-DE est rattachée à la scène de Rétrova (SDL2 ne connaît pas les scènes d'iOS 13+).
patch("es-core/src/renderers/RendererOpenGL.cpp", "#include <SDL2/SDL_syswm.h>\n#endif\n",
      '#include <SDL2/SDL_syswm.h>\nextern "C" void retrova_esde_attach_window(void*);\n#endif\n')
patch("es-core/src/renderers/RendererOpenGL.cpp", "    if (uiWindow) {\n",
      "    if (uiWindow) {\n        retrova_esde_attach_window(reinterpret_cast<void*>(uiWindow));\n")
# 5. Lancer un jeu = le confier à Rétrova (ses moteurs, son écran de jeu). ES-DE attend la fin du jeu comme sur
#    ordinateur, puis reprend (temps de jeu, nombre de parties, dernière partie).
patch("es-app/src/FileData.cpp", '#include "views/ViewController.h"\n',
      '#include "views/ViewController.h"\n\nextern "C" int retrova_esde_launch_game(const char* path, const char* system);\n')
patch("es-app/src/FileData.cpp",
      "returnValue = Utils::Platform::launchGameUnix(command, startDirectory, runInBackground);\n",
      "#if defined(__IOS__)\n"
      "AudioManager::getInstance().deinit();\n"
      "returnValue = retrova_esde_launch_game(getSourceFileData()->getPath().c_str(),\n"
      "                                       gameSystem->getName().c_str());\n"
      "AudioManager::getInstance().init();\n"
      "#else\n"
      "returnValue = Utils::Platform::launchGameUnix(command, startDirectory, runInBackground);\n"
      "#endif\n")
# 6. Journal d'ES-DE écrit ligne par ligne (comme pour RetroDECK) : si ES-DE s'arrête net, es_log.txt montre
#    jusqu'où il est allé.
patch("es-core/src/Log.cpp", "    #if defined(RETRODECK)\n        sFile.flush();\n    #endif\n",
      "    #if defined(RETRODECK) || defined(__IOS__)\n        sFile.flush();\n    #endif\n")
print("patch_esde : ES-DE adapté pour Rétrova")
