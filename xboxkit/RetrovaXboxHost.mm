// Hôte Xbox de Rétrova : relie l'interface de Rétrova au moteur xemu (XboxCore.framework), sans aucun écran d'un autre
// projet. Le moteur est une bibliothèque à part, chargée au premier jeu : après chaque partie il est remis dans l'état
// où il était au chargement, un autre jeu peut donc démarrer sans fermer Rétrova.
//
// D'après part/console.mm et part/XenithXbox.mm de Xenith (voir xenith/LISEZMOI.md). GPL-2.0-or-later, comme xemu.
//
// Tous les appels au moteur qui peuvent durer passent, un par un, par la file `work`.

#import <AVFoundation/AVFoundation.h>
#import <QuartzCore/CAMetalLayer.h>
#import <UIKit/UIKit.h>

#include <algorithm>
#include <atomic>
#include <cmath>
#include <cstdio>
#include <cstring>
#include <dlfcn.h>
#include <mach/mach.h>
#include <map>
#include <mutex>
#include <signal.h>
#include <string>
#include <sys/mman.h>
#include <sys/ucontext.h>
#include <unistd.h>
#include <vector>

#include "xenith/core/XenithXboxCore.h"
#include "xenith/part/files.h"

#define RETROVA_EXPORT extern "C" __attribute__((visibility("default")))

namespace {

enum Stage : int32_t { kIdle = 0, kPreparing = 1, kFirmware = 2, kPackage = 3, kBooting = 4, kRunning = 5, kStopping = 6, kFailed = 7 };
std::atomic<int32_t> gStage{kIdle};
std::atomic<bool> gStop{false}, gBusy{false};
std::mutex gTextMutex;
std::string gError;

NSString* documents() { return NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject; }
NSString* folder(NSString* path) {
  [NSFileManager.defaultManager createDirectoryAtPath:path withIntermediateDirectories:YES attributes:nil error:nil];
  return path;
}
NSString* home() { return folder([documents() stringByAppendingPathComponent:@"xemu"]); }

dispatch_queue_t work() {
  static dispatch_queue_t const queue = dispatch_queue_create(
      "com.kacembvs.retrova.xbox", dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INITIATED, 0));
  return queue;
}

// ---- Journal : Fichiers › Rétrova › Journaux › Xbox › xemu.log (celui de la partie précédente est gardé) ----
std::mutex gLogMutex;
FILE* gLog;
size_t gLogSize;
void log_line(const char* text) {
  std::lock_guard lock(gLogMutex);
  if (!gLog || gLogSize > (4u << 20)) return;
  gLogSize += strlen(text) + 1;
  fprintf(gLog, "%s\n", text);
  fflush(gLog);
}
void open_log() {
  std::lock_guard lock(gLogMutex);
  if (gLog) fclose(gLog);
  NSString* logs = folder([documents() stringByAppendingPathComponent:@"Journaux/Xbox"]);
  NSString* now = [logs stringByAppendingPathComponent:@"xemu.log"];
  NSString* before = [logs stringByAppendingPathComponent:@"xemu-precedent.log"];
  [NSFileManager.defaultManager removeItemAtPath:before error:nil];
  [NSFileManager.defaultManager moveItemAtPath:now toPath:before error:nil];
  gLog = fopen(now.fileSystemRepresentation, "w");
  gLogSize = 0;
}

void fail(const std::string& why) {
  log_line(("Rétrova : " + why).c_str());
  {
    std::lock_guard lock(gTextMutex);
    gError = why;
  }
  gStage = kFailed;
}

// ---- Fonctions du moteur ----
#define CORE(F)                                                                                                        \
  F(XboxCoreState) F(XboxCoreError) F(XboxCoreStart) F(XboxCoreStop) F(XboxCoreFinish) F(XboxCorePause) F(XboxCorePad) \
  F(XboxCoreSound) F(XboxCorePicture) F(XboxCoreScale) F(XboxCoreRate) F(XboxCoreDisc) F(XboxCoreSaveState)            \
  F(XboxCoreLoadState) F(XboxCoreGiveUp)
