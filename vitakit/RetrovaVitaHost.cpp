// SPDX-License-Identifier: GPL-2.0-or-later
// Hôte Rétrova du moteur PS Vita (Hinoki, basé sur Vita3K). Remplace l'interface de l'app Hinoki et expose des
// fonctions C retrova_vita_* que Rétrova résout par dlsym (Retrova/Emulator/Vita/VitaKit.swift).
//
// Un seul fil, à nous, fait tout ce que Hinoki fait sur le fil principal : préparation du JIT, installation, partie.
// SDL ne sert qu'au son, aux capteurs et à une manette virtuelle ; l'image va dans la couche Metal de notre vue.
#define SDL_MAIN_HANDLED
#include "RetrovaVitaPlatform.h"

#include <archive.h>
#include <ios/controls/virtual_pad.h>
#include <ios/crash_report.h>
#include <ios/jit/ios_jit.h>

#include <app/functions.h>
#include <app/session_controller.h>
#include <audio/state.h>
#include <config/functions.h>
#include <config/settings.h>
#include <config/state.h>
#include <cpu/functions.h>
#include <ctrl/functions.h>
#include <ctrl/state.h>
#include <dialog/state.h>
#include <display/state.h>
#include <emuenv/app_launch_request.h>
#include <emuenv/state.h>
#include <ime/functions.h>
#include <io/state.h>
#include <kernel/state.h>
#include <mem/functions.h>
#include <modules/module_parent.h>
#include <motion/event_handler.h>
#include <motion/functions.h>
#include <packages/functions.h>
#include <packages/license.h>
#include <packages/pkg.h>
#include <packages/sfo.h>
#include <renderer/frame_host.h>
#include <renderer/functions.h>
#include <renderer/state.h>
#include <renderer/vulkan/device_lost.h>
#include <savestate/savestate.h>
#include <touch/functions.h>
#include <touch/state.h>
#include <util/compressed_file.h>
#include <util/fs.h>
#include <util/gpu_memory.h>
#include <util/log.h>
#include <util/most_wanted.h>
#include <util/string_utils.h>

#include <SDL3/SDL.h>
#include <SDL3/SDL_main.h>
#include <fmt/format.h>
#include <spdlog/spdlog.h>

#include <vulkan/vulkan_core.h>

#include <dispatch/dispatch.h>
#include <os/proc.h>
#include <pthread.h>
#include <sys/resource.h>

#include <algorithm>
#include <atomic>
#include <chrono>
#include <condition_variable>
#include <cstdlib>
#include <cstring>
#include <deque>
#include <fstream>
#include <functional>
#include <map>
#include <memory>
#include <mutex>
#include <optional>
#include <string>
#include <thread>
#include <vector>

#define RETROVA_EXPORT extern "C" __attribute__((used, visibility("default")))

extern "C" VKAPI_ATTR PFN_vkVoidFunction VKAPI_CALL vkGetInstanceProcAddr(VkInstance instance, const char *name);
extern "C" int v3k_game_speed(void);
extern "C" void v3k_set_game_speed(int percent);

typedef void (*RetrovaVitaDone)(bool ok, void *context);
typedef void (*RetrovaVitaImage)(const void *png, size_t size, void *context);

namespace {

enum Stage : int32_t { kIdle = 0, kPreparing = 1, kFirmware = 2, kPackage = 3, kBooting = 4, kRunning = 5, kStopping = 6, kFailed = 7 };

std::atomic<int32_t> gStage{ kIdle };
std::atomic<float> gProgress{ 0 };
std::atomic<uint64_t> gFrames{ 0 }; // images du jeu depuis le chargement du moteur, jamais remis à zéro
std::atomic<float> gFps{ 0 };
std::atomic<bool> gStop{ false };
std::atomic<bool> gSessionAlive{ false };
std::atomic<int> gSpeed{ 100 };
std::atomic<bool> gRearButtons{ true };

std::mutex gTextMutex;
std::string gError;

std::unique_ptr<EmuEnvState> gEmu;
app::AppSessionController *gSession = nullptr; // fil du moteur seulement
bool gPaused = false; // idem
std::atomic<bool> gPausedShared{ false };

struct PendingState {
    std::string path;
    RetrovaVitaDone done = nullptr;
    void *context = nullptr;
};
std::optional<PendingState> gRestore; // fil du moteur
std::map<std::string, std::string> gSettings; // fil du moteur

// ---- Fil du moteur ----
std::mutex gTaskMutex;
std::condition_variable gTaskReady;
std::deque<std::function<void()>> gTasks;

bool take_task(std::function<void()> &task) {
    std::lock_guard lock(gTaskMutex);
    if (gTasks.empty())
        return false;
    task = std::move(gTasks.front());
    gTasks.pop_front();
    return true;
}

void *engine_thread(void *) {
    pthread_setname_np("Retrova Vita");
    pthread_set_qos_class_self_np(QOS_CLASS_USER_INTERACTIVE, 0);
    for (;;) {
        std::function<void()> task;
        {
            std::unique_lock lock(gTaskMutex);
            gTaskReady.wait(lock, [] { return !gTasks.empty(); });
            task = std::move(gTasks.front());
            gTasks.pop_front();
        }
        task();
    }
    return nullptr;
}

void post(std::function<void()> task) {
    static std::once_flag once;
    std::call_once(once, [] {
        pthread_attr_t attributes;
        pthread_attr_init(&attributes);
        pthread_attr_setstacksize(&attributes, 8 * 1024 * 1024);
        pthread_attr_setdetachstate(&attributes, PTHREAD_CREATE_DETACHED);
        pthread_t thread;
        pthread_create(&thread, &attributes, engine_thread, nullptr);
        pthread_attr_destroy(&attributes);
    });
    {
        std::lock_guard lock(gTaskMutex);
        gTasks.push_back(std::move(task));
    }
    gTaskReady.notify_one();
}

void answer(RetrovaVitaDone done, bool ok, void *context) {
    if (!done)
        return;
    dispatch_async(dispatch_get_main_queue(), ^{ done(ok, context); });
}

void fail(const std::string &text) {
    {
        std::lock_guard lock(gTextMutex);
        gError = text;
    }
    gStage = kFailed;
    retrova::log(text);
    if (gEmu)
        LOG_ERROR("Retrova: {}", text);
}

// ---- Image ----
class VitaFrameHost final : public renderer::FrameHost, public renderer::VulkanSurfaceProvider {
public:
    renderer::DisplayHandle handle() const override { return {}; }
    const renderer::VulkanSurfaceProvider *vulkan_surface_provider() const override { return this; }
    std::vector<const char *> instance_extensions() const override { return { "VK_KHR_surface", "VK_EXT_metal_surface" }; }

