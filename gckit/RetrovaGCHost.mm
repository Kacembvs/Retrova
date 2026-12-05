// Rétrova — hôte du moteur GameCube / Wii (Dolphin, version iPhone de DolphiniOS) dans l'app Rétrova.
//
// DolphiniOS prépare Dolphin dans ses services d'application et son coordinateur d'émulation, puis affiche
// sa propre interface. Ici, Rétrova garde la sienne : on reprend la même préparation (dossiers, réglages,
// manettes, JIT, rendu Metal) et on expose des fonctions C que l'app charge avec dlopen.
// Tout ce qui touche au cœur passe par la file « hôte » de DolphiniOS (DOLHostQueue), comme dans l'app d'origine.

#include <atomic>
#include <cmath>
#include <memory>
#include <mutex>
#include <string>
#include <variant>
#include <vector>

#import <AVFoundation/AVFoundation.h>
#import <Foundation/Foundation.h>
#import <MetalKit/MetalKit.h>
#import <UIKit/UIKit.h>
#include <mach/mach.h>
#include <sys/utsname.h>
#include <unistd.h>

#include "Common/CommonTypes.h"
#include "Common/Config/Config.h"
#include "Common/FileUtil.h"
#include "Common/IniFile.h"
#include "Common/MemoryUtil.h"
#include "Common/MsgHandler.h"
#include "Common/WindowSystemInfo.h"

#include "Core/Boot/Boot.h"
#include "Core/BootManager.h"
#include "Core/Config/GraphicsSettings.h"
#include "Core/Config/MainSettings.h"
#include "Core/Core.h"
#include "Core/DolphinAnalytics.h"
#include "Core/HW/GCPad.h"
#include "Core/HW/Wiimote.h"
#include "Core/Host.h"
#include "Core/State.h"
#include "Core/System.h"

#include "DiscIO/Blob.h"
#include "DiscIO/WIABlob.h"

#include "InputCommon/ControllerEmu/ControllerEmu.h"
#include "InputCommon/ControllerInterface/ControllerInterface.h"
#include "InputCommon/ControllerInterface/iOS/StateManager.h"
#include "InputCommon/InputConfig.h"

#include "UICommon/UICommon.h"

#include "VideoCommon/FrameDumper.h"
#include "VideoCommon/PerformanceMetrics.h"
#include "VideoCommon/Present.h"
#include "VideoCommon/VideoConfig.h"

#include "HostQueue.h"

#define RETROVA_EXPORT extern "C" __attribute__((visibility("default")))

static bool s_prepared = false;
static MTKView* s_view = nil;
static CAMetalLayer* s_layer = nil;
static float s_scale = 2.0f;
static std::mutex s_error_mutex;
static std::string s_last_error;

static void SetLastError(const std::string& message)
{
  std::lock_guard lock(s_error_mutex);
  s_last_error = message;
}

// MARK: JIT (même détection que DolphiniOS : débogueur attaché = StikDebug ; TXM selon l'appareil)

#define RETROVA_CS_OPS_STATUS 0
#define RETROVA_CS_DEBUGGED 0x10000000
extern "C" int csops(pid_t pid, unsigned int ops, void* useraddr, size_t usersize);

static bool ProcessIsDebugged()
{
  int flags = 0;
  if (csops(getpid(), RETROVA_CS_OPS_STATUS, &flags, sizeof(flags)) != 0)
    return false;
  return (flags & RETROVA_CS_DEBUGGED) != 0;
}

/// Numéro de modèle (« iPhone17,2 » → 17,2) pour savoir si la puce a le TXM (A15+ / M2+)
static double DeviceVersion(NSString* identifier, NSString* pattern)
{
  NSRegularExpression* regex = [NSRegularExpression regularExpressionWithPattern:pattern options:0 error:nil];
  NSTextCheckingResult* match = [regex firstMatchInString:identifier options:0 range:NSMakeRange(0, identifier.length)];
  if (!match || match.numberOfRanges < 3)
    return -1;
  NSString* major = [identifier substringWithRange:[match rangeAtIndex:1]];
  NSString* minor = [identifier substringWithRange:[match rangeAtIndex:2]];
  return major.doubleValue + minor.doubleValue / pow(10.0, minor.length);
}