struct Core {
#define F(name) decltype(&::name) name;
  CORE(F)
#undef F
} gCore;
std::atomic<bool> gLoaded{false};

NSString* frameworks() { return NSBundle.mainBundle.privateFrameworksPath; }

bool load_core() {
  if (gLoaded) return true;
  NSString* path = [frameworks() stringByAppendingPathComponent:@"XboxCore.framework/XboxCore"];
  void* library = dlopen(path.fileSystemRepresentation, RTLD_NOW | RTLD_LOCAL);
  if (!library) {
    const char* why = dlerror();
    fail(std::string("Le moteur Xbox n'a pas pu être chargé : ") + (why ? why : "?"));
    return false;
  }
#define F(name)                                                  \
  gCore.name = (decltype(&::name))dlsym(library, #name);         \
  if (!gCore.name) {                                             \
    fail("Le moteur Xbox est incomplet (" #name ").");           \
    return false;                                                \
  }
  CORE(F)
#undef F
  gLoaded = true;
  return true;
}
int core_state() { return gLoaded ? gCore.XboxCoreState() : XBOX_CORE_IDLE; }

// ---- Zone de code : la même mémoire à deux adresses, l'une exécutable, l'autre modifiable ----
constexpr size_t kCode = size_t(128) << 20, kPiece = size_t(16) << 20;
uint8_t *gRun, *gWrite;
std::atomic<bool> gCodeReady{false};
volatile sig_atomic_t gUnanswered;

void trap(int, siginfo_t*, void* context) {
  auto* state = static_cast<ucontext_t*>(context);
  gUnanswered = 1;
#if __has_feature(ptrauth_calls)
  __darwin_arm_thread_state64_set_pc_fptr(state->uc_mcontext->__ss, (void*)(__darwin_arm_thread_state64_get_pc(state->uc_mcontext->__ss) + 4));
#else
  state->uc_mcontext->__ss.__pc += 4;
#endif
  state->uc_mcontext->__ss.__x[0] = 0;
}
// Conventions du script universal.js : x16 = 1 prépare une zone (x0 adresse, x1 taille), x16 = 0 détache le script
__attribute__((noinline, naked)) void* script_prepare(void*, size_t) { __asm__("mov x16, #1\n brk #0xf00d\n ret"); }
__attribute__((noinline, naked)) void script_detach() { __asm__("mov x16, #0\n brk #0xf00d\n ret"); }

std::string prepare_code() {
  if (gCodeReady) return "zone déjà prête";
  if (!gRun) {
    void* run = mmap(nullptr, kCode, PROT_READ | PROT_EXEC, MAP_ANON | MAP_PRIVATE, -1, 0);
    if (run == MAP_FAILED) return "iOS refuse la zone de code (" + std::to_string(errno) + ")";
    gRun = static_cast<uint8_t*>(run);
  }
  struct sigaction ours = {}, before = {};
  ours.sa_sigaction = trap;
  ours.sa_flags = SA_SIGINFO;
  sigemptyset(&ours.sa_mask);
  sigaction(SIGTRAP, &ours, &before);
  bool answered = true;
  for (size_t at = 0; at < kCode && answered; at += kPiece) {
    gUnanswered = 0;
    answered = script_prepare(gRun + at, kPiece) == gRun + at && !gUnanswered;
  }
  std::string problem;
  if (!answered) problem = "le script JIT n'a pas répondu";
  if (problem.empty() && !gWrite) {
    vm_address_t second = 0;
    vm_prot_t current = 0, most = 0;
    const kern_return_t mapped = vm_remap(mach_task_self(), &second, kCode, 0, VM_FLAGS_ANYWHERE, mach_task_self(),
                                          reinterpret_cast<vm_address_t>(gRun), false, &current, &most, VM_INHERIT_NONE);
    if (mapped != KERN_SUCCESS) problem = "pas de deuxième adresse (" + std::to_string(mapped) + ")";
    else gWrite = reinterpret_cast<uint8_t*>(second);
  }
  if (problem.empty() && mprotect(gWrite, kCode, PROT_READ | PROT_WRITE) != 0)
    problem = "zone non modifiable (" + std::to_string(errno) + ")";
  if (problem.empty()) {
    script_detach();
    gCodeReady = true;
    problem = "128 Mo prêts";
  }
  sigaction(SIGTRAP, &before, nullptr);
  return problem;
}

// Après une partie : seules les pages utilisées sont remises à zéro
void empty_code() {
  if (!gWrite) return;
  for (size_t at = 0; at < kCode; at += vm_page_size) {
    const auto* words = reinterpret_cast<const uint64_t*>(gWrite + at);
    for (size_t i = 0; i < vm_page_size / 8; ++i)
      if (words[i]) {
        memset(gWrite + at, 0, vm_page_size);
        break;
      }
  }
}
// Un fil du moteur n'a pas pu être arrêté : ce qu'il écrirait encore part ailleurs
void cut_off_code() {
  auto at = reinterpret_cast<vm_address_t>(gWrite);
  if (at)
    vm_map(mach_task_self(), &at, kCode, 0, VM_FLAGS_FIXED | VM_FLAGS_OVERWRITE, MACH_PORT_NULL, 0, false,
           VM_PROT_READ | VM_PROT_WRITE, VM_PROT_READ | VM_PROT_WRITE, VM_INHERIT_NONE);
}

// ---- Réglages ----
std::mutex gSettingsMutex;
std::map<std::string, std::string> gSettings;
std::string setting(const char* name, const char* fallback) {
  std::lock_guard lock(gSettingsMutex);
  const auto it = gSettings.find(name);
  return it == gSettings.end() ? fallback : it->second;
}
int number(const char* name, int fallback) { return atoi(setting(name, std::to_string(fallback).c_str()).c_str()); }
bool on(const char* name, bool fallback) { return setting(name, fallback ? "true" : "false") == "true"; }

} // namespace

// ---- Vue : l'image de la puce graphique (Metal), et par-dessus celle que la console dessine sans elle ----
@interface RetrovaXboxView : UIView
@property(nonatomic, readonly) UIImageView* plain;
@end
@implementation RetrovaXboxView
+ (Class)layerClass { return CAMetalLayer.class; }
- (instancetype)initWithFrame:(CGRect)frame {
  if ((self = [super initWithFrame:frame])) {
    self.backgroundColor = UIColor.blackColor;
    self.opaque = YES;
    self.userInteractionEnabled = NO;
    _plain = [[UIImageView alloc] initWithFrame:self.bounds];
    _plain.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    _plain.backgroundColor = UIColor.blackColor;
    _plain.clipsToBounds = YES;
    _plain.hidden = YES;
    [self addSubview:_plain];
  }
  return self;
}
- (void)layoutSubviews {
  [super layoutSubviews];
  self.layer.contentsScale = self.window.windowScene.screen.nativeScale ?: UIScreen.mainScreen.nativeScale;
}
@end

namespace {

RetrovaXboxView* gView;
CAMetalLayer* gLayer;
std::atomic<bool> gPlainShown{false};
std::atomic<int> gPlainWaiting{0};

void from_core(const char* line) {
  // Ses compteurs, chaque seconde
  if (strncmp(line, "xemu-ios-perf", 13) && strncmp(line, "[iOS perf", 9) && strncmp(line, "xemu_ios: raw", 13)) log_line(line);
}

void plain_from_core(const void* pixels, int width, int height, int bytes_per_row) {
  UIImage* picture = nil;
  if (pixels && width > 0 && height > 0) {
    if (gPlainWaiting > 1) return; // l'écran est en retard : une plus récente suit
    NSMutableData* data = [NSMutableData dataWithLength:size_t(width) * height * 4];
    for (int y = 0; y < height; ++y)
      memcpy(static_cast<uint8_t*>(data.mutableBytes) + size_t(y) * width * 4, static_cast<const uint8_t*>(pixels) + size_t(y) * bytes_per_row, size_t(width) * 4);
    CGDataProviderRef from = CGDataProviderCreateWithCFData((__bridge CFDataRef)data);
    CGColorSpaceRef colors = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGImageRef image = CGImageCreate(size_t(width), size_t(height), 8, 32, size_t(width) * 4, colors,
                                     CGBitmapInfo(uint32_t(kCGImageAlphaNoneSkipFirst) | uint32_t(kCGBitmapByteOrder32Little)), from,
                                     nullptr, true, kCGRenderingIntentDefault);
    picture = image ? [UIImage imageWithCGImage:image] : nil;
    CGImageRelease(image);
    CGColorSpaceRelease(colors);
    CGDataProviderRelease(from);
  }
  ++gPlainWaiting;
  dispatch_async(dispatch_get_main_queue(), ^{
    --gPlainWaiting;
    const int mode = number("picture", 0);
    gView.plain.contentMode = mode == 1 ? UIViewContentModeScaleToFill : mode == 2 ? UIViewContentModeScaleAspectFill : UIViewContentModeScaleAspectFit;
    gView.plain.image = picture;
    gView.plain.hidden = picture == nil;
    gPlainShown = picture != nil;
  });
}

// ---- Son (fil principal) ----
AVAudioEngine* gAudio;
id gAudioChanged;
void sound(bool play) {
  if (!play) {
    if (gAudioChanged) [NSNotificationCenter.defaultCenter removeObserver:gAudioChanged];
    gAudioChanged = nil;
    [gAudio stop];
    gAudio = nil;
    return;
  }
  if (gAudio || !gLoaded) return;
  AVAudioSession* session = AVAudioSession.sharedInstance;
  [session setCategory:AVAudioSessionCategoryPlayback mode:AVAudioSessionModeDefault options:AVAudioSessionCategoryOptionMixWithOthers error:nil];
  [session setPreferredSampleRate:48000 error:nil];
  [session setPreferredIOBufferDuration:0.01 error:nil];
  [session setActive:YES error:nil];
  gAudio = [AVAudioEngine new];
  AVAudioFormat* format = [[AVAudioFormat alloc] initStandardFormatWithSampleRate:48000 channels:2];
  auto* const fill = gCore.XboxCoreSound;
  AVAudioSourceNode* source = [[AVAudioSourceNode alloc]
      initWithFormat:format
         renderBlock:^OSStatus(BOOL*, const AudioTimeStamp*, AVAudioFrameCount frames, AudioBufferList* out) {
           auto* const left = static_cast<float*>(out->mBuffers[0].mData);
           auto* const right = static_cast<float*>(out->mBuffers[1].mData);
           int16_t samples[512];
           for (AVAudioFrameCount at = 0; at < frames;) {
             const AVAudioFrameCount take = std::min<AVAudioFrameCount>(frames - at, 256);
             fill(samples, int(take));
             for (AVAudioFrameCount i = 0; i < take; ++i, ++at) {
               left[at] = samples[2 * i] / 32768.0f;
               right[at] = samples[2 * i + 1] / 32768.0f;
             }
           }
           return noErr;
         }];
  [gAudio attachNode:source];
  [gAudio connect:source to:gAudio.mainMixerNode format:format];
  // Casque branché ou retiré : le moteur audio s'arrête, on le refait pour la nouvelle sortie
  gAudioChanged = [NSNotificationCenter.defaultCenter addObserverForName:AVAudioEngineConfigurationChangeNotification
                                                                  object:gAudio
                                                                   queue:NSOperationQueue.mainQueue
                                                              usingBlock:^(NSNotification*) {
                                                                if (!gAudio) return;
                                                                sound(false);
                                                                sound(true);
                                                              }];
  NSError* error = nil;
  if (![gAudio startAndReturnError:&error]) log_line([@"Rétrova : pas de son : " stringByAppendingString:error.localizedDescription ?: @"?"].UTF8String);
}

// ---- Pause : menu de Rétrova, ou app en arrière-plan (iOS ferme une app qui y dessine) ----
enum PauseReason : uint32_t { kPauseMenu = 1, kPauseAway = 2 };
std::atomic<uint32_t> gPauseReasons{0};
void apply_pause(bool wait) {
  const bool paused = gPauseReasons != 0;
  sound(!paused && gStage == kRunning);
  void (^job)(void) = ^{ if (core_state() == XBOX_CORE_RUNNING) gCore.XboxCorePause(gPauseReasons != 0); };
  if (wait && gStage == kRunning) dispatch_sync(work(), job);
  else dispatch_async(work(), job);
}
void set_pause(PauseReason reason, bool paused, bool wait) {
  if (paused) gPauseReasons.fetch_or(reason);
  else gPauseReasons.fetch_and(~uint32_t(reason));
  apply_pause(wait);
}

// ---- Manette ----
std::mutex gPadMutex;
XboxPad gPad = {};
template <typename Change> void change_pad(Change change) {
  std::lock_guard lock(gPadMutex);
  change(gPad);
  if (gLoaded) gCore.XboxCorePad(0, &gPad);
}

// ---- Partie ----
// Une console par jeu : un état de sauvegarde contient tout le disque dur, il ne doit pas reprendre les sauvegardes d'un autre jeu
NSString* saves_of(const xbox::Game& game) {
  NSString* saves = folder([home() stringByAppendingPathComponent:@"Sauvegardes"]);
  NSString* id = [NSString stringWithFormat:@"[%08X]", game.number];
  for (NSString* each in [NSFileManager.defaultManager contentsOfDirectoryAtPath:saves error:nil])
    if ([each hasSuffix:id]) return [saves stringByAppendingPathComponent:each];
  NSString* title = [NSString stringWithUTF8String:game.title.c_str()] ?: @"";
  title = [[title componentsSeparatedByCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"/\\:*?\"<>|"]] componentsJoinedByString:@" "];
  if (title.length > 60) title = [title substringToIndex:60];
  return folder([saves stringByAppendingPathComponent:[NSString stringWithFormat:@"%@ %@", title, id]]);
}

const char* boot_rom_problem(const std::string& path) {
  if (path.empty()) return "Le programme de démarrage de la Xbox (mcpx_1.0.bin, 512 octets) est introuvable.";
  return xbox::BootRomProblem(path) ? "Ce fichier mcpx_1.0.bin est mauvais : il doit faire 512 octets, commencer par 33 C0 et finir par 02 EE (version 1.0)." : nullptr;
}
const char* bios_problem(const std::string& path) {
  if (path.empty()) return "Le BIOS de la Xbox est introuvable.";
  return xbox::FlashProblem(path) ? "Ce fichier n'est pas un BIOS de Xbox : il doit faire 256 Ko, 512 Ko ou 1 Mo." : nullptr;
}

void boot(const std::string& disc, const std::string& rom, const std::string& bios) {
  open_log();
  if (const char* problem = boot_rom_problem(rom)) return fail(problem);
  if (const char* problem = bios_problem(bios)) return fail(problem);
  const auto game = xbox::ReadGame(disc, false);
  if (!game) return fail("Ce fichier n'est pas un jeu de la première Xbox (image .iso ou .xiso). Un jeu Xbox 360 se range dans le dossier xbox360.");
  if (!load_core()) return;
  if (core_state() == XBOX_CORE_STUCK)
    return fail("Le moteur Xbox ne s'est pas arrêté proprement la dernière fois. Ferme Rétrova complètement, puis rouvre-la.");
  if (!gCodeReady) return fail("La zone JIT de la Xbox n'est pas prête.");

  xbox::Settings console;
  console.region = !game->regions || game->regions & xbox::kNorthAmerica ? xbox::kNorthAmerica
                   : game->regions & xbox::kElsewhere                    ? xbox::kElsewhere : xbox::kJapan;
  console.language = std::clamp(number("language", 4), 1, 9);
  console.wide = on("widescreen", true);
  console.p480 = console.p720 = on("hd", true);
  console.hz60 = on("hz60", true);
  NSString* saves = saves_of(*game);
  const std::string disk = [saves stringByAppendingPathComponent:@"Disque dur.qcow2"].fileSystemRepresentation;
  const std::string memory = [saves stringByAppendingPathComponent:@"Reglages console.bin"].fileSystemRepresentation;
  if (access(disk.c_str(), F_OK) != 0 && !xbox::MakeHardDisk(disk, arc4random()))
    return fail("Le disque dur virtuel de la Xbox n'a pas pu être créé. Vérifie la place libre sur l'iPhone.");
  if (!(access(memory.c_str(), F_OK) == 0 && xbox::ChangeSettings(memory, console)) && !xbox::MakeSettings(memory, console))
    return fail("Les réglages de la Xbox n'ont pas pu être écrits. Vérifie la place libre sur l'iPhone.");
  if (gStop) return;

  NSString* caches = folder([NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES).firstObject stringByAppendingPathComponent:@"xemu"]);
  NSString* moltenvk = [frameworks() stringByAppendingPathComponent:@"MoltenVK.framework/MoltenVK"];
  const std::string cache_folder = caches.fileSystemRepresentation, vulkan = moltenvk.fileSystemRepresentation;
  log_line([NSString stringWithFormat:@"Rétrova : %s (%s), région %u, disque à %llu", game->title.c_str(), game->id.c_str(), console.region, game->offset].UTF8String);
  XboxCoreOptions o = {};
  o.boot_rom = rom.c_str();
  o.flash = bios.c_str();
  o.hard_disk = disk.c_str();
  o.eeprom = memory.c_str();
  o.disc = disc.c_str();
  o.disc_offset = game->offset;
  o.cache_folder = cache_folder.c_str();
  o.moltenvk = vulkan.c_str();
  o.metal_layer = (__bridge void*)gLayer;
  o.code_run = gRun;
  o.code_write = gWrite;
  o.code_size = kCode;
  o.scale = std::clamp(number("scale", 1), 1, 4);
  o.memory_mb = number("memory", 64);
  o.hrtf = on("hrtf", false);
  o.skip_animation = !on("boot-animation", true);
  o.log = from_core;
  o.plain = plain_from_core;
  gStage = kBooting;
  if (gCore.XboxCoreStart(&o) != 0) return fail("Le moteur Xbox est encore occupé par le jeu précédent. Réessaie dans un instant.");
  gCore.XboxCorePicture(number("picture", 0), 0, 0, 0, 0);
  {
    std::lock_guard lock(gPadMutex);
    gPad = {};
    gCore.XboxCorePad(0, &gPad);
  }
  int32_t stage = kBooting;
  if (gStage.compare_exchange_strong(stage, kRunning))
    dispatch_async(dispatch_get_main_queue(), ^{ apply_pause(false); });
}