    VkSurfaceKHR create_surface(VkInstance instance) const override {
        // VkMetalSurfaceCreateInfoEXT, sans l'en-tête Metal de Vulkan (il tire ceux d'Apple)
        struct {
            VkStructureType sType;
            const void *pNext;
            VkFlags flags;
            const void *pLayer;
        } info{ VK_STRUCTURE_TYPE_METAL_SURFACE_CREATE_INFO_EXT, nullptr, 0, retrova::metal_layer() };
        using Create = VkResult(VKAPI_PTR *)(VkInstance, const void *, const VkAllocationCallbacks *, VkSurfaceKHR *);
        const auto create = reinterpret_cast<Create>(vkGetInstanceProcAddr(instance, "vkCreateMetalSurfaceEXT"));
        VkSurfaceKHR surface = VK_NULL_HANDLE;
        if (!create || !info.pLayer || create(instance, &info, nullptr, &surface) != VK_SUCCESS) {
            LOG_ERROR("Retrova: vkCreateMetalSurfaceEXT failed");
            return VK_NULL_HANDLE;
        }
        return surface;
    }

    void destroy_surface(VkInstance instance, VkSurfaceKHR surface) const override {
        const auto destroy = reinterpret_cast<PFN_vkDestroySurfaceKHR>(vkGetInstanceProcAddr(instance, "vkDestroySurfaceKHR"));
        if (destroy && surface)
            destroy(instance, surface, nullptr);
    }

