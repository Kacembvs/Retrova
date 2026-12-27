// SPDX-License-Identifier: GPL-2.0-only
// Hôte Rétrova du moteur PS3 (ARMSX3 / RPCS3 pour iPhone). Remplace l'interface de l'app ARMSX3 et expose des
// fonctions C retrova_ps3_* que Rétrova résout par dlsym (Retrova/Emulator/PS3/PS3Kit.swift).
//
// Tous les appels au moteur passent par une seule file (l'interface du moteur refuse le fil principal).
// Son chargement prépare la zone JIT : le script universal.js de Rétrova doit être attaché AVANT dlopen.
#import <TargetConditionals.h>
#import <UIKit/UIKit.h>

#include "ios_frame.h"
#include "ios_host.h"
#include "ios_jit_dual_map.h"
#include "rpcs3_ios_abi.h"

#include <atomic>
#include <cmath>
#include <mutex>
#include <cstdlib>
#include <string>
#include <string_view>

#define RETROVA_EXPORT extern "C" __attribute__((used, visibility("default")))

// Titre du contenu lancé, tel que le moteur le lit (rpcs3_ios_abi_lifecycle.cpp)
namespace armsx3::bridge::abi_internal { std::string boot_serial(const std::string& content); }

// ---- Fonctions que le moteur attend de son interface ----
// Sons de l'interface du moteur et micro : Rétrova ne s'en sert pas (sa session audio reste la sienne).
extern "C" void armsx3_play_sound(const char*, float) {}
extern "C" int armsx3_audio_session_set_recording(int) { return 0; }

// PPUThread.cpp (patch_ps3_kit.py) : les réveils des SPU partent tout de suite, jamais remis à plus tard
extern std::atomic<bool> gRetrovaWakeNow;

namespace
{
	enum Stage : int32_t { kIdle = 0, kPreparing = 1, kFirmware = 2, kPackage = 3, kBooting = 4, kRunning = 5, kStopping = 6, kFailed = 7 };

	std::atomic<int32_t> gStage{kIdle};
	std::atomic<int32_t> gState{RPCS3_IOS_STATE_STOPPED};
	std::atomic<float> gProgress{0};
	std::atomic<uint64_t> gFlips{0};
	std::atomic<uint64_t> gVblanks{0};
	std::atomic<float> gFps{0};
	std::atomic<float> gVps{0};
	std::atomic<bool> gInitialized{false};
	std::atomic<bool> gCancelled{false};   // joueur parti pendant la préparation : le démarrage s'arrête à l'étape suivante
	std::atomic<bool> gStateBusy{false};   // sauvegarde ou chargement d'état : le moteur s'arrête et repart
	std::atomic<uint32_t> gButtons{0};
	std::atomic<uint32_t> gSticks{0x80808080u};  // lx, ly, rx, ry (128 = centre)

	std::mutex gTextMutex;
	std::string gError;
	std::string gConfig;     // configuration « produit » du moteur (écrite par prepare_host)
	std::string gContent;    // jeu lancé (EBOOT, dossier ou ISO), pour les états

	UIView* gView = nil;

