// Hôte Rétrova du moteur Xbox 360 (XeniOS, basé sur Xenia, licence BSD). Remplace l'interface de l'app XeniOS et
// expose des fonctions C retrova_x360_* que Rétrova résout par dlsym (Retrova/Emulator/X360/X360Kit.swift).
//
// Même déroulement que xenia_main_ios.mm : le contexte et la fenêtre vivent sur le fil principal, le moteur
// (préparation, partie, arrêt) sur un fil à lui. Fichier sans ARC, comme les sources de XeniOS.
#define SDL_MAIN_HANDLED
#import <AVFoundation/AVFoundation.h>
#import <UIKit/UIKit.h>
#include <SDL3/SDL_main.h>

#include <algorithm>
#include <atomic>
#include <chrono>
#include <cmath>
#include <condition_variable>
#include <cstdio>
#include <cstdlib>
#include <deque>
#include <filesystem>
#include <fstream>
#include <functional>
#include <map>
#include <memory>
#include <mutex>
#include <optional>
#include <set>
#include <string>
#include <string_view>
#include <thread>
#include <vector>

#include <pthread.h>

#include "xenia/app/game_title_db.h"
#include "xenia/apu/audio_system.h"
#include "xenia/apu/nop/nop_audio_system.h"
#include "xenia/apu/phase/phase_audio_system.h"
#include "xenia/apu/sdl/sdl_audio_system.h"
#include "xenia/base/cvar.h"
#include "xenia/base/filesystem.h"
#include "xenia/base/logging.h"
#include "xenia/base/system_ios.h"
#include "xenia/base/threading.h"
#include "xenia/config.h"
#include "xenia/cpu/backend/jit_memory_ios.h"
#include "xenia/cpu/processor.h"
#include "xenia/emulator.h"
#include "xenia/gpu/gpu_flags.h"
#include "xenia/gpu/metal/metal_command_processor.h"
#include "xenia/gpu/metal/metal_graphics_system.h"
#include "xenia/hid/input_driver.h"
#include "xenia/hid/input_system.h"
#include "xenia/kernel/guest_scheduler.h"
#include "xenia/kernel/kernel_state.h"
#include "xenia/kernel/xam/profile_manager.h"
#include "xenia/kernel/xam/xam_module.h"
#include "xenia/kernel/xam/xam_state.h"
#include "xenia/kernel/xthread.h"
#include "xenia/ui/file_picker.h"
#include "xenia/ui/ios/app/windowed_app_context_ios.h"
#include "xenia/ui/ios/game/ios_metal_view.h"
#include "xenia/ui/ios/game/window_ios.h"
#include "xenia/ui/ios/launcher/zar_converter.h"
#include "xenia/ui/metal/metal_frame_shaders.h"
#include "xenia/ui/presenter.h"
#include "xenia/ui/virtual_key.h"
#include "xenia/ui/window.h"
#include "xenia/xbox.h"

// Variables que XeniOS définit dans son fichier principal
DEFINE_path(storage_root, "", "Root path for persistent internal data storage.", "Storage");
DEFINE_transient_bool(portable, false, "Specifies if Xenia should run in portable mode.", "General");
DEFINE_path(content_root, "", "Root path for guest content storage (saves, etc.).", "Storage");
DEFINE_path(cache_root, "", "Root path for cache files.", "Storage");
DEFINE_transient_path(target, "", "Specifies the target file to run.", "General");
DECLARE_string(apu);
DECLARE_string(launch_module);
DECLARE_uint32(launch_flags);
DECLARE_string(launch_data);
DECLARE_path(log_file);
DECLARE_bool(log_to_stdout);
DECLARE_bool(voice_chat);
DECLARE_bool(metal_presenter_use_metalfx);

using namespace xe;

#define RETROVA_EXPORT extern "C" __attribute__((used, visibility("default")))

