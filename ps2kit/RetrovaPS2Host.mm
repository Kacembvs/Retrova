// Rétrova — hôte du cœur PS2 ARMSX2 (PCSX2 pour iPhone) dans l'app Rétrova.
//
// L'app ARMSX2 prépare son émulateur dans son AppDelegate et son SceneDelegate, puis montre son propre
// menu SwiftUI. Ici, Rétrova garde sa fenêtre et son interface : on reprend la même préparation
// (dossiers, réglages, SDL, fil de la machine virtuelle) sans prendre la main sur l'application, et on
// expose quelques fonctions C que l'app charge avec dlopen (comme les cœurs libretro).

#define SDL_MAIN_HANDLED
#include <SDL3/SDL.h>
#include <SDL3/SDL_main.h>

#include <string>
#include <sys/stat.h>

#include "common/Console.h"
#include "common/Path.h"
#include "common/Darwin/DarwinMisc.h"
#include "pcsx2/Config.h"
#include "pcsx2/Host.h"
#include "pcsx2/VMManager.h"
#include "pcsx2/PerformanceMetrics.h"
#include "common/FileSystem.h"
#include "common/Error.h"

#include <memory>

#import <UIKit/UIKit.h>
#import "ARMSX2Bridge.h"
#import "ARMSX2GameView.h"
#import "PCSX2SceneDelegate.h"
#import "SceneDelegateInternal.h"
#include "IOSRuntime.h"

#define RETROVA_EXPORT extern "C" __attribute__((visibility("default")))

// Méthodes internes du SceneDelegate d'ARMSX2, réutilisées telles quelles
@interface PCSX2SceneDelegate (RetrovaHost)
- (void)loadSettingsOnce;
- (void)addVMObserversOnce;
@end

static PCSX2SceneDelegate *s_delegate = nil;
static bool s_prepared = false;

/// Mêmes dossiers que l'app ARMSX2, rangés dans Documents/PS2 (voir le correctif de documentsDirectory)
static void SetupDirectories(const std::string& dataRoot)
{
    const char* dirs[] = {"bios", "iso", "logs", "memcards", "savestates", "snaps", "cheats", "patches", "cache",
                          "covers", "gamesettings", "textures", "inputprofiles", "videos", "inis", "resources"};
    mkdir(dataRoot.c_str(), 0755);
    for (auto d : dirs)
        mkdir((dataRoot + "/" + d).c_str(), 0755);

    EmuFolders::DataRoot = dataRoot;
    EmuFolders::Settings = dataRoot + "/inis";
    EmuFolders::Bios = dataRoot + "/bios";
    EmuFolders::Logs = dataRoot + "/logs";
    EmuFolders::Savestates = dataRoot + "/savestates";
    EmuFolders::MemoryCards = dataRoot + "/memcards";
    EmuFolders::Snapshots = dataRoot + "/snaps";
    EmuFolders::Cheats = dataRoot + "/cheats";
    EmuFolders::Patches = dataRoot + "/patches";
    EmuFolders::Cache = dataRoot + "/cache";
    EmuFolders::Covers = dataRoot + "/covers";
    EmuFolders::GameSettings = dataRoot + "/gamesettings";
    EmuFolders::Textures = dataRoot + "/textures";
    EmuFolders::InputProfiles = dataRoot + "/inputprofiles";
    EmuFolders::UserResources = dataRoot + "/resources";
}