static bool DeviceUsesTXM()
{
  struct utsname info;
  uname(&info);
  NSString* identifier = [NSString stringWithUTF8String:info.machine] ?: @"";
  if (@available(iOS 27.0, *))
    return ![identifier isEqualToString:@"iPad8,11"] && ![identifier isEqualToString:@"iPad8,12"];
  if (@available(iOS 26.0, *))
  {
    // Premiers appareils à TXM : iPhone14,2 et iPad14,5 (valeurs reprises de StikDebug / DolphiniOS)
    if ([identifier hasPrefix:@"iPad"])
      return DeviceVersion(identifier, @"iPad(\\d+),(\\d+)") >= 14.5;
    return DeviceVersion(identifier, @"iPhone(\\d+),(\\d+)") >= 14.2;
  }
  return false;
}

/// Zone mémoire « fastmem » de Dolphin : disponible si iOS accorde 16 Gio d'espace d'adresses
static bool FastmemAvailable()
{
  constexpr vm_size_t region = 0x400000000;
  vm_address_t address = 0;
  if (vm_allocate(mach_task_self(), &address, region, VM_FLAGS_ANYWHERE) != KERN_SUCCESS)
    return false;
  vm_deallocate(mach_task_self(), address, region);
  return true;
}

// MARK: Manettes

/// Profil tactile de DolphiniOS (Sys/Profiles/…/Touchscreen.ini) : les commandes de Rétrova arrivent par
/// le périphérique « iOS/0/Touchscreen » (GameCube) et « iOS/4/Touchscreen » (Wiimote + Nunchuk).
static void ImportTouchProfile(InputConfig* config)
{
  ControllerEmu::EmulatedController* controller = config->GetController(0);
  Common::IniFile ini;
  ini.Load(config->GetSysProfileDirectoryPath() + "Touchscreen.ini");
  controller->LoadConfig(ini.GetOrCreateSection("Profile"));
  controller->UpdateReferences(g_controller_interface);
  config->SaveConfig();
}

// MARK: Préparation

/// Prépare Dolphin une fois pour toutes (au premier lancement d'un jeu GameCube / Wii).
/// `user_dir` : dossier des données (Documents/GameCube) ; `sys_dir` : dossier Sys livré dans le framework.
RETROVA_EXPORT bool retrova_gc_prepare(const char* user_dir, const char* sys_dir)
{
  if (s_prepared)
    return true;

  // Le dossier Sys n'est pas à la racine de l'app mais dans le framework (voir patch_dolphin_kit.py)
  setenv("RETROVA_DOLPHIN_SYS", sys_dir, 1);
  const std::string user(user_dir);

  // Journal du moteur : Documents/Journaux/gc.log
  NSString* documents = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
  NSString* logs = [documents stringByAppendingPathComponent:@"Journaux"];
  [[NSFileManager defaultManager] createDirectoryAtPath:logs withIntermediateDirectories:YES attributes:nil error:nil];
  freopen([logs stringByAppendingPathComponent:@"gc.log"].UTF8String, "w", stderr);
  setvbuf(stderr, nullptr, _IONBF, 0);

  // Vue Metal où Dolphin dessine ; créée sur le fil principal (appel depuis l'app)
  s_view = [[MTKView alloc] init];
  s_view.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
  s_view.preferredFramesPerSecond = 120;
  s_view.backgroundColor = UIColor.blackColor;
  s_layer = (CAMetalLayer*)s_view.layer;
  s_scale = UIScreen.mainScreen.scale;

  [[AVAudioSession sharedInstance] setCategory:AVAudioSessionCategoryPlayback
                                          mode:AVAudioSessionModeDefault
                                       options:AVAudioSessionCategoryOptionMixWithOthers
                                         error:nil];

  const bool fastmem = FastmemAvailable();
  __block bool ok = true;
  DOLHostQueueRunSync(^{
    UICommon::SetUserDirectory(user);
    UICommon::CreateDirectories();
    UICommon::Init();

    // Les alertes du cœur ne bloquent pas l'émulation : elles vont au journal et à Rétrova
    Common::RegisterMsgAlertHandler([](const char* caption, const char* text, bool /*yes_no*/,
                                       Common::MsgType style) {
      fprintf(stderr, "Rétrova GC: [%s] %s\n", caption ? caption : "", text ? text : "");
      if (style == Common::MsgType::Critical || style == Common::MsgType::Warning)
        SetLastError(text ? text : "");
      // Pas de fenêtre de question : on poursuit, comme le choix par défaut de Dolphin
      return true;
    });

    Config::SetBase(Config::MAIN_GFX_BACKEND, "Metal");
    Config::SetBase(Config::MAIN_FASTMEM, fastmem);
    Config::SetBase(Config::MAIN_FASTMEM_ARENA, fastmem);

    WindowSystemInfo wsi;
    wsi.type = WindowSystemType::iOS;
    UICommon::InitControllers(wsi);
    ImportTouchProfile(Pad::GetConfig());
    ImportTouchProfile(Wiimote::GetConfig());

    // Nécessaire avant tout jeu Wii (rien n'est envoyé : statistiques désactivées à la compilation)
    DolphinAnalytics::Instance().ReportDolphinStart("ios");
    Config::Save();
  });
  fprintf(stderr, "Rétrova GC: user %s, sys %s, fastmem %d\n", user_dir, sys_dir, fastmem ? 1 : 0);
  s_prepared = ok;
  return ok;
}