    int drawable_width() const override { return retrova::drawable_width(); }
    int drawable_height() const override { return retrova::drawable_height(); }
    std::vector<std::string> font_dirs() const override { return { "/System/Library/Fonts/" }; }
    void *metal_layer() const override { return retrova::metal_layer(); }
};

// ---- Réglages ----
bool truthy(const std::string &value) { return value == "true" || value == "1" || value == "on"; }

void apply_settings_to(Config &cfg) {
    auto &cc = cfg.current_config;
    std::string filter = "Bilinear", enhance = "none";
    for (const auto &[key, value] : gSettings) {
        const bool on = truthy(value);
        const int number = std::atoi(value.c_str());
        if (key == "resolution-multiplier")
            cfg.resolution_multiplier = cc.resolution_multiplier = std::clamp(std::strtof(value.c_str(), nullptr), 0.5f, 4.0f);
        else if (key == "backend-renderer")
            cfg.backend_renderer = cc.backend_renderer = value;
        else if (key == "anisotropic-filtering")
            cfg.anisotropic_filtering = cc.anisotropic_filtering = number;
        else if (key == "memory-mapping")
            cfg.memory_mapping = cc.memory_mapping = value;
        else if (key == "surface-sync")
            cfg.disable_surface_sync = cc.disable_surface_sync = !on;
        else if (key == "high-accuracy")
            cfg.high_accuracy = cc.high_accuracy = on;
        else if (key == "async-pipeline-compilation")
            cfg.async_pipeline_compilation = cc.async_pipeline_compilation = on;
        else if (key == "stretch-display")
            cfg.stretch_the_display_area = cc.stretch_the_display_area = on;
        else if (key == "v-sync")
            cfg.v_sync = cc.v_sync = on;
        else if (key == "cpu-opt")
            cfg.cpu_opt = cc.cpu_opt = on;
        else if (key == "fps-hack")
            cfg.fps_hack = cc.fps_hack = on;
        else if (key == "pstv-mode")
            cfg.pstv_mode = cc.pstv_mode = on;
        else if (key == "sys-lang")
            cfg.sys_lang = cc.sys_lang = number;
        else if (key == "sys-button")
            cfg.sys_button = cc.sys_button = number;
        else if (key == "show-compile-shaders")
            cfg.show_compile_shaders = on;
        else if (key == "motion")
            cfg.disable_motion = !on;
        else if (key == "rear-buttons")
            gRearButtons = on;
        else if (key == "filter")
            filter = value;
        else if (key == "enhance")
            enhance = value;
    }
    // L'amélioration choisie passe devant le rendu lissé / net de Rétrova
    cfg.screen_filter = cc.screen_filter = enhance == "none" ? filter : enhance;
    cfg.performance_overlay = false;
}

void commit_settings() {
    if (!gEmu)
        return;
    try {
        Config desired;
        desired = gEmu->cfg;
        desired.current_config = gEmu->cfg.current_config; // l'affectation de Config ne la recopie pas
        apply_settings_to(desired);
        app::commit_settings(*gEmu, desired, {});
    } catch (const std::exception &error) {
        LOG_ERROR("Retrova: settings: {}", error.what());
    }
}

// ---- Initialisation (une fois par session de Rétrova) ----
fs::path storage() { return fs::path(retrova::documents_path()) / "vita3k"; }

void on_activity(bool active);

bool initialize() {
    if (gEmu)
        return true;
    try {
        setenv("MVK_CONFIG_FULL_IMAGE_VIEW_SWIZZLE", "1", 0);
        setenv("MVK_CONFIG_SYNCHRONOUS_QUEUE_SUBMITS", "0", 0);
        setenv("MVK_CONFIG_SHOULD_MAXIMIZE_CONCURRENT_COMPILATION", "1", 0);
        setenv("MVK_CONFIG_SEMAPHORE_SUPPORT_STYLE", "0", 0);
        setenv("MVK_CONFIG_SHADER_COMPRESSION_ALGORITHM", "1", 0);
        SDL_SetMainReady();
        // La manette passe par Rétrova : SDL ne doit pas lire la vraie en plus (chaque bouton compterait deux fois),
        // et il n'a pas de fenêtre à lui, donc jamais le « premier plan »
        SDL_SetHint(SDL_HINT_JOYSTICK_MFI, "0");
        SDL_SetHint(SDL_HINT_JOYSTICK_HIDAPI, "0");
        SDL_SetHint(SDL_HINT_JOYSTICK_ALLOW_BACKGROUND_EVENTS, "1");
        SDL_SetHint(SDL_HINT_AUDIO_CATEGORY, "playback");

        // Un jeu garde beaucoup de fichiers ouverts ; iOS n'en permet que 256 au départ
        rlimit limit{};
        if (getrlimit(RLIMIT_NOFILE, &limit) == 0) {
            const rlim_t wanted = std::min<rlim_t>(limit.rlim_max, 8192);
            if (limit.rlim_cur < wanted) {
                limit.rlim_cur = wanted;
                setrlimit(RLIMIT_NOFILE, &limit);
            }
        }

        const fs::path root = storage();
        const fs::path logs = fs::path(retrova::documents_path()) / "Journaux" / "PS Vita";
        const fs::path resources = fs::path(retrova::resources_path());
        Root paths;
        paths.set_static_assets_path(resources);
        paths.set_vita_fs_path(root / "vita");
        paths.set_log_path(logs);
        paths.set_config_path(root);
        paths.set_shared_path(root);
        paths.set_cache_path(root / "cache");
        paths.set_patch_path(root / "patch");
        for (const fs::path &folder : { root / "vita", root / "cache", root / "patch", root / "textures", logs / "shaderlog", logs / "texturelog" })
            fs::create_directories(folder);

        if (logging::init(paths, false) != Success) {
            fail("Le moteur PS Vita n'a pas pu ouvrir son journal.");
            return false;
        }
        LOG_INFO("Retrova: PS Vita engine, {}", retrova::system_description());

        // Corrections par jeu livrées avec le moteur
        std::error_code ec;
        {
            std::ifstream in((resources / "game-fixes.txt").string(), std::ios::binary);
            std::ofstream out((root / "cache" / "game-fixes.txt").string(), std::ios::binary | std::ios::trunc);
            if (in && out)
                out << in.rdbuf();
        }

        auto emuenv = std::make_unique<EmuEnvState>();
        Config cfg{};
        char arg0[] = "vita3k";
        char *argv[] = { arg0, nullptr };
        if (config::init_config(cfg, 1, argv, paths, false) != Success) {
            fail("Le moteur PS Vita n'a pas pu lire sa configuration.");
            return false;
        }
        // Emplacement jamais relu dans la configuration : le dossier de l'app change à chaque réinstallation
        cfg.vita_fs_path.clear();
        fs::create_directories(paths.get_vita_fs_path());
        if (cfg.log_level < static_cast<int>(spdlog::level::info)) {
            cfg.log_level = static_cast<int>(spdlog::level::info);
            logging::set_level(spdlog::level::info);
        }
        cfg.show_live_area_screen = false;
        cfg.discord_rich_presence = false;
        cfg.gdbstub = false;
        cfg.validation_layer = cfg.current_config.validation_layer = false;
        apply_settings_to(cfg);

        if (!app::init(*emuenv, cfg, paths)) {
            fail("Le moteur PS Vita n'a pas démarré. Le détail est dans Journaux › PS Vita.");
            return false;
        }
        emuenv->vulkan_device_info = std::make_unique<renderer::VulkanDeviceInfo>(renderer::enumerate_vulkan_devices());
        init_libraries(*emuenv);
        if (!app::init_apps_list(*emuenv))
            LOG_ERROR("Retrova: could not read the installed games");
        app::load_users(*emuenv);
        if (!app::ensure_current_user(*emuenv)) {
            fail("Le moteur PS Vita n'a pas pu créer son utilisateur.");
            return false;
        }
        app::load_app_times(*emuenv);
        gEmu = std::move(emuenv);
        retrova::observe_app(on_activity);
        return true;
    } catch (const std::exception &error) {
        fail(std::string("Le moteur PS Vita n'a pas démarré : ") + error.what());
        return false;
    }
}

// ---- Logiciel système et jeux installés ----
// Une ligne « clé=valeur » par fichier déjà installé (nom et taille)
class Index {
public:
    Index()
        : file((storage() / "retrova-installed.txt").string()) {
        std::ifstream in(file);
        std::string line;
        while (std::getline(in, line)) {
            const auto cut = line.rfind('=');
            if (cut != std::string::npos)
                entries[line.substr(0, cut)] = line.substr(cut + 1);
        }
    }
    std::string get(const std::string &key) const {
        const auto it = entries.find(key);
        return it == entries.end() ? std::string() : it->second;
    }
    void set(const std::string &key, const std::string &value) {
        entries[key] = value;
        std::ofstream out(file, std::ios::trunc);
        for (const auto &[k, v] : entries)
            out << k << '=' << v << '\n';
    }

private:
    std::string file;
    std::map<std::string, std::string> entries;
};

std::string signature(const fs::path &path) {
    std::error_code ec;
    if (fs::is_directory(path, ec))
        return path.filename().string() + "|dossier";
    const auto size = fs::file_size(path, ec);
    return path.filename().string() + "|" + std::to_string(ec ? 0 : size);
}

std::string lower_extension(const fs::path &path) { return string_utils::tolower(path.extension().string()); }

bool install_firmware(const std::vector<std::string> &pups) {
    Index index;
    for (const std::string &file : pups) {
        const fs::path pup(file);
        const std::string key = signature(pup);
        const bool installed = !index.get(key).empty();
        if (installed && app::has_firmware_installed(*gEmu))
            continue;
        if (gStop)
            return false;
        gProgress = 0;
        gStage = kFirmware;
        LOG_INFO("Retrova: installing firmware {}", pup.filename().string());
        const std::string version = install_pup(gEmu->vita_fs_path, pup, [](uint32_t percent) { gProgress = percent / 100.f; });
        if (version.empty()) {
            // Les polices sont utiles mais pas indispensables : seul le logiciel principal arrête tout
            LOG_ERROR("Retrova: {} could not be installed", pup.filename().string());
            continue;
        }
        index.set(key, version);
    }
    if (app::has_firmware_installed(*gEmu))
        return true;
    fail(pups.empty() ? "Le logiciel système de la PS Vita (PSVUPDAT.PUP) n'est pas installé."
                      : "Le logiciel système de la PS Vita n'a pas pu être installé : PSVUPDAT.PUP est incomplet ou n'est pas le bon fichier (environ 130 Mo).");
    return false;
}

std::string title_in_folder(const fs::path &folder) {
    std::ifstream in((folder / "sce_sys" / "param.sfo").string(), std::ios::binary);
    const std::vector<uint8_t> data((std::istreambuf_iterator<char>(in)), std::istreambuf_iterator<char>());
    if (data.empty())
        return {};
    SfoFile sfo;
    std::string title;
    if (sfo::load(sfo, data))
        sfo::get_data_by_key(title, sfo, "TITLE_ID");
    return title;
}

bool title_installed(const std::string &title) {
    std::error_code ec;
    return !title.empty() && fs::exists(gEmu->vita_fs_path / "ux0/app" / title / "eboot.bin", ec);
}

std::string trimmed_file(const fs::path &file) {
    std::ifstream in(file.string());
    std::string text((std::istreambuf_iterator<char>(in)), std::istreambuf_iterator<char>());
    std::erase_if(text, [](unsigned char c) { return std::isspace(c); });
    return text;
}

// Installe le jeu si besoin et rend son identifiant (PCSE00000), vide si c'est impossible (l'erreur est posée)
std::string install_game(const fs::path &game) {
    Index index;
    const std::string key = signature(game);
    std::string title = index.get(key);
    if (title_installed(title))
        return title;
    if (gStop)
        return {};

    gProgress = 0;
    gStage = kPackage;
    std::string reason;
    title.clear();
    const std::string extension = lower_extension(game);
    LOG_INFO("Retrova: installing {}", game.string());
    if (fs::is_directory(game)) {
        fs::path folder = game;
        std::string found = title_in_folder(folder);
        if (install_contents(*gEmu, game) > 0) {
            if (found.empty())
                for (const auto &entry : fs::directory_iterator(game))
                    if (found.empty() && fs::is_directory(entry.path()))
                        found = title_in_folder(entry.path());
            title = found;
        }
    } else if (extension == ".pkg") {
        PkgInfo info;
        if (!read_pkg_info(game, info)) {
            fail("Ce fichier .pkg est illisible ou incomplet.");
            return {};
        }
        fs::path beside = game;
        std::string zrif = trimmed_file(beside.replace_extension(".zrif"));
        if (zrif.empty())
            zrif = find_title_zrif(gEmu->vita_fs_path, info.title_id, info.content_id);
        if (zrif.empty() && info.kind != "update") {
            fail("Ce jeu .pkg a besoin de sa licence : mets à côté un fichier du même nom terminé par .zrif, contenant la licence zRIF.");
            return {};
        }
        if (info.kind != "game" && !title_installed(info.title_id)) {
            fail("Ce .pkg est une mise à jour ou un contenu supplémentaire : lance d'abord le jeu lui-même (" + info.title_id + ").");
            return {};
        }
        if (install_pkg(game, *gEmu, zrif, [](float percent) { gProgress = percent / 100.f; }))
            title = info.title_id;
    } else {
        const auto contents = install_archive(*gEmu, game, [](ArchiveContents contents) {
            if (contents.progress)
                gProgress = *contents.progress / 100.f; }, [](const std::string &, const std::string &) { return true; });
        // Le jeu lui-même d'abord (« gd »), sinon le premier contenu installé
        for (const auto &content : contents) {
            if (content.state && (title.empty() || content.category.starts_with("gd")))
                title = content.title_id;
            else if (!content.state && !content.error.empty())
                reason = content.error;
        }
    }
    if (!title_installed(title)) {
        fail("L'installation du jeu PS Vita a échoué" + (reason.empty() ? std::string() : " (" + reason + ")")
            + ". Le jeu doit être déchiffré (.vpk, .zip ou dossier avec eboot.bin et sce_sys), et il faut assez de place libre.");
        return {};
    }
    if (truthy(gSettings["compress-games"]) && compressed_file::supported() && !gStop) {
        gProgress = 0;
        compressed_file::convert_game(gEmu->vita_fs_path / "ux0/app" / title, true, [](uint64_t done, uint64_t total) {
            gProgress = total ? float(double(done) / double(total)) : 0;
        });
    }
    app::scan_apps(*gEmu);
    index.set(key, title);
    return title;
}

// ---- Partie ----
int fix_flag(const std::string &title, const char *key) {
    app::GameFix fix;
    if (gEmu && app::find_game_fix(gEmu->cache_path / "game-fixes.txt", title, fix))
        for (const auto &[name, value] : fix.settings)
            if (name == key)
                return truthy(value) || value == "yes" ? 1 : 0;
    return -1;
}

// Mêmes bascules que Hinoki avant chaque jeu (main_ios.cpp)
void apply_launch_fixes(const std::string &title) {
    const bool software_pvrtc = title == "PCSA00490" || title == "PCSE00023" || fix_flag(title, "native-pvrtc") == 0;
    const bool racing = most_wanted::matches(title);
    setenv("V3K_NATIVE_PVRTC", software_pvrtc ? "0" : "1", 1);
    setenv("V3K_CLIP_PLANES", fix_flag(title, "clip-planes") == 0 ? "0" : "1", 1);
    setenv("V3K_NGS_AT9_PACKETS", racing ? "1" : "0", 1);
    setenv("V3K_VERTEX_REALIGN", fix_flag(title, "vertex-realign") == 0 ? "0" : "1", 1);
    setenv("V3K_PRECISE_SHADER_MATH", racing || fix_flag(title, "precise-math") == 1 ? "1" : "0", 1);
    setenv("V3K_FRAG_OUTPUT_OFFSET", racing || fix_flag(title, "frag-output-offset") == 1 ? "1" : "0", 1);
    set_ios_fast_cpu(fix_flag(title, "fast-cpu") == 1);
    set_ios_accurate_cpu(fix_flag(title, "accurate-cpu") == 1);
    set_ios_return_stack(fix_flag(title, "return-stack") != 0);
    set_ios_limit_jit_growth(title == "PCSE00608");
}

// Touches (vue tactile, fil principal) : rejouées dans l'ordre par la boucle du jeu
void on_touch(int phase, uint64_t finger, float x, float y) {
    if (!gSessionAlive)
        return;
    post([=] {
        if (!gSession)
            return;
        SDL_TouchFingerEvent event{};
        event.type = phase == 0 ? SDL_EVENT_FINGER_DOWN : phase == 1 ? SDL_EVENT_FINGER_MOTION
                                                                     : SDL_EVENT_FINGER_UP;
        event.fingerID = finger ? finger : 1;
        event.x = x;
        event.y = y;
        handle_touch_event(gEmu->touch, event);
        // Les dialogues dessinés par le moteur se touchent aussi, dans l'image du jeu (960 × 544)
        const auto &display = gEmu->display;
        auto &overlay = gEmu->ctrl.overlay_mouse;
        if (display.viewport_w > 0 && display.viewport_h > 0) {
            overlay.x.store((x * display.viewport_drawable_w - display.viewport_x) * 960.f / display.viewport_w);
            overlay.y.store((y * display.viewport_drawable_h - display.viewport_y) * 544.f / display.viewport_h);
        }
        overlay.pressed.store(phase != 2);
    });
}

// Pavé tactile arrière sur L2, R2, L3 et R3 : la Vita n'a pas ces boutons
void rear_touch(int corner, bool down) {
    if (!gSession)
        return;
    static bool held[4] = {};
    if (held[corner] == down)
        return;
    held[corner] = down;
    SDL_GamepadTouchpadEvent event{};
    event.type = down ? SDL_EVENT_GAMEPAD_TOUCHPAD_DOWN : SDL_EVENT_GAMEPAD_TOUCHPAD_UP;
    event.finger = corner;
    event.x = corner % 2 ? 0.75f : 0.25f;
    event.y = corner < 2 ? 0.25f : 0.75f;
    event.pressure = down ? 1.f : 0.f;
    gEmu->touch.touchpad_port = 1; // SCE_TOUCH_PORT_BACK
    handle_touchpad_event(gEmu->touch, event);
}

// L'app quitte l'écran ou y revient (fil principal) : le jeu et sa sortie audio s'arrêtent, iOS refusant alors le GPU
void on_activity(bool active) {
    if (!gSessionAlive)
        return;
    post([active] {
        if (!gSession)
            return;
        gSession->set_pause_reason(app::AppSessionPauseReason::Background, !active);
        if (active) {
            gEmu->audio.suspend_output(); // rouverte à neuf : iOS a pu l'arrêter sans prévenir SDL
            gEmu->audio.resume_output();
        } else {
            gEmu->audio.suspend_output();
            if (gEmu->renderer)
                gEmu->renderer->save_caches(); // iOS peut fermer l'app sans prévenir
        }
    });
}

// Près de la limite de mémoire d'iOS, les caches de textures rendent de la place
void watch_memory() {
    constexpr uint64_t MiB = 1024 * 1024;
    const uint64_t left = os_proc_available_memory();
    auto update = [left](std::atomic<bool> &flag, uint64_t below, uint64_t above) {
        if (left < below)
            flag = true;
        else if (left > above)
            flag = false;
    };
    update(gpu_memory::low_headroom(), 384 * MiB, 768 * MiB);
    update(gpu_memory::critical_headroom(), 256 * MiB, 512 * MiB);
}

// Texte demandé par le jeu (nom du joueur…) : le clavier de l'iPhone, dans un message de Rétrova
void update_text_prompt() {
    static bool shown = false;
    const bool wanted = is_any_ime_active(*gEmu) && !gPaused;
    if (!wanted) {
        if (shown && !is_any_ime_active(*gEmu)) {
            retrova::close_text_prompt();
            shown = false;
        }
        return;
    }
    if (shown)
        return;
    shown = true;
    std::string current;
    uint32_t limit = 0;
    {
        std::lock_guard lock(gEmu->ime.mutex);
        current = string_utils::utf16_to_utf8(gEmu->ime.str);
        limit = gEmu->ime.param.maxTextLength;
    }
    retrova::ask_text({}, current, limit, [](bool accepted, const std::string &text) {
        post([accepted, text] {
            shown = false;
            if (!gSession || !is_any_ime_active(*gEmu))
                return;
            if (!accepted) {
                // Certains jeux interdisent d'annuler : le texte tel quel est alors validé
                if (!dismiss_current_ime(*gEmu))
                    submit_current_ime(*gEmu);
                return;
            }
            std::string clean = text;
            std::erase_if(clean, [](char c) { return c == '\n' || c == '\r'; });
            {
                std::lock_guard lock(gEmu->ime.mutex);
                auto &ime = gEmu->ime;
                ime.edit_text.caretIndex = static_cast<uint32_t>(ime.str.size());
                while (!ime.str.empty() && ime.edit_text.caretIndex > 0)
                    ime_backspace(ime);
                ime_commit_text(ime, string_utils::utf8_to_utf16(clean));
            }
            submit_current_ime(*gEmu);
        });
    });
}

enum class Outcome { Ended, Failed, Relaunch };

// Lance le jeu et le fait vivre jusqu'à sa fin. Même déroulement que sdl_frontend::run, sans fenêtre SDL.
Outcome run_session(AppLaunchRequest &request) {
    app::AppSessionController session(*gEmu);
    VitaFrameHost frame;
    std::optional<AppLaunchRequest> next;
    bool running = false;

    const auto cleanup = [&](app::AppSessionStopReason reason) {
        gSessionAlive = false;
        savestate::set_pause_query(nullptr);
        // Une sauvegarde d'état en cours finit d'abord (elle lit la mémoire du jeu)
        for (int i = 0; savestate::busy() && i < 200; i++)
            std::this_thread::sleep_for(std::chrono::milliseconds(50));
        gSession = nullptr;
        session.stop(reason);
        if (gEmu->audio.adapter) {
            gEmu->audio.adapter.reset();
            gEmu->audio.audio_backend.clear();
        }
        v3k_pad_detach();
        SDL_Quit();
        retrova::close_text_prompt();
        retrova::restore_audio_session();
        trim_ios_jit_code_cache_pool();
    };
    const auto broken = [&](const std::string &text) {
        const std::string detail = session.last_restore_error;
        cleanup(app::AppSessionStopReason::LaunchFailure);
        fail(detail.empty() ? text : "L'état n'a pas pu être chargé : " + detail);
        return Outcome::Failed;
    };

    prereserve_guest_memory();
    apply_launch_fixes(request.app_path);
    renderer::vulkan::device_lost_count() = 0;
    renderer::vulkan::pipeline_build_failures() = 0;
    renderer::vulkan::on_persistent_device_lost() = +[] {
        fail("La puce graphique a cessé de répondre pendant ce jeu. Essaie une définition plus basse, l'autre moteur graphique ou un autre partage de mémoire dans Réglages › PlayStation Vita.");
        gStop = true;
    };

    if (!SDL_Init(SDL_INIT_AUDIO | SDL_INIT_GAMEPAD | SDL_INIT_SENSOR))
        return broken(std::string("Le son du moteur PS Vita n'a pas démarré (") + SDL_GetError() + ").");
    if (!v3k_pad_attach())
        LOG_ERROR("Retrova: virtual pad: {}", SDL_GetError());
    refresh_controllers(gEmu->ctrl, *gEmu);

    if (!session.begin_launch(request, request.reason != AppLaunchReason::LoadExec))
        return broken("Le jeu installé est introuvable. Relance-le : Rétrova va le réinstaller.");
    if (!session.initialize_renderer(frame))
        return broken("Le moteur graphique PS Vita n'a pas démarré. Essaie l'autre moteur graphique dans Réglages › PlayStation Vita.");
    if (!session.initialize_runtime())
        return broken("La mémoire de la PS Vita n'a pas pu être réservée. Ferme Rétrova complètement, rouvre-la et lance ce jeu en premier.");
    if (!session.load_and_run())
        return broken("Le jeu PS Vita ne démarre pas : il est chiffré, incomplet ou pas encore pris en charge. Le détail est dans Journaux › PS Vita.");

    gSession = &session;
    gSessionAlive = true;
    gPaused = false;
    gPausedShared = false;
    savestate::set_pause_query([] { return gPausedShared.load(); });
    v3k_set_game_speed(gSpeed);
    gStage = kRunning;
    LOG_INFO("Retrova: game started: {}", gEmu->current_app_title);

    if (gRestore) {
        answer(gRestore->done, true, gRestore->context);
        gRestore.reset();
    }

    app::LaunchRuntimeMetrics metrics{};
    uint64_t last_frames = gEmu->display.frames_set.load(), counted = last_frames;
    auto second = std::chrono::steady_clock::now();
    int rotation = -1;
    running = true;
    if (auto asked = gEmu->take_app_launch_request()) {
        next = std::move(asked);
        running = false;
    }
    while (running) {
        SDL_Event event;
        while (SDL_PollEvent(&event)) {
            if (event.type == SDL_EVENT_GAMEPAD_ADDED || event.type == SDL_EVENT_GAMEPAD_REMOVED)
                refresh_controllers(gEmu->ctrl, *gEmu);
            else if (event.type == SDL_EVENT_SENSOR_UPDATE)
                handle_motion_event(*gEmu, SDL_GetSensorTypeForID(event.sensor.which), event.sensor);
        }
        std::function<void()> task;
        while (take_task(task))
            task();
        update_text_prompt();
        if (rotation != retrova::screen_rotation()) {
            rotation = retrova::screen_rotation();
            set_display_rotation(gEmu->motion, rotation);
        }
        if (auto asked = gEmu->take_app_launch_request()) {
            next = std::move(asked);
            break;
        }
        app::update_runtime_metrics(*gEmu, metrics);
        const uint64_t frames = gEmu->display.frames_set.load();
        if (frames > last_frames)
            gFrames += frames - last_frames;
        last_frames = frames;
        const auto now = std::chrono::steady_clock::now();
        const double span = std::chrono::duration<double>(now - second).count();
        if (span >= 1.0) {
            gFps = frames >= counted ? float((frames - counted) / span) : 0;
            counted = frames;
            second = now;
            watch_memory();
        }
        if (gStop || gRestore || session.stop_requested() || !session.is_running()) {
            session.reset_stop_request();
            break;
        }
        std::this_thread::sleep_for(std::chrono::milliseconds(8));
    }

    const bool failed = gStage == kFailed;
    if (next && next->reason == AppLaunchReason::ProcessExit)
        next.reset();
    const bool relaunch = !gStop && !failed && (next.has_value() || gRestore.has_value());
    if (!relaunch && !failed)
        gStage = kStopping;
    cleanup(relaunch ? app::AppSessionStopReason::Relaunch : app::AppSessionStopReason::UserRequest);
    if (failed)
        return Outcome::Failed;
    if (!relaunch)
        return Outcome::Ended;
    if (gRestore)
        request = AppLaunchRequest{ .app_path = request.app_path, .restore_state_path = gRestore->path };
    else
        request = std::move(*next);
    gStage = kBooting;
    return Outcome::Relaunch;
}

void boot(const std::string &game, const std::vector<std::string> &pups) {
    if (gStop || !initialize()) {
        if (gStop)
            gStage = kIdle;
        return;
    }
    commit_settings();
    if (!install_firmware(pups)) {
        if (gStop)
            gStage = kIdle;
        return;
    }
    const std::string title = install_game(fs::path(game));
    if (title.empty() || gStop) {
        if (gStop)
            gStage = kIdle;
        return;
    }
    gStage = kBooting;
    AppLaunchRequest request{ .app_path = title };
    Outcome outcome = Outcome::Relaunch;
    while (outcome == Outcome::Relaunch)
        outcome = run_session(request);
    if (gRestore) { // la partie s'est terminée avant que l'état soit chargé
        answer(gRestore->done, false, gRestore->context);
        gRestore.reset();
    }
    gFps = 0;
    if (outcome == Outcome::Ended) {
        if (gStop)
            gStage = kIdle;
        else
            fail("Le jeu PS Vita s'est arrêté de lui-même.");
    }
}

} // namespace

