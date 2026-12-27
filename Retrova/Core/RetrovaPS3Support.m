#import "RetrovaPS3Support.h"
#include <signal.h>
#include <string.h>
#include <sys/mman.h>

typedef struct __SecTask *RetrovaPS3SecTaskRef;
extern RetrovaPS3SecTaskRef SecTaskCreateFromSelf(CFAllocatorRef allocator);
extern CFTypeRef SecTaskCopyValueForEntitlement(RetrovaPS3SecTaskRef task, CFStringRef entitlement, CFErrorRef *error);

BOOL RetrovaHasIncreasedMemoryLimit(void)
{
    RetrovaPS3SecTaskRef task = SecTaskCreateFromSelf(NULL);
    if (task == NULL) return NO;
    CFTypeRef value = SecTaskCopyValueForEntitlement(task, CFSTR("com.apple.developer.kernel.increased-memory-limit"), NULL);
    BOOL allowed = value != NULL && CFEqual(value, kCFBooleanTrue);
    if (value) CFRelease(value);
    CFRelease((CFTypeRef)task);
    return allowed;
}

BOOL RetrovaCanReservePS3Memory(void)
{
    // Mêmes tailles que le moteur : mémoire de la console (8 Go, plus 4 de marge d'alignement), code (12 Go),
    // statistiques (4 Go), puis le bloc JIT (5 Go). Voir ios/core/ios_vm_layout.cpp et ios_jit_dual_map d'ARMSX3.
    static const size_t kGiB = (size_t)1 << 30;
    const size_t sizes[] = { 12 * kGiB, 12 * kGiB, 4 * kGiB, 5 * kGiB };
    enum { kCount = sizeof(sizes) / sizeof(sizes[0]) };
    void *blocks[kCount];
    int taken = 0;
    while (taken < kCount) {
        void *block = mmap(NULL, sizes[taken], PROT_NONE, MAP_ANON | MAP_PRIVATE | MAP_NORESERVE, -1, 0);
        if (block == MAP_FAILED) break;
        blocks[taken++] = block;
    }
    for (int i = 0; i < taken; i++) munmap(blocks[i], sizes[i]);
    return taken == kCount;
}

static const int kSignals[] = { SIGSEGV, SIGBUS, SIGILL, SIGPIPE };
enum { kSignalCount = sizeof(kSignals) / sizeof(kSignals[0]) };
static struct sigaction gOthers[kSignalCount];   // en place avant la partie PS3
static struct sigaction gEngine[kSignalCount];   // ceux du moteur PS3
static BOOL gCaptured, gActive;

void RetrovaPS3SignalsBeforeLoad(void)
{
    for (int i = 0; i < kSignalCount; i++) sigaction(kSignals[i], NULL, &gOthers[i]);
}

void RetrovaPS3SignalsAfterLoad(void)
{
    for (int i = 0; i < kSignalCount; i++) {
        sigaction(kSignals[i], NULL, &gEngine[i]);
        sigaction(kSignals[i], &gOthers[i], NULL);
    }
    gCaptured = YES;
}

void RetrovaPS3SignalsActivate(BOOL active)
{
    if (!gCaptured || active == gActive) return;
    gActive = active;
    for (int i = 0; i < kSignalCount; i++) {
        struct sigaction current;
        sigaction(kSignals[i], NULL, &current);
        if (active) {
            gOthers[i] = current;
            sigaction(kSignals[i], &gEngine[i], NULL);
        } else if (current.sa_sigaction == gEngine[i].sa_sigaction) {
            // Un autre moteur a pu installer les siens entre-temps : on n'y touche pas
            sigaction(kSignals[i], &gOthers[i], NULL);
        }
    }
}

static struct sigaction gVitaOthers[kSignalCount], gVitaEngine[kSignalCount];
static BOOL gVitaCaptured, gVitaActive;

void RetrovaVitaSignalsActivate(BOOL active)
{
    if (active == gVitaActive) return;
    gVitaActive = active;
    for (int i = 0; i < kSignalCount; i++) {
        if (active) {
            sigaction(kSignals[i], NULL, &gVitaOthers[i]);
            // Première partie : le moteur installe les siens lui-même
            if (gVitaCaptured) sigaction(kSignals[i], &gVitaEngine[i], NULL);
        } else {
            sigaction(kSignals[i], NULL, &gVitaEngine[i]);
            sigaction(kSignals[i], &gVitaOthers[i], NULL);
        }
    }
    if (!active) gVitaCaptured = YES;
}