RETROVA_EXPORT void* retrova_gc_game_view(void)
{
  return (__bridge void*)s_view;
}

// MARK: Démarrage / arrêt

/// Lance un jeu (.iso, .rvz, .gcz, .wbfs…). Le cœur tourne sur ses propres fils ; l'état se suit avec
/// retrova_gc_is_running / retrova_gc_is_idle.
RETROVA_EXPORT void retrova_gc_boot(const char* path)
{
  const std::string game(path);
  SetLastError("");
  const bool jit = ProcessIsDebugged();
  const bool txm = DeviceUsesTXM();
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INTERACTIVE, 0), ^{
    DOLHostQueueRunSync(^{
      WindowSystemInfo wsi;
      wsi.type = WindowSystemType::iOS;
      wsi.render_surface = (__bridge void*)s_layer;
      wsi.render_surface_scale = s_scale;

      if (jit)
      {
        if (@available(iOS 26, *))
          Common::SetJitType(txm ? Common::JitType::LuckTXM : Common::JitType::LuckNoTXM);
        else
          Common::SetJitType(Common::JitType::Legacy);
        Config::SetBase(Config::GFX_VERTEX_LOADER_TYPE, VertexLoaderType::Native);
        Common::AllocateExecutableMemoryRegion();
      }
      else
      {
        Config::SetBase(Config::GFX_VERTEX_LOADER_TYPE, VertexLoaderType::Software);
      }
      fprintf(stderr, "Rétrova GC: démarrage %s (JIT %d, TXM %d)\n", game.c_str(), jit ? 1 : 0, txm ? 1 : 0);

      auto& system = Core::System::GetInstance();
      std::unique_ptr<BootParameters> boot =
          BootParameters::GenerateFromFile(std::vector<std::string>{game}, BootSessionData());
      // Intro de la GameCube demandée sans le BIOS (IPL) de la région du jeu : Dolphin refuserait de
      // démarrer. On passe l'intro pour cette partie (le réglage du joueur reste inchangé).
      if (boot)
      {
        if (const auto* ipl = std::get_if<BootParameters::IPL>(&boot->parameters);
            ipl && ipl->disc && !File::Exists(ipl->path))
        {
          fprintf(stderr, "Rétrova GC: BIOS absent (%s), intro passée\n", ipl->path.c_str());
          Config::SetCurrent(Config::MAIN_SKIP_IPL, true);
          boot = BootParameters::GenerateFromFile(std::vector<std::string>{game}, BootSessionData());
        }
      }
      if (!boot || !BootManager::BootCore(system, std::move(boot), wsi))
        SetLastError("Le jeu n'a pas pu démarrer.");
    });
  });
}