	dispatch_queue_t core_queue()
	{
		static dispatch_queue_t q = dispatch_queue_create("com.kacembvs.retrova.ps3.core",
			dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INITIATED, 0));
		return q;
	}

	dispatch_queue_t input_queue()
	{
		static dispatch_queue_t q = dispatch_queue_create("com.kacembvs.retrova.ps3.input",
			dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INTERACTIVE, 0));
		return q;
	}

	void fail(const std::string& text)
	{
		{
			std::lock_guard lock(gTextMutex);
			gError = text;
		}
		gStage = kFailed;
		NSLog(@"[Retrova PS3] %s", text.c_str());
	}

	std::string status_text(Rpcs3IOS_Status status)
	{
		switch (status)
		{
		case RPCS3_IOS_STATUS_PATH_REJECTED: return "le fichier du jeu est introuvable.";
		case RPCS3_IOS_STATUS_BOOT_FAILED:
			return "le jeu n'a pas pu être lu. Il doit être déchiffré (ISO déchiffrée ou dossier contenant PS3_GAME), "
				"et un jeu PSN a besoin de sa licence .rap. Le détail est dans le journal du moteur.";
		case RPCS3_IOS_STATUS_JIT_UNAVAILABLE: return "le JIT n'a pas été préparé. Ferme Rétrova complètement, rouvre-la et relance le jeu PS3 en premier.";
		case RPCS3_IOS_STATUS_WRONG_STATE: return "le jeu précédent s'arrête encore. Réessaie dans un instant.";
		case RPCS3_IOS_STATUS_FIRMWARE_INVALID: return "PS3UPDAT.PUP n'est pas valide ou est incomplet. Télécharge-le à nouveau sur playstation.com.";
		case RPCS3_IOS_STATUS_FIRMWARE_WRITE_FAILED: return "le logiciel système PS3 n'a pas pu être écrit (espace libre insuffisant ?).";
		case RPCS3_IOS_STATUS_PKG_INVALID: return "ce .pkg est illisible ou incomplet.";
		case RPCS3_IOS_STATUS_PKG_UPDATE_MISMATCH: return "ce .pkg est une mise à jour : installe d'abord le jeu.";
		case RPCS3_IOS_STATUS_INSTALL_WRITE_FAILED: return "l'installation n'a pas pu être écrite (espace libre insuffisant ?).";
		case RPCS3_IOS_STATUS_RENDERER_DIED: return "le rendu graphique s'est arrêté. Ferme Rétrova complètement avant de relancer un jeu PS3.";
		case RPCS3_IOS_STATUS_JIT_EXHAUSTED: return "la zone JIT est pleine. Ferme Rétrova complètement avant de relancer un jeu PS3.";
		case RPCS3_IOS_STATUS_GAME_FATAL: return "le jeu s'est arrêté sur une erreur du moteur.";
		case RPCS3_IOS_STATUS_STOP_HUNG: return "le jeu ne s'arrête pas. Ferme Rétrova complètement.";
		default: return "erreur " + std::to_string(status) + " du moteur.";
		}
	}

	// File du moteur : suit l'état et les compteurs, lus ensuite sans attente depuis le fil principal
	void refresh()
	{
		static uint64_t lastFlips = 0, lastVblanks = 0;
		static CFTimeInterval lastTime = 0;
		int32_t state = RPCS3_IOS_STATE_STOPPED;
		if (gInitialized && Rpcs3IOS_GetState(&state) == RPCS3_IOS_STATUS_OK) gState = state;
		uint64_t vblanks = 0, flips = 0;
		if (gInitialized) Rpcs3IOS_GetFrameCounters(&vblanks, &flips);
		const CFTimeInterval now = CACurrentMediaTime();
		if (now - lastTime >= 0.9)
		{
			const double span = now - lastTime;
			gFps = flips >= lastFlips ? (flips - lastFlips) / span : 0;
			gVps = vblanks >= lastVblanks ? (vblanks - lastVblanks) / span : 0;
			lastFlips = flips; lastVblanks = vblanks; lastTime = now;
		}
		gFlips = flips; gVblanks = vblanks;
		const int32_t stage = gStage;
		if (stage == kBooting && (state == RPCS3_IOS_STATE_RUNNING || state == RPCS3_IOS_STATE_PAUSED)) gStage = kRunning;
		if (stage == kRunning && !gStateBusy)
		{
			int32_t halt = 0;
			if (Rpcs3IOS_GetHaltStatus(&halt) == RPCS3_IOS_STATUS_OK && halt != RPCS3_IOS_STATUS_OK)
				fail("Le jeu PS3 s'est arrêté : " + status_text(halt));
		}
	}

	void start_monitor()
	{
		static dispatch_once_t once;
		dispatch_once(&once, ^{
			// File à part : elle continue de lire l'état pendant qu'un long appel (firmware, états) occupe celle du moteur
			static dispatch_queue_t q = dispatch_queue_create("com.kacembvs.retrova.ps3.monitor", DISPATCH_QUEUE_SERIAL);
			static dispatch_source_t timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, q);
			dispatch_source_set_timer(timer, DISPATCH_TIME_NOW, NSEC_PER_SEC / 5, NSEC_PER_SEC / 20);
			dispatch_source_set_event_handler(timer, ^{ refresh(); });
			dispatch_resume(timer);
		});
	}

	// File du moteur. Une seule fois par session.
	bool initialize()
	{
		if (gInitialized) return true;
		char config[1024] = {0};
		const int32_t host = armsx3_ios_prepare_host(config, sizeof(config));
		if (host != 0) { fail("Le moteur PS3 n'a pas pu préparer ses dossiers (erreur " + std::to_string(host) + ")."); return false; }
		NSString* logs = [NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject
			stringByAppendingPathComponent:@"Journaux"];
		[NSFileManager.defaultManager createDirectoryAtPath:logs withIntermediateDirectories:YES attributes:nil error:nil];
		Rpcs3IOS_DiagStart(logs.fileSystemRepresentation, 0);
		const Rpcs3IOS_Status status = Rpcs3IOS_Initialize();
		if (status != RPCS3_IOS_STATUS_OK) { fail("Le moteur PS3 n'a pas démarré : " + status_text(status)); return false; }
		gConfig = config;
		gInitialized = true;
		start_monitor();
		return true;
	}

	std::string firmware_version()
	{
		char version[64] = {0};
		return Rpcs3IOS_GetFirmwareVersion(version, sizeof(version)) == RPCS3_IOS_STATUS_OK ? version : "";
	}

	bool install_firmware(const std::string& pup)
	{
		if (gCancelled) return false;
		gStage = kFirmware;
		gProgress = 0;
		const Rpcs3IOS_Status status = Rpcs3IOS_InstallFirmware(pup.c_str(), [](void*, uint32_t done, uint32_t total) {
			gProgress = total ? float(done) / float(total) : 0;
		}, nullptr);
		if (status != RPCS3_IOS_STATUS_OK) { fail("Logiciel système PS3 : " + status_text(status)); return false; }
		return true;
	}

	// Jeu PSN (.pkg) : installé une fois dans le disque dur virtuel, avec les licences .rap posées à côté
	std::string install_package(NSString* pkg)
	{
		NSString* home = [NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject
			stringByAppendingPathComponent:@"rpcs3"];
		NSString* indexPath = [home stringByAppendingPathComponent:@"retrova-pkg.plist"];
		NSMutableDictionary* index = [NSMutableDictionary dictionaryWithContentsOfFile:indexPath] ?: [NSMutableDictionary dictionary];
		char hdd[1024] = {0};
		Rpcs3IOS_GetHdd0Dir(hdd, sizeof(hdd));
		NSString* disk = @(hdd);
		NSString* (^eboot)(NSString*) = ^NSString*(NSString* title) {
			return [NSString stringWithFormat:@"%@game/%@/USRDIR/EBOOT.BIN", disk, title];
		};
		NSString* folder = pkg.stringByDeletingLastPathComponent;
		NSString* known = index[pkg.lastPathComponent];
		if (![known isKindOfClass:NSString.class] || ![NSFileManager.defaultManager fileExistsAtPath:eboot(known)])
		{
			if (gCancelled) return {};
			gStage = kPackage;
			gProgress = 0;
			const char* path = pkg.fileSystemRepresentation;
			char title[64] = {0};
			const Rpcs3IOS_Status status = Rpcs3IOS_InstallPkg(&path, 1, [](void*, uint32_t, uint32_t permille) {
				gProgress = permille / 1000.f;
			}, nullptr, title, sizeof(title));
			if (status != RPCS3_IOS_STATUS_OK) { fail("Installation du jeu PS3 : " + status_text(status)); return {}; }
			known = @(title);
			index[pkg.lastPathComponent] = known;
			[index writeToFile:indexPath atomically:YES];
		}
		for (NSString* name in [NSFileManager.defaultManager contentsOfDirectoryAtPath:folder error:nil])
			if ([name.pathExtension.lowercaseString isEqualToString:@"rap"])
				Rpcs3IOS_InstallLicence([folder stringByAppendingPathComponent:name].fileSystemRepresentation, nullptr);
		return eboot(known).fileSystemRepresentation;
	}

	// Correction des objets qui clignotent dans Call of Duty 3 (RPCS3 #17171, #17010, toujours ouvert sur PC), choisie
	// dans les réglages PlayStation 3 : 0 = aucune, 1 à 3 = de plus en plus stricte. Lue au lancement du jeu.
	int gFlickerFix = 1;
	const char* const kFlickerFixKey = "Retrova@@Call of Duty 3 Flicker Fix";

	// Correctifs de jeux livrés avec ARMSX3 (blocages, collisions, images lentes) : l'app d'origine les installe dans son
	// interface, que Rétrova n'a pas. Seuls ceux du jeu lancé sont mis en route, ou coupés si le joueur n'en veut pas.
	bool gGameFixes = true;
	const char* const kGameFixesKey = "Retrova@@Game Fixes";

	void apply_game_patches(const std::string& serial)
	{
		NSString* folder = [NSBundle.mainBundle.privateFrameworksPath stringByAppendingPathComponent:@"ARMSX3Kit.framework"];
		static bool written = false;
		if (!written)
		{
			NSString* yaml = [NSString stringWithContentsOfFile:[folder stringByAppendingPathComponent:@"game-patches.yml"]
			                                           encoding:NSUTF8StringEncoding error:nil];
			const Rpcs3IOS_Status status = yaml ? Rpcs3IOS_PatchesWrite("armsx3_patch.yml", yaml.UTF8String) : RPCS3_IOS_STATUS_NULL_ARGUMENT;
			if (status != RPCS3_IOS_STATUS_OK) { NSLog(@"[Retrova PS3] correctifs de jeux non installés (%d)", status); return; }
			written = true;
		}
		NSString* list = [NSString stringWithContentsOfFile:[folder stringByAppendingPathComponent:@"game-patches.tsv"]
		                                           encoding:NSUTF8StringEncoding error:nil];
		int applied = 0;
		for (NSString* line in [list componentsSeparatedByString:@"\n"])
		{
			NSArray<NSString*>* f = [line componentsSeparatedByString:@"\t"];
			if (f.count != 4 || serial != f[2].UTF8String) continue;
			const Rpcs3IOS_Status status = Rpcs3IOS_PatchSetEnabled(f[0].UTF8String, f[1].UTF8String, f[2].UTF8String, f[3].UTF8String, gGameFixes ? 1 : 0);
			if (status == RPCS3_IOS_STATUS_OK) applied++;
			else NSLog(@"[Retrova PS3] correctif « %@ » refusé (%d)", f[1], status);
		}
		NSLog(@"[Retrova PS3] %d correctif(s) %s pour %s", applied, gGameFixes ? "actifs" : "coupés", serial.c_str());
	}

	void apply_title_fixes(const std::string& content)
	{
		static NSSet<NSString*>* const callOfDuty3 = [NSSet setWithArray:@[
			@"BLES00016", @"BLES00017", @"BLES00021", @"BLJM60027", @"BLUS30012", @"BLKS20006"]];
		struct step { int level; const char* path; const char* value; };
		static const step steps[] = {
			// 1 : anticrénelage coupé (conseil du wiki de RPCS3) ; les réveils immédiats sont dans gRetrovaWakeNow
			{1, "Video@@MSAA", "Disabled"},
			// 2 : les SPU attendent leurs données sans s'endormir
			{2, "Core@@Disable SPU GETLLAR Spin Optimization", "true"},
			{2, "Core@@SPU Reservation Busy Waiting Enabled", "true"},
			// 3 : échanges mémoire stricts entre PPU, SPU et RSX
			{3, "Core@@Accurate SPU DMA", "true"},
			{3, "Core@@Accurate RSX reservation access", "true"},
			{3, "Core@@Accurate PPU 128-byte Reservation Op Max Length", "-1"},
			{3, "Video@@Write Color Buffers", "true"},
			// Essayés dans le build 281, sans effet : retirés de la configuration du jeu
			{99, "Video@@Disable Asynchronous Memory Manager", ""},
			{99, "Video@@Disable Vertex Cache", ""},
		};
		const std::string serial = armsx3::bridge::abi_internal::boot_serial(content);
		apply_game_patches(serial);
		const bool fix = [callOfDuty3 containsObject:@(serial.c_str())];
		gRetrovaWakeNow.store(fix && gFlickerFix >= 1);
		NSLog(@"[Retrova PS3] jeu %s, correction %d", serial.c_str(), fix ? gFlickerFix : 0);
		if (!fix) return;
		for (const step& s : steps)
		{
			int32_t live = 0;
			// Hors du niveau choisi : le jeu reprend le réglage du joueur
			const Rpcs3IOS_Status status = s.level <= gFlickerFix
				? Rpcs3IOS_SettingsSet(serial.c_str(), s.path, s.value, gConfig.c_str(), &live)
				: Rpcs3IOS_SettingsReset(serial.c_str(), &s.path, 1, gConfig.c_str(), &live);
			if (status != RPCS3_IOS_STATUS_OK) NSLog(@"[Retrova PS3] réglage %s refusé (%d)", s.path, status);
		}
	}

	void send_pad()
	{
		const uint32_t b = gButtons, s = gSticks;
		dispatch_async(input_queue(), ^{
			if (!gInitialized) return;
			const auto held = [b](int i) { return (b >> i) & 1u ? uint8_t(255) : uint8_t(0); };
			Rpcs3IOS_SetPadState(b, uint8_t(s), uint8_t(s >> 8), uint8_t(s >> 16), uint8_t(s >> 24),
				held(RPCS3_IOS_PAD_BUTTON_L2), held(RPCS3_IOS_PAD_BUTTON_R2));
		});
	}

	// Un état garde l'extension de sa compression : elle est relue dans l'en-tête du fichier
	std::string state_extension(NSString* path)
	{
		NSFileHandle* file = [NSFileHandle fileHandleForReadingAtPath:path];
		NSData* head = [file readDataUpToLength:4 error:nil];
		[file closeFile];
		const auto* p = static_cast<const uint8_t*>(head.bytes);
		if (head.length >= 4 && p[0] == 0x28 && p[1] == 0xB5 && p[2] == 0x2F && p[3] == 0xFD) return ".zst";
		if (head.length >= 2 && p[0] == 0x1F && p[1] == 0x8B) return ".gz";
		return "";
	}

	NSString* slots_folder()
	{
		std::string content;
		{
			std::lock_guard lock(gTextMutex);
			content = gContent;
		}
		const std::string serial = armsx3::bridge::abi_internal::boot_serial(content);
		char dir[1024] = {0};
		if (serial.empty() || Rpcs3IOS_GetSaveStateDir(serial.c_str(), dir, sizeof(dir)) != RPCS3_IOS_STATUS_OK) return nil;
		return [@(dir) stringByAppendingPathComponent:@"armsx3_slots"];
	}

	bool copy_replacing(NSString* from, NSString* to)
	{
		NSFileManager* fm = NSFileManager.defaultManager;
		[fm createDirectoryAtPath:to.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil];
		NSString* temp = [to stringByAppendingString:@".partiel"];
		[fm removeItemAtPath:temp error:nil];
		if (![fm copyItemAtPath:from toPath:temp error:nil]) return false;
		[fm removeItemAtPath:to error:nil];
		return [fm moveItemAtPath:temp toPath:to error:nil];
	}

	constexpr uint32_t kSaveSlot = 9;   // emplacements du moteur réservés à Rétrova, qui garde ses propres états
}

