// Rétrova — pont entre l'interface Swift et les cœurs libretro (Flycast pour la Dreamcast).
#import <UIKit/UIKit.h>
#import <GLKit/GLKit.h>

NS_ASSUME_NONNULL_BEGIN

/// Boutons, par position (valeurs = RETRO_DEVICE_ID_JOYPAD_*).
typedef NS_ENUM(NSInteger, RetrovaPadButton) {
    RetrovaPadButtonFaceBottom = 0,  // libretro B  → Dreamcast A
    RetrovaPadButtonFaceLeft   = 1,  // libretro Y  → Dreamcast X
    RetrovaPadButtonSelect     = 2,
    RetrovaPadButtonStart      = 3,
    RetrovaPadButtonUp         = 4,
    RetrovaPadButtonDown       = 5,
    RetrovaPadButtonLeft       = 6,
    RetrovaPadButtonRight      = 7,
    RetrovaPadButtonFaceRight  = 8,  // libretro A  → Dreamcast B
    RetrovaPadButtonFaceTop    = 9,  // libretro X  → Dreamcast Y
    RetrovaPadButtonShoulderL  = 10,
    RetrovaPadButtonShoulderR  = 11,
    RetrovaPadButtonTriggerL   = 12, // libretro L2 → gâchette L
    RetrovaPadButtonTriggerR   = 13, // libretro R2 → gâchette R
    RetrovaPadButtonThumbL     = 14, // libretro L3 → clic du stick gauche
    RetrovaPadButtonThumbR     = 15, // libretro R3 → clic du stick droit
};

/// Vrai si un débogueur (StikDebug) est attaché : le JIT est alors utilisable.
BOOL RetrovaIsJITEnabled(void);

/// iOS 26+ (TXM) : StikDebug répond-il aux demandes de zone JIT du script universal.js ? Vérifié sans risque
/// (le brk est intercepté s'il n'est pas traité). Utilisé aussi par les moteurs intégrés (ARMSX2, Dolphin).
typedef NS_ENUM(NSInteger, RetrovaJITScriptStatus) {
    RetrovaJITScriptNotNeeded = 0,  // iOS < 26 : méthode classique
    RetrovaJITScriptOK,
    RetrovaJITScriptMissing,        // aucun script assigné à Rétrova dans StikDebug
    RetrovaJITScriptLegacy          // script legacy.js au lieu de universal.js
};
RetrovaJITScriptStatus RetrovaCheckJITScript(void);
/// Le JIT est-il utilisable MAINTENANT ? Débogueur attaché et, sur iOS 26+, script universal.js encore actif
/// (vérification sans cache : un moteur peut avoir détaché le script). À appeler avant de lancer un moteur.
BOOL RetrovaJITScriptResponds(void);
/// Détache le script JIT s'il est rattaché (avant de relancer la PS2 déjà démarrée). YES si détaché.
BOOL RetrovaJITDetachScript(void);
/// Téléphone debout : bande où centrer l'image, en fractions de la hauteur de l'écran (0, 0 = tout l'écran)
void RetrovaSetPortraitBand(float top, float bottom);
void RetrovaSetLandscapeRect(float x, float y, float w, float h);
/// Message à montrer pour un statut en erreur (nil si tout va bien)
NSString *_Nullable RetrovaJITScriptMessage(RetrovaJITScriptStatus status);

/// Vrai si Rétrova a été signée avec l'autorisation get-task-allow (AltStore / SideStore la donnent) :
/// sans elle, aucun débogueur ne peut s'attacher et le JIT est impossible.
BOOL RetrovaHasGetTaskAllow(void);

/// Zones de code JIT réservées au démarrage pour chaque moteur lourd (journal)
NSString *RetrovaCodeRegionsDescription(void);
/// Mémoire virtuelle de l'appli et plus grand bloc encore réservable (journal)
NSString *RetrovaMemorySnapshot(void);
/// Rend la place du fastmem PS2 gardée au démarrage si la PS2 ne l'a pas prise (avant Flycast ou Dolphin)
void RetrovaReleasePS2FastmemReserve(void);

/// Version majeure d'iOS (26, 27…).
NSInteger RetrovaIOSMajorVersion(void);

