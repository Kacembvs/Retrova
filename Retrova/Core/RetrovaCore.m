// Rétrova — hôte libretro minimal pour iOS (OpenGL ES 3, AVAudioEngine, entrées tactiles et manettes).
#import "RetrovaCore.h"
#import <OpenGLES/ES3/gl.h>
#import <OpenGLES/ES3/glext.h>
#import <AVFoundation/AVFoundation.h>
#import <sys/sysctl.h>
#import <sys/mman.h>
#import <dlfcn.h>
#import <os/lock.h>
#import <stdatomic.h>
#import <stdarg.h>
#import <signal.h>
#import <sys/ucontext.h>
#import <execinfo.h>
#import <mach/mach.h>
#import <mach-o/dyld.h>
#import <pthread.h>
#import <QuartzCore/QuartzCore.h>
#import "libretro.h"
#ifndef GL_BGRA_EXT
#define GL_BGRA_EXT 0x80E1
#endif

// ---------------------------------------------------------------------------
#pragma mark - JIT

int csops(pid_t pid, unsigned int ops, void *useraddr, size_t usersize);
#define RETROVA_CS_OPS_STATUS 0
#define RETROVA_CS_DEBUGGED   0x10000000

BOOL RetrovaIsJITEnabled(void)
{
    int flags = 0;
    if (csops(getpid(), RETROVA_CS_OPS_STATUS, &flags, sizeof(flags)) != 0)
        return NO;
    return (flags & RETROVA_CS_DEBUGGED) != 0;
}

// Zones de code JIT réservées dès le démarrage, dans le bas de la mémoire, une par moteur lourd.
// Sur iPhone avec TXM, une zone JIT placée haut (0x70xxxxxxxx) est préparée par le script mais ne s'exécute
// pas (journaux du 6 déc. : test d'ARMSX2 en échec, mode lent) ; au moment où un moteur démarre, le bas de la
// mémoire est souvent trop morcelé. Chaque réserve (sans accès, aucune mémoire réelle consommée) est
// transmise au moteur par l'environnement ; il s'y installe (MAP_FIXED). Les moteurs peuvent ainsi se
// succéder dans la même session, sans redémarrer Rétrova.
typedef struct {
    const char *name;        // variables d'environnement RETROVA_<name>_<kind>_REGION / _SIZE
    const char *kind;        // CODE (zone JIT, à placer bas) ou FASTMEM (accès mémoire rapide, n'importe où)
    size_t size;
    bool low;                // doit être sous 64 Go (zones JIT, voir plus haut)
    void *address;
} RetrovaCodeReserve;

static RetrovaCodeReserve gCodeReserves[] = {
    { "PS2",      "CODE",    0x14000000,  true,  NULL },  // ARMSX2 : 320 Mo (il en demande 0x13100000)
    { "DOLPHIN",  "CODE",    0x20000000,  true,  NULL },  // Dolphin (GameCube, Wii) : 512 Mo
    { "FLYCAST",  "CODE",    0x02000000,  true,  NULL },  // Flycast (Dreamcast, Naomi, Atomiswave) : 32 Mo
};
static const uintptr_t kRetrovaLowMemoryLimit = 0x1000000000ull;  // 64 Go

__attribute__((constructor))
static void RetrovaReserveCodeRegions(void)
{
    // PS2 sans fastmem : ses 4 Go d'adresses d'un seul tenant manquent aux jeux et aux autres moteurs (l'appli
    // n'a que ~5 Go libres ; build-134 : lecture du CHD impossible). ARMSX2 refuse la réservation (patch_armsx2_kit.py).
    setenv("RETROVA_PS2_NO_FASTMEM", "1", 1);
    for (size_t i = 0; i < sizeof(gCodeReserves) / sizeof(gCodeReserves[0]); i++) {
        RetrovaCodeReserve *reserve = &gCodeReserves[i];
        void *address = mmap(NULL, reserve->size, PROT_NONE, MAP_ANON | MAP_PRIVATE, -1, 0);
        if (address == MAP_FAILED) continue;
        if (reserve->low && (uintptr_t)address + reserve->size > kRetrovaLowMemoryLimit) {
            munmap(address, reserve->size);
            continue;
        }
        reserve->address = address;
        char key[64], value[32];
        snprintf(key, sizeof(key), "RETROVA_%s_%s_REGION", reserve->name, reserve->kind);
        snprintf(value, sizeof(value), "%lx", (unsigned long)(uintptr_t)address);
        setenv(key, value, 1);
        snprintf(key, sizeof(key), "RETROVA_%s_%s_SIZE", reserve->name, reserve->kind);
        snprintf(value, sizeof(value), "%lx", (unsigned long)reserve->size);
        setenv(key, value, 1);
    }
}

void RetrovaReleasePS2FastmemReserve(void)
{
    // Rendue seulement si ARMSX2 ne l'a pas encore prise (il efface la variable en s'y installant).
    // Les 4 Go comptent dans la mémoire virtuelle que iOS accorde à l'appli : tant qu'ils sont gardés,
    // Flycast ne peut plus réserver sa mémoire (nvmem désactivé, plantage « mprotect failed » à la partie
    // suivante) et Dolphin manque de place (« mmap: Cannot allocate memory ») — journaux du 6 déc., build 129.
    if (!getenv("RETROVA_PS2_FASTMEM_REGION")) return;
    for (size_t i = 0; i < sizeof(gCodeReserves) / sizeof(gCodeReserves[0]); i++) {
        RetrovaCodeReserve *reserve = &gCodeReserves[i];
        if (strcmp(reserve->kind, "FASTMEM") || !reserve->address) continue;
        munmap(reserve->address, reserve->size);
        reserve->address = NULL;
    }
    unsetenv("RETROVA_PS2_FASTMEM_REGION");
    unsetenv("RETROVA_PS2_FASTMEM_SIZE");
}

NSString *RetrovaMemorySnapshot(void)
{
    // Mémoire virtuelle de l'appli (journal jit.log, avant chaque lancement) : taille réservée, mémoire réelle,
    // et plus grand bloc d'un seul tenant encore réservable (sonde PROT_NONE, rendue aussitôt). C'est ce qui
    // décide si la PS2 obtient ses 4 Go de fastmem et si Flycast / Dolphin trouvent leur place.
    task_vm_info_data_t info;
    mach_msg_type_number_t count = TASK_VM_INFO_COUNT;
    uint64_t virtualSize = 0, footprint = 0;
    if (task_info(mach_task_self(), TASK_VM_INFO, (task_info_t)&info, &count) == KERN_SUCCESS) {
        virtualSize = info.virtual_size;
        footprint = info.phys_footprint;
    }
    size_t largest = 0;
    for (size_t size = (size_t)16 << 30; size >= ((size_t)128 << 20); size /= 2) {
        void *probe = mmap(NULL, size, PROT_NONE, MAP_ANON | MAP_PRIVATE, -1, 0);
        if (probe != MAP_FAILED) { munmap(probe, size); largest = size; break; }
    }
    // Place libre au total : blocs de 256 Mo réservés un à un jusqu'au refus, puis rendus (journal du 6 déc. :
    // l'appli occupe déjà ~448 Go d'adresses, il n'en reste que quelques Go pour tous les moteurs)
    enum { kChunkCount = 128 };
    const size_t chunk = (size_t)256 << 20;
    void *chunks[kChunkCount];
    int taken = 0;
    while (taken < kChunkCount) {
        void *probe = mmap(NULL, chunk, PROT_NONE, MAP_ANON | MAP_PRIVATE, -1, 0);
        if (probe == MAP_FAILED) break;
        chunks[taken++] = probe;
    }
    for (int i = 0; i < taken; i++) munmap(chunks[i], chunk);
    NSString *reserve = getenv("RETROVA_PS2_FASTMEM_REGION") ? @", réserve fastmem PS2 gardée" : @"";
    return [NSString stringWithFormat:@"virtuelle %.1f Go, réelle %.0f Mo, plus grand bloc libre ≥ %.2f Go, libre au total ≈ %.2f Go%@",
            virtualSize / 1073741824.0, footprint / 1048576.0, largest / 1073741824.0,
            taken * (chunk / 1073741824.0), reserve];
}

NSString *RetrovaCodeRegionsDescription(void)
{
    NSMutableArray *parts = [NSMutableArray array];
    for (size_t i = 0; i < sizeof(gCodeReserves) / sizeof(gCodeReserves[0]); i++)
        [parts addObject:[NSString stringWithFormat:@"%s%s %@", gCodeReserves[i].name,
                          strcmp(gCodeReserves[i].kind, "CODE") ? " fastmem" : "",
                          gCodeReserves[i].address ? [NSString stringWithFormat:@"%p", gCodeReserves[i].address] : @"aucune"]];
    return [parts componentsJoinedByString:@", "];
}

// Lecture des autorisations de signature du processus (interface interne de Security.framework)
typedef struct __SecTask *RetrovaSecTaskRef;
extern RetrovaSecTaskRef SecTaskCreateFromSelf(CFAllocatorRef allocator);
extern CFTypeRef SecTaskCopyValueForEntitlement(RetrovaSecTaskRef task, CFStringRef entitlement, CFErrorRef *error);

BOOL RetrovaHasGetTaskAllow(void)
{
    RetrovaSecTaskRef task = SecTaskCreateFromSelf(NULL);
    if (task == NULL) return NO;
    CFTypeRef value = SecTaskCopyValueForEntitlement(task, CFSTR("get-task-allow"), NULL);
    BOOL allowed = value != NULL && CFEqual(value, kCFBooleanTrue);
    if (value) CFRelease(value);
    CFRelease((CFTypeRef)task);
    return allowed;
}

NSInteger RetrovaIOSMajorVersion(void)
{
    return [NSProcessInfo processInfo].operatingSystemVersion.majorVersion;
}

// iOS 26+ (TXM) : le JIT passe par le script universal.js de StikDebug.
// On vérifie qu'il répond AVANT de démarrer le cœur : sans script, l'instruction
// brk ferait planter l'app. Ici on l'intercepte (SIGTRAP) et on renvoie un échec.
static volatile sig_atomic_t gTrapHit;

static void probeTrapHandler(int sig, siginfo_t *info, void *context)
{
    (void)sig; (void)info;
    ucontext_t *uc = (ucontext_t *)context;
    gTrapHit = 1;
#if __has_feature(ptrauth_calls)
    __darwin_arm_thread_state64_set_pc_fptr(uc->uc_mcontext->__ss,
        (void *)(__darwin_arm_thread_state64_get_pc(uc->uc_mcontext->__ss) + 4));
#else
    uc->uc_mcontext->__ss.__pc += 4;
#endif
    uc->uc_mcontext->__ss.__x[0] = 0;
}

__attribute__((noinline, naked)) static void *probePrepareRegion(void *addr, size_t len)
{
    __asm__("mov x16, #1 \n"
            "brk #0xf00d \n"
            "ret");
}

typedef NS_ENUM(NSInteger, RetrovaJITProbe) {
    RetrovaJITProbeNotNeeded,   // iOS < 26 : méthode classique
    RetrovaJITProbeOK,
    RetrovaJITProbeNoScript,    // brk non traité : pas de script assigné
    RetrovaJITProbeLegacyScript // script legacy.js au lieu de universal.js
};

static RetrovaJITProbe probeTXMJIT(void)
{
    static RetrovaJITProbe cached = RetrovaJITProbeNotNeeded;
    if (cached == RetrovaJITProbeOK) return cached; // la région de test reste réservée, inutile de redemander
    if (RetrovaIOSMajorVersion() < 26) return RetrovaJITProbeNotNeeded;

    struct sigaction sa, old;
    memset(&sa, 0, sizeof(sa));
    sa.sa_sigaction = probeTrapHandler;
    sa.sa_flags = SA_SIGINFO;
    sigemptyset(&sa.sa_mask);
    sigaction(SIGTRAP, &sa, &old);
    gTrapHit = 0;
    void *region = probePrepareRegion(NULL, 0x4000);
    sigaction(SIGTRAP, &old, NULL);

    if (gTrapHit || region == NULL) cached = RetrovaJITProbeNoScript;
    else if ((uintptr_t)region == 0xE0000069) cached = RetrovaJITProbeLegacyScript;
    else cached = RetrovaJITProbeOK;
    return cached;
}

BOOL RetrovaJITScriptResponds(void)
{
    if (!RetrovaIsJITEnabled()) return NO;
    if (RetrovaIOSMajorVersion() < 26) return YES;
    // Même test que probeTXMJIT, mais sans cache : ARMSX2 « détache » le script après avoir préparé sa
    // zone de code ; le débogueur reste marqué (CS_DEBUGGED) alors que plus personne ne sert les demandes.
    // Le moteur suivant (Dreamcast, GameCube) planterait sur sa demande de zone : on le vérifie avant.
    struct sigaction sa, old;
    memset(&sa, 0, sizeof(sa));
    sa.sa_sigaction = probeTrapHandler;
    sa.sa_flags = SA_SIGINFO;
    sigemptyset(&sa.sa_mask);
    sigaction(SIGTRAP, &sa, &old);
    gTrapHit = 0;
    void *region = probePrepareRegion(NULL, 0x4000);
    sigaction(SIGTRAP, &old, NULL);
    return !gTrapHit && region != NULL && (uintptr_t)region != 0xE0000069;
}

__attribute__((noinline, naked)) static void detachJITScript(void)
{
    __asm__("mov x16, #0 \n"
            "brk #0xf00d \n"
            "ret");
}

BOOL RetrovaJITDetachScript(void)
{
    // Convention de universal.js : x16 = 0 détache le script (comme le fait ARMSX2 après sa préparation).
    // La PS2 l'exige : script rattaché, chaque faute mémoire de son recompilateur passerait par le
    // débogueur et le jeu se figerait. Uniquement si le script répond (sinon le brk planterait).
    if (RetrovaIOSMajorVersion() < 26 || !RetrovaJITScriptResponds()) return NO;
    struct sigaction sa, old;
    memset(&sa, 0, sizeof(sa));
    sa.sa_sigaction = probeTrapHandler;
    sa.sa_flags = SA_SIGINFO;
    sigemptyset(&sa.sa_mask);
    sigaction(SIGTRAP, &sa, &old);
    gTrapHit = 0;
    detachJITScript();
    sigaction(SIGTRAP, &old, NULL);
    return !gTrapHit;
}

RetrovaJITScriptStatus RetrovaCheckJITScript(void)
{
    switch (probeTXMJIT()) {
    case RetrovaJITProbeOK: return RetrovaJITScriptOK;
    case RetrovaJITProbeNoScript: return RetrovaJITScriptMissing;
    case RetrovaJITProbeLegacyScript: return RetrovaJITScriptLegacy;
    default: return RetrovaJITScriptNotNeeded;
    }
}

NSString *RetrovaJITScriptMessage(RetrovaJITScriptStatus status)
{
    switch (status) {
    case RetrovaJITScriptMissing:
        return @"StikDebug n'a pas de script pour Rétrova.\n\nDans StikDebug : appui long sur Rétrova › Assign Script › universal.js. Puis ferme Rétrova et relance-la depuis StikDebug.";
    case RetrovaJITScriptLegacy:
        return @"StikDebug utilise le script legacy.js pour Rétrova au lieu de universal.js.\n\nDans StikDebug : appui long sur Rétrova › Assign Script › universal.js. Puis ferme Rétrova et relance-la depuis StikDebug.";
    default:
        return nil;
    }
}