namespace {

enum Stage : int32_t { kIdle = 0, kPreparing = 1, kFirmware = 2, kPackage = 3, kBooting = 4, kRunning = 5, kStopping = 6, kFailed = 7 };

std::atomic<int32_t> gStage{kIdle};
std::atomic<uint64_t> gFrames{0};
std::atomic<bool> gStop{false};     // le joueur quitte
std::atomic<bool> gEndTitle{false}; // le jeu demande à en lancer un autre, ou à revenir au menu de la console
std::atomic<bool> gBusy{false};     // une partie occupe le fil du moteur
std::atomic<bool> gRefused{false};

std::mutex gTextMutex;
std::string gError;

// Contexte et fenêtre : fil principal
xe::ui::IOSWindowedAppContext* gContext = nullptr;
std::unique_ptr<xe::ui::iOSWindow> gWindow;
XeniaMetalView* gView = nil;

// Moteur : fil du moteur
std::unique_ptr<xe::Emulator> gEmulator;
bool gConfigured = false, gReady = false, gSubsystems = false;
std::map<std::string, std::string> gSettings;
std::mutex gSettingsMutex;

struct Launch {
  std::filesystem::path path;
  std::string package;
  std::filesystem::path xbox_disc;
};
std::mutex gLaunchMutex;
std::optional<Launch> gNext;
std::filesystem::path gGamePath;

void log_line(const std::string& text) { NSLog(@"[Retrova X360] %s", text.c_str()); }

void fail(const std::string& text) {
  {
    std::lock_guard lock(gTextMutex);
    gError = text;
  }
  gStage = kFailed;
  log_line(text);
}

std::filesystem::path documents() {
  return NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject.fileSystemRepresentation;
}
std::filesystem::path storage() { return documents() / "xenia"; }

// ---- Fil du moteur ----
std::mutex gTaskMutex;
std::condition_variable gTaskReady;
std::deque<std::function<void()>> gTasks;

void post(std::function<void()> task) {
  static std::once_flag once;
  std::call_once(once, [] {
    pthread_attr_t attributes;
    pthread_attr_init(&attributes);
    pthread_attr_setstacksize(&attributes, 16 * 1024 * 1024);
    pthread_attr_setdetachstate(&attributes, PTHREAD_CREATE_DETACHED);
    pthread_t thread;
    pthread_create(&thread, &attributes, [](void*) -> void* {
      pthread_setname_np("Retrova X360");
      pthread_set_qos_class_self_np(QOS_CLASS_USER_INITIATED, 0);
      for (;;) {
        std::function<void()> next;
        {
          std::unique_lock lock(gTaskMutex);
          gTaskReady.wait(lock, [] { return !gTasks.empty(); });
          next = std::move(gTasks.front());
          gTasks.pop_front();
        }
        @autoreleasepool { next(); }
      }
      return nullptr;
    }, nullptr);
    pthread_attr_destroy(&attributes);
  });
  {
    std::lock_guard lock(gTaskMutex);
    gTasks.push_back(std::move(task));
  }
  gTaskReady.notify_one();
}

// ---- Manette : une seule, branchée en permanence ----
std::atomic<uint32_t> gButtons{0};  // X_INPUT_GAMEPAD_*
std::atomic<uint32_t> gTriggers{0}; // gauche, droite
std::atomic<int32_t> gSticks[4];    // lx, ly, rx, ry (y vers le haut, comme la console)
std::atomic<uint32_t> gPacket{1};

class RetrovaPad final : public xe::hid::InputDriver {
 public:
  explicit RetrovaPad(xe::ui::Window* window) : InputDriver(window, 0) {}
  X_STATUS Setup() override { return X_STATUS_SUCCESS; }
  X_RESULT GetCapabilities(uint32_t slot, uint32_t, xe::hid::X_INPUT_CAPABILITIES* out) override {
    if (slot != 0) return X_ERROR_DEVICE_NOT_CONNECTED;
    if (!out) return X_ERROR_BAD_ARGUMENTS;
    *out = {};
    out->type = 0x01;     // XINPUT_DEVTYPE_GAMEPAD
    out->sub_type = 0x01; // XINPUT_DEVSUBTYPE_GAMEPAD
    out->gamepad.buttons = uint16_t(0xF3FF);
    out->gamepad.left_trigger = out->gamepad.right_trigger = 0xFF;
    out->gamepad.thumb_lx = out->gamepad.thumb_ly = out->gamepad.thumb_rx = out->gamepad.thumb_ry = int16_t(0xFFC0);
    return X_ERROR_SUCCESS;
  }
  X_RESULT GetState(uint32_t slot, xe::hid::X_INPUT_STATE* out) override {
    if (slot != 0) return X_ERROR_DEVICE_NOT_CONNECTED;
    if (!out) return X_ERROR_BAD_ARGUMENTS;
    out->packet_number = gPacket.load();
    out->gamepad.buttons = uint16_t(gButtons.load());
    const uint32_t triggers = gTriggers;
    out->gamepad.left_trigger = uint8_t(triggers);
    out->gamepad.right_trigger = uint8_t(triggers >> 8);
    out->gamepad.thumb_lx = int16_t(gSticks[0].load());
    out->gamepad.thumb_ly = int16_t(gSticks[1].load());
    out->gamepad.thumb_rx = int16_t(gSticks[2].load());
    out->gamepad.thumb_ry = int16_t(gSticks[3].load());
    return X_ERROR_SUCCESS;
  }
  X_RESULT SetState(uint32_t slot, xe::hid::X_INPUT_VIBRATION*) override {
    return slot == 0 ? X_ERROR_SUCCESS : X_ERROR_DEVICE_NOT_CONNECTED;
  }
  // Frappes, lues par certains menus : une à la fois, boutons, gâchettes et directions du stick gauche
  X_RESULT GetKeystroke(uint32_t slot, uint32_t, xe::hid::X_INPUT_KEYSTROKE* out) override {
    if (slot != 0) return X_ERROR_DEVICE_NOT_CONNECTED;
    if (!out) return X_ERROR_BAD_ARGUMENTS;
    using Key = xe::ui::VirtualKey;
    static constexpr Key kKeys[] = {
        Key::kXInputPadDpadUp, Key::kXInputPadDpadDown, Key::kXInputPadDpadLeft, Key::kXInputPadDpadRight,
        Key::kXInputPadStart, Key::kXInputPadBack, Key::kXInputPadLThumbPress, Key::kXInputPadRThumbPress,
        Key::kXInputPadLShoulder, Key::kXInputPadRShoulder, Key::kXInputPadGuide, Key::kNone,
        Key::kXInputPadA, Key::kXInputPadB, Key::kXInputPadX, Key::kXInputPadY,
        Key::kXInputPadLTrigger, Key::kXInputPadRTrigger,
        Key::kXInputPadLThumbUp, Key::kXInputPadLThumbDown, Key::kXInputPadLThumbLeft, Key::kXInputPadLThumbRight};
    constexpr int kThreshold = 0x4E00;
    uint32_t held = gButtons;
    const uint32_t triggers = gTriggers;
    held |= uint32_t((triggers & 0xFF) > 30) << 16 | uint32_t((triggers >> 8) > 30) << 17;
    held |= uint32_t(gSticks[1] > kThreshold) << 18 | uint32_t(gSticks[1] < -kThreshold) << 19;
    held |= uint32_t(gSticks[0] < -kThreshold) << 20 | uint32_t(gSticks[0] > kThreshold) << 21;
    std::lock_guard lock(keystroke_mutex_);
    const uint32_t changed = held ^ sent_;
    for (uint32_t i = 0; i < std::size(kKeys); ++i) {
      if (!(changed >> i & 1) || kKeys[i] == Key::kNone) continue;
      const bool down = held >> i & 1;
      sent_ ^= 1u << i;
      *out = {};
      out->virtual_key = uint16_t(kKeys[i]);
      out->flags = uint16_t(down ? xe::hid::X_INPUT_KEYSTROKE_KEYDOWN : xe::hid::X_INPUT_KEYSTROKE_KEYUP);
      return X_ERROR_SUCCESS;
    }
    return X_ERROR_EMPTY;
  }
  void DiscardKeystrokes() override {
    std::lock_guard lock(keystroke_mutex_);
    sent_ = gButtons;
  }
  void ResetKeystrokes() override {
    std::lock_guard lock(keystroke_mutex_);
    sent_ = 0;
  }
  xe::hid::InputType GetInputType() const override { return xe::hid::InputType::Controller; }
  std::vector<xe::hid::InputDeviceInfo> EnumerateDevices() override {
    xe::hid::InputDeviceInfo info{};
    info.driver_slot = 0;
    info.stable_id = "retrova";
    info.display_name = "Rétrova";
    info.subtype = 0x01;
    info.preferred_slot = 0;
    info.auto_bind = true;
    return {info};
  }