/// Arrêt demandé comme dans DolphiniOS : le cœur s'arrête sur la file hôte, sans bloquer l'interface
RETROVA_EXPORT void retrova_gc_stop(void)
{
  Host_Message(HostMessageID::WMUserStop);
}

RETROVA_EXPORT void retrova_gc_set_paused(bool paused)
{
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
    DOLHostQueueRunSync(^{
      auto& system = Core::System::GetInstance();
      if (Core::IsRunning(system))
        Core::SetState(system, paused ? Core::State::Paused : Core::State::Running);
    });
  });
}

/// En jeu (lancé ou en pause)
RETROVA_EXPORT bool retrova_gc_is_running(void)
{
  const Core::State state = Core::GetState(Core::System::GetInstance());
  return state == Core::State::Running || state == Core::State::Paused;
}

/// Entièrement arrêté : un nouveau jeu peut démarrer
RETROVA_EXPORT bool retrova_gc_is_idle(void)
{
  return Core::GetState(Core::System::GetInstance()) == Core::State::Uninitialized;
}

/// Dernière erreur du cœur (vide s'il n'y en a pas)
RETROVA_EXPORT const char* retrova_gc_last_error(void)
{
  static std::string copy;
  std::lock_guard lock(s_error_mutex);
  copy = s_last_error;
  return copy.c_str();
}

// MARK: Commandes (types de boutons de DolphiniOS : ciface::iOS::ButtonType)

/// `controller` : 0 = manette GameCube, 4 = Wiimote (profils Touchscreen)
RETROVA_EXPORT void retrova_gc_set_button(int controller, int button, bool pressed)
{
  ciface::iOS::StateManager::GetInstance()->SetButtonPressed(controller, (ciface::iOS::ButtonType)button,
                                                              pressed);
}

RETROVA_EXPORT void retrova_gc_set_axis(int controller, int axis, float value)
{
  ciface::iOS::StateManager::GetInstance()->SetAxisValue(controller, (ciface::iOS::ButtonType)axis, value);
}

// MARK: États

static dispatch_queue_t StateQueue()
{
  static dispatch_queue_t queue = dispatch_queue_create("com.kacembvs.retrova.gc.states", DISPATCH_QUEUE_SERIAL);
  return queue;
}

RETROVA_EXPORT void retrova_gc_save_state(const char* path, void (*done)(bool ok, void* context), void* context)
{
  const std::string target(path);
  dispatch_async(StateQueue(), ^{
    __block bool started = false;
    unlink(target.c_str());
    DOLHostQueueRunSync(^{
      auto& system = Core::System::GetInstance();
      if (!Core::IsRunning(system))
        return;
      started = true;
      State::SaveAs(system, target, true);
    });
    const bool ok = started && File::Exists(target);
    dispatch_async(dispatch_get_main_queue(), ^{ if (done) done(ok, context); });
  });
}

RETROVA_EXPORT void retrova_gc_load_state(const char* path, void (*done)(bool ok, void* context), void* context)
{
  const std::string source(path);
  dispatch_async(StateQueue(), ^{
    __block bool ok = false;
    DOLHostQueueRunSync(^{
      auto& system = Core::System::GetInstance();
      if (!Core::IsRunning(system) || !File::Exists(source))
        return;
      State::LoadAs(system, source);
      ok = true;
    });
    dispatch_async(dispatch_get_main_queue(), ^{ if (done) done(ok, context); });
  });
}