// ---------------------------------------------------------------------------
#pragma mark - Journal

static FILE *gLogFile;

NSString *RetrovaCoreLogPath(void)
{
    NSString *docs = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
    return [[docs stringByAppendingPathComponent:@"Journaux"] stringByAppendingPathComponent:@"flycast.log"];
}

static void openLog(void)
{
    if (gLogFile) return;
    NSString *path = RetrovaCoreLogPath();
    [[NSFileManager defaultManager] createDirectoryAtPath:[path stringByDeletingLastPathComponent]
                              withIntermediateDirectories:YES attributes:nil error:nil];
    gLogFile = fopen(path.fileSystemRepresentation, "w");
}

static void logLine(const char *prefix, const char *text)
{
    NSLog(@"[Retrova] %s%s", prefix, text);
    if (gLogFile) {
        fprintf(gLogFile, "%s%s%s", prefix, text, (text[0] && text[strlen(text) - 1] == '\n') ? "" : "\n");
        fflush(gLogFile);
    }
}

static void retrovaLog(const char *fmt, ...)
{
    char buf[2048];
    va_list ap;
    va_start(ap, fmt);
    vsnprintf(buf, sizeof(buf), fmt, ap);
    va_end(ap);
    logLine("[app] ", buf);
}

static void coreLog(enum retro_log_level level, const char *fmt, ...)
{
    char buf[4096];
    va_list ap;
    va_start(ap, fmt);
    vsnprintf(buf, sizeof(buf), fmt, ap);
    va_end(ap);
    static const char *prefixes[] = { "[debug] ", "[info] ", "[warn] ", "[error] " };
    // Un message répété en boucle (« game crash @… » des milliers de fois) ne remplit plus le journal
    static char last[512];
    static unsigned repeats = 0;
    if (strncmp(buf, last, sizeof(last) - 1) == 0) {
        repeats++;
        if (repeats == 20) logLine("[app] ", "(message répété, la suite est masquée)");
        if (repeats >= 20) return;
    } else {
        if (repeats >= 20) {
            char note[96];
            snprintf(note, sizeof(note), "(message précédent répété %u fois)", repeats + 1);
            logLine("[app] ", note);
        }
        repeats = 0;
        snprintf(last, sizeof(last), "%s", buf);
    }
    logLine(prefixes[level <= RETRO_LOG_ERROR ? level : RETRO_LOG_ERROR], buf);
}

// ---------------------------------------------------------------------------
#pragma mark - Détecteur de plantage (écrit dans flycast.log)

static void crashWrite(const char *text)
{
    if (gLogFile) { fputs(text, gLogFile); fflush(gLogFile); }
}

static void crashDescribeAddress(const char *label, uintptr_t addr)
{
    char line[512];
    Dl_info info;
    if (addr && dladdr((void *)addr, &info) && info.dli_fname) {
        const char *image = strrchr(info.dli_fname, '/');
        image = image ? image + 1 : info.dli_fname;
        snprintf(line, sizeof(line), "  %s 0x%lx = %s+0x%lx (%s)\n", label, (unsigned long)addr, image,
                 (unsigned long)(addr - (uintptr_t)info.dli_fbase), info.dli_sname ? info.dli_sname : "?");
    } else {
        snprintf(line, sizeof(line), "  %s 0x%lx (hors image : code JIT ?)\n", label, (unsigned long)addr);
    }
    crashWrite(line);
}

static volatile bool gInMachBridge;
static volatile bool gMachBridgeUnresolved;

static void crashHandler(int sig, siginfo_t *info, void *context)
{
    ucontext_t *uc = (ucontext_t *)context;
    char line[256];
    if (gInMachBridge) crashWrite("\n[CRASH] (faute non résolue par Flycast, reçue via Mach)");
    snprintf(line, sizeof(line), "\n[CRASH] signal %d, adresse fautive 0x%lx, code %d\n",
             sig, (unsigned long)(info ? (uintptr_t)info->si_addr : 0), info ? info->si_code : 0);
    crashWrite(line);
    if (uc) {
#if __has_feature(ptrauth_calls)
        uintptr_t pc = (uintptr_t)__darwin_arm_thread_state64_get_pc(uc->uc_mcontext->__ss);
        uintptr_t lr = (uintptr_t)__darwin_arm_thread_state64_get_lr(uc->uc_mcontext->__ss);
        uintptr_t fp = (uintptr_t)__darwin_arm_thread_state64_get_fp(uc->uc_mcontext->__ss);
#else
        uintptr_t pc = uc->uc_mcontext->__ss.__pc;
        uintptr_t lr = uc->uc_mcontext->__ss.__lr;
        uintptr_t fp = uc->uc_mcontext->__ss.__fp;
#endif
        crashDescribeAddress("pc", pc);
        crashDescribeAddress("lr", lr);
        snprintf(line, sizeof(line), "  esr 0x%x far 0x%lx\n",
                 uc->uc_mcontext->__es.__esr, (unsigned long)uc->uc_mcontext->__es.__far);
        crashWrite(line);
        for (int i = 0; i < 29; i++) {
            snprintf(line, sizeof(line), "  x%d=0x%llx\n", i, (unsigned long long)uc->uc_mcontext->__ss.__x[i]);
            crashWrite(line);
        }
        // Remontée de pile par les frame pointers
        for (int depth = 0; depth < 24 && fp && (fp & 7) == 0; depth++) {
            uintptr_t *frame = (uintptr_t *)fp;
            uintptr_t ret = frame[1] & 0x0000000FFFFFFFFFULL;
            char label[16];
            snprintf(label, sizeof(label), "#%d", depth);
            crashDescribeAddress(label, ret);
            uintptr_t next = frame[0];
            if (next <= fp) break;
            fp = next;
        }
    }
    crashWrite("[CRASH] fin du rapport\n");
    if (gInMachBridge) {
        gMachBridgeUnresolved = true;
        return;
    }
    signal(sig, SIG_DFL);
    raise(sig);
}

// Gestionnaires de signaux en place avant une partie libretro : rendus à l'arrêt de la partie. Sinon ceux
// de Rétrova (ou de Flycast, qui a installé les siens par-dessus) restent actifs pour tout le processus et
// interceptent les fautes volontaires du moteur suivant (Dolphin, ARMSX2) : plantage ou jeu figé.
static const int kSavedSignals[] = { SIGSEGV, SIGBUS, SIGILL, SIGTRAP, SIGABRT, SIGFPE };
static struct sigaction gSavedSignalActions[sizeof(kSavedSignals) / sizeof(kSavedSignals[0])];
static BOOL gSignalActionsSaved;

static void saveSignalActions(void)
{
    if (gSignalActionsSaved) return;  // déjà retenus pour la partie en cours
    for (size_t i = 0; i < sizeof(kSavedSignals) / sizeof(kSavedSignals[0]); i++)
        sigaction(kSavedSignals[i], NULL, &gSavedSignalActions[i]);
    gSignalActionsSaved = YES;
}

static void restoreSignalActions(void)
{
    if (!gSignalActionsSaved) return;
    for (size_t i = 0; i < sizeof(kSavedSignals) / sizeof(kSavedSignals[0]); i++)
        sigaction(kSavedSignals[i], &gSavedSignalActions[i], NULL);
    gSignalActionsSaved = NO;
}

static void installCrashLogger(void)
{
    struct sigaction sa;
    memset(&sa, 0, sizeof(sa));
    sa.sa_sigaction = crashHandler;
    sa.sa_flags = SA_SIGINFO | SA_ONSTACK;
    sigemptyset(&sa.sa_mask);
    // SIGSEGV/SIGBUS : Flycast installe son propre gestionnaire ensuite et nous rappelle
    // s'il ne sait pas traiter la faute (accès mémoire rapide).
    int signals[] = { SIGSEGV, SIGBUS, SIGILL, SIGTRAP, SIGABRT, SIGFPE };
    for (size_t i = 0; i < sizeof(signals) / sizeof(signals[0]); i++)
        sigaction(signals[i], &sa, NULL);
    // Pile de secours pour pouvoir écrire même en cas de débordement de pile
    static char altStack[64 * 1024];
    stack_t ss = { .ss_sp = altStack, .ss_size = sizeof(altStack), .ss_flags = 0 };
    sigaltstack(&ss, NULL);
}

// ---------------------------------------------------------------------------
#pragma mark - Pont d'exceptions Mach (fautes mémoire → gestionnaire de Flycast)
//
// Flycast s'appuie sur des fautes mémoire volontaires (table de saut allouée à la demande,
// accès mémoire rapides, protection du code et des textures). Quand StikDebug est attaché,
// c'est lui qui reçoit ces fautes et il ne les renvoie pas correctement : la même faute se
// répète à l'infini (écran noir). On reprend donc EXC_BAD_ACCESS au niveau de la tâche
// (StikDebug garde les points d'arrêt pour le JIT) et on appelle nous-mêmes le gestionnaire
// SIGSEGV de Flycast avec l'état du thread fautif.

#pragma pack(4)
typedef struct {
    mach_msg_header_t Head;
    mach_msg_body_t msgh_body;
    mach_msg_port_descriptor_t thread;
    mach_msg_port_descriptor_t task;
    NDR_record_t NDR;
    exception_type_t exception;
    mach_msg_type_number_t codeCnt;
    int64_t code[2];
    char padding[512];
} RetrovaExcRequest;

typedef struct {
    mach_msg_header_t Head;
    NDR_record_t NDR;
    kern_return_t RetCode;
} RetrovaExcReply;
#pragma pack()

static mach_port_t gExcPort = MACH_PORT_NULL;
static unsigned long gBridgedFaults;

static kern_return_t handleBadAccess(mach_port_t thread, int64_t faultAddress)
{
    arm_thread_state64_t state;
    mach_msg_type_number_t count = ARM_THREAD_STATE64_COUNT;
    if (thread_get_state(thread, ARM_THREAD_STATE64, (thread_state_t)&state, &count) != KERN_SUCCESS)
        return KERN_FAILURE;

    struct __darwin_mcontext64 mcontext;
    memset(&mcontext, 0, sizeof(mcontext));
    mcontext.__ss = state;
    mcontext.__es.__far = (uint64_t)faultAddress;
    ucontext_t uc;
    memset(&uc, 0, sizeof(uc));
    uc.uc_mcontext = &mcontext;
    siginfo_t si;
    memset(&si, 0, sizeof(si));
    si.si_signo = SIGSEGV;
    si.si_addr = (void *)faultAddress;

    struct sigaction current;
    if (sigaction(SIGSEGV, NULL, &current) != 0 || !(current.sa_flags & SA_SIGINFO) || current.sa_sigaction == NULL)
        return KERN_FAILURE;

    gMachBridgeUnresolved = false;
    gInMachBridge = true;
    current.sa_sigaction(SIGSEGV, &si, &uc);
    gInMachBridge = false;
    if (gMachBridgeUnresolved)
        return KERN_FAILURE;

    if (thread_set_state(thread, ARM_THREAD_STATE64, (thread_state_t)&mcontext.__ss, ARM_THREAD_STATE64_COUNT) != KERN_SUCCESS)
        return KERN_FAILURE;
    gBridgedFaults++;
    if (gBridgedFaults == 1 || gBridgedFaults == 100 || gBridgedFaults == 10000)
        retrovaLog("Pont Mach : %lu fautes mémoire traitées", gBridgedFaults);
    return KERN_SUCCESS;
}

static void *exceptionThread(void *arg)
{
    (void)arg;
    pthread_setname_np("Retrova exceptions");
    for (;;) {
        RetrovaExcRequest request;
        memset(&request, 0, sizeof(request));
        kern_return_t kr = mach_msg(&request.Head, MACH_RCV_MSG, 0, sizeof(request), gExcPort,
                                    MACH_MSG_TIMEOUT_NONE, MACH_PORT_NULL);
        if (kr != KERN_SUCCESS) {
            retrovaLog("Pont Mach : mach_msg en réception a échoué (%d)", kr);
            continue;
        }
        kern_return_t result = KERN_FAILURE;
        // 2405 = mach_exception_raise (EXCEPTION_DEFAULT | MACH_EXCEPTION_CODES)
        if (request.Head.msgh_id == 2405 && request.exception == EXC_BAD_ACCESS && request.codeCnt >= 2)
            result = handleBadAccess(request.thread.name, request.code[1]);

        mach_port_deallocate(mach_task_self(), request.thread.name);
        mach_port_deallocate(mach_task_self(), request.task.name);

        RetrovaExcReply reply;
        memset(&reply, 0, sizeof(reply));
        reply.Head.msgh_bits = MACH_MSGH_BITS(MACH_MSGH_BITS_REMOTE(request.Head.msgh_bits), 0);
        reply.Head.msgh_remote_port = request.Head.msgh_remote_port;
        reply.Head.msgh_local_port = MACH_PORT_NULL;
        reply.Head.msgh_size = sizeof(reply);
        reply.Head.msgh_id = request.Head.msgh_id + 100;
        reply.NDR = NDR_record;
        reply.RetCode = result;
        mach_msg(&reply.Head, MACH_SEND_MSG, sizeof(reply), 0, MACH_PORT_NULL, MACH_MSG_TIMEOUT_NONE, MACH_PORT_NULL);
    }
    return NULL;
}


#pragma mark - Chien de garde : pile de chaque fil quand une image du cœur ne se termine pas

static _Atomic double gRunStartedAt = 0;   // 0 = pas de retro_run en cours
static _Atomic int gRunDumped = 0;

static void logAddress(const char *prefix, uintptr_t addr)
{
    Dl_info info;
    if (addr && dladdr((void *)addr, &info) && info.dli_fname) {
        const char *image = strrchr(info.dli_fname, '/');
        image = image ? image + 1 : info.dli_fname;
        if (info.dli_sname)
            retrovaLog("%s%s  %s + %lu", prefix, image, info.dli_sname, (unsigned long)(addr - (uintptr_t)info.dli_saddr));
        else
            retrovaLog("%s%s + 0x%lx", prefix, image, (unsigned long)(addr - (uintptr_t)info.dli_fbase));
    } else {
        retrovaLog("%s0x%lx (code JIT ?)", prefix, (unsigned long)addr);
    }
}