 private:
  std::mutex keystroke_mutex_;
  uint32_t sent_ = 0;
};

// ---- Demandes du jeu au joueur ----
// L'arrêt de la partie répond à la place du joueur : le fil du jeu qui attend ne la retient jamais
struct Prompt {
  std::mutex mutex;
  std::condition_variable answered;
  bool done = false, accepted = false;
  uint32_t button = 0;
  std::string text;

  void finish(bool ok, uint32_t choice, std::string value) {
    std::lock_guard lock(mutex);
    if (done) return;
    done = true;
    accepted = ok;
    button = choice;
    text = std::move(value);
    answered.notify_all();
  }
  void wait() {
    std::unique_lock lock(mutex);
    answered.wait(lock, [this] { return done; });
  }
};
std::mutex gPromptMutex;
std::vector<std::weak_ptr<Prompt>> gPrompts;
UIAlertController* gAlert = nil; // fil principal

UIViewController* top_controller() {
  UIViewController* top = gView.window.rootViewController;
  while (top.presentedViewController && !top.presentedViewController.isBeingDismissed) top = top.presentedViewController;
  return top;
}

void show(UIAlertController* alert, const std::shared_ptr<Prompt>& prompt) {
  UIViewController* top = top_controller();
  if (!top || gStop) {
    prompt->finish(false, 0, {});
    return;
  }
  [gAlert release];
  gAlert = [alert retain];
  [top presentViewController:alert animated:YES completion:nil];
}

std::shared_ptr<Prompt> new_prompt() {
  auto prompt = std::make_shared<Prompt>();
  std::lock_guard lock(gPromptMutex);
  std::erase_if(gPrompts, [](const auto& old) { return old.expired(); });
  gPrompts.push_back(prompt);
  return prompt;
}

void cancel_prompts() {
  {
    std::lock_guard lock(gPromptMutex);
    for (const auto& weak : gPrompts)
      if (const auto prompt = weak.lock()) prompt->finish(false, 0, {});
    gPrompts.clear();
  }
  dispatch_async(dispatch_get_main_queue(), ^{
    [gAlert dismissViewControllerAnimated:NO completion:nil];
    [gAlert release];
    gAlert = nil;
  });
}

// ---- Réglages ----
template <typename T>
bool override_var(cvar::IConfigVar* var, const T& value) {
  auto* typed = dynamic_cast<cvar::ConfigVar<T>*>(var);
  if (!typed) return false;
  typed->OverrideConfigValue(value);
  return true;
}

void write_setting(const std::string& name, const std::string& value) {
  if (!cvar::ConfigVars) return;
  const auto it = cvar::ConfigVars->find(name);
  if (it == cvar::ConfigVars->end()) {
    XELOGW("Retrova: unknown setting {}", name);
    return;
  }
  cvar::IConfigVar* var = it->second;
  const bool on = value == "true" || value == "1";
  const long long number = std::strtoll(value.c_str(), nullptr, 10);
  if (!override_var<bool>(var, on) && !override_var<int32_t>(var, int32_t(number)) &&
      !override_var<uint32_t>(var, uint32_t(number)) && !override_var<uint64_t>(var, uint64_t(number)) &&
      !override_var<double>(var, std::strtod(value.c_str(), nullptr)) && !override_var<std::string>(var, value)) {
    XELOGW("Retrova: setting {} has another type", name);
  }
}

// Lus à chaque image : changeables en pleine partie. Les autres attendent le prochain lancement.
bool is_live(const std::string& name) {
  static const std::set<std::string> live = {"framerate_limit", "present_letterbox", "metal_presenter_use_metalfx",
                                             "anisotropic_override", "postprocess_antialiasing"};
  return live.contains(name);
}

void apply_antialiasing() {
  auto* graphics = gEmulator ? gEmulator->graphics_system() : nullptr;
  if (auto* processor = graphics ? graphics->command_processor() : nullptr) {
    using Effect = xe::gpu::CommandProcessor::SwapPostEffect;
    const std::string& name = cvars::postprocess_antialiasing;
    processor->SetDesiredSwapPostEffect(name == "fxaa" ? Effect::kFxaa : name == "fxaa_extreme" ? Effect::kFxaaExtreme : Effect::kNone);
  }
}

void apply_settings(bool live_only) {
  std::map<std::string, std::string> wanted;
  {
    std::lock_guard lock(gSettingsMutex);
    wanted = gSettings;
  }
  for (const auto& [name, value] : wanted)
    if (!live_only || is_live(name)) write_setting(name, value);
  cvars::voice_chat = false; // jamais le micro
}

// ---- Vue ----
void update_view_shape() {
  const CGSize size = gView.bounds.size;
  if (size.width <= 0 || size.height <= 0) return;
  gView.xeniaDrawableAspectRatio = size.width / size.height;
  // Avec MetalFX, l'image est agrandie jusqu'aux pixels de l'écran ; sinon en 720 lignes, comme la console
  const CGFloat scale = gView.window.screen.nativeScale ?: UIScreen.mainScreen.nativeScale;
  gView.xeniaDrawableHeight = cvars::metal_presenter_use_metalfx ? std::min<CGFloat>(size.height * scale, 1440) : 0;
  if (gWindow) gWindow->HandleSizeChange();
}

// ---- Pause : GPU, puis son, puis les processeurs du jeu (voir PauseEmulationNow dans xenia_main_ios.mm) ----
struct GpuHold {
  std::mutex mutex;
  std::condition_variable changed;
  bool reached = false, released = false;
  void release() {
    std::lock_guard lock(mutex);
    released = true;
    changed.notify_all();
  }
};
enum PauseReason : uint32_t { kPauseMenu = 1, kPauseAway = 2 };
std::atomic<uint32_t> gPauseReasons{0};
std::mutex gPauseMutex;
bool gTitleLive = false;             // gPauseMutex
std::shared_ptr<GpuHold> gGpuHold;   // gPauseMutex
bool gPauseApplied = false;          // file des pauses

dispatch_queue_t pause_queue() {
  static dispatch_queue_t queue = dispatch_queue_create("com.kacembvs.retrova.x360.pause", DISPATCH_QUEUE_SERIAL);
  return queue;
}

bool title_live() {
  std::lock_guard lock(gPauseMutex);
  return gTitleLive;
}

void pause_now() {
  if (!gEmulator || !gEmulator->kernel_state() || !title_live()) return;
  if (auto* graphics = gEmulator->graphics_system()) {
    if (auto* processor = graphics->command_processor()) {
      auto hold = std::make_shared<GpuHold>();
      {
        std::lock_guard lock(gPauseMutex);
        gGpuHold = hold;
      }
      processor->CallInThread([hold, processor]() {
        static_cast<xe::gpu::metal::MetalCommandProcessor*>(processor)->AwaitAllQueueOperationsCompletion();
        std::unique_lock lock(hold->mutex);
        hold->reached = true;
        hold->changed.notify_all();
        hold->changed.wait(lock, [&hold] { return hold->released; });
      });
      std::unique_lock lock(hold->mutex);
      if (!hold->changed.wait_for(lock, std::chrono::seconds(3), [&hold] { return hold->reached; }))
        XELOGW("Retrova: the GPU worker did not reach a pause point");
    }
  }
  if (!title_live()) return;
  if (auto* audio = gEmulator->audio_system()) audio->Pause();
  if (!title_live()) return;
  if (auto* scheduler = gEmulator->kernel_state()->guest_scheduler()) {
    uint32_t pending = 0;
    if (!scheduler->PauseDispatch(std::chrono::milliseconds(1500), &pending))
      XELOGW("Retrova: guest CPUs {:#x} did not settle", pending);
  }
}

void resume_now() {
  if (gEmulator) {
    if (auto* audio = gEmulator->audio_system()) audio->Resume();
    if (gEmulator->kernel_state())
      if (auto* scheduler = gEmulator->kernel_state()->guest_scheduler()) scheduler->ResumeDispatch();
  }
  std::shared_ptr<GpuHold> hold;
  {
    std::lock_guard lock(gPauseMutex);
    hold = std::move(gGpuHold);
  }
  if (hold) hold->release();
}

void reconcile_pause() {
  dispatch_async(pause_queue(), ^{
    const bool want = title_live() && gPauseReasons != 0;
    if (want == gPauseApplied) return;
    if (want) pause_now(); else resume_now();
    gPauseApplied = want;
  });
}

void set_pause(PauseReason reason, bool paused) {
  if (paused) gPauseReasons.fetch_or(reason); else gPauseReasons.fetch_and(~uint32_t(reason));
  reconcile_pause();
}

void begin_title() {
  {
    std::lock_guard lock(gPauseMutex);
    gTitleLive = true;
  }
  reconcile_pause();
}

// L'arrêt ne peut pas finir tant que le GPU est retenu à un point de pause
void end_title() {
  std::shared_ptr<GpuHold> hold;
  {
    std::lock_guard lock(gPauseMutex);
    gTitleLive = false;
    hold = gGpuHold;
  }
  if (hold) hold->release();
  reconcile_pause();
  dispatch_sync(pause_queue(), ^{}); // fil du moteur : jamais le fil principal
}

// ---- Session audio ----
void activate_audio() {
  AVAudioSession* session = AVAudioSession.sharedInstance;
  [session setCategory:AVAudioSessionCategoryPlayback mode:AVAudioSessionModeDefault options:AVAudioSessionCategoryOptionMixWithOthers error:nil];
  [session setPreferredSampleRate:48000 error:nil];
  [session setPreferredIOBufferDuration:0.02 error:nil];
  [session setActive:YES error:nil];
}

// ---- Moteur ----
std::unique_ptr<xe::apu::AudioSystem> make_audio(xe::cpu::Processor* processor) {
  if (cvars::apu == "nop") return std::make_unique<xe::apu::nop::NopAudioSystem>(processor);
  if (cvars::apu == "sdl") return std::make_unique<xe::apu::sdl::SDLAudioSystem>(processor);
  return std::make_unique<xe::apu::phase::PHASEAudioSystem>(processor);
}
std::unique_ptr<xe::gpu::GraphicsSystem> make_graphics() { return std::make_unique<xe::gpu::metal::MetalGraphicsSystem>(); }
std::vector<std::unique_ptr<xe::hid::InputDriver>> make_input(xe::ui::Window* window) {
  std::vector<std::unique_ptr<xe::hid::InputDriver>> drivers;
  drivers.push_back(std::make_unique<RetrovaPad>(window));
  return drivers;
}

// Autres disques du même jeu, posés à côté : « Jeu (Disc 1).iso », « Jeu (Disc 2).iso »…
std::vector<xe::Emulator::TitleDisc> sibling_discs() {
  std::vector<xe::Emulator::TitleDisc> discs;
  @autoreleasepool {
    NSString* current = @(gGamePath.c_str());
    NSRegularExpression* pattern = [NSRegularExpression regularExpressionWithPattern:@"(?:disc|disk|disque|dvd|cd)\\s*([1-9])"
                                                                             options:NSRegularExpressionCaseInsensitive error:nil];
    NSString* (^family)(NSString*, int*) = ^NSString*(NSString* name, int* number) {
      NSString* base = name.stringByDeletingPathExtension;
      NSTextCheckingResult* match = [pattern firstMatchInString:base options:0 range:NSMakeRange(0, base.length)];
      if (!match) return nil;
      *number = [base substringWithRange:[match rangeAtIndex:1]].intValue;
      return [[base stringByReplacingCharactersInRange:match.range withString:@""] lowercaseString];
    };
    int number = 0;
    NSString* mine = family(current.lastPathComponent, &number);
    if (!mine) return discs;
    NSString* folder = current.stringByDeletingLastPathComponent;
    for (NSString* name in [[NSFileManager.defaultManager contentsOfDirectoryAtPath:folder error:nil] sortedArrayUsingSelector:@selector(localizedStandardCompare:)]) {
      NSString* extension = name.pathExtension.lowercaseString;
      if (![extension isEqualToString:@"iso"] && ![extension isEqualToString:@"zar"]) continue;
      int disc = 0;
      if ([family(name, &disc) isEqualToString:mine])
        discs.push_back({name.stringByDeletingPathExtension.UTF8String, [folder stringByAppendingPathComponent:name].fileSystemRepresentation, uint8_t(disc)});
    }
  }
  return discs;
}

void configure() {
  if (gConfigured) return;
  gConfigured = true;
  SDL_SetMainReady();
  const auto root = storage();
  const auto logs = documents() / "Journaux" / "Xbox 360";
  std::filesystem::create_directories(root / "content");
  std::filesystem::create_directories(root / "cache");
  std::filesystem::create_directories(logs);
  cvars::log_file = logs / "xenia.log";
  cvars::log_to_stdout = false;
  xe::InitializeLogging("Retrova");
  config::SetupConfig(root);
  cvars::log_to_stdout = false;
  xe::IOSSystemHooks hooks{};
  hooks.note_fatal_error = [](std::string_view message) { log_line("erreur fatale : " + std::string(message)); };
  xe::SetIOSSystemHooks(hooks);
  xe::ui::Presenter::SetGuestOutputRefreshObserver([] { gFrames.fetch_add(1, std::memory_order_relaxed); });
  xe::ui::metal::MetalFrameShaders::Prepare();
}

void make_emulator() {
  const auto root = storage();
  gEmulator = std::make_unique<xe::Emulator>("", root, root / "content", root / "cache");
  gEmulator->on_guest_crash.AddListener([](const std::string_view crash) { XELOGE("Retrova: guest crash: {}", crash); });
  gEmulator->set_on_exit_to_dashboard([] { gEndTitle = true; return true; });
  gEmulator->set_on_power_off([] { gEndTitle = true; return true; });
  gEmulator->set_disc_provider([](uint32_t) { return sibling_discs(); });
  // Un jeu qui en lance un autre (menu de compilation, partie en ligne…) : même suite que XeniOS
  gEmulator->set_on_launch_new_title([](const std::string& host_path, const std::string& launch_module, uint32_t launch_flags,
                                        const std::string& launch_data, const std::string& xbox_disc, const std::string& package) {
    std::filesystem::path next = host_path;
    if (!launch_module.empty()) {
      std::error_code ec;
      std::string extension = next.extension().string();
      std::transform(extension.begin(), extension.end(), extension.begin(), ::tolower);
      if (next.empty()) next = launch_module;
      else if (extension == ".xex") next = next.parent_path() / launch_module;
      else if (std::filesystem::is_directory(next, ec)) next /= launch_module;
    }
    next = next.lexically_normal();
    if (next.empty()) return;
    {
      std::lock_guard lock(gLaunchMutex);
      gNext = Launch{next, package, xbox_disc};
    }
    cvars::launch_module = launch_module;
    cvars::launch_flags = launch_flags;
    cvars::launch_data = launch_data;
    gEndTitle = true;
  });
}

bool prepare_engine() {
  if (!gReady) {
    if (!gEmulator) make_emulator();
    if (XFAILED(gEmulator->Setup(gWindow.get(), nullptr, true, make_audio, make_graphics, make_input, false))) {
      gRefused = xe::cpu::backend::IOSJitMemory::MappingRefused();
      fail(gRefused ? "iOS a refusé la zone de code de la Xbox 360. Ferme Rétrova complètement, rouvre-la et lance ce jeu en premier."
                    : "Le moteur Xbox 360 n'a pas démarré. Ferme Rétrova complètement et rouvre-la. Le détail est dans Journaux › Xbox 360.");
      return false;
    }
    gEmulator->MountStandardDrives();
    gReady = true;
    gSubsystems = false;
  }
  if (!gSubsystems) {
    if (XFAILED(gEmulator->SetupSubsystems())) {
      fail("Le moteur Xbox 360 n'a pas pu préparer l'image, le son ou la manette. Ferme Rétrova complètement et rouvre-la.");
      return false;
    }
    gEmulator->MountStandardDrives();
    auto* graphics = gEmulator->graphics_system();
    auto* presenter = graphics ? graphics->presenter() : nullptr;
    if (!presenter || !gContext->CallInUIThreadSynchronous([presenter] {
          update_view_shape();
          gWindow->SetPresenter(presenter);
        })) {
      fail("L'image de la Xbox 360 n'a pas pu être affichée. Ferme Rétrova complètement et rouvre-la.");
      return false;
    }
    gSubsystems = true;
  }
  // Les sauvegardes appartiennent à un profil : Rétrova en crée un et le garde connecté
  if (auto* state = gEmulator->kernel_state(); state && state->xam_state()) {
    auto* profiles = state->xam_state()->profile_manager();
    if (profiles && profiles->GetAccountCount() == 0) profiles->CreateProfile("Joueur", true, false);
    else if (profiles && !profiles->IsAnyProfileSignedIn()) profiles->Login(profiles->GetAccounts()->begin()->first);
  }
  return true;
}

void end_session() {
  if (auto* input = gEmulator->input_system()) input->ResetKeystrokes();
  cancel_prompts();
  end_title();
  if (auto* graphics = gEmulator->graphics_system()) {
    if (auto* presenter = graphics->presenter()) {
      presenter->RefreshGuestOutput(0, 0, 0, 0, [](xe::ui::Presenter::GuestOutputRefreshContext&) { return true; });
      gContext->CallInUIThreadSynchronous([presenter] { presenter->PaintFromUIThread(true); });
    }
  }
  gEmulator->ResetTitle();
  gSubsystems = false;
}

// Tout rendre : la mémoire de la console sert aux autres moteurs. La zone de code reste prête pour toute la session.
void shutdown_engine() {
  if (!gReady) return;
  gReady = gSubsystems = false;
  gEmulator->Shutdown();
}

// Fichier à ouvrir : le jeu lui-même, ou dans un dossier default.xex, sinon le paquet (GOD, Arcade), qui n'a pas d'extension
std::filesystem::path resolve_game(const std::filesystem::path& game) {
  std::error_code ec;
  if (!std::filesystem::is_directory(game, ec)) return game;
  for (const char* name : {"default.xex", "Default.xex", "DEFAULT.XEX"})
    if (std::filesystem::exists(game / name, ec)) return game / name;
  std::filesystem::path best;
  int best_rank = 99;
  for (auto it = std::filesystem::recursive_directory_iterator(game, ec); !ec && it != std::filesystem::recursive_directory_iterator(); it.increment(ec)) {
    if (it.depth() > 5) { it.disable_recursion_pending(); continue; }
    if (!it->is_regular_file(ec)) continue;
    char magic[4] = {};
    std::ifstream(it->path(), std::ios::binary).read(magic, sizeof(magic));
    const std::string_view head(magic, 4);
    if (head != "LIVE" && head != "PIRS" && head != "CON ") continue;
    const std::string kind = it->path().parent_path().filename().string();
    const int rank = kind == "00007000" ? 0 : kind == "000D0000" || kind == "000d0000" ? 1 : kind == "000B0000" || kind == "00000002" ? 9 : 3;
    if (rank < best_rank) { best = it->path(); best_rank = rank; }
  }
  return best;
}

void play(Launch launch) {
  for (;;) {
    gEndTitle = false;
    config::LoadGameConfigForFile(launch.path);
    apply_settings(false);
    if (gStop) return;
    if (!prepare_engine()) return;
    apply_antialiasing();
    gStage = kBooting;
    const auto path = std::filesystem::absolute(launch.path);
    if (auto xam = gEmulator->kernel_state()->GetKernelModule<xe::kernel::xam::XamModule>("xam.xex")) {
      auto& data = xam->loader_data();
      data.host_path = path.string();
      data.package_path = launch.package;
      data.launch_data_present = cvars::launch_flags != 0 || !cvars::launch_data.empty();
      data.launch_flags = cvars::launch_flags;
      data.launch_data.clear();
      const std::string hex = cvars::launch_data;
      for (size_t i = 0; i + 1 < hex.size(); i += 2) data.launch_data.push_back(uint8_t(std::strtoul(hex.substr(i, 2).c_str(), nullptr, 16)));
    }
    begin_title();
    if (!launch.xbox_disc.empty()) gEmulator->InsertXboxGame(launch.xbox_disc);
    const X_STATUS status = gEmulator->LaunchPath(path, launch.package);
    cvars::launch_module = "";
    cvars::launch_flags = 0;
    cvars::launch_data = "";
    if (XFAILED(status)) {
      const bool xbox = !gEmulator->TakeMissingXeFuFile().empty();
      const bool interrupted = gStop || gEndTitle;
      end_session();
      if (!interrupted) {
        char code[16];
        snprintf(code, sizeof(code), "%08X", uint32_t(status));
        fail(xbox ? "Ce disque est un jeu de la première Xbox : Rétrova ne lance que les jeux Xbox 360."
                  : std::string("Le jeu Xbox 360 ne démarre pas : il est incomplet, abîmé ou pas pris en charge (erreur ") + code + ").");
        return;
      }
    } else {
      gStage = kRunning;
      auto main_thread = gEmulator->kernel_state()->GetThreadByID(gEmulator->main_thread_id());
      auto* metal = static_cast<xe::gpu::metal::MetalGraphicsSystem*>(gEmulator->graphics_system());
      bool revoked = false;
      while (main_thread && !gStop && !gEndTitle) {
        if (metal && metal->access_revoked()) { revoked = true; break; }
        const auto result = xe::threading::Wait(main_thread->wait_handle(), false, std::chrono::milliseconds(50));
        if (result == xe::threading::WaitResult::kSuccess || result == xe::threading::WaitResult::kFailed) break;
      }
      main_thread.reset();
      if (gStop) gStage = kStopping;
      end_session();
      if (revoked) {
        fail("iOS a coupé l'accès à la puce graphique. Ferme Rétrova complètement, rouvre-la et relance le jeu.");
        return;
      }
    }
    if (gStop) return;
    {
      std::lock_guard lock(gLaunchMutex);
      if (!gNext) {
        fail("Le jeu Xbox 360 s'est arrêté de lui-même. Le détail est dans Journaux › Xbox 360.");
        return;
      }
      launch = std::move(*gNext);
      gNext.reset();
    }
    gStage = kPreparing;
  }
}

} // namespace

