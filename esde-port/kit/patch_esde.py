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
      '#include "views/ViewController.h"\n\nextern "C" int retrova_esde_launch_game(const char* path, const char* system);\n'
      'extern "C" const char* retrova_esde_rom_directory(void);\n')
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
# 7. Dossier des jeux : sur iPhone, ES-DE impose Documents/ROMs. Rétrova lui donne le sien (ses jeux locaux et
#    ceux de ses dossiers liés, iCloud compris, réunis sans copie).
patch("es-app/src/FileData.cpp",
      "#elif defined(__IOS__)\n    std::string dir {Utils::FileSystem::getHomePath() + \"/Documents/ROMs\"};\n",
      "#elif defined(__IOS__)\n    if (const char* retrovaDir {retrova_esde_rom_directory()})\n"
      "        return std::string(retrovaDir);\n"
      "    std::string dir {Utils::FileSystem::getHomePath() + \"/Documents/ROMs\"};\n")
# 8. « IMPORTER » (aucun jeu trouvé) : l'importateur d'ES-DE pour iPhone n'est pas public. Les jeux s'ajoutent
#    dans Rétrova ; le bouton l'explique au lieu de ne rien faire.
patch("es-app/src/views/ViewController.cpp",
      "#if defined(__ANDROID__) || defined(__IOS__)\n    mNoGamesMessageBox = new GuiMsgBox(\n"
      "        mNoGamesErrorMessage + mRomDirectory, _(\"IMPORT\"),\n"
      "        [this, gameImporterUpdateFunc] {\n"
      "            mWindow->pushGui(new GuiGameImporter(_(\"GAME IMPORTER\"), gameImporterUpdateFunc));\n"
      "        },\n#elif defined(RETRODECK)\n",
      "#if defined(__IOS__)\n    mNoGamesMessageBox = new GuiMsgBox(\n"
      "        mNoGamesErrorMessage + mRomDirectory, _(\"IMPORT\"),\n"
      "        [this] {\n"
      "            mWindow->pushGui(new GuiMsgBox(\n"
      "                \"LES JEUX VIENNENT DE RÉTROVA : AJOUTEZ-LES DANS RÉTROVA (IMPORTER, OU DOSSIER \"\n"
      "                \"ICLOUD LIÉ), PUIS ROUVREZ ES-DE.\",\n"
      "                _(\"OK\"), nullptr, \"\", nullptr, \"\", nullptr, \"\", nullptr, nullptr, true, true,\n"
      "                (mRenderer->getIsVerticalOrientation() ?\n"
      "                     0.70f :\n"
      "                     0.44f * (1.778f / mRenderer->getScreenAspectRatio()))));\n"
      "        },\n#elif defined(__ANDROID__)\n    mNoGamesMessageBox = new GuiMsgBox(\n"
      "        mNoGamesErrorMessage + mRomDirectory, _(\"IMPORT\"),\n"
      "        [this, gameImporterUpdateFunc] {\n"
      "            mWindow->pushGui(new GuiGameImporter(_(\"GAME IMPORTER\"), gameImporterUpdateFunc));\n"
      "        },\n#elif defined(RETRODECK)\n")
# 9. Lancer un jeu : sur iPhone, pas d'émulateur à chercher (es_find_rules) : c'est toujours Rétrova qui joue.
patch("es-app/src/FileData.cpp",
      "#else\n    emulator = findEmulator(command, false);\n#endif\n",
      "#elif defined(__IOS__)\n"
      "    emulator = std::make_pair(std::string(\"Retrova\"), FileData::findEmulatorResult::FOUND_FILE);\n"
      "#else\n    emulator = findEmulator(command, false);\n#endif\n")
# 10. Échelle de l'écran : ES-DE la lit avant que sa vue OpenGL existe (SDL répond alors 1). Rétrova la donne
#     (3 sur iPhone 17 Pro Max) et met la vue à la même échelle : dessin net, zone sûre au bon endroit.
patch("es-core/src/renderers/Renderer.cpp", '#include "renderers/Renderer.h"\n',
      '#include "renderers/Renderer.h"\n\n#if defined(__IOS__)\nextern "C" int retrova_esde_screen_scale(void);\n#endif\n')
patch("es-core/src/renderers/Renderer.cpp",
      "#if defined(__IOS__)\n    SDL_GetWindowSizeInPixels(mSDLWindow, &width, nullptr);\n#else",
      "#if defined(__IOS__)\n    width = mWindowWidth * retrova_esde_screen_scale();\n#else")
