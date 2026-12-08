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
    return std::string(bundle.bundlePath.UTF8String) + "/resources/";
}

extern "C" int retrova_esde_paused(void) { return sPaused ? 1 : 0; }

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
        queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification*) { block(); }];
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