@interface RetrovaX360View : XeniaMetalView
@end
@implementation RetrovaX360View
- (void)layoutSubviews {
  [super layoutSubviews];
  update_view_shape();
}
@end

// ---- Interface que le moteur attend de l'app ----
namespace xe::ui {

void IOSWindowedAppContext::NotifyUILoopOfPendingFunctions() {
  dispatch_async(dispatch_get_main_queue(), ^{ ExecutePendingFunctionsFromUIThread(); });
}

bool IOSWindowedAppContext::PromptMessageBoxUI(const std::string& title, const std::string& text, const std::vector<std::string>& buttons,
                                               uint32_t default_button, uint32_t* selected) const {
  if (selected) *selected = default_button;
  if (NSThread.isMainThread) return false;
  const auto prompt = new_prompt();
  const std::vector<std::string> choices = buttons.empty() ? std::vector<std::string>{"OK"} : buttons;
  const std::string heading = title, body = text;
  dispatch_async(dispatch_get_main_queue(), ^{
    UIAlertController* alert = [UIAlertController alertControllerWithTitle:@(heading.c_str()) message:@(body.c_str())
                                                            preferredStyle:UIAlertControllerStyleAlert];
    for (uint32_t i = 0; i < choices.size(); ++i) {
      UIAlertAction* action = [UIAlertAction actionWithTitle:@(choices[i].c_str()) style:UIAlertActionStyleDefault
                                                     handler:^(UIAlertAction*) { prompt->finish(true, i, {}); }];
      [alert addAction:action];
      if (i == default_button) alert.preferredAction = action;
    }
    show(alert, prompt);
  });
  prompt->wait();
  if (prompt->accepted && selected) *selected = prompt->button;
  return prompt->accepted;
}

bool IOSWindowedAppContext::PromptKeyboardUI(const std::string& title, const std::string& description, const std::string& initial,
                                             size_t max_length, std::string* text_out, bool* cancelled_out) const {
  if (cancelled_out) *cancelled_out = true;
  if (NSThread.isMainThread) return false;
  const auto prompt = new_prompt();
  const std::string heading = title.empty() ? "Le jeu demande un texte" : title, body = description, start = initial;
  dispatch_async(dispatch_get_main_queue(), ^{
    UIAlertController* alert = [UIAlertController alertControllerWithTitle:@(heading.c_str()) message:@(body.c_str())
                                                            preferredStyle:UIAlertControllerStyleAlert];
    __block UITextField* input = nil;
    [alert addTextFieldWithConfigurationHandler:^(UITextField* field) {
      field.text = @(start.c_str());
      field.clearButtonMode = UITextFieldViewModeAlways;
      input = field;
    }];
    [alert addAction:[UIAlertAction actionWithTitle:@"Annuler" style:UIAlertActionStyleCancel handler:^(UIAlertAction*) { prompt->finish(false, 0, {}); }]];
    [alert addAction:[UIAlertAction actionWithTitle:@"Valider" style:UIAlertActionStyleDefault handler:^(UIAlertAction*) {
      NSString* typed = input.text ?: @"";
      if (max_length && typed.length > max_length) typed = [typed substringToIndex:max_length];
      prompt->finish(true, 0, typed.UTF8String ?: "");
    }]];
    show(alert, prompt);
  });
  prompt->wait();
  if (prompt->accepted) {
    if (text_out) *text_out = prompt->text;
    if (cancelled_out) *cancelled_out = false;
  }
  return true;
}

void IOSWindowedAppContext::PresentAchievementNotification(const AchievementNotificationPayload& payload) const {
  const std::string text = "Succès : " + payload.description;
  dispatch_async(dispatch_get_main_queue(), ^{
    UIView* host = gView.superview;
    if (!host) return;
    UILabel* label = [[[UILabel alloc] init] autorelease];
    label.text = [NSString stringWithFormat:@"   %s   ", text.c_str()];
    label.font = [UIFont systemFontOfSize:14 weight:UIFontWeightSemibold];
    label.textColor = UIColor.whiteColor;
    label.backgroundColor = [UIColor colorWithWhite:0 alpha:0.75];
    label.layer.cornerRadius = 16;
    label.layer.masksToBounds = YES;
    [label sizeToFit];
    const CGFloat width = MIN(label.bounds.size.width, host.bounds.size.width - 40);
    label.frame = CGRectMake((host.bounds.size.width - width) / 2, host.safeAreaInsets.top + 12, width, 32);
    label.alpha = 0;
    [host addSubview:label];
    [UIView animateWithDuration:0.25 animations:^{ label.alpha = 1; }];
    [UIView animateWithDuration:0.4 delay:4 options:UIViewAnimationOptionAllowUserInteraction animations:^{ label.alpha = 0; }
                     completion:^(BOOL) { [label removeFromSuperview]; }];
  });
}

namespace {
// Rétrova choisit les fichiers elle-même : le moteur n'ouvre pas de sélecteur
class NoFilePicker final : public FilePicker {
 public:
  bool Show(Window*) override { return false; }
};
} // namespace
std::unique_ptr<FilePicker> FilePicker::Create() { return std::make_unique<NoFilePicker>(); }

} // namespace xe::ui