// ---- Fonctions que le moteur attend de son interface ----
extern "C" void v3k_recover_audio() {
    // Son coupé par iOS (appel, Siri) : la sortie est fermée puis rouverte, au plus toutes les cinq secondes
    static std::atomic<int64_t> next{ 0 };
    const int64_t now = std::chrono::duration_cast<std::chrono::milliseconds>(std::chrono::steady_clock::now().time_since_epoch()).count();
    int64_t expected = next.load();
    if (!gSessionAlive || now < expected || !next.compare_exchange_strong(expected, now + 5000))
        return;
    post([] {
        if (!gSession)
            return;
        gEmu->audio.suspend_output();
        gEmu->audio.resume_output();
    });
}
extern "C" void v3k_audio_device_opened(void) {}
extern "C" void v3k_audio_device_closed(void) {}

// Seul appel de jit/ios_jit.cpp vers l'interface de Hinoki ; Rétrova n'installe pas ce gestionnaire de fautes
namespace ios::crash {
void write_signal(int, uintptr_t, const char *, uintptr_t, uintptr_t) {}
} // namespace ios::crash

// ---- Interface appelée par Rétrova ----
RETROVA_EXPORT void *retrova_vita_game_view(void) {
    void *view = retrova::game_view();
    retrova::set_touch_handler(on_touch);
    return view;
}