/// Capture de l'image du jeu (PNG) au chemin donné, écrite par Dolphin à la prochaine image affichée
RETROVA_EXPORT void retrova_gc_request_screenshot(const char* path)
{
  const std::string target(path);
  unlink(target.c_str());
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
    DOLHostQueueRunSync(^{
      auto& system = Core::System::GetInstance();
      if (!Core::IsRunning(system) || !g_frame_dumper)
        return;
      const Core::CPUThreadGuard guard(system);
      g_frame_dumper->SaveScreenshot(target);
    });
  });
}

// MARK: Statistiques

RETROVA_EXPORT double retrova_gc_fps(void) { return g_perf_metrics.GetFPS(); }
RETROVA_EXPORT double retrova_gc_speed(void) { return g_perf_metrics.GetSpeed() * 100.0; }

// MARK: Réglages

/// Réglage de Dolphin choisi dans Rétrova. `system` : 0 = Dolphin.ini (Main), 1 = GFX.ini.
/// Dolphin garde ses valeurs sous forme de texte : un seul point d'entrée suffit pour tous les types.
RETROVA_EXPORT void retrova_gc_set_setting(int system, const char* section, const char* key, const char* value)
{
  // Comme l'app DolphiniOS : écrit directement (la configuration de Dolphin est protégée par ses verrous ;
  // passer par la file hôte pouvait bloquer l'écran si un réglage était changé en pleine partie)
  const Config::System target = system == 1 ? Config::System::GFX : Config::System::Main;
  Config::SetBase(Config::Info<std::string>{{target, section, key}, ""}, std::string(value));
}

/// Enregistre les réglages (le rendu suit tout seul les changements, même en jeu)
RETROVA_EXPORT void retrova_gc_apply_settings(void)
{
  Config::Save();
}

// MARK: Conversion en RVZ (format compressé sans perte de Dolphin)

/// Convertit `input` (.iso, .gcm, .wbfs, .gcz…) en RVZ dans `output`. `progress(fraction, context)` est
/// appelé régulièrement ; s'il renvoie false, la conversion s'arrête. Renvoie vrai si tout s'est bien passé.
/// Réglages de Dolphin conseillés pour l'archivage : Zstandard niveau 5, blocs de 128 Kio.
RETROVA_EXPORT bool retrova_gc_convert_rvz(const char* input, const char* output,
                                           bool (*progress)(float fraction, void* context), void* context)
{
  constexpr int compression_level = 5;
  constexpr int chunk_size = 0x20000;
  const std::string in(input), out(output);
  std::unique_ptr<DiscIO::BlobReader> reader = DiscIO::CreateBlobReader(in);
  if (!reader)
  {
    fprintf(stderr, "Rétrova GC: RVZ, lecture impossible de %s\n", input);
    return false;
  }
  const bool ok = DiscIO::ConvertToWIAOrRVZ(
      reader.get(), in, out, true, DiscIO::WIARVZCompressionType::Zstd, compression_level, chunk_size,
      [progress, context](const std::string&, float fraction) {
        return progress ? progress(fraction, context) : true;
      });
  if (!ok)
    unlink(out.c_str());
  return ok;
}

/// Vérifie qu'un RVZ redonne exactement le disque d'origine : on relit les deux en entier et on compare
RETROVA_EXPORT bool retrova_gc_verify_rvz(const char* original, const char* converted,
                                          bool (*progress)(float fraction, void* context), void* context)
{
  std::unique_ptr<DiscIO::BlobReader> a = DiscIO::CreateBlobReader(original);
  std::unique_ptr<DiscIO::BlobReader> b = DiscIO::CreateBlobReader(converted);
  if (!a || !b || a->GetDataSize() != b->GetDataSize())
    return false;
  constexpr u64 block = 4 * 1024 * 1024;
  std::vector<u8> x(block), y(block);
  const u64 size = a->GetDataSize();
  for (u64 offset = 0; offset < size; offset += block)
  {
    const u64 length = std::min(block, size - offset);
    if (!a->Read(offset, length, x.data()) || !b->Read(offset, length, y.data()))
      return false;
    if (memcmp(x.data(), y.data(), length) != 0)
      return false;
    if (progress && !progress(float(offset + length) / float(size), context))
      return false;
  }
  return true;
}