namespace xe::app {
const GameTitleInfo* GetGameTitleInfo(uint32_t) { return nullptr; }
} // namespace xe::app

void xe_ios_show_host_warning(const std::string& message) { XELOGW("Retrova: {}", message); }

// ---- Interface appelée par Rétrova ----
RETROVA_EXPORT void* retrova_x360_game_view(void) {
  if (!NSThread.isMainThread) return nullptr;
  if (!gView) {
    const CGSize screen = UIScreen.mainScreen.bounds.size;
    gView = [[RetrovaX360View alloc] initWithFrame:CGRectMake(0, 0, MAX(screen.width, screen.height), MIN(screen.width, screen.height))];
    gView.backgroundColor = UIColor.blackColor;
    gView.contentScaleFactor = UIScreen.mainScreen.nativeScale;
    gContext = new xe::ui::IOSWindowedAppContext(gView);
    gWindow = std::make_unique<xe::ui::iOSWindow>(*gContext, "Retrova", 1280, 720);
    if (!gWindow->Open()) log_line("la fenêtre du moteur ne s'est pas ouverte");
    NSNotificationCenter* center = NSNotificationCenter.defaultCenter;
    [center addObserverForName:UIApplicationWillResignActiveNotification object:nil queue:nil usingBlock:^(NSNotification*) { set_pause(kPauseAway, true); }];
    [center addObserverForName:UIApplicationDidBecomeActiveNotification object:nil queue:nil usingBlock:^(NSNotification*) {
      if (gBusy) activate_audio();
      set_pause(kPauseAway, false);
    }];
  }
  return gView;
}