void RetrovaSetButton(NSInteger player, RetrovaPadButton button, BOOL pressed);
/// x, y entre -1 et 1 (y positif = bas).
void RetrovaSetAnalog(NSInteger player, NSInteger stick, float x, float y);
/// Valeur analogique des gâchettes, entre 0 et 1.
void RetrovaSetTrigger(NSInteger player, BOOL right, float value);
void RetrovaResetInput(void);
/// Écran tactile de la console (Nintendo DS) : point touché dans la vue du jeu (en points), taille de la vue.
/// Rétrova le ramène aux coordonnées de l'image du jeu affichée (cadrée selon son rapport d'aspect).
void RetrovaSetPointer(float x, float y, float viewWidth, float viewHeight, BOOL pressed);

/// Émulateur hors libretro (PS2 avec ARMSX2) : reçoit aussi les commandes du joueur 1, au moment où
/// elles arrivent (tactile et manette passent tous par les fonctions ci-dessus). NULL pour arrêter.
typedef void (*RetrovaButtonListener)(NSInteger button, BOOL pressed);
typedef void (*RetrovaAnalogListener)(NSInteger stick, float x, float y);
void RetrovaSetInputListeners(RetrovaButtonListener _Nullable buttons, RetrovaAnalogListener _Nullable analog);
/// Même principe pour les gâchettes analogiques (Xbox 360 : accélérateur et frein progressifs), de 0 à 1
typedef void (*RetrovaTriggerListener)(BOOL right, float value);
void RetrovaSetTriggerListener(RetrovaTriggerListener _Nullable triggers);

/// Pistolet : à régler avant de lancer le moteur. Auto (Arcade) : Rétrova le branche si la carte du jeu en attend un.
typedef NS_ENUM(NSInteger, RetrovaGunMode) {
    RetrovaGunModeOff = 0,
    RetrovaGunModeOn,
    RetrovaGunModeAuto,
};
void RetrovaSetGunMode(RetrovaGunMode mode);
/// Le jeu en cours a un pistolet branché
BOOL RetrovaGunIsActive(void);
/// Doigt posé (ou déplacé) sur la vue du jeu : vise ce point et tient la gâchette. NON si le point est hors de l'image.
BOOL RetrovaGunAim(float x, float y, float viewWidth, float viewHeight, BOOL firstTouch);
/// Doigt levé : relâche la gâchette
void RetrovaGunRelease(void);

/// Commandes du joueur 1 annoncées par le moteur pour le jeu lancé (FinalBurn Neo les nomme jeu par jeu) :
/// device (1 bouton, 4 pistolet, 5 stick), index (0 stick gauche, 1 droit), id (RETRO_DEVICE_ID_*) et name. Sur le fil principal.
NSArray<NSDictionary<NSString *, id> *> *RetrovaCoreInputs(void);
/// Envoyée sur le fil principal quand ces commandes changent
extern NSNotificationName const RetrovaCoreInputsChanged;

/// Chemin du journal du cœur (Documents/Journaux/flycast.log).
NSString *RetrovaCoreLogPath(void);

@interface RetrovaEmulatorViewController : GLKViewController

/// coreName : nom du framework du cœur (« Flycast », « PCSXReARMed »…)
- (instancetype)initWithGamePath:(NSString *)gamePath
                        coreName:(NSString *)coreName
                      requiresJIT:(BOOL)requiresJIT
                 systemDirectory:(NSString *)systemDirectory
                   saveDirectory:(NSString *)saveDirectory NS_DESIGNATED_INITIALIZER;
- (instancetype)initWithNibName:(nullable NSString *)nibNameOrNil bundle:(nullable NSBundle *)nibBundleOrNil NS_UNAVAILABLE;
- (instancetype)initWithCoder:(NSCoder *)coder NS_UNAVAILABLE;

@property (nonatomic, copy, nullable) void (^onError)(NSString *message);
@property (nonatomic, copy, nullable) void (^onStarted)(void);
/// Appelé une seule fois, sur le fil principal, quand le cœur a produit sa première image :
/// c'est le moment sûr pour recharger un état (relance « en gardant ma partie »).
@property (nonatomic, copy, nullable) void (^onFirstFrame)(void);
@property (nonatomic, readonly) BOOL running;
/// Vitesse d'émulation : 1 = normale, 2 ou 3 = avance rapide (son coupé)
@property (nonatomic) NSInteger speed;
/// Statistiques (« 60 i/s · 2,1 ms · 1280×960 · Flycast »), mises à jour chaque seconde
@property (nonatomic, readonly, copy) NSString *statsText;

- (void)pauseEmulation;
- (void)resumeEmulation;
- (BOOL)saveStateToPath:(NSString *)path;
- (BOOL)loadStateFromPath:(NSString *)path;
- (nullable UIImage *)snapshot;
- (void)stopEmulation;

@end

NS_ASSUME_NONNULL_END