static void dumpAllThreads(void)
{
    thread_act_array_t threads;
    mach_msg_type_number_t count = 0;
    if (task_threads(mach_task_self(), &threads, &count) != KERN_SUCCESS) return;
    thread_t me = mach_thread_self();
    retrovaLog("=== Image bloquée (relevé %d/3) : état des %u fils ===", atomic_load(&gRunDumped), count);
    for (mach_msg_type_number_t i = 0; i < count; i++) {
        if (threads[i] == me) continue;
        char name[64] = "";
        pthread_t pt = pthread_from_mach_thread_np(threads[i]);
        if (pt) pthread_getname_np(pt, name, sizeof(name));
        arm_thread_state64_t st;
        mach_msg_type_number_t n = ARM_THREAD_STATE64_COUNT;
        if (thread_get_state(threads[i], ARM_THREAD_STATE64, (thread_state_t)&st, &n) != KERN_SUCCESS) continue;
        uintptr_t pc = (uintptr_t)arm_thread_state64_get_pc(st);
        uintptr_t lr = (uintptr_t)arm_thread_state64_get_lr(st);
        uintptr_t fp = (uintptr_t)arm_thread_state64_get_fp(st);
        retrovaLog("-- fil %u « %s »", i, name);
        logAddress("   pc ", pc);
        logAddress("   lr ", lr);
        // Remontée de la pile par les pointeurs de cadre (lecture protégée)
        for (int depth = 0; depth < 14 && fp; depth++) {
            uintptr_t frame[2] = {0, 0};
            vm_size_t got = 0;
            if (vm_read_overwrite(mach_task_self(), fp, sizeof(frame), (vm_address_t)frame, &got) != KERN_SUCCESS) break;
            if (!frame[1]) break;
            logAddress("      ", frame[1]);
            if (frame[0] <= fp) break;
            fp = frame[0];
        }
    }
    for (mach_msg_type_number_t i = 0; i < count; i++) mach_port_deallocate(mach_task_self(), threads[i]);
    vm_deallocate(mach_task_self(), (vm_address_t)threads, count * sizeof(thread_t));
    mach_port_deallocate(mach_task_self(), me);
    retrovaLog("=== fin de l'état des fils ===");
}

static void *runWatchdog(void *arg)
{
    pthread_setname_np("Retrova chien de garde");
    for (;;) {
        sleep(1);
        double started = atomic_load(&gRunStartedAt);
        // Trois relevés espacés de 2 s : on voit si chaque fil avance ou tourne en rond
        int done = atomic_load(&gRunDumped);
        if (started > 0 && done < 3 && CACurrentMediaTime() - started > 6.0 + 2.0 * done) {
            atomic_store(&gRunDumped, done + 1);
            dumpAllThreads();
        }
    }
    return NULL;
}

static void startRunWatchdog(void)
{
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        pthread_t t;
        pthread_create(&t, NULL, runWatchdog, NULL);
        pthread_detach(t);
    });
}

// Ports d'exception EXC_BAD_ACCESS en place avant le pont (ceux du débogueur ou du système) : rendus à
// l'arrêt de la partie Flycast, pour que le moteur suivant (Dolphin, ARMSX2) reçoive ses fautes normalement.
static exception_mask_t gSavedExcMasks[EXC_TYPES_COUNT];
static mach_port_t gSavedExcPorts[EXC_TYPES_COUNT];
static exception_behavior_t gSavedExcBehaviors[EXC_TYPES_COUNT];
static thread_state_flavor_t gSavedExcFlavors[EXC_TYPES_COUNT];
static mach_msg_type_number_t gSavedExcCount;
static BOOL gMachBridgeActive;

static void removeMachFaultBridge(void)
{
    if (!gMachBridgeActive) return;
    gMachBridgeActive = NO;
    // Aucun port retenu (personne avant nous) : on rend EXC_BAD_ACCESS au comportement par défaut
    kern_return_t kr = task_set_exception_ports(mach_task_self(), EXC_MASK_BAD_ACCESS, MACH_PORT_NULL,
                                                EXCEPTION_DEFAULT, THREAD_STATE_NONE);
    for (mach_msg_type_number_t i = 0; i < gSavedExcCount; i++) {
        if (!MACH_PORT_VALID(gSavedExcPorts[i])) continue;
        kr = task_set_exception_ports(mach_task_self(), gSavedExcMasks[i], gSavedExcPorts[i],
                                      gSavedExcBehaviors[i], gSavedExcFlavors[i]);
        mach_port_deallocate(mach_task_self(), gSavedExcPorts[i]);
    }
    gSavedExcCount = 0;
    retrovaLog("Pont Mach des fautes mémoire retiré (ports précédents rendus : %d)", kr);
}

static void installMachFaultBridge(void)
{
    if (!gMachBridgeActive) {
        gSavedExcCount = EXC_TYPES_COUNT;
        if (task_get_exception_ports(mach_task_self(), EXC_MASK_BAD_ACCESS, gSavedExcMasks, &gSavedExcCount,
                                     gSavedExcPorts, gSavedExcBehaviors, gSavedExcFlavors) != KERN_SUCCESS)
            gSavedExcCount = 0;
        gMachBridgeActive = YES;
    }
    if (gExcPort == MACH_PORT_NULL) {
        mach_port_t port;
        if (mach_port_allocate(mach_task_self(), MACH_PORT_RIGHT_RECEIVE, &port) != KERN_SUCCESS
            || mach_port_insert_right(mach_task_self(), port, port, MACH_MSG_TYPE_MAKE_SEND) != KERN_SUCCESS) {
            retrovaLog("Pont Mach : création du port impossible");
            return;
        }
        gExcPort = port;
        pthread_t thread;
        pthread_create(&thread, NULL, exceptionThread, NULL);
        pthread_detach(thread);
    }
    // Remplace (ou ré-affirme) seulement EXC_BAD_ACCESS ; les points d'arrêt restent au débogueur.
    kern_return_t kr = task_set_exception_ports(mach_task_self(), EXC_MASK_BAD_ACCESS, gExcPort,
                                                (exception_behavior_t)(EXCEPTION_DEFAULT | MACH_EXCEPTION_CODES),
                                                ARM_THREAD_STATE64);
    retrovaLog("Pont Mach des fautes mémoire : %s (%d)", kr == KERN_SUCCESS ? "installé" : "échec", kr);
    struct sigaction current;
    sigaction(SIGSEGV, NULL, &current);
    retrovaLog("Gestionnaire SIGSEGV actuel : %s", current.sa_sigaction == crashHandler ? "Rétrova (Flycast n'en a pas installé !)" : "Flycast");
}

// ---------------------------------------------------------------------------
#pragma mark - Entrées

static _Atomic uint16_t gButtons[4];       // dernière valeur vue par le cœur
static uint16_t gHeld[4];                   // boutons physiquement tenus
static uint8_t gStickyReads[4][16];
static os_unfair_lock gInputLock = OS_UNFAIR_LOCK_INIT;
static _Atomic int16_t gAnalog[4][2][2];
static _Atomic int16_t gTriggers[4][2];
static _Atomic int16_t gPointerX, gPointerY;
static _Atomic int gPointerPressed;
// Téléphone debout : bande où centrer l'image (fractions de la hauteur de la vue, 0/0 = tout l'écran).
// Fixée par Rétrova (GameScreenLayout) : entre la barre du haut et les gâchettes de la manette tactile.
static float gPortraitBandTop = 0.f, gPortraitBandBottom = 0.f;

void RetrovaSetPortraitBand(float top, float bottom)
{
    gPortraitBandTop = top;
    gPortraitBandBottom = bottom;
}

// Téléphone couché avec un cadre de console : zone (fractions de la vue, depuis le haut à gauche) où mettre l'image ;
// largeur 0 = tout l'écran. Fixée par Rétrova (cadre choisi dans Réglages › Manette).
static float gLandscapeX = 0.f, gLandscapeY = 0.f, gLandscapeW = 0.f, gLandscapeH = 0.f;

void RetrovaSetLandscapeRect(float x, float y, float w, float h)
{
    gLandscapeX = x; gLandscapeY = y; gLandscapeW = w; gLandscapeH = h;
}

NSNotificationName const RetrovaCoreInputsChanged = @"RetrovaCoreInputsChanged";
static NSArray<NSDictionary<NSString *, id> *> *gCoreInputs = nil;   // fil principal seulement
NSArray<NSDictionary<NSString *, id> *> *RetrovaCoreInputs(void) { return gCoreInputs ?: @[]; }
static void publishCoreInputs(NSArray *_Nullable inputs) {
    dispatch_block_t publish = ^{
        gCoreInputs = inputs;
        [[NSNotificationCenter defaultCenter] postNotificationName:RetrovaCoreInputsChanged object:nil];
    };
    if (NSThread.isMainThread) publish(); else dispatch_async(dispatch_get_main_queue(), publish);
}
static unsigned gRotation = 0;          // quarts de tour vers la gauche demandés par le moteur (bornes à écran vertical)
static float gAspect = 4.f / 3.f;      // rapport d'aspect de l'image du jeu (cadrage et écran tactile)

static _Atomic(RetrovaButtonListener) gButtonListener;
static _Atomic(RetrovaAnalogListener) gAnalogListener;

static _Atomic(RetrovaTriggerListener) gTriggerListener;
void RetrovaSetTriggerListener(RetrovaTriggerListener triggers) { atomic_store(&gTriggerListener, triggers); }

void RetrovaSetInputListeners(RetrovaButtonListener buttons, RetrovaAnalogListener analog)
{
    atomic_store(&gButtonListener, buttons);
    atomic_store(&gAnalogListener, analog);
}

// Moteurs intégrés (PS2, GameCube) : ils lisent l'état de la manette une fois par image. Un appui tactile
// bref (appui et relâchement dans la même image) tombait entre deux lectures et était perdu, d'où des
// appuis « un coup oui, un coup non ». Le relâchement est donc retardé jusqu'à une durée d'appui minimale.
static const uint64_t kRetrovaMinPressNanos = 70ull * NSEC_PER_MSEC;
static uint64_t gListenerPressTime[16];
static uint32_t gListenerPressGeneration[16];

static void notifyListener(RetrovaPadButton button, BOOL pressed)
{
    RetrovaButtonListener listener = atomic_load(&gButtonListener);
    if (!listener) return;
    uint64_t now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
    if (pressed) {
        gListenerPressTime[button] = now;
        gListenerPressGeneration[button]++;
        listener(button, YES);
        return;
    }
    uint64_t held = now - gListenerPressTime[button];
    if (held >= kRetrovaMinPressNanos) { listener(button, NO); return; }
    uint32_t generation = gListenerPressGeneration[button];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kRetrovaMinPressNanos - held)), dispatch_get_main_queue(), ^{
        // Rappuyé entre-temps : ce relâchement est périmé
        if (gListenerPressGeneration[button] != generation) return;
        RetrovaButtonListener current = atomic_load(&gButtonListener);
        if (current) current(button, NO);
    });
}

void RetrovaSetButton(NSInteger player, RetrovaPadButton button, BOOL pressed)
{
    if (player < 0 || player > 3 || button < 0 || button > 15) return;
    if (player == 0) {
        // Toujours sur le fil principal (tactile et manette y arrivent déjà) : l'état ci-dessus n'est pas partagé
        if ([NSThread isMainThread]) notifyListener(button, pressed);
        else dispatch_async(dispatch_get_main_queue(), ^{ notifyListener(button, pressed); });
    }
    static int logged;
    if (logged < 60) { logged++; retrovaLog("Tactile/manette : bouton %ld %s", (long)button, pressed ? "appuyé" : "relâché"); }
    uint16_t bit = (uint16_t)(1u << button);
    os_unfair_lock_lock(&gInputLock);
    if (pressed) {
        gHeld[player] |= bit;
        gStickyReads[player][button] = 4; // reste visible au moins 4 lectures du cœur
    } else {
        gHeld[player] &= (uint16_t)~bit;
    }
    os_unfair_lock_unlock(&gInputLock);
}

// Ce que voit le cœur : boutons tenus + appuis brefs pas encore lus plusieurs fois.
// Évite qu'un appui tactile rapide tombe entre deux images et soit perdu.
static uint16_t readButtonsForCore(unsigned port)
{
    os_unfair_lock_lock(&gInputLock);
    uint16_t value = gHeld[port];
    for (int b = 0; b < 16; b++)
        if (gStickyReads[port][b] > 0) {
            value |= (uint16_t)(1u << b);
            gStickyReads[port][b]--;
        }
    os_unfair_lock_unlock(&gInputLock);
    atomic_store(&gButtons[port], value);
    return value;
}

static int16_t toAxis(float v);
static BOOL coreIs(const char *name);
static const char *getOption(const char *key);

// ---------------------------------------------------------------------------
#pragma mark - Pistolet

// Visée : posée par le doigt, ou promenée par les sticks d'une manette (elle reste où on l'a laissée).
static RetrovaGunMode gGunMode = RetrovaGunModeOff;
static _Atomic bool gGunActive;
static bool gGunLeftStickAims = true;            // faux si le stick gauche sert de volant (Lucky & Wild)
static _Atomic float gGunX, gGunY;               // -1 à 1 dans l'image du jeu
static _Atomic double gGunDownAt, gGunUpAt;      // appui et relâchement du doigt
static double gGunMovedAt;
static _Atomic float gImageX, gImageY, gImageW = 1.f, gImageH = 1.f;   // image du jeu, en fractions de la vue (haut gauche)
// Arcade : essai du pistolet, branché puis retiré si la carte n'en a pas
static int gGunTrial;                            // 0 pas essayé, 1 essai en cours, 2 tranché
static unsigned gPendingPad;                     // manette à déclarer entre deux images

// Le jeu voit d'abord la visée, puis la gâchette, tenue assez longtemps pour ne jamais être manquée
static const double kGunAimLead = 0.034, kGunMinHold = 0.085;
static const float kGunStickSpeed = 2.4f;        // largeurs de demi-image par seconde, stick à fond

void RetrovaSetGunMode(RetrovaGunMode mode) { gGunMode = mode; }
BOOL RetrovaGunIsActive(void) { return atomic_load(&gGunActive); }

static void resetGun(void)
{
    atomic_store(&gGunActive, gGunMode == RetrovaGunModeOn);
    atomic_store(&gGunX, 0.f); atomic_store(&gGunY, 0.f);
    atomic_store(&gGunDownAt, 0.0); atomic_store(&gGunUpAt, 0.0);
    gGunMovedAt = 0;
    gGunLeftStickAims = true;
    gGunTrial = gGunMode == RetrovaGunModeAuto ? 0 : 2;
    gPendingPad = 0;
}

BOOL RetrovaGunAim(float x, float y, float viewWidth, float viewHeight, BOOL firstTouch)
{
    if (viewWidth <= 0 || viewHeight <= 0) return NO;
    float w = atomic_load(&gImageW), h = atomic_load(&gImageH);
    if (w <= 0 || h <= 0) return NO;
    float nx = (x / viewWidth - atomic_load(&gImageX)) / w * 2.f - 1.f;
    float ny = (y / viewHeight - atomic_load(&gImageY)) / h * 2.f - 1.f;
    BOOL inside = fabsf(nx) <= 1.f && fabsf(ny) <= 1.f;
    if (firstTouch && !inside) return NO;
    // Un doigt parti de l'image et sorti du bord vise le bord
    atomic_store(&gGunX, fmaxf(-1.f, fminf(1.f, nx)));
    atomic_store(&gGunY, fmaxf(-1.f, fminf(1.f, ny)));
    if (firstTouch) {
        atomic_store(&gGunUpAt, 0.0);
        atomic_store(&gGunDownAt, CACurrentMediaTime());
    }
    return YES;
}

void RetrovaGunRelease(void) { atomic_store(&gGunUpAt, CACurrentMediaTime()); }

static bool gunTouchFires(void)
{
    double down = atomic_load(&gGunDownAt), up = atomic_load(&gGunUpAt), now = CACurrentMediaTime();
    if (down == 0 || now < down + kGunAimLead) return false;
    return up == 0 || now < fmax(up, down + kGunAimLead + kGunMinHold);
}