// Zones de code préparées ? Le script JIT doit être attaché au premier appel ; elles servent ensuite toute la session.
RETROVA_EXPORT bool retrova_vita_jit_ready(char *reason, uint32_t cap) {
    bool ready = false;
    std::string text;
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    post([&, done] {
        ready = ios::prepare_jit_pool();
        text = ios::jit_state_line();
        dispatch_semaphore_signal(done);
    });
    dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);
    if (reason && cap)
        snprintf(reason, cap, "%s", text.c_str());
    return ready;
}

// `pups` : chemins des logiciels système trouvés, un par ligne
RETROVA_EXPORT void retrova_vita_boot(const char *game, const char *pups) {
    const std::string path = game ? game : "";
    std::vector<std::string> files;
    std::string list = pups ? pups : "";
    for (size_t start = 0; start < list.size();) {
        const size_t end = std::min(list.find('\n', start), list.size());
        if (end > start)
            files.push_back(list.substr(start, end - start));
        start = end + 1;
    }
    {
        std::lock_guard lock(gTextMutex);
        gError.clear();
    }
    gStop = false;
    gProgress = 0;
    gStage = kPreparing;
    post([path, files] {
        try {
            boot(path, files);
        } catch (const std::exception &error) {
            gSessionAlive = false;
            gSession = nullptr;
            fail(std::string("Le moteur PS Vita s'est arrêté : ") + error.what());
        }
    });
}

