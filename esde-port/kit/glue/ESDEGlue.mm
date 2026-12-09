// Rétrova — fait tourner le vrai moteur d'ES-DE (MIT) à l'intérieur de Rétrova.
// Point d'entrée : retrova_esde_run(), appelé par Rétrova (dlopen) sur le fil principal. ES-DE ouvre sa
// propre fenêtre par-dessus Rétrova ; « Quitter ES-DE » referme cette fenêtre et rend la main à Rétrova.
#import <UIKit/UIKit.h>
#include <SDL2/SDL.h>
#include <SDL2/SDL_system.h>
#include <string>
#include "utils/PlatformUtilIOS.h"
#include <execinfo.h>
#include <exception>
#include <fcntl.h>
#include <signal.h>
#include <string.h>
#include <unistd.h>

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

// --- Diagnostic : si ES-DE plante, la cause est écrite dans Documents/logs/esde_crash.txt ---------------------
// Actif seulement pendant qu'ES-DE tourne ; les gestionnaires de Rétrova sont remis ensuite.

static int sCrashFD = -1;
static const int kSignals[] = {SIGSEGV, SIGBUS, SIGABRT, SIGILL, SIGFPE, SIGTRAP};
static struct sigaction sPreviousActions[6];
static NSUncaughtExceptionHandler* sPreviousExceptionHandler = nullptr;
static std::terminate_handler sPreviousTerminate = nullptr;

static void crashWrite(const char* text)
{
    if (sCrashFD >= 0 && text != nullptr)
        write(sCrashFD, text, strlen(text));
}

static void crashBacktrace()
{
    void* frames[64];
    const int count = backtrace(frames, 64);
    crashWrite("Pile d'appels :\n");
    if (sCrashFD >= 0)
        backtrace_symbols_fd(frames, count, sCrashFD);
}

static void crashSignal(int signal)
{
    crashWrite("\nES-DE s'est arrêté : signal ");
    crashWrite(strsignal(signal));
    crashWrite("\n");
    crashBacktrace();
    // Le plantage suit son cours normal (rapport d'iOS compris).
    for (size_t i = 0; i < sizeof(kSignals) / sizeof(kSignals[0]); i++)
        sigaction(kSignals[i], &sPreviousActions[i], nullptr);
    raise(signal);
}

static void crashException(NSException* exception)
{
    crashWrite("\nES-DE s'est arrêté : exception Objective-C ");
    crashWrite(exception.name.UTF8String);
    crashWrite("\nRaison : ");
    crashWrite(exception.reason.UTF8String);
    crashWrite("\n");
    crashWrite([exception.callStackSymbols componentsJoinedByString:@"\n"].UTF8String);
    crashWrite("\n");
    if (sPreviousExceptionHandler != nullptr)
        sPreviousExceptionHandler(exception);
}

static void crashTerminate()
{
    crashWrite("\nES-DE s'est arrêté : exception C++");
    try {
        if (std::current_exception())
            std::rethrow_exception(std::current_exception());
    }
    catch (const std::exception& e) {
        crashWrite(" : ");
        crashWrite(e.what());
    }
    catch (...) {
    }
    crashWrite("\n");
    crashBacktrace();
    if (sPreviousTerminate != nullptr)
        sPreviousTerminate();
    abort();
}

static void crashWatchStart()
{
    NSString* docs = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
    NSString* dir = [docs stringByAppendingPathComponent:@"logs"];
    [NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    NSString* path = [dir stringByAppendingPathComponent:@"esde_crash.txt"];
    sCrashFD = open(path.fileSystemRepresentation, O_WRONLY | O_CREAT | O_TRUNC, 0644);
    crashWrite("ES-DE ouvert ; aucun plantage tant que rien n'est écrit ci-dessous.\n");
    for (size_t i = 0; i < sizeof(kSignals) / sizeof(kSignals[0]); i++) {
        struct sigaction action {};
        action.sa_handler = crashSignal;
        sigemptyset(&action.sa_mask);
        sigaction(kSignals[i], &action, &sPreviousActions[i]);
    }
    sPreviousExceptionHandler = NSGetUncaughtExceptionHandler();
    NSSetUncaughtExceptionHandler(crashException);
    sPreviousTerminate = std::set_terminate(crashTerminate);
}

static void crashWatchStop()
{
    for (size_t i = 0; i < sizeof(kSignals) / sizeof(kSignals[0]); i++)
        sigaction(kSignals[i], &sPreviousActions[i], nullptr);
    NSSetUncaughtExceptionHandler(sPreviousExceptionHandler);
    std::set_terminate(sPreviousTerminate);
    crashWrite("ES-DE refermé normalement.\n");
    if (sCrashFD >= 0) {
        close(sCrashFD);
        sCrashFD = -1;
    }
}

// Sortie demandée par le code d'ES-DE (exit) : notée, au lieu d'une fermeture muette de Rétrova.
static void exitNotice()
{
    crashWrite("\nES-DE a demandé la fermeture de l'application (exit).\n");
    crashBacktrace();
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

    crashWatchStart();
    static bool exitHooked = false;
    if (!exitHooked) { atexit(exitNotice); exitHooked = true; }
    SDL_SetMainReady();
    SDL_SetHint(SDL_HINT_IOS_HIDE_HOME_INDICATOR, "2");
    // Sons et vidéos d'ES-DE audibles même en mode silencieux, comme les vidéos de Rétrova.
    SDL_SetHint(SDL_HINT_AUDIO_CATEGORY, "playback");
    char name[] = "es-de";
    char* argv[] = {name, nullptr};
    int result = esde_main(1, argv);
    crashWatchStop();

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