// La zone de code peut-elle être préparée (ou l'est-elle déjà) ? Le script JIT doit être attaché la première fois.
RETROVA_EXPORT bool retrova_x360_jit_ready(char* reason, uint32_t cap) {
  using Memory = xe::cpu::backend::IOSJitMemory;
  const bool needed = Memory::NeedsAttachedTool(), attached = Memory::ToolAttached();
  if (reason && cap)
    snprintf(reason, cap, "script %s, %s, zone %s", needed ? "nécessaire" : "inutile", attached ? "attaché" : "absent", gRefused ? "refusée" : "libre");
  return (!needed || attached) && !gRefused;
}
// Zone de code déjà préparée : le script JIT n'est plus nécessaire de toute la session
RETROVA_EXPORT bool retrova_x360_jit_kept(void) { return !xe::cpu::backend::IOSJitMemory::NeedsAttachedTool(); }

RETROVA_EXPORT void retrova_x360_boot(const char* game) {
  const std::string path = game ? game : "";
  {
    std::lock_guard lock(gTextMutex);
    gError.clear();
  }
  gStop = gEndTitle = false;
  gBusy = true;
  gStage = kPreparing;
  gButtons = 0;
  gTriggers = 0;
  for (auto& axis : gSticks) axis = 0;
  activate_audio();
  post([path] {
    try {
      configure();
      gGamePath = path;
      const auto file = resolve_game(path);
      {
        std::lock_guard lock(gLaunchMutex);
        gNext.reset();
      }
      if (file.empty()) fail("Ce dossier ne contient pas de jeu Xbox 360 (default.xex, ou paquet GOD / Arcade).");
      else play({file, {}, {}});
      shutdown_engine();
    } catch (const std::exception& error) {
      fail(std::string("Le moteur Xbox 360 s'est arrêté : ") + error.what());
    }
    if (gStop) gStage = kIdle;
    gBusy = false;
  });
}