/// Une fois par image : les sticks déplacent la visée, lentement près du centre pour viser juste
static void moveGunWithSticks(void)
{
    double now = CACurrentMediaTime(), dt = now - gGunMovedAt;
    gGunMovedAt = now;
    if (dt <= 0 || dt > 0.1) return;
    float move[2];
    for (int axis = 0; axis < 2; axis++) {
        float v = atomic_load(&gAnalog[0][1][axis]) / 32767.f;
        if (gGunLeftStickAims) v += atomic_load(&gAnalog[0][0][axis]) / 32767.f;
        v = fmaxf(-1.f, fminf(1.f, v));
        move[axis] = v * fabsf(v) * kGunStickSpeed * (float)dt;
    }
    if (move[0] == 0 && move[1] == 0) return;
    atomic_store(&gGunX, fmaxf(-1.f, fminf(1.f, atomic_load(&gGunX) + move[0])));
    atomic_store(&gGunY, fmaxf(-1.f, fminf(1.f, atomic_load(&gGunY) + move[1])));
}

/// Ce que lit le moteur. Manette : A ou gâchette droite tire, gâchette gauche ou L1/R1 recharge (tir hors de l'écran).
static int16_t gunState(unsigned id, uint16_t buttons)
{
    #define HELD(b) ((buttons >> (b)) & 1)
    bool pad = !coreIs("FCEUmm");                  // NES : le bouton du bas reste celui de la manette
    bool reload = HELD(RETRO_DEVICE_ID_JOYPAD_L) || HELD(RETRO_DEVICE_ID_JOYPAD_R) || HELD(RETRO_DEVICE_ID_JOYPAD_L2);
    // Jeu à volant : les gâchettes sont ses pédales
    bool pedals = !gGunLeftStickAims;
    if (pedals) reload = false;
    bool noReload = coreIs("FBNeo");               // FBNeo ne lit pas « recharger » : on tire hors de l'écran
    switch (id) {
        case RETRO_DEVICE_ID_LIGHTGUN_SCREEN_X: {
            float x = atomic_load(&gGunX);
            // Écran large de Flycast : le pistolet ne connaît que le 4:3 du centre, et prend le reste pour un tir
            // hors de l'écran (recharger). Un tir sur les côtés vise donc le bord de cette zone.
            const char *wide = coreIs("Flycast") ? getOption("reicast_widescreen_hack") : NULL;
            if (wide && !strcmp(wide, "enabled")) x = fmaxf(-0.745f, fminf(0.745f, x));
            return toAxis(x);
        }
        case RETRO_DEVICE_ID_LIGHTGUN_SCREEN_Y: return toAxis(atomic_load(&gGunY));
        case RETRO_DEVICE_ID_LIGHTGUN_IS_OFFSCREEN: return noReload && reload;
        case RETRO_DEVICE_ID_LIGHTGUN_RELOAD: return !noReload && reload;
        case RETRO_DEVICE_ID_LIGHTGUN_TRIGGER:
            return gunTouchFires() || (!pedals && HELD(RETRO_DEVICE_ID_JOYPAD_R2)) || (pad && HELD(RETRO_DEVICE_ID_JOYPAD_B)) || (noReload && reload);
        case RETRO_DEVICE_ID_LIGHTGUN_AUX_A: return HELD(RETRO_DEVICE_ID_JOYPAD_A);
        case RETRO_DEVICE_ID_LIGHTGUN_AUX_B: return HELD(RETRO_DEVICE_ID_JOYPAD_Y);
        case RETRO_DEVICE_ID_LIGHTGUN_AUX_C: return HELD(RETRO_DEVICE_ID_JOYPAD_X);
        case RETRO_DEVICE_ID_LIGHTGUN_START: return HELD(RETRO_DEVICE_ID_JOYPAD_START);
        case RETRO_DEVICE_ID_LIGHTGUN_SELECT: return HELD(RETRO_DEVICE_ID_JOYPAD_SELECT);
        case RETRO_DEVICE_ID_LIGHTGUN_DPAD_UP: return HELD(RETRO_DEVICE_ID_JOYPAD_UP);
        case RETRO_DEVICE_ID_LIGHTGUN_DPAD_DOWN: return HELD(RETRO_DEVICE_ID_JOYPAD_DOWN);
        case RETRO_DEVICE_ID_LIGHTGUN_DPAD_LEFT: return HELD(RETRO_DEVICE_ID_JOYPAD_LEFT);
        case RETRO_DEVICE_ID_LIGHTGUN_DPAD_RIGHT: return HELD(RETRO_DEVICE_ID_JOYPAD_RIGHT);
        default: return 0;
    }
    #undef HELD
}

/// Arcade : FinalBurn Neo vient d'annoncer les commandes. Deux axes X et Y sur un même stick : peut-être un pistolet ;
/// on le branche, et la réponse du moteur (axes de pistolet ou non) tranche. NON : annonce provisoire, à ne pas montrer.
static BOOL settleArcadeGun(const struct retro_input_descriptor *list)
{
    if (gGunTrial == 2) return YES;
    unsigned axes[2] = { 0, 0 };
    bool gunX = false, gunY = false, wheel = false;
    for (; list && list->description; list++) {
        if (list->port != 0) continue;
        if (list->device == RETRO_DEVICE_ANALOG && list->index < 2 && list->id < 2 && !strstr(list->description, "(Fake")) {
            axes[list->index] |= 1u << list->id;
            if (list->index == 0) wheel = true;
        }
        if (list->device == RETRO_DEVICE_LIGHTGUN && list->id == RETRO_DEVICE_ID_LIGHTGUN_SCREEN_X) gunX = true;
        if (list->device == RETRO_DEVICE_LIGHTGUN && list->id == RETRO_DEVICE_ID_LIGHTGUN_SCREEN_Y) gunY = true;
    }
    if (gGunTrial == 0) {
        if (axes[0] != 3 && axes[1] != 3) return YES;
        gGunTrial = 1;
        gPendingPad = RETRO_DEVICE_LIGHTGUN;
        return NO;
    }
    gGunTrial = 2;
    if (gunX && gunY) {
        gGunLeftStickAims = !wheel;
        atomic_store(&gGunActive, true);
        retrovaLog("Pistolet branché (annoncé par le jeu)");
        return YES;
    }
    gPendingPad = RETRO_DEVICE_JOYPAD;
    return NO;
}

static int16_t toAxis(float v)
{
    if (v > 1.f) v = 1.f;
    if (v < -1.f) v = -1.f;
    return (int16_t)(v * 32767.f);
}

void RetrovaSetAnalog(NSInteger player, NSInteger stick, float x, float y)
{
    if (player < 0 || player > 3 || stick < 0 || stick > 1) return;
    RetrovaAnalogListener listener = atomic_load(&gAnalogListener);
    if (listener && player == 0) listener(stick, x, y);
    atomic_store(&gAnalog[player][stick][0], toAxis(x));
    atomic_store(&gAnalog[player][stick][1], toAxis(y));
}

void RetrovaSetTrigger(NSInteger player, BOOL right, float value)
{
    if (player < 0 || player > 3) return;
    if (value < 0.f) value = 0.f;
    atomic_store(&gTriggers[player][right ? 1 : 0], toAxis(value));
    RetrovaTriggerListener listener = atomic_load(&gTriggerListener);
    if (player == 0 && listener) listener(right, value > 1.f ? 1.f : value);
}

void RetrovaSetPointer(float x, float y, float viewWidth, float viewHeight, BOOL pressed)
{
    if (viewWidth <= 0 || viewHeight <= 0) return;
    // Même cadrage que le dessin de l'image (centrée, rapport d'aspect du jeu)
    float w = viewWidth, h = viewWidth / gAspect;
    if (h > viewHeight) { h = viewHeight; w = viewHeight * gAspect; }
    float x0 = (viewWidth - w) / 2, y0 = (viewHeight - h) / 2;
    float nx = (x - x0) / w * 2.f - 1.f, ny = (y - y0) / h * 2.f - 1.f;
    BOOL inside = nx >= -1.f && nx <= 1.f && ny >= -1.f && ny <= 1.f;
    atomic_store(&gPointerX, toAxis(nx));
    atomic_store(&gPointerY, toAxis(ny));
    atomic_store(&gPointerPressed, (pressed && inside) ? 1 : 0);
}

void RetrovaResetInput(void)
{
    atomic_store(&gPointerPressed, 0);
    for (int p = 0; p < 4; p++) {
        atomic_store(&gButtons[p], 0);
        gHeld[p] = 0;
        memset(gStickyReads[p], 0, sizeof(gStickyReads[p]));
        for (int s = 0; s < 2; s++) {
            atomic_store(&gAnalog[p][s][0], 0);
            atomic_store(&gAnalog[p][s][1], 0);
            atomic_store(&gTriggers[p][s], 0);
        }
    }
}

// Une lecture par image : les cœurs qui lisent bouton par bouton (sans masque) voient aussi les appuis brefs
static uint16_t readButtonsForCore(unsigned port);
static void inputPoll(void)
{
    for (unsigned p = 0; p < 4; p++) readButtonsForCore(p);
    if (atomic_load(&gGunActive)) moveGunWithSticks();
}

static int16_t inputState(unsigned port, unsigned device, unsigned index, unsigned id)
{
    if (port > 3) return 0;
    uint16_t buttons = atomic_load(&gButtons[port]);
    switch (device) {
        case RETRO_DEVICE_JOYPAD:
            if (id == RETRO_DEVICE_ID_JOYPAD_MASK) {
                static uint16_t lastSeen;
                static int seenLogs;
                if (port == 0 && buttons != lastSeen && seenLogs < 60) {
                    seenLogs++;
                    retrovaLog("Le cœur lit les boutons : 0x%04x", buttons);
                }
                if (port == 0) lastSeen = buttons;
                return (int16_t)buttons;
            }
            if (id > 15) return 0;
            return (buttons >> id) & 1;
        case RETRO_DEVICE_ANALOG:
            if (index == RETRO_DEVICE_INDEX_ANALOG_BUTTON) {
                if (id == RETRO_DEVICE_ID_JOYPAD_L2 || id == RETRO_DEVICE_ID_JOYPAD_R2) {
                    int side = id == RETRO_DEVICE_ID_JOYPAD_R2 ? 1 : 0;
                    int16_t v = atomic_load(&gTriggers[port][side]);
                    if (v == 0 && ((buttons >> id) & 1)) v = 0x7fff;
                    return v;
                }
                if (id < 16) return ((buttons >> id) & 1) ? 0x7fff : 0;
                return 0;
            }
            if (index > 1 || id > 1) return 0;
            return atomic_load(&gAnalog[port][index][id]);
        case RETRO_DEVICE_LIGHTGUN:
            // Le Zapper de la NES est sur le second port ; ses boutons sont ceux du joueur 1
            if (port != (coreIs("FCEUmm") ? 1u : 0u)) return 0;
            return gunState(id, atomic_load(&gButtons[0]));
        case RETRO_DEVICE_POINTER:
            if (port != 0 || index != 0) return 0;
            switch (id) {
                case RETRO_DEVICE_ID_POINTER_X: return atomic_load(&gPointerX);
                case RETRO_DEVICE_ID_POINTER_Y: return atomic_load(&gPointerY);
                case RETRO_DEVICE_ID_POINTER_PRESSED: return (int16_t)atomic_load(&gPointerPressed);
                case RETRO_DEVICE_ID_POINTER_COUNT: return (int16_t)atomic_load(&gPointerPressed);
                default: return 0;
            }
        default:
            return 0;
    }
}

// ---------------------------------------------------------------------------
#pragma mark - Audio

#define RING_FRAMES 32768
static int16_t gRing[RING_FRAMES * 2];
static uint32_t gReadPos, gWritePos;
static os_unfair_lock gRingLock = OS_UNFAIR_LOCK_INIT;

static void ringReset(void)
{
    os_unfair_lock_lock(&gRingLock);
    gReadPos = gWritePos = 0;
    os_unfair_lock_unlock(&gRingLock);
}

static volatile int gSpeed = 1;
static double gCoreFPS = 60.0;

static size_t audioBatch(const int16_t *data, size_t frames)
{
    if (gSpeed > 1) return frames; // avance rapide : son coupé
    os_unfair_lock_lock(&gRingLock);
    for (size_t i = 0; i < frames; i++) {
        uint32_t next = (gWritePos + 1) % RING_FRAMES;
        if (next == gReadPos) break; // tampon plein : on jette
        gRing[gWritePos * 2] = data[i * 2];
        gRing[gWritePos * 2 + 1] = data[i * 2 + 1];
        gWritePos = next;
    }
    os_unfair_lock_unlock(&gRingLock);
    return frames;
}

static void audioSample(int16_t left, int16_t right)
{
    int16_t d[2] = { left, right };
    audioBatch(d, 1);
}

// ---------------------------------------------------------------------------
#pragma mark - Vidéo (rendu matériel GLES3)

static struct retro_hw_render_callback gHW;
static BOOL gHWRequested;
static GLuint gFBO, gColorTex, gDepthRB;
static unsigned gFBOW, gFBOH;
static unsigned gFrameW, gFrameH;
static NSString *gSystemDir, *gSaveDir;
static struct retro_game_geometry gGeometry;

static uintptr_t getCurrentFramebuffer(void) { return gFBO; }

static retro_proc_address_t getProcAddress(const char *sym)
{
    return (retro_proc_address_t)dlsym(RTLD_DEFAULT, sym);
}

static enum retro_pixel_format gPixelFormat = RETRO_PIXEL_FORMAT_RGB565;
static GLuint gSWTex, gSWFBO;
static unsigned gSWTexW, gSWTexH;
static GLuint gReadFBO;

// Image logicielle (PS1…) : envoyée dans une texture, puis affichée comme le rendu matériel.
static void uploadSoftwareFrame(const void *data, unsigned width, unsigned height, size_t pitch)
{
    if (!gSWTex) {
        glGenTextures(1, &gSWTex);
        glGenFramebuffers(1, &gSWFBO);
    }
    BOOL rgb565 = gPixelFormat == RETRO_PIXEL_FORMAT_RGB565;
    unsigned bpp = rgb565 ? 2 : 4;
    glBindTexture(GL_TEXTURE_2D, gSWTex);
    glPixelStorei(GL_UNPACK_ALIGNMENT, bpp);
    glPixelStorei(GL_UNPACK_ROW_LENGTH, (GLint)(pitch / bpp));
    if (width != gSWTexW || height != gSWTexH) {
        glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_LINEAR);
        glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_LINEAR);
        if (rgb565)
            glTexImage2D(GL_TEXTURE_2D, 0, GL_RGB, width, height, 0, GL_RGB, GL_UNSIGNED_SHORT_5_6_5, data);
        else
            glTexImage2D(GL_TEXTURE_2D, 0, GL_RGBA, width, height, 0, GL_BGRA_EXT, GL_UNSIGNED_BYTE, data);
        gSWTexW = width;
        gSWTexH = height;
        glBindFramebuffer(GL_FRAMEBUFFER, gSWFBO);
        glFramebufferTexture2D(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D, gSWTex, 0);
    } else if (rgb565) {
        glTexSubImage2D(GL_TEXTURE_2D, 0, 0, 0, width, height, GL_RGB, GL_UNSIGNED_SHORT_5_6_5, data);
    } else {
        glTexSubImage2D(GL_TEXTURE_2D, 0, 0, 0, width, height, GL_BGRA_EXT, GL_UNSIGNED_BYTE, data);
    }
    glPixelStorei(GL_UNPACK_ROW_LENGTH, 0);
    glPixelStorei(GL_UNPACK_ALIGNMENT, 4);
}