// Arrête la console, ou range après un arrêt venu d'elle. Rend la raison d'un échec, vide sinon.
std::string finish() {
  dispatch_async(dispatch_get_main_queue(), ^{ sound(false); });
  int state = core_state();
  if (state == XBOX_CORE_IDLE || state == XBOX_CORE_STUCK) return {};
  std::string why;
  gCore.XboxCoreStop();
  for (int i = 0; i < 1000 && gCore.XboxCoreState() == XBOX_CORE_RUNNING; ++i) usleep(10000);
  if (gCore.XboxCoreState() == XBOX_CORE_RUNNING) gCore.XboxCoreGiveUp("la console ne s'éteint pas");
  else if (gCore.XboxCoreState() == XBOX_CORE_FAILED) {
    const char* error = gCore.XboxCoreError();
    why = error ? error : "?";
  }
  if (gCore.XboxCoreFinish() == XBOX_CORE_IDLE) {
    empty_code();
    log_line("Rétrova : console éteinte, mémoire rendue");
  } else {
    cut_off_code();
    log_line("Rétrova : un fil du moteur n'a pas pu être arrêté");
  }
  return why;
}

// La console s'est arrêtée toute seule pendant la partie
void check_end() {
  const int state = core_state();
  if (gStage != kRunning || gStop || (state != XBOX_CORE_ENDED && state != XBOX_CORE_FAILED)) return;
  int32_t stage = kRunning;
  if (!gStage.compare_exchange_strong(stage, kStopping)) return;
  gBusy = true;
  dispatch_async(work(), ^{
    const std::string why = finish();
    if (!gStop) fail(why.empty() ? "La Xbox s'est éteinte : le jeu a demandé à quitter." : "Le moteur Xbox s'est arrêté : " + why);
    else gStage = kIdle;
    gBusy = false;
  });
}

