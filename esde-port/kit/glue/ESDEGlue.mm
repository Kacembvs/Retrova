// Rétrova — fait tourner le vrai moteur d'ES-DE (MIT) à l'intérieur de Rétrova.
// Point d'entrée : retrova_esde_run(), appelé par Rétrova (dlopen) sur le fil principal. ES-DE ouvre sa
// propre fenêtre par-dessus Rétrova ; « Quitter ES-DE » referme cette fenêtre et rend la main à Rétrova.
#import <UIKit/UIKit.h>
#import <Network/Network.h>
#import <CoreTelephony/CTTelephonyNetworkInfo.h>
#include <SDL2/SDL.h>
#include <SDL2/SDL_system.h>
#include <atomic>
#include <cctype>
#include <string>
#include <unordered_set>
#include "utils/PlatformUtilIOS.h"
#include "Settings.h"
#include "resources/ResourceManager.h"
#include <cstdio>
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
static void crashWrite(const char* text);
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

/// Appelé par Rétrova dès que son écran de jeu (ou un écran d'attente) s'affiche.
extern "C" __attribute__((visibility("default"))) void retrova_esde_hide_window(void)
{
    if (sGameRunning && sWindow != nil)
        sWindow.hidden = YES;
}

/// Moteur de Rétrova choisi dans ES-DE (« émulateurs alternatifs », par console ou par jeu) pour le jeu en cours :
/// identifiant après « retrova-core: » dans la commande (make_systems.py), vide = moteur réglé dans Rétrova.
static std::string sLaunchCore;
/// Message montré par ES-DE si Rétrova ne peut pas lancer le jeu (console sans moteur).
static std::string sLaunchError;

extern "C" __attribute__((visibility("default"))) const char* retrova_esde_launch_core(void)
{
    return sLaunchCore.c_str();
}

extern "C" int retrova_esde_launch_game(const char* path, const char* system, const char* command)
{
    if (sLauncher == nullptr || sWindow == nil)
        return 1;
    sLaunchCore.clear();
    sLaunchError.clear();
    if (command != nullptr) {
        const std::string text {command};
        const std::string key {"retrova-core:"};
        const size_t start {text.find(key)};
        if (start != std::string::npos) {
            size_t end {start + key.size()};
            while (end < text.size() && (std::isalnum(static_cast<unsigned char>(text[end]))))
                ++end;
            sLaunchCore = text.substr(start + key.size(), end - start - key.size());
        }
    }
    sGameResult = 0;
    sGameRunning = true;
    // La fenêtre d'ES-DE reste affichée (écran noir d'ES-DE au lancement) jusqu'à ce que Rétrova montre quelque
    // chose : son écran de jeu, le téléchargement iCloud ou l'activation du JIT (retrova_esde_hide_window).
    // Rien de Rétrova (accueil, écran de veille) n'apparaît entre les deux.
    SDL_Window* glWindow = SDL_GL_GetCurrentWindow();
    SDL_GLContext glContext = SDL_GL_GetCurrentContext();
    sLauncher(path, system);
    while (sGameRunning) {
        @autoreleasepool {
            CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.25, true);
        }
    }
    // Les moteurs de Rétrova ont pu utiliser leur propre contexte OpenGL : on reprend celui d'ES-DE.
    if (glWindow != nullptr && glContext != nullptr)
        SDL_GL_MakeCurrent(glWindow, glContext);
    sWindow.hidden = NO;
    [sWindow makeKeyAndVisible];
    // Les boutons appuyés pendant le jeu ne doivent pas agir dans ES-DE au retour.
    SDL_PumpEvents();
    SDL_FlushEvents(SDL_FIRSTEVENT, SDL_LASTEVENT);
    return sGameResult;
}

// --- « Retour à Rétrova » : ES-DE mis en pause et caché, puis réveillé ------------------------------------
// ES-DE ne peut démarrer qu'une fois par lancement de l'appli (ses écrans gardés en mémoire pointent vers
// les consoles de la première fois). Comme pendant un jeu, il reste en mémoire, arrêté, et Rétrova reprend
// l'écran ; « Ouvrir ES-DE » le réveille, avec l'actualisation de la liste des jeux d'ES-DE si besoin.

typedef void (*RetrovaHome)(void);
static RetrovaHome sHome = nullptr;
static bool sAsleep = false;
static bool sWake = false;
static bool sRescan = false;

extern "C" __attribute__((visibility("default"))) void retrova_esde_set_home(RetrovaHome home)
{
    sHome = home;
}

extern "C" __attribute__((visibility("default"))) int retrova_esde_asleep(void)
{
    return sAsleep ? 1 : 0;
}