// ---- Interface appelée par Rétrova ----

// Vue Metal du jeu (fil principal) ; elle reste celle du moteur pendant toute la session
RETROVA_EXPORT void* retrova_ps3_game_view(void)
{
	if (!NSThread.isMainThread) return nullptr;
	if (!gView)
	{
		void* raw = armsx3::ios_frame::make_view();
		if (!raw) return nullptr;
		gView = (__bridge_transfer UIView*)raw;
		armsx3::ios_frame::attach_view((__bridge void*)gView);
		armsx3::ios_frame::install_lifecycle_observers();
	}
	return (__bridge void*)gView;
}

// Zone JIT préparée au chargement ? `reason` décrit ce qui a été obtenu (message et journal).
RETROVA_EXPORT bool retrova_ps3_jit_ready(char* reason, uint32_t cap)
{
	__block int32_t status = 0, state = RPCS3_IOS_JIT_OFF;
	__block std::string word;
	// Pas de dispatch_sync ici : il exécute le bloc sur le fil appelant (le principal), que le moteur refuse
	dispatch_semaphore_t answered = dispatch_semaphore_create(0);
	dispatch_async(core_queue(), ^{
		char text[64] = {0};
		status = Rpcs3IOS_GetJitState(&state, text, sizeof(text));
		word = text;
		dispatch_semaphore_signal(answered);
	});
	dispatch_semaphore_wait(answered, DISPATCH_TIME_FOREVER);

	utils::jit_dual_map_report map{};
	utils::jit_dual_map_report_pool(utils::jit_pool::asmjit_arena, &map);
	const bool walked = map.script_outcome && std::string_view(map.script_outcome) == "finished" && map.script_pages_ok > 0;
	if (reason && cap)
	{
		snprintf(reason, cap, "%s, réponse %d, script %s, pages %lld/%lld refusées, %lld ms, limite %lld",
			word.empty() ? "aucune raison" : word.c_str(), status, map.script_outcome ? map.script_outcome : "?",
			map.script_pages_ok, map.script_pages_refused, map.script_elapsed_ms, map.script_budget_hit);
	}
	// Sans pages préparées, le premier code compilé fermerait l'app : on préfère un message
	return state == RPCS3_IOS_JIT_ON && walked;
}

