// Rétrova — fait tourner le vrai moteur d'ES-DE (MIT) à l'intérieur de Rétrova.
// Point d'entrée : retrova_esde_run(), appelé par Rétrova (dlopen) sur le fil principal. ES-DE ouvre sa
// propre fenêtre par-dessus Rétrova ; « Quitter ES-DE » referme cette fenêtre et rend la main à Rétrova.
#import <UIKit/UIKit.h>
#include <SDL2/SDL.h>
#include <SDL2/SDL_system.h>
#include <string>
#include "utils/PlatformUtilIOS.h"

int esde_main(int argc, char* argv[]);

@interface RetrovaESDEAnchor : NSObject
@end
@implementation RetrovaESDEAnchor
@end

static volatile bool sPaused = false;
static bool sRunning = false;
static UIWindow* sWindow = nil;
static NSMutableArray<id>* sObservers = nil;

std::string Utils::Platform::iOS::getPackagePath()
{
    NSBundle* bundle = [NSBundle bundleForClass:[RetrovaESDEAnchor class]];
    return std::string(bundle.bundlePath.UTF8String) + "/esde-data/";
}

extern "C" int retrova_esde_paused(void) { return sPaused ? 1 : 0; }

// Pause (arrière-plan) : Rétrova continue de tourner normalement, ES-DE ne dessine plus.
extern "C" void retrova_esde_idle(void)
{
    @autoreleasepool {
        CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.05, false);
    }
}

// --- Lancement d'un jeu : ES-DE confie le jeu à Rétrova et attend qu'il se termine ---------------------

typedef void (*RetrovaESDELauncher)(const char* path, const char* system);
static RetrovaESDELauncher sLauncher = nullptr;
static volatile bool sGameRunning = false;
static volatile int sGameResult = 0;

extern "C" __attribute__((visibility("default"))) void retrova_esde_set_launcher(RetrovaESDELauncher launcher)
{
    sLauncher = launcher;
}

/// Appelé par Rétrova quand le jeu est fini (0) ou n'a pas pu démarrer (code d'erreur affiché par ES-DE).
extern "C" __attribute__((visibility("default"))) void retrova_esde_game_ended(int result)
{
    sGameResult = result;
    sGameRunning = false;
}

extern "C" int retrova_esde_launch_game(const char* path, const char* system)
{
    if (sLauncher == nullptr || sWindow == nil)
        return 1;
    sGameResult = 0;
    sGameRunning = true;
    sWindow.hidden = YES;
    sLauncher(path, system);
    // Rétrova affiche son écran de jeu ; ES-DE attend sans dessiner, comme sur ordinateur.
    while (sGameRunning) {
        @autoreleasepool {
            CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.25, true);
        }
    }
    sWindow.hidden = NO;
    [sWindow makeKeyAndVisible];
    // Les boutons appuyés pendant le jeu ne doivent pas agir dans ES-DE au retour.
    SDL_PumpEvents();
    SDL_FlushEvents(SDL_FIRSTEVENT, SDL_LASTEVENT);
    return sGameResult;
}

// Marges de sécurité de la fenêtre d'ES-DE (encoche, barre d'accueil), en fraction de sa taille :
// gauche, haut, droite, bas. Utilisé par la manette tactile pour ne pas coller aux bords.
extern "C" void retrova_esde_safe_insets(float* out)
{
    out[0] = out[1] = out[2] = out[3] = 0.0f;
    UIWindow* window = sWindow;
    if (window == nil)
        return;
    const CGSize size = window.bounds.size;
    if (size.width <= 0 || size.height <= 0)
        return;
    const UIEdgeInsets insets = window.safeAreaInsets;
    out[0] = insets.left / size.width;
    out[1] = insets.top / size.height;
    out[2] = insets.right / size.width;
    out[3] = insets.bottom / size.height;
}

static UIWindowScene* activeScene()
{
    UIWindowScene* fallback = nil;
    for (UIScene* scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class])
            continue;
        if (scene.activationState == UISceneActivationStateForegroundActive)
            return (UIWindowScene*)scene;
        if (fallback == nil)
            fallback = (UIWindowScene*)scene;
    }
    return fallback;
}

extern "C" void retrova_esde_attach_window(void* handle)
{
    UIWindow* window = (__bridge UIWindow*)handle;
    sWindow = window;
    UIWindowScene* scene = activeScene();
    if (scene != nil && window.windowScene != scene)
        window.windowScene = scene;
    window.windowLevel = UIWindowLevelNormal + 10;
    [window makeKeyAndVisible];
}

static void observe(NSNotificationName name, void (^block)(void))
{
    id token = [NSNotificationCenter.defaultCenter addObserverForName:name object:nil
        queue:nil usingBlock:^(NSNotification*) { block(); }];
    [sObservers addObject:token];
}

extern "C" __attribute__((visibility("default"))) int retrova_esde_run(void)
{
    if (sRunning)
        return -1;
    sRunning = true;
    sPaused = false;
    sObservers = [NSMutableArray array];
    // Pas de délégué d'appli SDL : Rétrova transmet elle-même la vie de l'appli à SDL.
    observe(UIApplicationWillResignActiveNotification, ^{
        sPaused = true;
        if (SDL_WasInit(SDL_INIT_VIDEO)) SDL_OnApplicationWillResignActive();
    });
    observe(UIApplicationDidEnterBackgroundNotification, ^{
        if (SDL_WasInit(SDL_INIT_VIDEO)) SDL_OnApplicationDidEnterBackground();
    });
    observe(UIApplicationWillEnterForegroundNotification, ^{
        if (SDL_WasInit(SDL_INIT_VIDEO)) SDL_OnApplicationWillEnterForeground();
    });
    observe(UIApplicationDidBecomeActiveNotification, ^{
        if (SDL_WasInit(SDL_INIT_VIDEO)) SDL_OnApplicationDidBecomeActive();
        sPaused = false;
    });

    SDL_SetMainReady();
    SDL_SetHint(SDL_HINT_IOS_HIDE_HOME_INDICATOR, "2");
    // Sons et vidéos d'ES-DE audibles même en mode silencieux, comme les vidéos de Rétrova.
    SDL_SetHint(SDL_HINT_AUDIO_CATEGORY, "playback");
    char name[] = "es-de";
    char* argv[] = {name, nullptr};
    int result = esde_main(1, argv);

    for (id token in sObservers)
        [NSNotificationCenter.defaultCenter removeObserver:token];
    sObservers = nil;
    if (sWindow != nil) {
        sWindow.hidden = YES;
        sWindow = nil;
    }
    SDL_Quit();
    // La fenêtre de Rétrova redevient la fenêtre principale.
    for (UIWindow* window in activeScene().windows) {
        if (window.windowLevel == UIWindowLevelNormal && !window.hidden) {
            [window makeKeyWindow];
            break;
        }
    }
    sRunning = false;
    return result;
}