/// Réveil demandé par Rétrova ; rescan = 1 : la bibliothèque a changé (ES-DE actualise sa liste de jeux).
extern "C" __attribute__((visibility("default"))) void retrova_esde_wake(int rescan)
{
    if (!sAsleep)
        return;
    sRescan = rescan != 0;
    sWake = true;
}

/// Appelé par le menu d'ES-DE. -1 : pas de Rétrova pour reprendre l'écran (ES-DE se ferme comme avant),
/// 0 : réveillé, 1 : réveillé, liste de jeux à actualiser.
extern "C" int retrova_esde_go_home(void)
{
    if (sHome == nullptr || sWindow == nil) {
        SDL_Event quit {};
        quit.type = SDL_QUIT;
        SDL_PushEvent(&quit);
        return -1;
    }
    SDL_Window* glWindow = SDL_GL_GetCurrentWindow();
    SDL_GLContext glContext = SDL_GL_GetCurrentContext();
    sAsleep = true;
    sWake = false;
    sRescan = false;
    sWindow.hidden = YES;
    crashWrite("ES-DE en pause (Retour à Rétrova)\n");
    sHome();
    while (!sWake) {
        @autoreleasepool {
            CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.25, true);
        }
    }
    sAsleep = false;
    crashWrite(sRescan ? "ES-DE réveillé, liste des jeux actualisée\n" : "ES-DE réveillé\n");
    // Les moteurs de Rétrova ont pu utiliser leur propre contexte OpenGL entre-temps.
    if (glWindow != nullptr && glContext != nullptr)
        SDL_GL_MakeCurrent(glWindow, glContext);
    sWindow.hidden = NO;
    [sWindow makeKeyAndVisible];
    SDL_PumpEvents();
    SDL_FlushEvents(SDL_FIRSTEVENT, SDL_LASTEVENT);
    return sRescan ? 1 : 0;
}

// --- Message d'ES-DE quand Rétrova ne peut pas lancer le jeu (console sans moteur) -----------------------

extern "C" __attribute__((visibility("default"))) void retrova_esde_set_launch_error(const char* message)
{
    sLaunchError = message != nullptr ? message : "";
}

extern "C" const char* retrova_esde_launch_error(void)
{
    return sLaunchError.empty() ? nullptr : sLaunchError.c_str();
}

// --- Dossier des jeux : construit par Rétrova (dossier local + dossiers liés iCloud) ----------------------

static std::string sROMDirectory;
static std::unordered_set<std::string> sCloudGames;

/// Jeux restés dans iCloud (chemins vus par ES-DE, un par ligne) : badge « cloud ».
extern "C" __attribute__((visibility("default"))) void retrova_esde_set_cloud_games(const char* list)
{
    sCloudGames.clear();
    if (list == nullptr)
        return;
    std::string all {list};
    size_t start {0};
    while (start < all.size()) {
        size_t end {all.find('\n', start)};
        if (end == std::string::npos)
            end = all.size();
        if (end > start)
            sCloudGames.insert(all.substr(start, end - start));
        start = end + 1;
    }
}

extern "C" int retrova_esde_is_cloud(const char* path)
{
    if (path == nullptr || sCloudGames.empty())
        return 0;
    std::string p {path};
    if (p.rfind("/private/", 0) == 0)
        p.erase(0, 8);
    return sCloudGames.count(p) != 0 ? 1 : 0;
}
static bool sFullscreen = false;
static std::string sDevID, sDevPassword, sUser, sPassword;

/// Réglage de Rétrova : ES-DE jusqu'aux bords de l'écran (sous l'île et les coins arrondis) au lieu de la zone sûre.
extern "C" __attribute__((visibility("default"))) void retrova_esde_set_fullscreen(int fullscreen)
{
    sFullscreen = fullscreen != 0;
}

/// Clés ScreenScraper de Rétrova (fichier cles-scraper.txt). Gardées en mémoire seulement : le mot de passe n'est
/// pas recopié dans es_settings.xml.
extern "C" __attribute__((visibility("default"))) void retrova_esde_set_scraper(const char* devID,
    const char* devPassword, const char* user, const char* password)
{
    sDevID = devID != nullptr ? devID : "";
    sDevPassword = devPassword != nullptr ? devPassword : "";
    sUser = user != nullptr ? user : "";
    sPassword = password != nullptr ? password : "";
}

/// Identifiants développeur de Rétrova pour ScreenScraper (ceux d'ES-DE appartiennent à ES-DE).
extern "C" const char* retrova_esde_ss_devid(void) { return sDevID.c_str(); }
extern "C" const char* retrova_esde_ss_devpassword(void) { return sDevPassword.c_str(); }