RETROVA_EXPORT void retrova_ps3_boot(const char* gamePath, const char* pupPath)
{
	NSString* game = @(gamePath ?: "");
	const std::string pup = pupPath ?: "";
	{
		std::lock_guard lock(gTextMutex);
		gError.clear();
	}
	gCancelled = false;
	gStage = kPreparing;
	gProgress = 0;
	dispatch_async(core_queue(), ^{
		if (gCancelled || !initialize()) return;
		if (firmware_version().empty())
		{
			if (pup.empty()) { fail("Le logiciel système de la PS3 (PS3UPDAT.PUP) n'est pas installé."); return; }
			if (!install_firmware(pup)) return;
		}
		std::string content = game.fileSystemRepresentation;
		if ([game.pathExtension.lowercaseString isEqualToString:@"pkg"])
		{
			content = install_package(game);
			if (content.empty()) return;
		}
		// Joueur parti pendant l'installation : on ne démarre pas un jeu que personne ne regarde
		if (gCancelled) return;
		{
			std::lock_guard lock(gTextMutex);
			gContent = content;
		}
		apply_title_fixes(content);
		gStage = kBooting;
		const Rpcs3IOS_Status status = Rpcs3IOS_Boot(content.c_str(), gConfig.empty() ? nullptr : gConfig.c_str());
		if (status != RPCS3_IOS_STATUS_OK) fail("Le jeu PS3 ne démarre pas : " + status_text(status));
	});
}

