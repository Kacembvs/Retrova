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
#    ordinateur, puis reprend (temps de jeu, nombre de parties, dernière partie). La commande choisie (menu
#    « émulateurs alternatifs ») est transmise : elle porte le moteur de Rétrova à utiliser.
patch("es-app/src/FileData.cpp", '#include "views/ViewController.h"\n',
      '#include "views/ViewController.h"\n\nextern "C" int retrova_esde_launch_game(const char* path, const char* system, const char* command);\n'
      'extern "C" const char* retrova_esde_rom_directory(void);\n')
patch("es-app/src/FileData.cpp",
      "returnValue = Utils::Platform::launchGameUnix(command, startDirectory, runInBackground);\n",
      "#if defined(__IOS__)\n"
      "AudioManager::getInstance().deinit();\n"
      "returnValue = retrova_esde_launch_game(getSourceFileData()->getPath().c_str(),\n"
      "                                       gameSystem->getName().c_str(), command.c_str());\n"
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
# 13. Menu principal : « Retour à Rétrova » (l'interface de Rétrova reste toujours accessible). ES-DE ne se ferme
#     pas : il est mis en pause et caché, comme pendant un jeu (il ne peut démarrer qu'une fois par lancement de
#     l'appli). « Ouvrir ES-DE » dans Rétrova le réveille ; si la bibliothèque a changé entre-temps, ES-DE
#     actualise sa liste de jeux (même suite d'appels que son menu Utilitaires).
patch("es-app/src/guis/GuiMenu.cpp", '#include "guis/GuiMenu.h"\n',
      '#include "guis/GuiMenu.h"\n\n#include "AudioManager.h"\n\n'
      'extern "C" int retrova_esde_go_home(void);\n')
patch("es-app/src/guis/GuiMenu.cpp",
      "    if (isFullUI)\n        addEntry(_(\"UTILITIES\"), mMenuColorPrimary, true, [this] { openUtilities(); });\n",
      "    if (isFullUI)\n        addEntry(_(\"UTILITIES\"), mMenuColorPrimary, true, [this] { openUtilities(); });\n\n"
      "#if defined(__IOS__)\n"
      "    addEntry(\"RETOUR À RÉTROVA\", mMenuColorPrimary, false, [this] {\n"
      "        mWindow->stopInfoPopup();\n"
      "        // Fiches écrites sur le disque : Rétrova les relit pendant la pause.\n"
      "        if (Settings::getInstance()->getString(\"SaveGamelistsMode\") == \"on exit\") {\n"
      "            for (auto it = SystemData::sSystemVector.cbegin(); it != SystemData::sSystemVector.cend(); ++it)\n"
      "                (*it)->writeMetaData();\n"
      "        }\n"
      "        ViewController::getInstance()->pauseViewVideos();\n"
      "        AudioManager::getInstance().deinit();\n"
      "        const int woken {retrova_esde_go_home()};\n"
      "        AudioManager::getInstance().init();\n"
      "        if (woken < 0)\n"
      "            return;\n"
      "        GuiMenu::close(true);\n"
      "        if (woken == 1)\n"
      "            ViewController::getInstance()->rescanROMDirectory();\n"
      "        else\n"
      "            ViewController::getInstance()->startViewVideos();\n"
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
# 15. « RECHERCHER UN JEU » dans les options de la liste de jeux (sous « aller à… ») : le clavier d'ES-DE, puis la
#     liste des jeux trouvés (nom partiel, sans accents ni majuscules, sous-dossiers compris). Le jeu choisi est
#     sélectionné dans la liste normale (ES-DE ouvre son sous-dossier) : aucun filtre, rien de figé.
SEARCH_CODE = r"""#include <SDL2/SDL.h>

#include "Window.h"
#include "guis/GuiMsgBox.h"
#include "guis/GuiSettings.h"
#include "guis/GuiTextEditKeyboardPopup.h"
#include "guis/GuiTextEditPopup.h"
#include "renderers/Renderer.h"

#include <algorithm>

// Rétrova : recherche d'un jeu par son nom, sans filtre.
namespace
{
    std::string retrovaFold(const std::string& text)
    {
        std::string out {Utils::String::toLower(text)};
        static const std::vector<std::pair<std::string, std::string>> accents {
            {"\xC3\xA0", "a"}, {"\xC3\xA1", "a"}, {"\xC3\xA2", "a"}, {"\xC3\xA4", "a"}, {"\xC3\xA3", "a"},
            {"\xC3\xA5", "a"}, {"\xC3\xA7", "c"}, {"\xC3\xA8", "e"}, {"\xC3\xA9", "e"}, {"\xC3\xAA", "e"},
            {"\xC3\xAB", "e"}, {"\xC3\xAC", "i"}, {"\xC3\xAD", "i"}, {"\xC3\xAE", "i"}, {"\xC3\xAF", "i"},
            {"\xC3\xB1", "n"}, {"\xC3\xB2", "o"}, {"\xC3\xB3", "o"}, {"\xC3\xB4", "o"}, {"\xC3\xB6", "o"},
            {"\xC3\xB5", "o"}, {"\xC3\xB9", "u"}, {"\xC3\xBA", "u"}, {"\xC3\xBB", "u"}, {"\xC3\xBC", "u"},
            {"\xC3\xBD", "y"}, {"\xC3\xBF", "y"}, {"\xC5\x93", "oe"}, {"\xC3\xA6", "ae"}};
        for (const auto& accent : accents)
            out = Utils::String::replace(out, accent.first, accent.second);
        return out;
    }

    void retrovaSearchResults(GuiComponent* options,
                              SystemData* system,
                              const std::string& query,
                              unsigned int color)
    {
        Window* window {Window::getInstance()};
        const std::string trimmed {Utils::String::trim(query)};
        const std::string needle {retrovaFold(trimmed)};
        if (needle.empty())
            return;
        std::vector<FileData*> found;
        for (FileData* game : system->getRootFolder()->getFilesRecursive(GAME, true)) {
            if (retrovaFold(game->getName()).find(needle) != std::string::npos)
                found.push_back(game);
        }
        if (found.empty()) {
            window->pushGui(new GuiMsgBox("AUCUN JEU TROUV\xC3\x89 POUR \xC2\xAB " +
                                          Utils::String::toUpper(trimmed) + " \xC2\xBB"));
            return;
        }
        std::sort(found.begin(), found.end(), [](FileData* a, FileData* b) {
            return Utils::String::toUpper(a->getSortName()) < Utils::String::toUpper(b->getSortName());
        });
        const size_t limit {200};
        const size_t shown {std::min(found.size(), limit)};
        std::string title;
        if (found.size() > limit)
            title = "200 PREMIERS JEUX TROUV\xC3\x89S";
        else if (found.size() == 1)
            title = "1 JEU TROUV\xC3\x89";
        else
            title = std::to_string(found.size()) + " JEUX TROUV\xC3\x89S";
        GuiSettings* results {new GuiSettings(title)};
        for (size_t i {0}; i < shown; ++i) {
            FileData* game {found[i]};
            std::string label {Utils::String::toUpper(game->getName())};
            if (game->getParent() != nullptr && game->getParent() != system->getRootFolder())
                label += "  (" + Utils::String::toUpper(game->getParent()->getName()) + ")";
            ComponentListRow row;
            row.addElement(
                std::make_shared<TextComponent>(label, Font::get(FONT_SIZE_MEDIUM), color), true);
            row.makeAcceptInputHandler([results, options, system, game] {
                // Copies d'abord : supprimer « results » libère cette fonction.
                GuiSettings* resultsMenu {results};
                GuiComponent* optionsMenu {options};
                FileData* target {game};
                ViewController::getInstance()->getGamelistView(system)->setCursor(target);
                delete optionsMenu;
                delete resultsMenu;
            });
            results->addRow(row);
        }
        window->pushGui(results);
    }
} // namespace
"""
patch("es-app/src/guis/GuiGamelistOptions.cpp", "#include <SDL2/SDL.h>\n", SEARCH_CODE)
patch("es-app/src/guis/GuiGamelistOptions.cpp",
      "        if (system->getName() != \"recent\")\n"
      "            mMenu.addWithLabel(_(\"JUMP TO...\"), mJumpToLetterList);\n",
      "        if (system->getName() != \"recent\") {\n"
      "            mMenu.addWithLabel(_(\"JUMP TO...\"), mJumpToLetterList);\n"
      "            row.elements.clear();\n"
      "            row.addElement(std::make_shared<TextComponent>(\"RECHERCHER UN JEU\",\n"
      "                                                           Font::get(FONT_SIZE_MEDIUM),\n"
      "                                                           mMenuColorPrimary),\n"
      "                           true);\n"
      "            row.addElement(mMenu.makeArrow(), false);\n"
      "            row.makeAcceptInputHandler([this] {\n"
      "                const unsigned int color {mMenuColorPrimary};\n"
      "                SystemData* searchSystem {mSystem};\n"
      "                GuiComponent* options {this};\n"
      "                auto search = [options, searchSystem, color](const std::string& text) {\n"
      "                    retrovaSearchResults(options, searchSystem, text, color);\n"
      "                };\n"
      "                if (Settings::getInstance()->getBool(\"VirtualKeyboard\")) {\n"
      "                    const float verticalPosition {\n"
      "                        Renderer::getIsVerticalOrientation() ? mMenu.getPosition().y : 0.0f};\n"
      "                    mWindow->pushGui(new GuiTextEditKeyboardPopup(\n"
      "                        verticalPosition, \"RECHERCHER UN JEU\", \"\", search, false,\n"
      "                        \"RECHERCHER\", \"RECHERCHER ?\"));\n"
      "                }\n"
      "                else {\n"
      "                    mWindow->pushGui(new GuiTextEditPopup(\"RECHERCHER UN JEU\", \"\", search, false,\n"
      "                                                          \"RECHERCHER\", \"RECHERCHER ?\"));\n"
      "                }\n"
      "            });\n"
      "            mMenu.addRow(row);\n"
      "        }\n")
# 16. Jeu que Rétrova ne peut pas lancer (console sans moteur dans Rétrova) : le message de Rétrova remplace
#     « erreur au lancement du jeu (code d'erreur …) ».
patch("es-app/src/FileData.cpp",
      "        window->queueInfoPopup(\n"
      "            Utils::String::format(_(\"ERROR LAUNCHING GAME '%s' (ERROR CODE %i)\"),\n",
      "#if defined(__IOS__)\n"
      "        if (const char* retrovaError {retrova_esde_launch_error()})\n"
      "            window->queueInfoPopup(retrovaError, 6000);\n"
      "        else\n"
      "#endif\n"
      "        window->queueInfoPopup(\n"
      "            Utils::String::format(_(\"ERROR LAUNCHING GAME '%s' (ERROR CODE %i)\"),\n")
patch("es-app/src/FileData.cpp", 'extern "C" const char* retrova_esde_rom_directory(void);\n',
      'extern "C" const char* retrova_esde_rom_directory(void);\n'
      'extern "C" const char* retrova_esde_launch_error(void);\n')
# 17. Barre d'état (batterie, Wi-Fi, réseau mobile) : ES-DE sait l'afficher via le thème (élément « systemstatus »,
#     Linear en a un), mais n'a aucune lecture pour iPhone. Rétrova la fournit ; le thème décide de l'aspect.
patch("es-core/src/SystemStatus.cpp", "#define DEBUG_SYSTEM_STATUS false\n",
      "#define DEBUG_SYSTEM_STATUS false\n\n"
      "#if defined(__IOS__)\n"
      'extern "C" int retrova_sys_wifi(void);\n'
      'extern "C" int retrova_sys_cellular(void);\n'
      'extern "C" int retrova_sys_battery(int* percent, int* charging);\n'
      "#endif\n")
patch("es-core/src/SystemStatus.cpp", "#endif\n\n    mHasWifi = hasWifi;",
      "#endif\n#if defined(__IOS__)\n    hasWifi = retrova_sys_wifi() != 0;\n#endif\n\n    mHasWifi = hasWifi;")
patch("es-core/src/SystemStatus.cpp", "#endif\n\n    mHasCellular = hasCellular;",
      "#endif\n#if defined(__IOS__)\n    hasCellular = retrova_sys_cellular() != 0;\n#endif\n\n    mHasCellular = hasCellular;")
patch("es-core/src/SystemStatus.cpp", "#endif\n\n    if (batteryCapacity < 0)",
      "#endif\n#if defined(__IOS__)\n"
      "    {\n"
      "        int percent {0};\n"
      "        int charging {0};\n"
      "        if (retrova_sys_battery(&percent, &charging) != 0) {\n"
      "            hasBattery = true;\n"
      "            batteryCharging = charging != 0;\n"
      "            batteryCapacity = percent;\n"
      "        }\n"
      "    }\n"
      "#endif\n\n    if (batteryCapacity < 0)")
# 18. L'horloge du thème (en haut, à côté de la barre d'état) est affichée par défaut ; le réglage « AFFICHER
#     L'HORLOGE » d'ES-DE la retire si on le souhaite.
patch("es-core/src/Settings.cpp", 'mBoolMap["DisplayClock"] = {false, false};', 'mBoolMap["DisplayClock"] = {true, true};')
print("patch_esde : ES-DE adapté pour Rétrova")
