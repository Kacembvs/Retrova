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

# Call of Duty 3 : textures qui clignotent (RPCS3 #17171). Des SPU ratent leur réveil quand aucun n'est encore
# compté en attente ; le correctif proposé dans ce rapport les réveille aussi dans ce cas. Limité à ce jeu.
PPU = "rpcs3/Emu/Cell/PPUThread.cpp"
patch(PPU, "static bool ppu_res_cache_upstream_title(std::string_view title)\n",
      """// Rétrova : Call of Duty 3
static atomic_t<bool> g_ppu_notify_uncounted{false};

static bool ppu_notify_uncounted_title(std::string_view title)
{
	return title == "BLES00016"sv || title == "BLES00017"sv || title == "BLES00021"sv || title == "BLJM60027"sv || title == "BLUS30012"sv || title == "BLKS20006"sv;
}

static bool ppu_res_cache_upstream_title(std::string_view title)
""")
patch(PPU, """				// Nothing to do
				break;
""", """				// Nothing to do
				if (g_ppu_notify_uncounted.observe())
				{
					vm::reservation_notifier_notify(addr, rtime);
				}
				break;
""")
path = root / PPU
text = path.read_text()
line = "	g_ppu_res_cache_upstream = ppu_res_cache_upstream_title(Emu.GetTitleID());\n"
extra = "	g_ppu_notify_uncounted = ppu_notify_uncounted_title(Emu.GetTitleID());\n"
if extra not in text:
    if text.count(line) != 2:
        sys.exit("patch_ps3_kit : création des fils PPU modifiée dans PPUThread.cpp")
    path.write_text(text.replace(line, line + extra))