// ---- États : gardés dans le disque dur virtuel du jeu ; le fichier de Rétrova n'en contient que le nom ----
constexpr char kStateMark[] = "retrova-xbox ";
std::string state_name(const std::string& path) {
  uint64_t hash = 0xcbf29ce484222325ull; // FNV-1a du nom de fichier
  const size_t slash = path.rfind('/');
  for (const unsigned char c : path.substr(slash == std::string::npos ? 0 : slash + 1)) hash = (hash ^ c) * 0x100000001b3ull;
  char name[32];
  snprintf(name, sizeof name, "retrova%016llx", hash);
  return name;
}

using Done = void (*)(bool, void*);
struct StateJob {
  Done done;
  void* context;
  std::string marker, name; // chemin à écrire après une sauvegarde ; vide pour un chargement
};
void state_done(void* context, const char* error) {
  auto* job = static_cast<StateJob*>(context);
  bool ok = error == nullptr;
  if (error) log_line((std::string("Rétrova : état : ") + error).c_str());
  if (ok && !job->marker.empty()) {
    FILE* file = fopen(job->marker.c_str(), "w");
    ok = file && fprintf(file, "%s%s\n", kStateMark, job->name.c_str()) > 0;
    if (file) ok = fclose(file) == 0 && ok;
  }
  dispatch_async(dispatch_get_main_queue(), ^{
    if (job->done) job->done(ok, job->context);
    delete job;
  });
}
void answer_no(Done done, void* context) {
  dispatch_async(dispatch_get_main_queue(), ^{ if (done) done(false, context); });
}

} // namespace