static void videoRefresh(const void *data, unsigned width, unsigned height, size_t pitch)
{
    if (data == RETRO_HW_FRAME_BUFFER_VALID) {
        gFrameW = width;
        gFrameH = height;
        gReadFBO = gFBO;
    } else if (data != NULL && width > 0 && height > 0) {
        uploadSoftwareFrame(data, width, height, pitch);
        gFrameW = width;
        gFrameH = height;
        gReadFBO = gSWFBO;
    }
    // data == NULL : image dupliquée, on garde la précédente.
}

// ---------------------------------------------------------------------------
#pragma mark - Rendu final : lissé, net (pixels francs) ou CRT (écran cathodique)

typedef NS_ENUM(int, RetrovaFilter) { RetrovaFilterSmooth = 0, RetrovaFilterSharp = 1, RetrovaFilterCRT = 2 };
static RetrovaFilter gFilter = RetrovaFilterSmooth;
static GLuint gCRTProgram;
static GLint gCRTTex, gCRTScale, gCRTSrcSize, gCRTFlip, gCRTOutSize, gCRTRotation, gCRTPlain;

static const char *kCRTVertex =
    "#version 300 es\n"
    "in vec2 aPos;\n"
    "out vec2 vUV;\n"
    "void main() { vUV = aPos * 0.5 + 0.5; gl_Position = vec4(aPos, 0.0, 1.0); }\n";

// Écran cathodique : légère courbure, lignes de balayage selon la vraie hauteur de l'image,
// masque de phosphores RGB, halo lumineux et coins assombris.
static const char *kCRTFragment =
    "#version 300 es\n"
    "precision highp float;\n"
    "in vec2 vUV;\n"
    "out vec4 oColor;\n"
    "uniform sampler2D uTex;\n"
    "uniform vec2 uScale;\n"      // partie utile de la texture
    "uniform vec2 uSrcSize;\n"    // taille de l'image du jeu (pixels)
    "uniform vec2 uOutSize;\n"    // taille à l'écran (pixels)
    "uniform float uFlip;\n"
    "uniform float uRotation;\n"  // quarts de tour vers la gauche (écran vertical)
    "uniform float uPlain;\n"     // 1 : image telle quelle, sans effet cathodique
    "vec2 source(vec2 uv) {\n"    // point de l'image du jeu affiché à cet endroit
    "  if (uRotation < 0.5) return uv;\n"
    "  if (uRotation < 1.5) return vec2(uv.y, 1.0 - uv.x);\n"
    "  if (uRotation < 2.5) return 1.0 - uv;\n"
    "  return vec2(1.0 - uv.y, uv.x);\n"
    "}\n"
    "vec2 curve(vec2 uv) {\n"
    "  uv = uv * 2.0 - 1.0;\n"
    "  vec2 offset = abs(uv.yx) / vec2(7.0, 5.5);\n"
    "  uv = uv + uv * offset * offset;\n"
    "  return uv * 0.5 + 0.5;\n"
    "}\n"
    "vec3 fetch(vec2 uv) {\n"
    "  vec2 t = vec2(uv.x, uFlip > 0.5 ? 1.0 - uv.y : uv.y) * uScale;\n"
    "  return texture(uTex, t).rgb;\n"
    "}\n"
    "void main() {\n"
    "  if (uPlain > 0.5) { oColor = vec4(fetch(source(vUV)), 1.0); return; }\n"
    "  vec2 uv = curve(vUV);\n"
    "  if (uv.x < 0.0 || uv.x > 1.0 || uv.y < 0.0 || uv.y > 1.0) { oColor = vec4(0.0, 0.0, 0.0, 1.0); return; }\n"
    "  uv = source(uv);\n"
    "  vec3 col = fetch(uv);\n"
    "  vec2 px = vec2(1.0) / uSrcSize;\n"
    "  vec3 glow = (fetch(uv + vec2(px.x, 0.0)) + fetch(uv - vec2(px.x, 0.0)) + fetch(uv + vec2(0.0, px.y)) + fetch(uv - vec2(0.0, px.y))) * 0.25;\n"
    "  col = mix(col, max(col, glow), 0.35);\n"
    "  float srcLines = uSrcSize.y > 400.0 ? uSrcSize.y * 0.5 : uSrcSize.y;\n"
    "  float line = fract(uv.y * srcLines);\n"
    "  float lum = dot(col, vec3(0.299, 0.587, 0.114));\n"
    "  float beam = mix(0.42, 0.75, lum);\n"
    "  float scan = exp(-pow((line - 0.5) / beam, 2.0) * 2.2);\n"
    "  col *= mix(0.45, 1.12, scan);\n"
    "  float m = mod(gl_FragCoord.x, 3.0);\n"
    "  vec3 mask = m < 1.0 ? vec3(1.08, 0.86, 0.86) : (m < 2.0 ? vec3(0.86, 1.08, 0.86) : vec3(0.86, 0.86, 1.08));\n"
    "  col *= mix(vec3(1.0), mask, uOutSize.x > 900.0 ? 1.0 : 0.5);\n"
    "  vec2 v = uv * (1.0 - uv.yx);\n"
    "  col *= pow(v.x * v.y * 18.0, 0.18);\n"
    "  col = pow(col, vec3(0.92)) * 1.08;\n"
    "  oColor = vec4(col, 1.0);\n"
    "}\n";

static GLuint compileShader(GLenum type, const char *src)
{
    GLuint shader = glCreateShader(type);
    glShaderSource(shader, 1, &src, NULL);
    glCompileShader(shader);
    GLint ok = 0;
    glGetShaderiv(shader, GL_COMPILE_STATUS, &ok);
    if (!ok) {
        char log[1024];
        glGetShaderInfoLog(shader, sizeof(log), NULL, log);
        retrovaLog("Shader CRT : erreur de compilation : %s", log);
        glDeleteShader(shader);
        return 0;
    }
    return shader;
}

static BOOL ensureCRTProgram(void)
{
    if (gCRTProgram) return YES;
    GLuint vs = compileShader(GL_VERTEX_SHADER, kCRTVertex);
    GLuint fs = compileShader(GL_FRAGMENT_SHADER, kCRTFragment);
    if (!vs || !fs) return NO;
    GLuint program = glCreateProgram();
    glAttachShader(program, vs);
    glAttachShader(program, fs);
    glBindAttribLocation(program, 0, "aPos");
    glLinkProgram(program);
    glDeleteShader(vs);
    glDeleteShader(fs);
    GLint ok = 0;
    glGetProgramiv(program, GL_LINK_STATUS, &ok);
    if (!ok) { glDeleteProgram(program); retrovaLog("Shader CRT : édition de liens impossible"); return NO; }
    gCRTProgram = program;
    gCRTTex = glGetUniformLocation(program, "uTex");
    gCRTScale = glGetUniformLocation(program, "uScale");
    gCRTSrcSize = glGetUniformLocation(program, "uSrcSize");
    gCRTOutSize = glGetUniformLocation(program, "uOutSize");
    gCRTFlip = glGetUniformLocation(program, "uFlip");
    gCRTRotation = glGetUniformLocation(program, "uRotation");
    gCRTPlain = glGetUniformLocation(program, "uPlain");
    retrovaLog("Shader CRT prêt");
    return YES;
}

/// Dessine l'image du jeu avec le shader (effet CRT, ou image tournée d'une borne à écran vertical) ; NO si impossible (on retombe sur la copie simple)
static BOOL drawCRT(GLuint drawFBO, GLint x0, GLint y0, GLint w, GLint h, BOOL flip)
{
    GLuint tex = gReadFBO == gFBO ? gColorTex : gSWTex;
    unsigned texW = gReadFBO == gFBO ? gFBOW : gSWTexW, texH = gReadFBO == gFBO ? gFBOH : gSWTexH;
    if (!tex || !texW || !texH || !ensureCRTProgram()) return NO;
    glBindFramebuffer(GL_FRAMEBUFFER, drawFBO);
    glViewport(x0, y0, w, h);
    glDisable(GL_BLEND); glDisable(GL_DEPTH_TEST); glDisable(GL_CULL_FACE); glDisable(GL_STENCIL_TEST);
    glColorMask(GL_TRUE, GL_TRUE, GL_TRUE, GL_TRUE);
    glBindVertexArray(0);
    glBindBuffer(GL_ARRAY_BUFFER, 0);
    glUseProgram(gCRTProgram);
    glActiveTexture(GL_TEXTURE0);
    glBindTexture(GL_TEXTURE_2D, tex);
    glBindSampler(0, 0);
    // Hors CRT, le lissage est celui choisi par le joueur ; la texture retrouve ensuite son réglage
    BOOL plain = gFilter != RetrovaFilterCRT;
    GLint oldMin = GL_LINEAR, oldMag = GL_LINEAR;
    if (plain) {
        GLint wanted = gFilter == RetrovaFilterSharp ? GL_NEAREST : GL_LINEAR;
        glGetTexParameteriv(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, &oldMin);
        glGetTexParameteriv(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, &oldMag);
        glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, wanted);
        glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, wanted);
    }
    glUniform1i(gCRTTex, 0);
    glUniform1f(gCRTRotation, (float)gRotation);
    glUniform1f(gCRTPlain, plain ? 1.0f : 0.0f);
    glUniform2f(gCRTScale, (float)gFrameW / texW, (float)gFrameH / texH);
    glUniform2f(gCRTSrcSize, (float)gFrameW, (float)gFrameH);
    glUniform2f(gCRTOutSize, (float)w, (float)h);
    glUniform1f(gCRTFlip, flip ? 1.0f : 0.0f);
    static const GLfloat quad[] = { -1, -1, 1, -1, -1, 1, 1, 1 };
    glEnableVertexAttribArray(0);
    glVertexAttribPointer(0, 2, GL_FLOAT, GL_FALSE, 0, quad);
    glDrawArrays(GL_TRIANGLE_STRIP, 0, 4);
    glDisableVertexAttribArray(0);
    if (plain) {
        glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, oldMin);
        glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, oldMag);
    }
    glUseProgram(0);
    return YES;
}

static void createFramebuffer(unsigned width, unsigned height)
{
    if (gFBO) {
        glDeleteFramebuffers(1, &gFBO);
        glDeleteTextures(1, &gColorTex);
        if (gDepthRB) glDeleteRenderbuffers(1, &gDepthRB);
        gFBO = gColorTex = gDepthRB = 0;
    }
    glGenTextures(1, &gColorTex);
    glBindTexture(GL_TEXTURE_2D, gColorTex);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_LINEAR);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_LINEAR);
    glTexImage2D(GL_TEXTURE_2D, 0, GL_RGBA8, (GLsizei)width, (GLsizei)height, 0, GL_RGBA, GL_UNSIGNED_BYTE, NULL);
    gFBOW = width; gFBOH = height;

    glGenFramebuffers(1, &gFBO);
    glBindFramebuffer(GL_FRAMEBUFFER, gFBO);
    glFramebufferTexture2D(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D, gColorTex, 0);

    if (gHW.depth || gHW.stencil) {
        glGenRenderbuffers(1, &gDepthRB);
        glBindRenderbuffer(GL_RENDERBUFFER, gDepthRB);
        glRenderbufferStorage(GL_RENDERBUFFER, GL_DEPTH24_STENCIL8, (GLsizei)width, (GLsizei)height);
        glFramebufferRenderbuffer(GL_FRAMEBUFFER, GL_DEPTH_ATTACHMENT, GL_RENDERBUFFER, gDepthRB);
        glFramebufferRenderbuffer(GL_FRAMEBUFFER, GL_STENCIL_ATTACHMENT, GL_RENDERBUFFER, gDepthRB);
    }
    GLenum status = glCheckFramebufferStatus(GL_FRAMEBUFFER);
    if (status != GL_FRAMEBUFFER_COMPLETE)
        retrovaLog("Framebuffer incomplet: 0x%x", status);
    glClearColor(0, 0, 0, 1);
    glClear(GL_COLOR_BUFFER_BIT);
    retrovaLog("Framebuffer %ux%u créé", width, height);
}

// ---------------------------------------------------------------------------
#pragma mark - Chargement dynamique des cœurs (un framework par console)

typedef struct {
    void (*set_environment)(retro_environment_t);
    void (*set_video_refresh)(retro_video_refresh_t);
    void (*set_audio_sample)(retro_audio_sample_t);
    void (*set_audio_sample_batch)(retro_audio_sample_batch_t);
    void (*set_input_poll)(retro_input_poll_t);
    void (*set_input_state)(retro_input_state_t);
    void (*init)(void);
    void (*deinit)(void);
    bool (*load_game)(const struct retro_game_info *);
    void (*unload_game)(void);
    void (*get_system_av_info)(struct retro_system_av_info *);
    void (*set_controller_port_device)(unsigned, unsigned);
    void (*run)(void);
    void (*reset)(void);
    void (*get_system_info)(struct retro_system_info *);
    void *(*get_memory_data)(unsigned);
    size_t (*get_memory_size)(unsigned);
    size_t (*serialize_size)(void);
    bool (*serialize)(void *, size_t);
    bool (*unserialize)(const void *, size_t);
} RetroCore;

static RetroCore gCore;
static char gCoreName[64];

/// Ressources livrées avec un cœur (PPSSPP : polices et atlas de l'interface), recopiées là où il les cherche
/// (dossier système/PPSSPP) à la première partie ou quand la version de l'app change.
static void prepareCoreAssets(NSString *name)
{
    if (![name isEqualToString:@"PPSSPP"] || !gSystemDir) return;
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *source = [[NSBundle mainBundle].privateFrameworksPath stringByAppendingPathComponent:@"PPSSPP.framework/assets"];
    NSString *target = [gSystemDir stringByAppendingPathComponent:@"PPSSPP"];
    NSString *stamp = [target stringByAppendingPathComponent:@".retrova-version"];
    NSString *version = [NSBundle mainBundle].infoDictionary[@"CFBundleVersion"] ?: @"0";
    NSString *current = [NSString stringWithContentsOfFile:stamp encoding:NSUTF8StringEncoding error:nil];
    if (![fm fileExistsAtPath:source] || [current isEqualToString:version]) return;
    [fm createDirectoryAtPath:target withIntermediateDirectories:YES attributes:nil error:nil];
    NSUInteger copied = 0;
    for (NSString *item in [fm subpathsOfDirectoryAtPath:source error:nil] ?: @[]) {
        NSString *from = [source stringByAppendingPathComponent:item], *to = [target stringByAppendingPathComponent:item];
        BOOL dir = NO;
        [fm fileExistsAtPath:from isDirectory:&dir];
        if (dir) { [fm createDirectoryAtPath:to withIntermediateDirectories:YES attributes:nil error:nil]; continue; }
        [fm removeItemAtPath:to error:nil];
        if ([fm copyItemAtPath:from toPath:to error:nil]) copied++;
    }
    [version writeToFile:stamp atomically:YES encoding:NSUTF8StringEncoding error:nil];
    retrovaLog("Ressources PPSSPP copiées : %lu fichiers", (unsigned long)copied);
}