extern "C" __attribute__((visibility("default"))) void retrova_esde_set_rom_directory(const char* path)
{
    sROMDirectory = path != nullptr ? path : "";
}

/// Lu par FileData::getROMDirectory() (sinon Documents/ROMs, comme ES-DE sur iPhone).
extern "C" const char* retrova_esde_rom_directory(void)
{
    return sROMDirectory.empty() ? nullptr : sROMDirectory.c_str();
}

// --- Zone sûre : ES-DE dessine à l'intérieur (encoche, coins arrondis, barre d'accueil) -----------------
// Réglages d'ES-DE prévus pour ça (« --resolution », « --screenoffset », « --fullscreen-padding ») : la
// fenêtre couvre tout l'écran, le thème et les menus sont dessinés dans la zone sûre de l'iPhone.

static CGRect sDrawArea = CGRectMake(0, 0, 1, 1); // fraction de la fenêtre (origine en haut à gauche)

/// Zone de dessin en fraction de la fenêtre : gauche, haut, largeur, hauteur. Pour la manette tactile
/// (les doigts sont donnés par SDL en fraction de toute la fenêtre).
extern "C" void retrova_esde_draw_area(float* out)
{
    out[0] = sDrawArea.origin.x;
    out[1] = sDrawArea.origin.y;
    out[2] = sDrawArea.size.width;
    out[3] = sDrawArea.size.height;
}

static UIWindowScene* activeScene();

static void crashWrite(const char* text);