// ---- Interface appelée par Rétrova ----
RETROVA_EXPORT void* retrova_xbox_game_view(void) {
  if (!NSThread.isMainThread) return nullptr;
  if (!gView) {
    const CGSize screen = UIScreen.mainScreen.bounds.size;
    gView = [[RetrovaXboxView alloc] initWithFrame:CGRectMake(0, 0, MAX(screen.width, screen.height), MIN(screen.width, screen.height))];
    gLayer = (CAMetalLayer*)gView.layer;
    NSNotificationCenter* center = NSNotificationCenter.defaultCenter;
    [center addObserverForName:UIApplicationWillResignActiveNotification object:nil queue:nil usingBlock:^(NSNotification*) { set_pause(kPauseAway, true, false); }];
    [center addObserverForName:UIApplicationDidEnterBackgroundNotification object:nil queue:nil usingBlock:^(NSNotification*) { set_pause(kPauseAway, true, true); }];
    [center addObserverForName:UIApplicationDidBecomeActiveNotification object:nil queue:nil usingBlock:^(NSNotification*) { set_pause(kPauseAway, false, false); }];
  }
  return (__bridge void*)gView;
}

// Zone de code préparée ? Le script JIT doit être attaché au premier appel ; elle sert ensuite toute la session.
RETROVA_EXPORT bool retrova_xbox_jit_ready(char* reason, uint32_t cap) {
  const std::string text = prepare_code();
  if (reason && cap) snprintf(reason, cap, "%s", text.c_str());
  return gCodeReady;
}