static BOOL loadCore(NSString *name, NSString **error)
{
    static NSMutableDictionary<NSString *, NSValue *> *handles;
    if (!handles) handles = [NSMutableDictionary dictionary];
    void *handle = handles[name].pointerValue;
    if (!handle) {
        NSString *path = [[NSBundle mainBundle].privateFrameworksPath
                          stringByAppendingPathComponent:[NSString stringWithFormat:@"%@.framework/%@", name, name]];
        handle = dlopen(path.fileSystemRepresentation, RTLD_NOW | RTLD_LOCAL);
        if (!handle) {
            if (error) *error = [NSString stringWithFormat:@"Moteur %@ introuvable : %s", name, dlerror()];
            return NO;
        }
        // Jamais déchargé : les cœurs gardent un état global entre deux parties
        handles[name] = [NSValue valueWithPointer:handle];
    }
#define LOAD(field) do { *(void **)&gCore.field = dlsym(handle, "retro_" #field); \
    if (!gCore.field) { if (error) *error = [NSString stringWithFormat:@"Fonction retro_%s absente du moteur %@", #field, name]; return NO; } } while (0)
    LOAD(set_environment); LOAD(set_video_refresh); LOAD(set_audio_sample); LOAD(set_audio_sample_batch);
    LOAD(set_input_poll); LOAD(set_input_state); LOAD(init); LOAD(deinit); LOAD(load_game); LOAD(unload_game);
    LOAD(get_system_av_info); LOAD(set_controller_port_device); LOAD(run); LOAD(reset); LOAD(get_system_info); LOAD(get_memory_data); LOAD(get_memory_size);
    LOAD(serialize_size); LOAD(serialize); LOAD(unserialize);
#undef LOAD
    strlcpy(gCoreName, name.UTF8String, sizeof(gCoreName));
    prepareCoreAssets(name);
    return YES;
}

static BOOL coreIs(const char *name) { return strcmp(gCoreName, name) == 0; }

// ---------------------------------------------------------------------------
#pragma mark - Environnement libretro

// Options du cœur : valeurs par défaut déclarées par le cœur (SET_VARIABLES),
// puis nos réglages imposés pour l'iPhone.
#define MAX_OPTIONS 512
static char *gOptionKeys[MAX_OPTIONS];
static char *gOptionValues[MAX_OPTIONS];
static int gOptionCount;

/// Valeurs choisies par Rétrova pendant `applyRecommendedOptions` (affichées comme « conseillées »)
static NSMutableDictionary<NSString *, NSString *> *gRecommended;
/// Catalogue des options déclarées par le cœur : clé, libellé, valeurs possibles (dans l'ordre)
static NSMutableArray<NSDictionary *> *gOptionCatalog;

static void setOption(const char *key, const char *value)
{
    if (gRecommended && key && value) gRecommended[@(key)] = @(value);
    for (int i = 0; i < gOptionCount; i++)
        if (!strcmp(gOptionKeys[i], key)) {
            free(gOptionValues[i]);
            gOptionValues[i] = strdup(value);
            return;
        }
    if (gOptionCount >= MAX_OPTIONS) return;
    gOptionKeys[gOptionCount] = strdup(key);
    gOptionValues[gOptionCount] = strdup(value);
    gOptionCount++;
}

/// Nouveau jeu : on repart des défauts du cœur (un choix retiré par le joueur ne doit pas survivre)
static void resetOptions(void)
{
    for (int i = 0; i < gOptionCount; i++) { free(gOptionKeys[i]); free(gOptionValues[i]); }
    gOptionCount = 0;
    [gOptionCatalog removeAllObjects];
}

static const char *getOption(const char *key)
{
    for (int i = 0; i < gOptionCount; i++)
        if (!strcmp(gOptionKeys[i], key)) return gOptionValues[i];
    return NULL;
}

static void registerVariables(const struct retro_variable *vars)
{
    int count = 0;
    for (; vars && vars->key; vars++) {
        if (!vars->value) continue;
        // Format : "Description; défaut|autre|autre"
        const char *start = strstr(vars->value, "; ");
        if (!start) continue;
        start += 2;
        const char *end = strchr(start, '|');
        size_t len = end ? (size_t)(end - start) : strlen(start);
        char value[256];
        if (len >= sizeof(value)) len = sizeof(value) - 1;
        memcpy(value, start, len);
        value[len] = 0;
        if (!getOption(vars->key)) {
            // Valeur par défaut du cœur : ne compte pas comme un choix de Rétrova
            NSMutableDictionary *recommended = gRecommended;
            gRecommended = nil;
            setOption(vars->key, value);
            gRecommended = recommended;
        }
        // Catalogue pour Réglages › console › Options du moteur
        NSString *label = [[NSString alloc] initWithBytes:vars->value length:(size_t)(start - 2 - vars->value) encoding:NSUTF8StringEncoding] ?: @(vars->key);
        NSArray *choices = [@(start) componentsSeparatedByString:@"|"];
        if (!gOptionCatalog) gOptionCatalog = [NSMutableArray array];
        [gOptionCatalog addObject:@{@"key": @(vars->key), @"label": label, @"values": choices}];
        count++;
    }
    retrovaLog("Options du cœur : %d déclarées", count);
}

/// Jeu en cours (les réglages du cœur en dépendent : Naomi ou Dreamcast pour Flycast)
static NSString *gGamePath;

/// Dossier des catalogues d'options des moteurs (lus par Réglages › console › Options du moteur)
static NSString *RetrovaCoreOptionsCatalogPath(NSString *coreName)
{
    NSString *support = NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES).firstObject;
    NSString *dir = [support stringByAppendingPathComponent:@"OptionsMoteurs"];
    [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    return [dir stringByAppendingPathComponent:[coreName stringByAppendingPathExtension:@"json"]];
}

static void applyRecommendedOptions(void);

/// Réglages du cœur, en trois couches : défauts du cœur, puis valeurs conseillées par Rétrova,
/// puis choix du joueur (Réglages › console › Options du moteur), qui ont toujours le dernier mot.
/// Rien n'est imposé en cachette : tout ce que Rétrova règle est listé et modifiable.
static void applyRetrovaOverrides(void)
{
    gRecommended = [NSMutableDictionary dictionary];
    applyRecommendedOptions();
    NSDictionary *recommended = gRecommended;
    gRecommended = nil;

    NSString *core = @(gCoreName);
    NSDictionary *user = [[NSUserDefaults standardUserDefaults] dictionaryForKey:[@"retrova.coreopt." stringByAppendingString:core]];
    for (NSString *key in user) {
        id value = user[key];
        if ([value isKindOfClass:[NSString class]]) setOption(key.UTF8String, [value UTF8String]);
    }
    if (user.count) retrovaLog("Options du moteur choisies par le joueur : %lu", (unsigned long)user.count);

    // Catalogue écrit pour l'écran des réglages : valeur active, valeur conseillée, valeur du joueur
    NSMutableArray *catalog = [NSMutableArray array];
    for (NSDictionary *option in gOptionCatalog) {
        NSMutableDictionary *entry = [option mutableCopy];
        const char *current = getOption([option[@"key"] UTF8String]);
        if (current) entry[@"current"] = @(current);
        NSString *rec = recommended[option[@"key"]];
        if (rec) entry[@"recommended"] = rec;
        [catalog addObject:entry];
    }
    NSData *json = [NSJSONSerialization dataWithJSONObject:catalog options:0 error:nil];
    [json writeToFile:RetrovaCoreOptionsCatalogPath(core) atomically:YES];
}

/// Valeurs conseillées par Rétrova pour chaque moteur (affichées comme telles dans les réglages)
static void applyRecommendedOptions(void)
{
    NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
    // Rendu à l'écran choisi pour cette console (Réglages › console › Image)
    NSString *filter = [d stringForKey:[NSString stringWithFormat:@"retrova.filter.%s", gCoreName]];
    BOOL is3D = coreIs("Flycast") || coreIs("Play") || coreIs("PCSXReARMed") || coreIs("BeetlePSXHW")
             || coreIs("Mupen64Plus") || coreIs("PPSSPP");
    if (!filter) filter = is3D ? @"smooth" : @"sharp";
    gFilter = [filter isEqualToString:@"crt"] ? RetrovaFilterCRT : ([filter isEqualToString:@"sharp"] ? RetrovaFilterSharp : RetrovaFilterSmooth);
    retrovaLog("Image : %s", filter.UTF8String);
    if (coreIs("BeetlePSXHW")) {
        // PS1 fidèle : rendu OpenGL ES, définition choisie, 3D sans tremblements (PGXP), logo du BIOS
        NSString *res = [d stringForKey:@"retrova.ps1.beetleResolution"] ?: @"2x";
        setOption("beetle_psx_hw_renderer", "hardware_gl");
        setOption("beetle_psx_hw_internal_resolution", res.UTF8String);
        setOption("beetle_psx_hw_pgxp_mode", [d objectForKey:@"retrova.ps1.pgxp"] == nil || [d boolForKey:@"retrova.ps1.pgxp"] ? "memory only" : "disabled");
        BOOL logo = [d objectForKey:@"retrova.ps1.bootLogo"] ? [d boolForKey:@"retrova.ps1.bootLogo"] : YES;
        setOption("beetle_psx_hw_skip_bios", logo ? "disabled" : "enabled");
        setOption("beetle_psx_hw_cd_access_method", "async");
        setOption("beetle_psx_hw_analog_toggle", "enabled");   // sinon la DualShock est bloquée en analogique
        retrovaLog("Réglages PS1 (Beetle) : définition %s, logo %s", res.UTF8String, logo ? "oui" : "non");
        return;
    }
    if (coreIs("Play")) {
        // PS2 : définition du rendu (×1 conseillé sur iPhone, ×2 pour les plus puissants)
        NSString *mult = [d stringForKey:@"retrova.ps2.resolution"] ?: @"1x";
        setOption("play_res_multi", mult.UTF8String);
        retrovaLog("Réglages PS2 : définition %s", mult.UTF8String);
        return;
    }
    if (coreIs("PCSXReARMed")) {
        // PS1 : BIOS réel choisi explicitement (le mode « auto » retombait sur le BIOS HLE),
        // logo PlayStation au démarrage si demandé
        NSArray *biosFiles = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:gSystemDir error:nil] ?: @[];
        NSString *chosen = nil;
        for (NSString *preferred in @[@"scph5502.bin", @"scph5501.bin", @"scph5500.bin", @"scph7502.bin", @"scph1001.bin", @"psxonpsp660.bin"])
            if ([biosFiles containsObject:preferred]) { chosen = preferred; break; }
        if (!chosen)
            for (NSString *f in biosFiles) {
                NSDictionary *attrs = [[NSFileManager defaultManager] attributesOfItemAtPath:[gSystemDir stringByAppendingPathComponent:f] error:nil];
                if ([attrs fileSize] == 524288 && ![f hasPrefix:@"dc_"]) { chosen = f; break; }
            }
        setOption("pcsx_rearmed_bios", chosen ? chosen.UTF8String : "HLE");
        retrovaLog("BIOS PS1 choisi : %s", chosen ? chosen.UTF8String : "aucun (HLE)");
        BOOL logo = [d objectForKey:@"retrova.ps1.bootLogo"] ? [d boolForKey:@"retrova.ps1.bootLogo"] : YES;
        setOption("pcsx_rearmed_show_bios_bootlogo", logo ? "enabled_no_pcsx" : "disabled");
        setOption("pcsx_rearmed_region", "auto");
        // Résolution ×2 du rendu 3D (GPU NEON) : modèles 3D bien plus nets
        BOOL hd = [d objectForKey:@"retrova.ps1.hd"] ? [d boolForKey:@"retrova.ps1.hd"] : YES;
        setOption("pcsx_rearmed_neon_enhancement_enable", hd ? "enabled" : "disabled");
        NSArray *files = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:gSystemDir error:nil] ?: @[];
        retrovaLog("Réglages PS1 : logo BIOS %s, résolution %s, dossier BIOS %s : %s", logo ? "oui" : "non",
                   hd ? "×2" : "native", gSystemDir.UTF8String, [files componentsJoinedByString:@", "].UTF8String);
        return;
    }
    if (coreIs("PPSSPP")) {
        // PSP sans JIT : interpréteur IR ; définition ×2 (960 × 544)
        setOption("ppsspp_cpu_core", "IR JIT");          // libellé « IR Interpreter » dans PPSSPP
        setOption("ppsspp_internal_resolution", "960x544");
        setOption("ppsspp_language", "Automatic");
        retrovaLog("Réglages PSP : interpréteur IR, 960×544");
        return;
    }
    if (coreIs("melonDS")) {
        // DS : l'écran du bas se touche au doigt (pointeur), pas à la souris
        setOption("melonds_touch_mode", "Touch");
        retrovaLog("Réglages DS : écran tactile au doigt");
        return;
    }
    // Pistolet : viseur du moteur toujours visible
    if (coreIs("FBNeo")) setOption("fbneo-lightgun-crosshair-emulation", "always show");
    if (coreIs("Flycast")) setOption("reicast_lightgun1_crosshair", atomic_load(&gGunActive) ? "Red" : "disabled");
    if (!coreIs("Flycast")) {
        retrovaLog("Réglages par défaut du cœur");
        return;
    }
    // --- Dreamcast / Naomi (Flycast) ---
    // Vitesse fidèle : Rétrova cadence le cœur sur l'horloge (pas sur le son). En rendu « en parallèle »,
    // Flycast peut émuler plusieurs images d'affilée par appel : le jeu va trop vite. En mode fidèle,
    // chaque appel émule exactement une image de la console (« Vblank Pacing »).
    BOOL accurate = ![[d stringForKey:@"retrova.dc.pacing"] isEqualToString:@"threaded"];
    setOption("reicast_threaded_rendering", accurate ? "disabled" : "enabled");
    setOption("reicast_vblank_pacing", accurate ? "enabled" : "disabled");
    retrovaLog("Cadence Flycast : %s", accurate ? "fidèle (une image par appel)" : "rendu en parallèle");
    NSString *resolution = [d stringForKey:@"retrova.dc.resolution"] ?: @"1280x960";
    setOption("reicast_internal_resolution", resolution.UTF8String);
    setOption("reicast_widescreen_hack", [d boolForKey:@"retrova.dc.widescreen"] ? "enabled" : "disabled");
    setOption("reicast_language", ([d stringForKey:@"retrova.dc.language"] ?: @"French").UTF8String);
    setOption("reicast_texture_filtering", ([d stringForKey:@"retrova.dc.textureFiltering"] ?: @"0").UTF8String);
    BOOL hasBIOS = [[NSFileManager defaultManager] fileExistsAtPath:[gSystemDir stringByAppendingPathComponent:@"dc/dc_boot.bin"]];
    BOOL useBIOS = [d objectForKey:@"retrova.dc.useBIOS"] ? [d boolForKey:@"retrova.dc.useBIOS"] : YES;
    // BIOS réel = animation et logo Dreamcast au démarrage ; sinon BIOS de remplacement (HLE), démarrage direct
    setOption("reicast_hle_bios", (hasBIOS && useBIOS) ? "disabled" : "enabled");
    retrovaLog("Réglages : résolution %s, écran large %d, BIOS %s", resolution.UTF8String,
               [d boolForKey:@"retrova.dc.widescreen"], (hasBIOS && useBIOS) ? "réel" : "intégré (HLE)");
    // Naomi / Atomiswave (romset .zip, .7z ou .lst) : la région du BIOS doit être acceptée par le jeu,
    // sinon « ERROR 01 THIS GAME IS NOT ACCEPTABLE BY MAIN BOARD ». Le Japon accepte presque tous les
    // jeux (tous sont sortis au Japon) ; le défaut de Flycast (USA) en refuse beaucoup.
    NSString *ext = gGamePath.pathExtension.lowercaseString;
    if ([@[@"zip", @"7z", @"lst", @"dat"] containsObject:ext]) {
        NSString *region = [d stringForKey:@"retrova.naomi.region"] ?: @"Japan";
        setOption("reicast_region", region.UTF8String);
        retrovaLog("Borne Naomi / Atomiswave : région du BIOS %s", region.UTF8String);
    }
    // Carte mémoire (VMU) dans la manette A, emplacement 1
    setOption("reicast_device_port1_slot1", "VMU");
    // Une sauvegarde VMU par jeu, pour ne jamais manquer de blocs libres
    setOption("reicast_per_content_vmus", "VMU A1");
}