RETROVA_EXPORT void retrova_vita_stop(void) {
    gStop = true;
    int32_t stage = gStage;
    // Une erreur a déjà tout arrêté ; sinon le fil du moteur repasse à « arrêté » quand c'est vraiment fini
    if (stage == kFailed || stage == kIdle)
        gStage = kIdle;
    else
        gStage.compare_exchange_strong(stage, kStopping);
}

RETROVA_EXPORT void retrova_vita_set_paused(bool paused) {
    gPausedShared = paused;
    post([paused] {
        gPaused = paused;
        if (gSession)
            gSession->set_pause_reason(app::AppSessionPauseReason::User, paused);
    });
}

RETROVA_EXPORT int32_t retrova_vita_stage(float *progress) {
    if (progress)
        *progress = gProgress;
    return gStage;
}

RETROVA_EXPORT void retrova_vita_last_error(char *out, uint32_t cap) {
    if (!out || !cap)
        return;
    std::lock_guard lock(gTextMutex);
    snprintf(out, cap, "%s", gError.c_str());
}

RETROVA_EXPORT bool retrova_vita_is_running(void) { return gStage == kRunning; }
RETROVA_EXPORT bool retrova_vita_is_idle(void) {
    const int32_t stage = gStage;
    return !gSessionAlive && (stage == kIdle || stage == kFailed);
}
RETROVA_EXPORT uint64_t retrova_vita_frame_number(void) { return gFrames; }
RETROVA_EXPORT float retrova_vita_fps(void) { return gFps; }