/// Prépare l'émulateur une fois pour toutes (appelé au premier lancement d'un jeu PS2).
/// `windowScene` : la scène de Rétrova, à laquelle SDL rattache sa fenêtre (cachée).
RETROVA_EXPORT bool retrova_ps2_prepare(void* windowScene)
{
    if (s_prepared) return true;
    @autoreleasepool {
        [UIDevice currentDevice].batteryMonitoringEnabled = YES;
        NSString* documents = [ARMSX2Bridge documentsDirectory];
        const std::string dataRoot = documents.UTF8String;
        SetupDirectories(dataRoot);

        // Ressources (GameDB, polices, shaders, default.metallib) : dans le framework lui-même
        NSBundle* kit = [NSBundle bundleForClass:[ARMSX2Bridge class]];
        EmuFolders::AppRoot = kit.bundlePath.UTF8String;
        EmuFolders::Resources = kit.resourcePath.UTF8String;

        NSString* caches = NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES).firstObject;
        if (caches.length > 0) setenv("XDG_CACHE_HOME", caches.UTF8String, 1);

        // Journal du cœur PS2 : Documents/Journaux/ps2.log (le reste de Rétrova a ses propres journaux)
        NSString* logs = [[NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES) firstObject]
            stringByAppendingPathComponent:@"Journaux"];
        [[NSFileManager defaultManager] createDirectoryAtPath:logs withIntermediateDirectories:YES attributes:nil error:nil];
        NSString* logPath = [logs stringByAppendingPathComponent:@"ps2.log"];
        if (freopen(logPath.UTF8String, "w", stderr) != nullptr) {
            setvbuf(stderr, nullptr, _IONBF, 0);
            DarwinMisc::SetCrashLogFD(fileno(stderr));
        }
        Log::SetConsoleOutputLevel(LOGLEVEL::LOGLEVEL_INFO);
        Console.WriteLn("Rétrova PS2: data %s, resources %s", dataRoot.c_str(), EmuFolders::Resources.c_str());

        ARMSX2SessionDiagnosticsStart();
        ARMSX2ConfigureImGuiFonts("retrova-launch");
        DarwinMisc::SetJITActivityQuery(&ARMSX2JITWorkerBusy);

        SDL_SetMainReady();
        if (!SDL_Init(SDL_INIT_VIDEO | SDL_INIT_AUDIO | SDL_INIT_GAMEPAD)) {
            Console.Error("Rétrova PS2: SDL_Init failed: %s", SDL_GetError());
            return false;
        }
        ARMSX2InstallNativeGamepadDpadObserversOnMain();

        s_delegate = [PCSX2SceneDelegate new];
        [s_delegate loadSettingsOnce];

        // SDL a besoin d'une fenêtre ; elle reste cachée : l'image va dans la vue de jeu de Rétrova
        Host::g_sdl_window = SDL_CreateWindow("PCSX2 iOS", 1280, 720, SDL_WINDOW_METAL | SDL_WINDOW_RESIZABLE | SDL_WINDOW_HIDDEN);
        if (!Host::g_sdl_window) {
            Console.Error("Rétrova PS2: SDL_CreateWindow failed: %s", SDL_GetError());
            return false;
        }
        UIWindow* sdlWindow = (__bridge UIWindow*)SDL_GetPointerProperty(
            SDL_GetWindowProperties(Host::g_sdl_window), SDL_PROP_WINDOW_UIKIT_WINDOW_POINTER, NULL);
        if (sdlWindow) {
            if (windowScene) sdlWindow.windowScene = (__bridge UIWindowScene*)windowScene;
            sdlWindow.hidden = YES;
            s_sdlRootVC = sdlWindow.rootViewController;
            s_rootVC = sdlWindow.rootViewController;
        }
        if (!g_gameRenderView) {
            g_gameRenderView = [[ARMSX2GameView alloc] initWithFrame:CGRectZero];
            g_gameRenderView.backgroundColor = [UIColor blackColor];
            g_gameRenderView.clipsToBounds = YES;
        }
        [s_delegate addVMObserversOnce];
        s_prepared = true;
    }
    return true;
}

/// Vue où le cœur dessine le jeu (CAMetalLayer), à placer dans l'écran de jeu de Rétrova
RETROVA_EXPORT void* retrova_ps2_game_view(void)
{
    return (__bridge void*)[ARMSX2Bridge gameRenderView];
}

RETROVA_EXPORT bool retrova_ps2_has_bios(void) { return [ARMSX2Bridge hasBIOS]; }

