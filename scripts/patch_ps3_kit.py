#!/usr/bin/env python3
"""Rétrova — adaptations des sources d'ARMSX3 (iOS) pour en faire un framework. Chaque correctif est vérifié :
s'il ne s'applique plus (mise à jour d'ARMSX3), la construction s'arrête au lieu de produire un moteur bancal."""
import pathlib, sys

root = pathlib.Path(sys.argv[1])

def patch(name, old, new):
    path = root / name
    text = path.read_text()
    if new in text:
        return
    if text.count(old) != 1:
        sys.exit(f"patch_ps3_kit : passage introuvable ou multiple dans {name} :\n{old}")
    path.write_text(text.replace(old, new))
    print("corrigé :", name)

# Icônes du moteur : à côté du framework, pas de l'exécutable de Rétrova
patch("ios/bridge/icon_link.h", "#include <mach-o/dyld.h>", "#include <dlfcn.h>\n#include <mach-o/dyld.h>")
patch("ios/bridge/icon_link.h",
      """		char buf[PATH_MAX];
		uint32_t size = sizeof(buf);
		return _NSGetExecutablePath(buf, &size) == 0 ? std::string(buf) : std::string();""",
      """		// Rétrova : le moteur est un framework chargé par l'app
		static const int anchor = 0;
		Dl_info info{};
		return ::dladdr(&anchor, &info) != 0 && info.dli_fname != nullptr ? std::string(info.dli_fname) : std::string();""")

# fmt::throw_exception ne revient jamais, mais Clang 17 d'Apple (Xcode 26.3) ne le voit pas dans son analyse et
# signale un « return » manquant après lui. Le code produit est bon : l'avertissement ne doit pas bloquer.
# À retirer quand la CI aura un Xcode plus récent.
patch("buildfiles/cmake/ConfigureCompiler.cmake",
      "	add_compile_options(-Werror=return-type)\n",
      "	add_compile_options(-Wno-error=return-type)\n")
# Même fausse alerte dans un « switch » (PPUThread.cpp : un cas qui finit par throw_exception)
patch("buildfiles/cmake/ConfigureCompiler.cmake",
      "	add_compile_options(-Werror=implicit-fallthrough)\n",
      "	add_compile_options(-Wno-error=implicit-fallthrough)\n")

# Call of Duty 3 : objets qui clignotent (RPCS3 #17171, apparu avec #15759). Le PPU remet à plus tard certains réveils
# de SPU, et un réveil remis est perdu si la ligne a encore changé entre-temps : la tâche finit en retard et l'image
# part avec d'anciennes données. Avec gRetrovaWakeNow (posé par l'hôte pour ce jeu), chaque réveil part tout de suite.
PPU = "rpcs3/Emu/Cell/PPUThread.cpp"
patch(PPU, "static bool ppu_res_cache_upstream_title(std::string_view title)\n",
      """// Rétrova : réveils immédiats des SPU, demandés par l'hôte pour certains jeux
#include <atomic>
std::atomic<bool> gRetrovaWakeNow{false};

static bool ppu_res_cache_upstream_title(std::string_view title)
""")
patch(PPU, """				// Nothing to do
				break;
""", """				// Nothing to do
				if (gRetrovaWakeNow.load(std::memory_order_relaxed))
				{
					vm::reservation_notifier_notify(addr, rtime);
				}
				break;
""")
patch(PPU, "				if (!s_no_postpone && ppu.res_notify_postpone_streak <= 4)\n",
      "				if (!s_no_postpone && !gRetrovaWakeNow.load(std::memory_order_relaxed) && ppu.res_notify_postpone_streak <= 4)\n")