// Boutons et axes dans l'ordre de SDL (SDL_GamepadButton, SDL_GamepadAxis) ; 100 et 101 = gâchettes L2 et R2
RETROVA_EXPORT void retrova_vita_set_button(int32_t button, bool down) {
    if (!gSessionAlive)
        return;
    post([button, down] {
        const bool pstv = gEmu && gEmu->cfg.current_config.pstv_mode;
        const int corner = button == 100 ? 0 : button == 101 ? 1
            : button == SDL_GAMEPAD_BUTTON_LEFT_STICK        ? 2
            : button == SDL_GAMEPAD_BUTTON_RIGHT_STICK       ? 3
                                                             : -1;
        if (corner >= 0 && !pstv && gRearButtons) {
            rear_touch(corner, down);
            return;
        }
        if (button == 100 || button == 101)
            v3k_pad_set_axis(button == 100 ? SDL_GAMEPAD_AXIS_LEFT_TRIGGER : SDL_GAMEPAD_AXIS_RIGHT_TRIGGER, down ? 1.f : 0.f);
        else
            v3k_pad_set_button(button, down);
    });
}

// x et y de -1 à 1, y vers le bas
RETROVA_EXPORT void retrova_vita_set_stick(int32_t stick, float x, float y) {
    if (!gSessionAlive)
        return;
    post([stick, x, y] {
        v3k_pad_set_axis(stick == 1 ? SDL_GAMEPAD_AXIS_RIGHTX : SDL_GAMEPAD_AXIS_LEFTX, x);
        v3k_pad_set_axis(stick == 1 ? SDL_GAMEPAD_AXIS_RIGHTY : SDL_GAMEPAD_AXIS_LEFTY, y);
    });
}