static bool environment(unsigned cmd, void *data)
{
    switch (cmd) {
        case RETRO_ENVIRONMENT_GET_LOG_INTERFACE:
            ((struct retro_log_callback *)data)->log = coreLog;
            return true;
        case RETRO_ENVIRONMENT_GET_CAN_DUPE:
            *(bool *)data = true;
            return true;
        case RETRO_ENVIRONMENT_SET_PIXEL_FORMAT: {
            enum retro_pixel_format fmt = *(const enum retro_pixel_format *)data;
            if (fmt != RETRO_PIXEL_FORMAT_RGB565 && fmt != RETRO_PIXEL_FORMAT_XRGB8888) return false;
            gPixelFormat = fmt;
            return true;
        }
        case RETRO_ENVIRONMENT_GET_SYSTEM_DIRECTORY:
            *(const char **)data = gSystemDir.fileSystemRepresentation;
            return true;
        case RETRO_ENVIRONMENT_GET_SAVE_DIRECTORY:
        case RETRO_ENVIRONMENT_GET_CORE_ASSETS_DIRECTORY:
            *(const char **)data = gSaveDir.fileSystemRepresentation;
            return true;
        case RETRO_ENVIRONMENT_GET_PREFERRED_HW_RENDER:
            *(unsigned *)data = RETRO_HW_CONTEXT_OPENGLES3;
            return true;
        case RETRO_ENVIRONMENT_SET_HW_RENDER: {
            struct retro_hw_render_callback *cb = data;
            retrovaLog("SET_HW_RENDER type=%d version=%u.%u", cb->context_type, cb->version_major, cb->version_minor);
            if (cb->context_type != RETRO_HW_CONTEXT_OPENGLES3
                && cb->context_type != RETRO_HW_CONTEXT_OPENGLES2
                && cb->context_type != RETRO_HW_CONTEXT_OPENGLES_VERSION)
                return false;
            cb->get_current_framebuffer = getCurrentFramebuffer;
            cb->get_proc_address = getProcAddress;
            gHW = *cb;
            gHWRequested = YES;
            return true;
        }
        case RETRO_ENVIRONMENT_GET_JIT_CAPABLE:
            *(bool *)data = RetrovaIsJITEnabled();
            return true;
        case RETRO_ENVIRONMENT_SET_ROTATION:
            // Borne à écran vertical (Under Defeat, 1942…) : le moteur donne l'image couchée, c'est à nous de la redresser
            gRotation = *(const unsigned *)data & 3;
            retrovaLog("Image tournée de %u° (écran de la borne)", gRotation * 90);
            return true;
        case RETRO_ENVIRONMENT_SET_INPUT_DESCRIPTORS: {
            const struct retro_input_descriptor *list = data;
            if (coreIs("FBNeo") && !settleArcadeGun(list)) return true;
            NSMutableArray *inputs = [NSMutableArray array];
            NSMutableString *names = [NSMutableString string];
            for (; list && list->description; list++) {
                if (list->port != 0 || (list->device != RETRO_DEVICE_JOYPAD && list->device != RETRO_DEVICE_ANALOG && list->device != RETRO_DEVICE_LIGHTGUN)) continue;
                NSString *name = @(list->description) ?: @"";   // nil si le texte n'est pas en UTF-8
                [inputs addObject:@{ @"device": @(list->device), @"index": @(list->index), @"id": @(list->id), @"name": name }];
                [names appendFormat:@"%@%u.%u.%u=%@", names.length ? @" | " : @"", list->device, list->index, list->id, name];
            }
            if (inputs.count) retrovaLog("Commandes du jeu : %s", names.UTF8String);
            publishCoreInputs(inputs);
            return true;
        }
        case RETRO_ENVIRONMENT_GET_INPUT_BITMASKS:
            return true;
        case RETRO_ENVIRONMENT_GET_AUDIO_VIDEO_ENABLE:
            if (data) *(int *)data = 3;
            return true;
        case RETRO_ENVIRONMENT_GET_LANGUAGE:
            *(unsigned *)data = RETRO_LANGUAGE_FRENCH;
            return true;
        case RETRO_ENVIRONMENT_SET_SYSTEM_AV_INFO: {
            const struct retro_system_av_info *av = data;
            if (av->timing.fps > 1) gCoreFPS = av->timing.fps;
            if (av->geometry.aspect_ratio > 0) gAspect = av->geometry.aspect_ratio;
            retrovaLog("Nouvelle cadence du cœur : %.2f i/s", gCoreFPS);
            return true;
        }
        case RETRO_ENVIRONMENT_SET_GEOMETRY: {
            const struct retro_game_geometry *geo = data;
            gGeometry = *geo;
            if (geo->aspect_ratio > 0) gAspect = geo->aspect_ratio;
            return true;
        }
        case RETRO_ENVIRONMENT_SET_MESSAGE: {
            const struct retro_message *msg = data;
            if (msg && msg->msg) retrovaLog("Message du cœur: %s", msg->msg);
            return true;
        }
        case RETRO_ENVIRONMENT_SET_MESSAGE_EXT: {
            const struct retro_message_ext *msg = data;
            if (msg && msg->msg) retrovaLog("Message du cœur: %s", msg->msg);
            return true;
        }
        case RETRO_ENVIRONMENT_SET_VARIABLES:
            registerVariables(data);
            applyRetrovaOverrides();
            return true;
        case RETRO_ENVIRONMENT_GET_VARIABLE: {
            struct retro_variable *var = data;
            if (!var || !var->key) return false;
            var->value = getOption(var->key);
            return var->value != NULL;
        }
        case RETRO_ENVIRONMENT_GET_VARIABLE_UPDATE:
            *(bool *)data = false;
            return true;
        default:
            return false;
    }
}

// ---------------------------------------------------------------------------
#pragma mark - Contrôleur d'émulation

@interface RetrovaEmulatorViewController ()
@property (nonatomic, copy) NSString *gamePath;
@property (nonatomic, copy) NSString *coreName;
@property (nonatomic, readwrite, copy) NSString *statsText;
@property (nonatomic) CFTimeInterval lastFrameTime;
@property (nonatomic) double frameAccumulator;
@property (nonatomic) int statFrames;
@property (nonatomic) double statRunTime;
@property (nonatomic) CFTimeInterval statStart;
@property (nonatomic) BOOL requiresJIT;
@property (nonatomic, strong) EAGLContext *glContext;
@property (nonatomic, strong) AVAudioEngine *audioEngine;
@property (nonatomic, readwrite) BOOL running;
@property (nonatomic) BOOL gameLoaded;
@property (nonatomic) BOOL didStart;
@property (nonatomic, strong) NSData *romData;
@property (nonatomic, strong) NSData *lastSavedRAM;
@property (nonatomic) CFTimeInterval lastSRAMCheck;
@end

@implementation RetrovaEmulatorViewController

- (instancetype)initWithGamePath:(NSString *)gamePath coreName:(NSString *)coreName requiresJIT:(BOOL)requiresJIT systemDirectory:(NSString *)systemDirectory saveDirectory:(NSString *)saveDirectory
{
    if ((self = [super initWithNibName:nil bundle:nil])) {
        _gamePath = [gamePath copy];
        _coreName = [coreName copy];
        _requiresJIT = requiresJIT;
        _speed = 1;
        gSystemDir = [systemDirectory copy];
        gSaveDir = [saveDirectory copy];
    }
    return self;
}

- (void)viewDidLoad
{
    [super viewDidLoad];
    self.view.backgroundColor = UIColor.blackColor;
    self.preferredFramesPerSecond = 60;
    self.pauseOnWillResignActive = YES;
    self.resumeOnDidBecomeActive = YES;

    self.glContext = [[EAGLContext alloc] initWithAPI:kEAGLRenderingAPIOpenGLES3];
    GLKView *view = (GLKView *)self.view;
    view.context = self.glContext;
    view.drawableColorFormat = GLKViewDrawableColorFormatRGBA8888;
    view.drawableDepthFormat = GLKViewDrawableDepthFormatNone;
    view.multipleTouchEnabled = YES;
    self.paused = YES;
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(writeSaveRAM)
                                                 name:UIApplicationWillResignActiveNotification object:nil];
}

- (void)viewDidAppear:(BOOL)animated
{
    [super viewDidAppear:animated];
    if (!self.didStart) {
        self.didStart = YES;
        [self startCore];
    }
}

- (void)fail:(NSString *)message
{
    retrovaLog("ERREUR: %s", message.UTF8String);
    if (self.onError) self.onError(message);
}

- (void)startCore
{
    openLog();
    NSString *build = [NSBundle mainBundle].infoDictionary[@"CFBundleVersion"] ?: @"?";
    retrovaLog("Démarrage — Rétrova build %s, iOS %ld, JIT %s", build.UTF8String, (long)RetrovaIOSMajorVersion(), RetrovaIsJITEnabled() ? "actif" : "inactif");
    retrovaLog("Jeu: %s", self.gamePath.UTF8String);
    gGamePath = self.gamePath;
    retrovaLog("Processus hôte : %s", _dyld_get_image_name(0));

    retrovaLog("Moteur : %s", self.coreName.UTF8String);
    NSString *loadError = nil;
    if (!loadCore(self.coreName, &loadError)) {
        [self fail:loadError];
        return;
    }

    if (self.requiresJIT && !RetrovaIsJITEnabled()) {
        [self fail:@"Le JIT n'est pas actif. Relance le jeu : Rétrova l'active toute seule (Réglages › JIT : fichier d'appairage importé, LocalDevVPN connecté, Wi-Fi)."];
        return;
    }

    RetrovaJITProbe probe = self.requiresJIT ? probeTXMJIT() : RetrovaJITProbeNotNeeded;
    retrovaLog("Sonde JIT iOS 26+: %ld (0=inutile 1=ok 2=pas de script 3=legacy.js)", (long)probe);
    if (probe == RetrovaJITProbeNoScript || probe == RetrovaJITProbeLegacyScript) {
        [self fail:@"StikDebug n'utilise pas le script universal.js pour Rétrova.\n\nDans StikDebug : appui long sur Rétrova › Assign Script › universal.js. Puis ferme Rétrova et relance-la depuis StikDebug."];
        return;
    }

    [EAGLContext setCurrentContext:self.glContext];
    gHWRequested = NO;
    gRotation = 0;
    resetGun();
    publishCoreInputs(nil);
    memset(&gHW, 0, sizeof(gHW));
    gFrameW = gFrameH = 0;
    gReadFBO = 0;
    gPixelFormat = RETRO_PIXEL_FORMAT_RGB565;
    gSWTex = gSWFBO = 0; gSWTexW = gSWTexH = 0;
    gCRTProgram = 0;
    RetrovaResetInput();
    ringReset();

    saveSignalActions();
    installCrashLogger();
    resetOptions();
    gCore.set_environment(environment);
    gCore.set_video_refresh(videoRefresh);
    gCore.set_audio_sample(audioSample);
    gCore.set_audio_sample_batch(audioBatch);
    gCore.set_input_poll(inputPoll);
    gCore.set_input_state(inputState);
    gCore.init();

    struct retro_system_info sysinfo;
    memset(&sysinfo, 0, sizeof(sysinfo));
    gCore.get_system_info(&sysinfo);
    retrovaLog("Cœur %s %s (chemin complet : %s)", sysinfo.library_name ?: "?", sysinfo.library_version ?: "",
               sysinfo.need_fullpath ? "oui" : "non");
    // Cartouches (SNES, Mega Drive, GBA…) : le cœur attend le contenu du fichier en mémoire
    NSData *romData = nil;
    if (!sysinfo.need_fullpath) {
        romData = [NSData dataWithContentsOfFile:self.gamePath options:NSDataReadingMappedIfSafe error:nil];
        if (!romData) { [self fail:@"Impossible de lire le fichier du jeu."]; gCore.deinit(); return; }
    }
    struct retro_game_info info = { self.gamePath.fileSystemRepresentation, romData.bytes, romData.length, NULL };
    BOOL loaded = gCore.load_game(&info);
    self.romData = romData;
    if (!loaded) {
        gCore.deinit();
        [self fail:@"Le jeu n'a pas pu être chargé. Vérifie le fichier et le BIOS, puis consulte le journal."];
        return;
    }
    self.gameLoaded = YES;
    startRunWatchdog();
    [self loadSaveRAM];
    retrovaLog("Rendu : %s", gHWRequested ? "matériel (OpenGL ES)" : "logiciel (image transmise par le cœur)");

    struct retro_system_av_info av;
    memset(&av, 0, sizeof(av));
    gCore.get_system_av_info(&av);
    gGeometry = av.geometry;
    if (av.geometry.aspect_ratio > 0) gAspect = av.geometry.aspect_ratio;
    gCoreFPS = av.timing.fps > 1 ? av.timing.fps : 60.0;
    self.lastFrameTime = 0;
    self.frameAccumulator = 0;
    self.statsText = @"";
    unsigned maxW = av.geometry.max_width ? av.geometry.max_width : 1920;
    unsigned maxH = av.geometry.max_height ? av.geometry.max_height : 1440;
    retrovaLog("AV: %ux%u (max %ux%u) %.2f fps, %.0f Hz", av.geometry.base_width, av.geometry.base_height,
               maxW, maxH, av.timing.fps, av.timing.sample_rate);
    if (gHWRequested) {
        createFramebuffer(maxW, maxH);
        if (gHW.context_reset) gHW.context_reset();
    }

    // PS1 : manette DualShock (même numéro dans les deux cœurs), avec ses deux sticks. Elle démarre en numérique,
    // comme la vraie : les jeux qui connaissent les sticks les activent, les plus anciens voient la manette d'origine.
    BOOL dualShock = coreIs("BeetlePSXHW") || coreIs("PCSXReARMed");
    unsigned pad = dualShock ? RETRO_DEVICE_SUBCLASS(RETRO_DEVICE_ANALOG, 1) : RETRO_DEVICE_JOYPAD;
    // Pistolet : à la place de la manette (Naomi, Dreamcast), ou à côté d'elle (Zapper de la NES, second port)
    BOOL gun = atomic_load(&gGunActive), zapper = gun && coreIs("FCEUmm");
    if (gun && !zapper) pad = RETRO_DEVICE_LIGHTGUN;
    unsigned second = zapper ? RETRO_DEVICE_SUBCLASS(RETRO_DEVICE_MOUSE, 0) : RETRO_DEVICE_NONE;
    // Le cœur n'applique manettes et cartes mémoire qu'une fois LES 4 ports déclarés.
    for (unsigned port = 0; port < 4; port++)
        gCore.set_controller_port_device(port, port == 0 ? pad : (port == 1 ? second : RETRO_DEVICE_NONE));
    retrovaLog("Ports manette déclarés (port 1 = %s)", gun ? (zapper ? "manette, Zapper sur le port 2" : "pistolet") : "manette");
    // Les fautes mémoire volontaires ne concernent que les cœurs à JIT (Flycast)
    if (self.requiresJIT && coreIs("Flycast")) installMachFaultBridge();
    [self startAudioWithRate:av.timing.sample_rate > 0 ? av.timing.sample_rate : 44100];

    self.running = YES;
    self.paused = NO;
    if (self.onStarted) self.onStarted();
}