RETROVA_EXPORT void retrova_x360_stop(void) {
  gStop = true;
  gPauseReasons.fetch_and(~uint32_t(kPauseMenu));
  if (!gBusy) gStage = kIdle;
  else {
    int32_t stage = gStage;
    if (stage != kFailed) gStage.compare_exchange_strong(stage, kStopping);
  }
}

RETROVA_EXPORT void retrova_x360_set_paused(bool paused) { set_pause(kPauseMenu, paused); }
RETROVA_EXPORT int32_t retrova_x360_stage(void) { return gStage; }
RETROVA_EXPORT void retrova_x360_last_error(char* out, uint32_t cap) {
  if (!out || !cap) return;
  std::lock_guard lock(gTextMutex);
  snprintf(out, cap, "%s", gError.c_str());
}
RETROVA_EXPORT bool retrova_x360_is_running(void) { return gStage == kRunning; }
RETROVA_EXPORT bool retrova_x360_is_idle(void) {
  const int32_t stage = gStage;
  return !gBusy && (stage == kIdle || stage == kFailed);
}
RETROVA_EXPORT uint64_t retrova_x360_frame_number(void) { return gFrames; }

// Boutons : masque X_INPUT_GAMEPAD_* ; 0x10000 et 0x20000 = gâchettes gauche et droite
RETROVA_EXPORT void retrova_x360_set_button(uint32_t mask, bool down) {
  if (mask & 0x30000) {
    const uint32_t part = mask & 0x10000 ? 0x00FF : 0xFF00;
    if (down) gTriggers.fetch_or(part); else gTriggers.fetch_and(~part);
  } else if (down) gButtons.fetch_or(mask & 0xFFFF);
  else gButtons.fetch_and(~(mask & 0xFFFF));
  ++gPacket;
}
// Gâchettes analogiques (accélérateur des jeux de course) : de 0 à 1
RETROVA_EXPORT void retrova_x360_set_trigger(int32_t right, float value) {
  const uint32_t level = uint32_t(std::lround(std::clamp(value, 0.f, 1.f) * 255));
  uint32_t old = gTriggers;
  while (!gTriggers.compare_exchange_weak(old, right ? (old & 0x00FFu) | level << 8 : (old & 0xFF00u) | level)) {}
  ++gPacket;
}
// x et y de -1 à 1, y vers le bas
RETROVA_EXPORT void retrova_x360_set_stick(int32_t stick, float x, float y) {
  const auto axis = [](float v) { return int32_t(std::lround(std::clamp(v, -1.f, 1.f) * 32767)); };
  const int base = stick == 1 ? 2 : 0;
  gSticks[base] = axis(x);
  gSticks[base + 1] = axis(-y);
  ++gPacket;
}