RETROVA_EXPORT void retrova_xbox_boot(const char* game, const char* boot_rom, const char* bios) {
  const std::string disc = game ? game : "", rom = boot_rom ? boot_rom : "", flash = bios ? bios : "";
  {
    std::lock_guard lock(gTextMutex);
    gError.clear();
  }
  gStop = false;
  gBusy = true;
  gPauseReasons.fetch_and(~uint32_t(kPauseMenu));
  gStage = kPreparing;
  dispatch_async(work(), ^{
    boot(disc, rom, flash);
    if (gStage == kFailed) finish();
    gBusy = false;
  });
}

RETROVA_EXPORT void retrova_xbox_stop(void) {
  gStop = true;
  gPauseReasons.fetch_and(~uint32_t(kPauseMenu));
  sound(false);
  if (gStage == kIdle) return;
  gStage = kStopping;
  gBusy = true;
  dispatch_async(work(), ^{
    if (core_state() == XBOX_CORE_RUNNING) gCore.XboxCorePause(0); // en pause, la console n'entendrait pas l'arrêt
    finish();
    gStage = kIdle;
    gBusy = false;
  });
}

RETROVA_EXPORT void retrova_xbox_set_paused(bool paused) { set_pause(kPauseMenu, paused, false); }
RETROVA_EXPORT int32_t retrova_xbox_stage(void) {
  check_end();
  return gStage;
}
RETROVA_EXPORT void retrova_xbox_last_error(char* out, uint32_t cap) {
  if (!out || !cap) return;
  std::lock_guard lock(gTextMutex);
  snprintf(out, cap, "%s", gError.c_str());
}
RETROVA_EXPORT bool retrova_xbox_is_running(void) { return retrova_xbox_stage() == kRunning; }
RETROVA_EXPORT bool retrova_xbox_is_idle(void) {
  const int32_t stage = gStage;
  return !gBusy && (stage == kIdle || stage == kFailed);
}
// Images par seconde : montrées, et calculées par le jeu. 0 et 0 tant que rien n'est affiché
RETROVA_EXPORT void retrova_xbox_rate(float* shown, float* made) {
  *shown = *made = 0;
  if (gStage == kRunning) gCore.XboxCoreRate(shown, made);
}
RETROVA_EXPORT bool retrova_xbox_has_picture(void) {
  float shown = 0, made = 0;
  retrova_xbox_rate(&shown, &made);
  return shown > 0 || gPlainShown;
}