static void applySafeArea()
{
    UIWindowScene* scene = activeScene();
    UIWindow* reference = nil;
    for (UIWindow* window in scene.windows) {
        if (window.isKeyWindow) { reference = window; break; }
    }
    if (reference == nil)
        reference = scene.windows.firstObject;
    const CGSize size = scene != nil ? scene.coordinateSpace.bounds.size : UIScreen.mainScreen.bounds.size;
    UIEdgeInsets insets = reference != nil ? reference.safeAreaInsets : UIEdgeInsetsZero;
    if (size.width <= 0 || size.height <= 0)
        return;
    const bool landscape {size.width > size.height};

    // ES-DE est toujours en paysage (comme sur Android) ; Rétrova a déjà fait pivoter l'écran avant de l'ouvrir.
    // Sa mise en page étant calculée à l'ouverture, il ne pivote plus ensuite.
    SDL_SetHint(SDL_HINT_ORIENTATIONS, "LandscapeLeft LandscapeRight");
    if (!landscape)
        crashWrite("Attention : écran encore en portrait à l'ouverture d'ES-DE\n");

    // Compte ScreenScraper de Rétrova, s'il y en a un.
    if (!sUser.empty() && !sPassword.empty()) {
        Settings::getInstance()->setString("ScraperUsernameScreenScraper", sUser);
        Settings::getInstance()->setString("ScraperPasswordScreenScraper", sPassword);
        Settings::getInstance()->setBool("ScraperUseAccountScreenScraper", true);
    }

    // Réglage de Rétrova « ES-DE sur tout l'écran » : pas de zone sûre.
    if (sFullscreen) {
        crashWrite("Zone sûre : désactivée (ES-DE sur tout l'écran)\n");
        return;
    }

    // ES-DE mesure l'écran en points sur iPhone (journal : « Display resolution: 956x440 »), comme UIKit.
    char note[256];
    snprintf(note, sizeof(note), "Zone sûre : écran %.0fx%.0f points, marges g%.0f h%.0f d%.0f b%.0f\n",
             size.width, size.height, insets.left, insets.top, insets.right, insets.bottom);
    crashWrite(note);
    const CGFloat scale {1.0};

    // Même marge à gauche et à droite : le thème reste centré.
    const CGFloat side = MAX(insets.left, insets.right);
    insets.left = insets.right = side;
    const int width = static_cast<int>((size.width - insets.left - insets.right) * scale);
    const int height = static_cast<int>((size.height - insets.top - insets.bottom) * scale);
    if (width <= 0 || height <= 0)
        return;
    Settings* settings = Settings::getInstance();
    // L'horloge du thème (en haut à gauche) est affichée par défaut ; un « non » enregistré plus tôt par ES-DE n'est
    // remplacé qu'une fois (ensuite le réglage « Afficher l'horloge » d'ES-DE reste libre).
    NSUserDefaults* defaults = NSUserDefaults.standardUserDefaults;
    if (![defaults boolForKey:@"retrova.esde.clockDefault1"]) {
        [defaults setBool:YES forKey:@"retrova.esde.clockDefault1"];
        settings->setBool("DisplayClock", true);
    }
    settings->setBool("FullscreenPadding", true);
    settings->setInt("ScreenWidth", width);
    settings->setInt("ScreenHeight", height);
    // Décalage par rapport au centre. ES-DE compte la position verticale depuis le haut (vers le bas).
    settings->setInt("ScreenOffsetX", static_cast<int>((insets.left - insets.right) / 2 * scale));
    settings->setInt("ScreenOffsetY", static_cast<int>((insets.top - insets.bottom) / 2 * scale));
    sDrawArea = CGRectMake(insets.left / size.width, insets.top / size.height,
                           (size.width - insets.left - insets.right) / size.width,
                           (size.height - insets.top - insets.bottom) / size.height);
    snprintf(note, sizeof(note), "Zone sûre appliquée : %dx%d (échelle %.2f)\n", width, height, scale);
    crashWrite(note);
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

/// Pixels par point de l'écran (3 sur iPhone 17 Pro Max). ES-DE s'en sert pour passer des points aux pixels ;
/// la vue OpenGL d'ES-DE est mise à la même échelle (voir ci-dessous) : dessin net et calculs cohérents.
extern "C" int retrova_esde_screen_scale(void)
{
    UIWindowScene* scene = activeScene();
    const CGFloat scale = scene != nil ? scene.screen.scale : UIScreen.mainScreen.scale;
    return scale >= 1.0 ? static_cast<int>(scale) : 1;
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
    // La fenêtre d'ES-DE est créée hors de la scène : SDL n'a pas pu lire l'échelle de l'écran et la vue
    // OpenGL peut être restée à 1 pixel par point. On la remet à l'échelle de l'écran (SDL recrée alors son
    // tampon d'image à la bonne taille).
    UIView* view = window.rootViewController.view;
    const CGFloat scale = retrova_esde_screen_scale();
    if (view != nil && view.contentScaleFactor != scale) {
        view.contentScaleFactor = scale;
        [view setNeedsLayout];
        [view layoutIfNeeded];
    }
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
    applySafeArea();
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


// ---- Barre d'état d'ES-DE (batterie, Wi-Fi, réseau mobile) : lectures fournies à SystemStatus.cpp ----
// Appelées depuis le fil de suivi d'ES-DE : jamais d'attente sur le fil principal (il peut attendre ce fil).
static std::atomic<int> sWifiUp{0};
static std::atomic<int> sCellularUp{0};
static std::atomic<bool> sStatusStarted{false};

static void startStatusWatch()
{
    if (sStatusStarted.exchange(true))
        return;
    dispatch_async(dispatch_get_main_queue(), ^{
        UIDevice.currentDevice.batteryMonitoringEnabled = YES;
    });
    nw_path_monitor_t monitor = nw_path_monitor_create();
    nw_path_monitor_set_queue(monitor, dispatch_queue_create("retrova.esde.network", DISPATCH_QUEUE_SERIAL));
    nw_path_monitor_set_update_handler(monitor, ^(nw_path_t path) {
        const bool up = nw_path_get_status(path) == nw_path_status_satisfied;
        sWifiUp = up && nw_path_uses_interface_type(path, nw_interface_type_wifi);
        sCellularUp = up && nw_path_uses_interface_type(path, nw_interface_type_cellular);
    });
    nw_path_monitor_start(monitor);
    static nw_path_monitor_t keep;
    keep = monitor;
}

extern "C" int retrova_sys_wifi(void)
{
    startStatusWatch();
    return sWifiUp.load();
}

extern "C" int retrova_sys_cellular(void)
{
    startStatusWatch();
    // Comme la barre d'iPhone : le réseau mobile s'affiche dès qu'une ligne (SIM ou eSIM) existe, même en Wi-Fi.
    // iOS ne donne pas la force du signal aux applis : l'icône indique seulement la présence.
    static CTTelephonyNetworkInfo* info = [[CTTelephonyNetworkInfo alloc] init];
    NSDictionary* radios = info.serviceCurrentRadioAccessTechnology;
    return (radios.count > 0 || sCellularUp.load()) ? 1 : 0;
}

extern "C" int retrova_sys_battery(int* percent, int* charging)
{
    startStatusWatch();
    UIDevice* device = UIDevice.currentDevice;
    const float level = device.batteryLevel;
    if (level < 0.0f)
        return 0;   // pas encore lue (suivi en cours de démarrage) ou iPad sans batterie : rien à afficher
    *percent = static_cast<int>(level * 100.0f + 0.5f);
    const UIDeviceBatteryState state = device.batteryState;
    *charging = (state == UIDeviceBatteryStateCharging || state == UIDeviceBatteryStateFull) ? 1 : 0;
    return 1;
}