- (void)startAudioWithRate:(double)rate
{
    [[AVAudioSession sharedInstance] setCategory:AVAudioSessionCategoryPlayback
                                            mode:AVAudioSessionModeDefault
                                         options:AVAudioSessionCategoryOptionMixWithOthers
                                           error:nil];
    [[AVAudioSession sharedInstance] setPreferredIOBufferDuration:0.010 error:nil];
    [[AVAudioSession sharedInstance] setActive:YES error:nil];

    AVAudioFormat *format = [[AVAudioFormat alloc] initStandardFormatWithSampleRate:rate channels:2];
    AVAudioSourceNode *source = [[AVAudioSourceNode alloc] initWithFormat:format renderBlock:
        ^OSStatus(BOOL *isSilence, const AudioTimeStamp *timestamp, AVAudioFrameCount frameCount, AudioBufferList *outputData) {
            float *left = outputData->mBuffers[0].mData;
            float *right = outputData->mNumberBuffers > 1 ? outputData->mBuffers[1].mData : NULL;
            os_unfair_lock_lock(&gRingLock);
            for (AVAudioFrameCount i = 0; i < frameCount; i++) {
                float l = 0, r = 0;
                if (gReadPos != gWritePos) {
                    l = gRing[gReadPos * 2] / 32768.f;
                    r = gRing[gReadPos * 2 + 1] / 32768.f;
                    gReadPos = (gReadPos + 1) % RING_FRAMES;
                }
                left[i] = l;
                if (right) right[i] = r;
            }
            os_unfair_lock_unlock(&gRingLock);
            return noErr;
        }];
    AVAudioEngine *engine = [[AVAudioEngine alloc] init];
    [engine attachNode:source];
    [engine connect:source to:engine.mainMixerNode format:format];
    NSError *error = nil;
    if (![engine startAndReturnError:&error])
        retrovaLog("Audio: échec du démarrage: %s", error.localizedDescription.UTF8String);
    self.audioEngine = engine;
}

- (void)glkView:(GLKView *)view drawInRect:(CGRect)rect
{
    if (!self.running) {
        glClearColor(0, 0, 0, 1);
        glClear(GL_COLOR_BUFFER_BIT);
        return;
    }
    static int frameCount;
    static CFTimeInterval lastBeat, runTime;
    CFTimeInterval t0 = CACurrentMediaTime();
    if (lastBeat == 0) lastBeat = t0;
    if (t0 - lastBeat >= 5.0) {
        retrovaLog("Pouls : %d images, %s, %lu fautes traitées", frameCount, self.statsText.UTF8String ?: "", gBridgedFaults);
        lastBeat = t0;
    }
    if (t0 - self.lastSRAMCheck >= 5.0) {
        self.lastSRAMCheck = t0;
        [self writeSaveRAM];
    }
    // Cadence calée sur l'horloge et sur la fréquence du jeu (59,94 Hz NTSC, 50 Hz PAL),
    // et non sur celle de l'écran : le jeu tourne à sa vraie vitesse quel que soit l'iPhone.
    gSpeed = (int)MAX(1, MIN(self.speed, 4));
    double frameTime = 1.0 / gCoreFPS;
    double dt = self.lastFrameTime > 0 ? t0 - self.lastFrameTime : frameTime;
    self.lastFrameTime = t0;
    if (dt > 0.25) dt = frameTime; // retour de pause : pas de rattrapage
    self.frameAccumulator += dt * gSpeed;
    int ran = 0;
    while (self.frameAccumulator >= frameTime && ran < 4 * gSpeed) {
        if (frameCount < 3) retrovaLog("retro_run #%d…", frameCount + 1);
        CFTimeInterval r0 = CACurrentMediaTime();
        atomic_store(&gRunStartedAt, r0);
        gCore.run();
        // Arcade : essai du pistolet, hors de l'exécution du jeu
        while (gPendingPad) {
            unsigned pad = gPendingPad;
            gPendingPad = 0;
            gCore.set_controller_port_device(0, pad);
        }
        atomic_store(&gRunStartedAt, 0.0);
        self.statRunTime += CACurrentMediaTime() - r0;
        if (frameCount < 3) retrovaLog("retro_run #%d terminé (image %ux%u)", frameCount + 1, gFrameW, gFrameH);
        self.frameAccumulator -= frameTime;
        ran++;
        frameCount++;
        self.statFrames++;
    }
    // Première image produite : signal « cœur prêt », hors de la boucle de retro_run
    if (ran > 0 && self.onFirstFrame && gFrameW > 0) {
        void (^firstFrame)(void) = self.onFirstFrame;
        self.onFirstFrame = nil;
        firstFrame();
    }
    if (self.frameAccumulator > frameTime * 2) self.frameAccumulator = 0; // trop de retard : on lâche
    runTime = runTime * 299.0 / 300.0 + (CACurrentMediaTime() - t0);
    if (self.statStart == 0) self.statStart = t0;
    if (t0 - self.statStart >= 1.0) {
        double fps = self.statFrames / (t0 - self.statStart);
        double ms = self.statFrames ? self.statRunTime * 1000.0 / self.statFrames : 0;
        self.statsText = [NSString stringWithFormat:@"%.0f i/s (jeu %.2f) · %.1f ms · %u×%u · %@%@",
                          fps, gCoreFPS, ms, gFrameW, gFrameH, self.coreName, gSpeed > 1 ? [NSString stringWithFormat:@" · ×%d", gSpeed] : @""];
        self.statFrames = 0;
        self.statRunTime = 0;
        self.statStart = t0;
    }

    [view bindDrawable];
    GLint drawFBO = 0;
    glGetIntegerv(GL_FRAMEBUFFER_BINDING, &drawFBO);
    glDisable(GL_SCISSOR_TEST);
    glViewport(0, 0, (GLsizei)view.drawableWidth, (GLsizei)view.drawableHeight);
    glClearColor(0, 0, 0, 1);
    glClear(GL_COLOR_BUFFER_BIT);
    if (gFrameW == 0 || gFrameH == 0) return;

    float dw = (float)view.drawableWidth, dh = (float)view.drawableHeight;
    // Debout avec une bande fixée : l'image tient dans la bande et y est centrée ; sinon tout l'écran
    BOOL banded = dh > dw && gPortraitBandBottom > gPortraitBandTop;
    float areaTop = banded ? gPortraitBandTop * dh : 0, areaHeight = banded ? (gPortraitBandBottom - gPortraitBandTop) * dh : dh;
    float areaLeft = 0, areaWidth = dw;
    if (dw > dh && gLandscapeW > 0 && gLandscapeH > 0) {   // couché avec un cadre : l'image tient dans son trou
        areaLeft = gLandscapeX * dw; areaWidth = gLandscapeW * dw;
        areaTop = gLandscapeY * dh; areaHeight = gLandscapeH * dh;
    }
    float w = areaWidth, h = areaWidth / gAspect;
    if (h > areaHeight) { h = areaHeight; w = areaHeight * gAspect; }
    // Origine OpenGL en bas : on convertit la position depuis le haut de l'écran
    GLint x0 = (GLint)(areaLeft + (areaWidth - w) / 2), y0 = (GLint)(dh - (areaTop + (areaHeight - h) / 2) - h);
    GLint x1 = x0 + (GLint)w, y1 = y0 + (GLint)h;
    atomic_store(&gImageX, x0 / dw); atomic_store(&gImageY, (dh - y1) / dh);
    atomic_store(&gImageW, w / dw); atomic_store(&gImageH, h / dh);

    // CRT ou image à redresser : passe de shader ; sinon copie directe, lissée ou aux pixels francs
    if ((gFilter == RetrovaFilterCRT || gRotation) && drawCRT((GLuint)drawFBO, x0, y0, x1 - x0, y1 - y0, gReadFBO != gFBO || !gHW.bottom_left_origin)) {
        glBindFramebuffer(GL_FRAMEBUFFER, (GLuint)drawFBO);
        return;
    }
    GLenum filter = gFilter == RetrovaFilterSharp ? GL_NEAREST : GL_LINEAR;
    glBindFramebuffer(GL_READ_FRAMEBUFFER, gReadFBO);
    glBindFramebuffer(GL_DRAW_FRAMEBUFFER, (GLuint)drawFBO);
    if (gHW.bottom_left_origin && gReadFBO == gFBO)
        glBlitFramebuffer(0, 0, gFrameW, gFrameH, x0, y0, x1, y1, GL_COLOR_BUFFER_BIT, filter);
    else
        glBlitFramebuffer(0, 0, gFrameW, gFrameH, x0, y1, x1, y0, GL_COLOR_BUFFER_BIT, filter);
    glBindFramebuffer(GL_FRAMEBUFFER, (GLuint)drawFBO);
}

- (void)pauseEmulation
{
    self.paused = YES;
    [self writeSaveRAM];
    [self.audioEngine pause];
}

- (void)resumeEmulation
{
    if (!self.running) return;
    self.lastFrameTime = 0;
    ringReset();
    [self.audioEngine startAndReturnError:nil];
    self.paused = NO;
}

- (BOOL)saveStateToPath:(NSString *)path
{
    if (!self.running) return NO;
    [EAGLContext setCurrentContext:self.glContext];
    size_t size = gCore.serialize_size();
    if (size == 0) return NO;
    NSMutableData *data = [NSMutableData dataWithLength:size];
    if (!gCore.serialize(data.mutableBytes, size)) return NO;
    [[NSFileManager defaultManager] createDirectoryAtPath:[path stringByDeletingLastPathComponent]
                              withIntermediateDirectories:YES attributes:nil error:nil];
    BOOL ok = [data writeToFile:path atomically:YES];
    retrovaLog("Sauvegarde d'état (%zu octets): %s", size, ok ? "ok" : "échec");
    return ok;
}

- (BOOL)loadStateFromPath:(NSString *)path
{
    if (!self.running) return NO;
    NSData *data = [NSData dataWithContentsOfFile:path];
    if (!data) return NO;
    [EAGLContext setCurrentContext:self.glContext];
    BOOL ok = gCore.unserialize(data.bytes, data.length);
    retrovaLog("Chargement d'état: %s (%lu octets, le moteur en attend %zu)", ok ? "ok" : "échec",
               (unsigned long)data.length, gCore.serialize_size());
    // Rendu matériel EN PARALLÈLE (Flycast « Performances ») : le fil de rendu de Flycast garde ses
    // textures d'avant le chargement (image hachée, jeu figé) ; on recrée alors son contexte.
    // Dans tous les autres cas (Flycast fidèle, Beetle…), le moteur invalide lui-même son cache au
    // chargement, comme dans RetroArch : recréer le contexte détruisait le rendu (écran noir).
    const char *threaded = getOption("reicast_threaded_rendering");
    BOOL renderThread = coreIs("Flycast") && threaded && !strcmp(threaded, "enabled");
    if (ok && gHWRequested && renderThread) {
        if (gHW.context_destroy) gHW.context_destroy();
        createFramebuffer(gGeometry.max_width ? gGeometry.max_width : 1920, gGeometry.max_height ? gGeometry.max_height : 1440);
        if (gHW.context_reset) gHW.context_reset();
        self.lastFrameTime = 0;
        retrovaLog("Contexte de rendu réinitialisé après chargement");
    }
    return ok;
}

- (UIImage *)snapshot
{
    return ((GLKView *)self.view).snapshot;
}

#pragma mark Sauvegardes internes (SRAM des cartouches, carte mémoire PS1 gérée par libretro)

- (NSString *)saveRAMPath
{
    NSString *name = self.gamePath.lastPathComponent.stringByDeletingPathExtension;
    return [gSaveDir stringByAppendingPathComponent:[name stringByAppendingPathExtension:@"srm"]];
}

- (void)loadSaveRAM
{
    size_t size = gCore.get_memory_size(RETRO_MEMORY_SAVE_RAM);
    void *ram = gCore.get_memory_data(RETRO_MEMORY_SAVE_RAM);
    if (!size || !ram) return;
    NSData *data = [NSData dataWithContentsOfFile:[self saveRAMPath]];
    if (data.length) {
        memcpy(ram, data.bytes, MIN(size, data.length));
        retrovaLog("Sauvegarde du jeu chargée (%zu octets) : %s", (size_t)data.length, [self saveRAMPath].lastPathComponent.UTF8String);
    } else {
        retrovaLog("Pas encore de sauvegarde pour ce jeu (mémoire de %zu octets)", size);
    }
    self.lastSavedRAM = [NSData dataWithBytes:ram length:size];
}

/// Écrit la SRAM si elle a changé (appelé à l'arrêt, à la pause et toutes les 5 s)
- (void)writeSaveRAM
{
    if (!self.gameLoaded) return;
    size_t size = gCore.get_memory_size(RETRO_MEMORY_SAVE_RAM);
    void *ram = gCore.get_memory_data(RETRO_MEMORY_SAVE_RAM);
    if (!size || !ram) return;
    NSData *now = [NSData dataWithBytes:ram length:size];
    if ([now isEqualToData:self.lastSavedRAM]) return;
    if ([now writeToFile:[self saveRAMPath] atomically:YES]) {
        self.lastSavedRAM = now;
        retrovaLog("Sauvegarde du jeu écrite (%zu octets)", size);
    }
}

- (void)stopEmulation
{
    self.paused = YES;
    // Pas de pistolet ni de commandes d'un ancien jeu pour le suivant
    gGunMode = RetrovaGunModeOff;
    resetGun();
    publishCoreInputs(nil);
    [self.audioEngine stop];
    self.audioEngine = nil;
    if (!self.gameLoaded) return;
    [EAGLContext setCurrentContext:self.glContext];
    [self writeSaveRAM];
    if (gHW.context_destroy) gHW.context_destroy();
    gCore.unload_game();
    gCore.deinit();
    // Le processus redevient neutre pour le moteur suivant : fautes mémoire et signaux
    removeMachFaultBridge();
    restoreSignalActions();
    self.gameLoaded = NO;
    self.running = NO;
    if (gFBO) {
        glDeleteFramebuffers(1, &gFBO);
        glDeleteTextures(1, &gColorTex);
        if (gDepthRB) glDeleteRenderbuffers(1, &gDepthRB);
        gFBO = gColorTex = gDepthRB = 0;
    }
    RetrovaResetInput();
    retrovaLog("Émulation arrêtée");
}

- (void)dealloc
{
    [self stopEmulation];
}

@end