# 11. Le mot de passe ScreenScraper vient de Rétrova (cles-scraper.txt) à chaque ouverture : il n'est pas recopié
#     en clair dans es_settings.xml.
patch("es-core/src/Settings.cpp", '        "PortableMode",\n',
      '        "PortableMode",\n        "ScraperPasswordScreenScraper", // Rétrova : donné à chaque ouverture\n')
# 12. ScreenScraper : identifiants développeur de Rétrova et nom « Retrova » (ceux d'ES-DE appartiennent à ES-DE).
patch("es-app/src/scrapers/ScreenScraper.cpp", '#include "scrapers/ScreenScraper.h"\n',
      '#include "scrapers/ScreenScraper.h"\n\nextern "C" const char* retrova_esde_ss_devid(void);\n'
      'extern "C" const char* retrova_esde_ss_devpassword(void);\n')
patch("es-app/src/scrapers/ScreenScraper.cpp", "Utils::String::scramble(API_DEV_U, API_DEV_KEY)",
      "HttpReq::urlEncode(retrova_esde_ss_devid())", count=2)
patch("es-app/src/scrapers/ScreenScraper.cpp", "Utils::String::scramble(API_DEV_P, API_DEV_KEY)",
      "HttpReq::urlEncode(retrova_esde_ss_devpassword())", count=2)
patch("es-app/src/scrapers/ScreenScraper.cpp", "HttpReq::urlEncode(API_SOFT_NAME)",
      'HttpReq::urlEncode(std::string("Retrova"))', count=2)
# 13. Menu principal : « Retour à Rétrova » (l'interface de Rétrova reste toujours accessible).
patch("es-app/src/guis/GuiMenu.cpp",
      "    if (isFullUI)\n        addEntry(_(\"UTILITIES\"), mMenuColorPrimary, true, [this] { openUtilities(); });\n",
      "    if (isFullUI)\n        addEntry(_(\"UTILITIES\"), mMenuColorPrimary, true, [this] { openUtilities(); });\n\n"
      "#if defined(__IOS__)\n"
      "    addEntry(\"RETOUR À RÉTROVA\", mMenuColorPrimary, false, [] {\n"
      "        SDL_Event quit {};\n"
      "        quit.type = SDL_QUIT;\n"
      "        SDL_PushEvent(&quit);\n"
      "    });\n"
      "#endif\n")
# 14. Jeu resté dans iCloud : badge « cloud », à côté des autres badges d'ES-DE (favori, manuel…), placé et coloré
#     par le thème (slots « all »). Rétrova dit quels jeux sont restés dans iCloud. La liste des noms ne change pas.
patch("es-core/src/components/BadgeComponent.cpp", '#define SLOT_MANUAL "manual"\n',
      '#define SLOT_MANUAL "manual"\n#define SLOT_CLOUD "cloud"\n')
patch("es-core/src/components/BadgeComponent.cpp",
      "SLOT_BROKEN, SLOT_CONTROLLER, SLOT_ALTEMULATOR, SLOT_MANUAL}}",
      "SLOT_BROKEN, SLOT_CONTROLLER, SLOT_ALTEMULATOR, SLOT_MANUAL, SLOT_CLOUD}}")
patch("es-core/src/components/BadgeComponent.cpp",
      '    mBadgeIcons[SLOT_MANUAL] = ":/graphics/badge_manual.svg";\n',
      '    mBadgeIcons[SLOT_MANUAL] = ":/graphics/badge_manual.svg";\n'
      '    mBadgeIcons[SLOT_CLOUD] = ":/graphics/badge_cloud.svg";\n')
patch("es-app/src/views/GamelistView.cpp", '#include "views/GamelistView.h"\n',
      '#include "views/GamelistView.h"\n\nextern "C" int retrova_esde_is_cloud(const char* path);\n')
patch("es-app/src/views/GamelistView.cpp",
      "                else if (badge == \"manual\") {\n"
      "                    if (file->getManualPath() != \"\")\n"
      "                        badgeSlots.emplace_back(badgeInfo);\n"
      "                }\n",
      "                else if (badge == \"manual\") {\n"
      "                    if (file->getManualPath() != \"\")\n"
      "                        badgeSlots.emplace_back(badgeInfo);\n"
      "                }\n"
      "                else if (badge == \"cloud\") {\n"
      "                    if (file->getType() == GAME &&\n"
      "                        retrova_esde_is_cloud(file->getPath().c_str()))\n"
      "                        badgeSlots.emplace_back(badgeInfo);\n"
      "                }\n")
print("patch_esde : ES-DE adapté pour Rétrova")