// Boutons : masques XBOX_PAD_* du moteur
RETROVA_EXPORT void retrova_xbox_set_button(uint32_t mask, bool down) {
  change_pad([&](XboxPad& pad) { pad.buttons = uint16_t(down ? pad.buttons | mask : pad.buttons & ~mask); });
}
RETROVA_EXPORT void retrova_xbox_set_trigger(int32_t right, float value) {
  const auto level = uint8_t(std::lround(std::clamp(value, 0.f, 1.f) * 255));
  change_pad([&](XboxPad& pad) { (right ? pad.right_trigger : pad.left_trigger) = level; });
}
// x et y de -1 à 1, y vers le bas
RETROVA_EXPORT void retrova_xbox_set_stick(int32_t stick, float x, float y) {
  const auto axis = [](float v) { return int16_t(std::lround(std::clamp(v, -1.f, 1.f) * 32767)); };
  change_pad([&](XboxPad& pad) {
    (stick == 1 ? pad.right_x : pad.left_x) = axis(x);
    (stick == 1 ? pad.right_y : pad.left_y) = axis(-y);
  });
}

RETROVA_EXPORT void retrova_xbox_set_setting(const char* key, const char* value) {
  std::lock_guard lock(gSettingsMutex);
  gSettings[key ? key : ""] = value ? value : "";
}
// Définition et place de l'image : tout de suite. Le reste est lu au lancement.
RETROVA_EXPORT void retrova_xbox_commit_settings(void) {
  dispatch_async(work(), ^{
    if (core_state() != XBOX_CORE_RUNNING) return;
    gCore.XboxCoreScale(std::clamp(number("scale", 1), 1, 4));
    gCore.XboxCorePicture(number("picture", 0), 0, 0, 0, 0);
  });
}

RETROVA_EXPORT void retrova_xbox_save_state(const char* path, Done done, void* context) {
  const std::string file = path ? path : "";
  if (gStage != kRunning || file.empty()) return answer_no(done, context);
  dispatch_async(work(), ^{
    auto* job = new StateJob{done, context, file, state_name(file)};
    gCore.XboxCoreSaveState(job->name.c_str(), state_done, job);
  });
}
RETROVA_EXPORT void retrova_xbox_load_state(const char* path, Done done, void* context) {
  char line[128] = {};
  if (FILE* file = path ? fopen(path, "r") : nullptr) {
    if (!fgets(line, sizeof line, file)) line[0] = 0;
    fclose(file);
  }
  std::string name = line;
  while (!name.empty() && isspace((unsigned char)name.back())) name.pop_back();
  if (gStage != kRunning || name.rfind(kStateMark, 0) != 0) return answer_no(done, context);
  name = name.substr(sizeof kStateMark - 1);
  dispatch_async(work(), ^{ gCore.XboxCoreLoadState(name.c_str(), state_done, new StateJob{done, context, {}, name}); });
}