/// Choisit le BIOS (nom de fichier dans Documents/PS2/bios, choisi dans les réglages de Rétrova).
/// Vide ou introuvable : le premier BIOS valide. Renvoie vrai si un BIOS utilisable est en place.
RETROVA_EXPORT bool retrova_ps2_use_bios(const char* name)
{
    NSString* wanted = name ? [NSString stringWithUTF8String:name] : @"";
    NSString* chosen = nil;
    for (ARMSX2BIOSInfo* info in [ARMSX2Bridge availableBIOSInfos]) {
        if (!info.valid) continue;
        if (!chosen) chosen = info.fileName;
        if ([info.fileName isEqualToString:wanted]) { chosen = info.fileName; break; }
    }
    if (!chosen) return false;
    if (![[ARMSX2Bridge defaultBIOSName] isEqualToString:chosen]) [ARMSX2Bridge setDefaultBIOS:chosen];
    Console.WriteLn("Rétrova PS2: BIOS %s", chosen.UTF8String);
    return [ARMSX2Bridge hasBIOS];
}

/// Dossier où ranger les BIOS PS2 (Documents/PS2/bios)
RETROVA_EXPORT const char* retrova_ps2_bios_directory(void)
{
    static std::string path;
    path = [ARMSX2Bridge biosDirectory].UTF8String;
    return path.c_str();
}

/// Lance un jeu (chemin absolu : .iso, .chd, .cso…)
RETROVA_EXPORT void retrova_ps2_boot(const char* path)
{
    NSString* game = [NSString stringWithUTF8String:path];
    [ARMSX2Bridge bootISO:game];
    [ARMSX2Bridge requestVMBootLoadingLastSaveState:NO];
}

RETROVA_EXPORT void retrova_ps2_stop(void) { [ARMSX2Bridge requestVMStop]; }

/// Arrêt complet de la machine PS2 une fois le jeu arrêté : toute sa mémoire est rendue (patch_armsx2_kit.py, 7)
extern "C" bool ARMSX2_RetrovaReleaseVMThread(double timeoutSeconds);
RETROVA_EXPORT bool retrova_ps2_release(double timeout_seconds) { return ARMSX2_RetrovaReleaseVMThread(timeout_seconds); }
RETROVA_EXPORT void retrova_ps2_set_paused(bool paused) { [ARMSX2Bridge setVMPaused:paused]; }
RETROVA_EXPORT bool retrova_ps2_is_running(void) { return [ARMSX2Bridge isVMRunning]; }

/// Boutons de la manette PS2 (ordre de ARMSX2PadButton : haut, bas, gauche, droite, ✕, ○, □, △, L1, R1, L2, R2,
/// Start, Select, L3, R3)
RETROVA_EXPORT void retrova_ps2_set_button(int button, bool pressed)
{
    if (button < ARMSX2PadButtonUp || button > ARMSX2PadButtonR3) return;
    [ARMSX2Bridge setPadButton:(ARMSX2PadButton)button pressed:pressed];
}

/// Sticks : 0 = gauche, 1 = droit ; x et y entre -1 et 1
RETROVA_EXPORT void retrova_ps2_set_stick(int stick, float x, float y)
{
    if (stick == 0) [ARMSX2Bridge setLeftStickX:x Y:y];
    else [ARMSX2Bridge setRightStickX:x Y:y];
}

/// Sauvegarde / chargement d'état dans un fichier choisi par Rétrova (Documents/Etats), comme pour les
/// autres consoles. Le travail se fait sur le fil du processeur émulé ; `done(ok)` est appelé sur le fil principal.
static dispatch_queue_t StateQueue()
{
    static dispatch_queue_t queue = dispatch_queue_create("com.kacembvs.retrova.ps2.states", DISPATCH_QUEUE_SERIAL);
    return queue;
}

RETROVA_EXPORT void retrova_ps2_save_state(const char* path, void (*done)(bool ok, void* context), void* context)
{
    std::string target(path);
    dispatch_async(StateQueue(), ^{
        auto error = std::make_shared<std::string>();
        bool started = false;
        VMManager::WaitForSaveStateFlush();
        Host::RunOnCPUThread([&target, &started, error]() {
            if (!VMManager::HasValidVM()) return;
            started = true;
            VMManager::SaveState(target.c_str(), false, false, [error](const std::string& message) { *error = message; });
        }, true);
        VMManager::WaitForSaveStateFlush();
        const bool ok = started && error->empty() && FileSystem::FileExists(target.c_str());
        if (!ok) Console.Error("Rétrova PS2: échec de la sauvegarde d'état %s %s", target.c_str(), error->c_str());
        dispatch_async(dispatch_get_main_queue(), ^{ if (done) done(ok, context); });
    });
}