RETROVA_EXPORT void retrova_ps3_stop(void)
{
	gCancelled = true;
	if (gStage.exchange(kStopping) == kIdle) { gStage = kIdle; return; }
	gButtons = 0;
	gSticks = 0x80808080u;
	dispatch_async(core_queue(), ^{
		if (!gInitialized) { gStage = kIdle; return; }
		gStage = kStopping;   // un démarrage en cours a pu changer l'étape entre-temps
		const Rpcs3IOS_Status status = Rpcs3IOS_Stop();
		int32_t state = 0;
		for (int i = 0; status == RPCS3_IOS_STATUS_OK && i < 200; i++)
		{
			if (Rpcs3IOS_GetState(&state) == RPCS3_IOS_STATUS_OK && state == RPCS3_IOS_STATE_STOPPED) break;
			usleep(50 * 1000);
		}
		if (state == RPCS3_IOS_STATE_STOPPED) { gState = state; gStage = kIdle; }
		else fail("Le jeu PS3 précédent ne s'est pas arrêté : " + status_text(status == RPCS3_IOS_STATUS_OK ? RPCS3_IOS_STATUS_STOP_HUNG : status));
	});
}

RETROVA_EXPORT void retrova_ps3_set_paused(bool paused)
{
	dispatch_async(core_queue(), ^{
		if (!gInitialized) return;
		if (paused) Rpcs3IOS_Pause(); else Rpcs3IOS_Resume();
	});
}