RETROVA_EXPORT void retrova_vita_set_setting(const char *key, const char *value) {
    const std::string name = key ? key : "", text = value ? value : "";
    post([name, text] { gSettings[name] = text; });
}
RETROVA_EXPORT void retrova_vita_commit_settings(void) {
    post([] { commit_settings(); });
}

RETROVA_EXPORT void retrova_vita_set_speed(int32_t percent) {
    gSpeed = std::clamp<int>(percent, 25, 400);
    post([] {
        if (gSession)
            v3k_set_game_speed(gSpeed);
    });
}

RETROVA_EXPORT void retrova_vita_save_state(const char *path, RetrovaVitaDone done, void *context) {
    const std::string file = path ? path : "";
    if (!gSessionAlive) {
        answer(done, false, context);
        return;
    }
    // Un fil à part : l'écriture demande au jeu d'avancer jusqu'à la fin d'une image, donc à la boucle de tourner
    std::thread([file, done, context] {
        const savestate::Result result = savestate::save(*gEmu, fs_utils::utf8_to_path(file), "Retrova");
        if (!result.ok)
            LOG_ERROR("Retrova: save state: {}", result.error);
        std::remove((file + ".png").c_str()); // Rétrova garde sa propre vignette
        answer(done, result.ok, context);
    }).detach();
}

RETROVA_EXPORT void retrova_vita_load_state(const char *path, RetrovaVitaDone done, void *context) {
    const std::string file = path ? path : "";
    post([file, done, context] {
        std::string error;
        const auto info = gSession ? savestate::read_info(fs_utils::utf8_to_path(file), error) : std::nullopt;
        if (!info || info->title_id != gEmu->io.title_id) {
            LOG_ERROR("Retrova: load state: {}", error.empty() ? "another game" : error);
            answer(done, false, context);
            return;
        }
        gRestore = PendingState{ file, done, context }; // la boucle ferme le jeu et le rouvre sur cet état
    });
}

RETROVA_EXPORT void retrova_vita_capture(RetrovaVitaImage done, void *context) {
    post([done, context] {
        auto png = std::make_shared<std::vector<uint8_t>>();
        if (gSession && gEmu->renderer) {
            uint32_t width = 0, height = 0;
            const std::vector<uint32_t> frame = gEmu->renderer->dump_frame(gEmu->display, width, height);
            *png = retrova::png_from_rgba(frame, width, height);
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            if (done)
                done(png->empty() ? nullptr : png->data(), png->size(), context);
        });
    });
}