RETROVA_EXPORT void retrova_x360_set_setting(const char* name, const char* value) {
  std::lock_guard lock(gSettingsMutex);
  gSettings[name ? name : ""] = value ? value : "";
}
// Appelée hors du fil principal. En jeu : la partie s'arrête un instant, le temps de changer ce qui peut l'être.
RETROVA_EXPORT void retrova_x360_commit_settings(void) {
  if (gStage != kRunning) return; // tout est relu au lancement
  dispatch_async(pause_queue(), ^{
    if (!title_live()) return;
    if (!gPauseApplied) pause_now();
    apply_settings(true);
    apply_antialiasing();
    if (!gPauseApplied) resume_now();
  });
  dispatch_async(pause_queue(), ^{ dispatch_async(dispatch_get_main_queue(), ^{ update_view_shape(); }); });
}

// Copie compressée d'un jeu (.iso ou dossier → .zar, relue en entier). Rend "" si tout va bien, sinon la raison.
RETROVA_EXPORT bool retrova_x360_compress(const char* source, const char* destination, bool (*progress)(void*, float), void* context, char* error, uint32_t cap) {
  std::string reason;
  bool ok = false;
  bool cancelled = false;
  try {
    const auto result = xe::vfs::ConvertPathToZar(source, destination,
        [&](const xe::vfs::ZarConversionProgress& p) {
          if (progress && p.total_bytes && !progress(context, float(double(p.bytes_written) / double(p.total_bytes)))) cancelled = true;
        },
        [&] { return cancelled; });
    if (!result.success) reason = result.storage_full ? "il n'y a plus assez de place libre" : result.error_message.empty() ? "conversion interrompue" : result.error_message;
    else ok = xe::vfs::ValidateZarArchive(destination, &reason);
  } catch (const std::exception& e) {
    reason = e.what();
  }
  if (!ok) std::remove(destination);
  if (error && cap) snprintf(error, cap, "%s", reason.c_str());
  return ok;
}