RETROVA_EXPORT int32_t retrova_ps3_stage(float* progress)
{
	if (progress) *progress = gProgress;
	return gStage;
}

RETROVA_EXPORT void retrova_ps3_last_error(char* out, uint32_t cap)
{
	if (!out || !cap) return;
	std::lock_guard lock(gTextMutex);
	snprintf(out, cap, "%s", gError.c_str());
}

RETROVA_EXPORT bool retrova_ps3_is_running(void) { return gStage == kRunning; }
RETROVA_EXPORT bool retrova_ps3_is_idle(void)
{
	const int32_t stage = gStage;
	return stage == kIdle || (stage == kFailed && gState == RPCS3_IOS_STATE_STOPPED);
}
// Images présentées à l'écran, messages de compilation du moteur compris
RETROVA_EXPORT uint64_t retrova_ps3_frame_number(void) { return armsx3::ios_frame::g_flip_count.load(); }
RETROVA_EXPORT float retrova_ps3_fps(void) { return gFps; }
RETROVA_EXPORT float retrova_ps3_speed(void) { return gVps / 60.f * 100.f; }

// Boutons dans l'ordre du moteur (RPCS3_IOS_PAD_BUTTON_*)
RETROVA_EXPORT void retrova_ps3_set_button(int32_t button, bool down)
{
	if (button < 0 || button > RPCS3_IOS_PAD_BUTTON_PS) return;
	if (down) gButtons.fetch_or(1u << button); else gButtons.fetch_and(~(1u << button));
	send_pad();
}