RETROVA_EXPORT void retrova_ps2_load_state(const char* path, void (*done)(bool ok, void* context), void* context)
{
    std::string source(path);
    dispatch_async(StateQueue(), ^{
        bool ok = false;
        VMManager::WaitForSaveStateFlush();
        Host::RunOnCPUThread([&source, &ok]() {
            if (!VMManager::HasValidVM()) return;
            Error error;
            ok = VMManager::LoadState(source.c_str(), &error);
            if (!ok) Console.Error("Rétrova PS2: échec du chargement d'état %s %s", source.c_str(), error.GetDescription().c_str());
        }, true);
        dispatch_async(dispatch_get_main_queue(), ^{ if (done) done(ok, context); });
    });
}

/// Nombre d'images produites depuis le démarrage : passe à 1 quand le jeu affiche sa première image
RETROVA_EXPORT unsigned long long retrova_ps2_frame_number(void) { return PerformanceMetrics::GetFrameNumber(); }

/// Images par seconde affichées et vitesse (100 = normale), pour l'indicateur de performances
RETROVA_EXPORT float retrova_ps2_fps(void) { return PerformanceMetrics::GetFPS(); }
RETROVA_EXPORT float retrova_ps2_speed(void) { return PerformanceMetrics::GetSpeed(); }

/// Avance rapide : `percent` = 100 pour la vitesse normale, 200 ou 300 pour ×2 ou ×3
RETROVA_EXPORT void retrova_ps2_set_speed(int percent)
{
    [ARMSX2Bridge setRuntimeFastForwardEnabled:(percent > 100) speedPercent:percent];
}

/// Capture de l'image du jeu en PNG (vignette des états) ; `done` est appelé sur le fil principal
RETROVA_EXPORT void retrova_ps2_capture(void (*done)(const void* png, unsigned long length, void* context), void* context)
{
    [ARMSX2Bridge capturePausedFrameWithCompletion:^(NSData* _Nullable png) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (done) done(png.bytes, (unsigned long)png.length, context);
        });
    }];
}

/// Réglage d'ARMSX2 (fichier PCSX2-iOS.ini), choisi dans les réglages de Rétrova.
/// `kind` : 0 = entier, 1 = booléen (« true » / « false »), 2 = décimal, 3 = texte.
RETROVA_EXPORT void retrova_ps2_set_setting(const char* section, const char* key, int kind, const char* value)
{
    if (!section || !key || !value) return;
    NSString* s = [NSString stringWithUTF8String:section];
    NSString* k = [NSString stringWithUTF8String:key];
    NSString* v = [NSString stringWithUTF8String:value];
    switch (kind) {
    case 0: [ARMSX2Bridge setINIInt:s key:k value:v.intValue]; break;
    case 1: [ARMSX2Bridge setINIBool:s key:k value:[v isEqualToString:@"true"]]; break;
    case 2: [ARMSX2Bridge setINIFloat:s key:k value:v.floatValue]; break;
    default: [ARMSX2Bridge setINIString:s key:k value:v]; break;
    }
}

/// Enregistre les réglages et les applique au jeu en cours (sans effet si aucun jeu ne tourne)
RETROVA_EXPORT void retrova_ps2_apply_settings(void)
{
    [ARMSX2Bridge flushINISettings];
    [ARMSX2Bridge applyGraphicsSettingsNow];
}

/// Vrai quand la machine virtuelle est entièrement arrêtée (ni en démarrage, ni en arrêt) :
/// un nouveau jeu ne peut démarrer qu'à ce moment-là (relance, jeu suivant)
RETROVA_EXPORT bool retrova_ps2_is_idle(void) { return VMManager::GetState() == VMState::Shutdown; }