// x et y de -1 à 1, y vers le bas
RETROVA_EXPORT void retrova_ps3_set_stick(int32_t stick, float x, float y)
{
	const auto axis = [](float v) { return uint32_t(lroundf((fminf(fmaxf(v, -1.f), 1.f) + 1.f) * 127.5f)); };
	const uint32_t pair = axis(x) | (axis(y) << 8);
	const uint32_t shift = stick == 1 ? 16 : 0;
	uint32_t old = gSticks;
	while (!gSticks.compare_exchange_weak(old, (old & ~(0xFFFFu << shift)) | (pair << shift))) {}
	send_pad();
}

// Détecteur de mouvement (SIXAXIS), en unités du moteur : 0 à 1023, repos 512, 399, 512, 512
RETROVA_EXPORT void retrova_ps3_set_motion(uint16_t x, uint16_t y, uint16_t z, uint16_t yaw)
{
	dispatch_async(input_queue(), ^{
		if (gInitialized) Rpcs3IOS_SetPlayerMotion(0, x, y, z, yaw);
	});
}

// « Section@@Réglage » du moteur ; appliqué tout de suite quand il le permet, sinon au prochain lancement
RETROVA_EXPORT void retrova_ps3_set_setting(const char* path, const char* value)
{
	const std::string key = path ?: "", text = value ?: "";
	dispatch_async(core_queue(), ^{
		if (key == kGameFixesKey) { gGameFixes = text == "true"; return; }
		if (key == kFlickerFixKey) { gFlickerFix = std::atoi(text.c_str()); return; }
		if (!initialize()) return;
		int32_t live = 0;
		const Rpcs3IOS_Status status = Rpcs3IOS_SettingsSet("", key.c_str(), text.c_str(), gConfig.c_str(), &live);
		if (status != RPCS3_IOS_STATUS_OK) NSLog(@"[Retrova PS3] réglage %s = %s refusé (%d)", key.c_str(), text.c_str(), status);
	});
}

typedef void (*RetrovaPS3Done)(bool ok, void* context);
typedef void (*RetrovaPS3Image)(const void* png, size_t size, void* context);

RETROVA_EXPORT void retrova_ps3_save_state(const char* path, RetrovaPS3Done done, void* context)
{
	NSString* destination = @(path);
	dispatch_async(core_queue(), ^{
		bool ok = false;
		gStateBusy = true;
		char name[256] = {0};
		// Le moteur s'arrête pour écrire l'état, puis reprend tout seul la partie à partir de lui
		if (Rpcs3IOS_SaveStateToSlot(kSaveSlot, 1, name, sizeof(name)) == RPCS3_IOS_STATUS_OK)
		{
			NSString* folder = slots_folder();
			for (NSString* extension in @[@"", @".zst", @".gz"])
			{
				NSString* file = [folder stringByAppendingPathComponent:[NSString stringWithFormat:@"slot%u.SAVESTAT%@", kSaveSlot, extension]];
				if (folder && [NSFileManager.defaultManager fileExistsAtPath:file]) { ok = copy_replacing(file, destination); break; }
			}
		}
		gStateBusy = false;
		dispatch_async(dispatch_get_main_queue(), ^{ if (done) done(ok, context); });
	});
}

RETROVA_EXPORT void retrova_ps3_load_state(const char* path, RetrovaPS3Done done, void* context)
{
	NSString* source = @(path);
	dispatch_async(core_queue(), ^{
		bool ok = false;
		gStateBusy = true;
		// Le moteur ne lit que ses propres dossiers : l'état de Rétrova y est recopié le temps du chargement
		if (NSString* folder = slots_folder())
		{
			NSString* file = [folder stringByAppendingPathComponent:
				[NSString stringWithFormat:@"retrova.SAVESTAT%s", state_extension(source).c_str()]];
			std::string content;
			{
				std::lock_guard lock(gTextMutex);
				content = gContent;
			}
			if (copy_replacing(source, file))
				ok = Rpcs3IOS_LoadState(file.fileSystemRepresentation, content.c_str(), gConfig.empty() ? nullptr : gConfig.c_str()) == RPCS3_IOS_STATUS_OK;
		}
		gStateBusy = false;
		dispatch_async(dispatch_get_main_queue(), ^{ if (done) done(ok, context); });
	});
}

// Image du jeu en PNG ; à demander pendant que le jeu tourne (en pause, le moteur ne présente plus rien)
RETROVA_EXPORT void retrova_ps3_capture(RetrovaPS3Image done, void* context)
{
	dispatch_async(core_queue(), ^{
		CFDataRef png = nullptr;
		if (gInitialized && gStage == kRunning)
		{
			Rpcs3IOS_CaptureScreenshot([](void* target, const uint8_t* rgba, uint32_t width, uint32_t height) {
				CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
				CGContextRef bitmap = CGBitmapContextCreate(const_cast<uint8_t*>(rgba), width, height, 8, size_t(width) * 4, space,
					uint32_t(kCGImageAlphaNoneSkipLast) | uint32_t(kCGBitmapByteOrder32Big));
				if (CGImageRef image = bitmap ? CGBitmapContextCreateImage(bitmap) : nullptr)
				{
					*static_cast<CFDataRef*>(target) = static_cast<CFDataRef>(CFBridgingRetain(UIImagePNGRepresentation([UIImage imageWithCGImage:image])));
					CGImageRelease(image);
				}
				if (bitmap) CGContextRelease(bitmap);
				CGColorSpaceRelease(space);
			}, &png);
		}
		NSData* data = CFBridgingRelease(png);
		dispatch_async(dispatch_get_main_queue(), ^{ if (done) done(data.bytes, data.length, context); });
	});
}
