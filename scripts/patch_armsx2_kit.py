#!/usr/bin/env python3
"""Adapte la couche iOS d'ARMSX2 pour qu'elle se construise en framework chargé par Rétrova.

1. CMakeLists.txt : avec -DARMSX2_RETROVA_KIT=ON, la cible ARMSX2iOS devient un framework dynamique
   (Bridge/ + Runtime/ sans AppDelegate ni écran externe, + l'hôte Rétrova de ps2kit/), sans l'interface SwiftUI.
2. ARMSX2Bridge.mm : les données PS2 vont dans Documents/PS2 (et non à la racine des Documents de Rétrova).
Le script est idempotent : relancé, il ne modifie rien de plus.
"""
import sys
from pathlib import Path

ios = Path(sys.argv[1])

cmake = ios / "CMakeLists.txt"
text = cmake.read_text()
marker = "\tadd_executable(ARMSX2iOS ${IOS_RUNTIME_SOURCES} ${IOS_BRIDGE_SOURCES} ${SWIFT_SOURCES})"
kit = """\tif(ARMSX2_RETROVA_KIT)
\t\t# Rétrova : framework sans l'interface SwiftUI ni l'AppDelegate (voir ps2kit/)
\t\tlist(FILTER IOS_RUNTIME_SOURCES EXCLUDE REGEX "/(AppDelegate|ARMSX2ExternalDisplaySceneDelegate)\\\\.mm$")
\t\tfile(GLOB RETROVA_KIT_SOURCES "${RETROVA_KIT_DIR}/*.mm")
\t\tset_source_files_properties(${RETROVA_KIT_SOURCES} PROPERTIES COMPILE_FLAGS "-fobjc-arc")
\t\tadd_library(ARMSX2iOS SHARED ${IOS_RUNTIME_SOURCES} ${IOS_BRIDGE_SOURCES} ${RETROVA_KIT_SOURCES})
\t\ttarget_include_directories(ARMSX2iOS BEFORE PRIVATE ${RETROVA_KIT_DIR})
\t\tset_target_properties(ARMSX2iOS PROPERTIES
\t\t\tFRAMEWORK TRUE
\t\t\tMACOSX_FRAMEWORK_IDENTIFIER "com.kacembvs.retrova.armsx2"
\t\t\tINSTALL_NAME_DIR "@rpath"
\t\t\tXCODE_ATTRIBUTE_DYLIB_INSTALL_NAME_BASE "@rpath"
\t\t\tXCODE_ATTRIBUTE_SKIP_INSTALL "YES"
\t\t\tXCODE_ATTRIBUTE_DEFINES_MODULE "NO")
\telse()
\tadd_executable(ARMSX2iOS ${IOS_RUNTIME_SOURCES} ${IOS_BRIDGE_SOURCES} ${SWIFT_SOURCES})
\tendif()"""
if "ARMSX2_RETROVA_KIT" not in text:
    if marker not in text:
        sys.exit("CMakeLists.txt : ligne add_executable introuvable (version d'ARMSX2 différente ?)")
    text = text.replace(marker, kit, 1)
    cmake.write_text(text)
    print("CMakeLists.txt : cible framework ajoutée")

bridge = ios / "Bridge" / "ARMSX2Bridge.mm"
text = bridge.read_text()
old = """+ (nonnull NSString *)documentsDirectory {
    return [NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES) firstObject];
}"""
new = """+ (nonnull NSString *)documentsDirectory {
    // Rétrova : données PS2 rangées dans Documents/PS2
    NSString *documents = [NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES) firstObject];
    NSString *ps2 = [documents stringByAppendingPathComponent:@"PS2"];
    [[NSFileManager defaultManager] createDirectoryAtPath:ps2 withIntermediateDirectories:YES attributes:nil error:nil];
    return ps2;
}"""
if "Documents/PS2" not in text:
    if old not in text:
        sys.exit("ARMSX2Bridge.mm : documentsDirectory introuvable")
    bridge.write_text(text.replace(old, new, 1))
    print("ARMSX2Bridge.mm : données dans Documents/PS2")

# 3. JIT iOS 26+ (TXM, script universal.js) : délai de préparation de la zone de code porté de 8 à 30 s.
#    Au premier lancement, la préparation peut dépasser 8 s ; ARMSX2 passait alors en mode lent
#    (« Recompiler is not enabled »). Le détachement du script après la préparation est conservé : tant que
#    le débogueur reste attaché, chaque faute mémoire du fastmem passe par lui et la PS2 se fige.
darwin = ios.parent.parent / "common" / "Darwin" / "DarwinMisc.cpp"
text = darwin.read_text()
if "Rétrova : attendre jusqu'à 30 secondes" not in text:
    wait = "\t\t\t// Wait up to 8 seconds\n\t\t\tfor (int i = 0; i < 80; i++)"
    if wait not in text:
        sys.exit("DarwinMisc.cpp : attente de la préparation JIT introuvable (version d'ARMSX2 différente ?)")
    text = text.replace(wait, "\t\t\t// Rétrova : attendre jusqu'à 30 secondes\n\t\t\tfor (int i = 0; i < 300; i++)", 1)
    darwin.write_text(text)
    print("DarwinMisc.cpp : délai de préparation JIT 30 s")

# 4. Zone de code PS2 dans le bas de la mémoire. Journaux du 6 déc. : chaque fois que la zone s'est retrouvée
#    haut (0x70xxxxxxxx), le script l'a préparée mais le test d'exécution d'ARMSX2 a échoué (SIGBUS) et la
#    PS2 est passée en mode lent ; placée bas (0x151d00000), tout marchait. Au premier lancement, le bas de
#    la mémoire est déjà trop morcelé : Rétrova réserve donc la place dès son démarrage (RetrovaCore.m) et
#    transmet l'adresse (RETROVA_PS2_CODE_REGION / _SIZE) ; ARMSX2 s'y installe (MAP_FIXED sur la réserve).
text = darwin.read_text()
if "Rétrova : zone de code réservée" not in text:
    old = "\tvoid* rx_ptr = mmap(nullptr, size, PROT_READ | PROT_EXEC, MAP_ANON | MAP_PRIVATE, -1, 0);\n\tif (rx_ptr == MAP_FAILED)\n\t{\n\t\tstd::fprintf(stderr, \"@@JIT_ALLOC@@ dualmap_rx_fail"
    if text.count(old) != 1:
        sys.exit("DarwinMisc.cpp : réservation de la zone de code (dualmap) introuvable")
    new = """\t// Rétrova : zone de code réservée par Rétrova au démarrage, dans le bas de la mémoire
\tvoid* rx_ptr = MAP_FAILED;
\tconst char* retrova_region = std::getenv("RETROVA_PS2_CODE_REGION");
\tconst char* retrova_size = std::getenv("RETROVA_PS2_CODE_SIZE");
\tif (retrova_region && retrova_size)
\t{
\t\tconst uintptr_t reserved = static_cast<uintptr_t>(std::strtoull(retrova_region, nullptr, 16));
\t\tconst size_t reserved_size = static_cast<size_t>(std::strtoull(retrova_size, nullptr, 16));
\t\tif (reserved != 0 && size <= reserved_size)
\t\t\trx_ptr = mmap(reinterpret_cast<void*>(reserved), size, PROT_READ | PROT_EXEC, MAP_ANON | MAP_PRIVATE | MAP_FIXED, -1, 0);
\t\t// (variable gardée : la zone est rendue en réserve à l'arrêt complet de la PS2, voir 8)
\t}
\tif (rx_ptr == MAP_FAILED)
\t\trx_ptr = mmap(nullptr, size, PROT_READ | PROT_EXEC, MAP_ANON | MAP_PRIVATE, -1, 0);
\tstd::fprintf(stderr, "@@JIT_ALLOC@@ retrova_rx_placement rx=%p reserved=%d\\n", rx_ptr, retrova_region != nullptr);
\tif (rx_ptr == MAP_FAILED)
\t{
\t\tstd::fprintf(stderr, "@@JIT_ALLOC@@ dualmap_rx_fail"""
    text = text.replace(old, new, 1)
    if "#include <cstdlib>" not in text:
        text = "#include <cstdlib>\n" + text
    darwin.write_text(text)
    print("DarwinMisc.cpp : zone de code réservée par Rétrova")

# 5. Accès mémoire rapide (fastmem) désactivé : ARMSX2 réserve 4 Go d'adresses d'un seul tenant pour lui, alors
#    que l'appli n'en a que ~5 Go de libres en tout (iOS en occupe déjà ~448 Go ; jit.log du 6 déc.). Avec ces
#    4 Go pris, la lecture du jeu échoue (build-134 : « Failed to open CDVD …chd: decompression error », les
#    décodeurs du CHD ne trouvent plus de mémoire) et Dolphin / Flycast manquent de place. Sans fastmem, GTA San
#    Andreas tourne à 57-60 i/s (build-131). Rétrova pose RETROVA_PS2_NO_FASTMEM=1 : la réservation est refusée,
#    ARMSX2 passe alors de lui-même en mode sans fastmem (vtlb_FastmemAreaUnavailable).
hostsys = ios.parent.parent / "common" / "Linux" / "LnxHostSys.cpp"
text = hostsys.read_text()
if "Rétrova : pas de fastmem" not in text:
    old = "\tif (alloc == MAP_FAILED)\n\t\talloc = mmap(nullptr, size, prot, flags, -1, 0);\n"
    if text.count(old) != 1:
        sys.exit("LnxHostSys.cpp : réservation de SharedMemoryMappingArea introuvable")
    new = """\t// Rétrova : pas de fastmem (zone de 4 Go refusée, place mémoire réservée aux jeux et aux autres moteurs)
\tif (alloc == MAP_FAILED && !jit && fixed_base_hint == 0 && size >= (static_cast<size_t>(1) << 32) && std::getenv("RETROVA_PS2_NO_FASTMEM"))
\t{
\t\tstd::fprintf(stderr, "@@RETROVA_FASTMEM@@ disabled by Retrova (size=%zu)\\n", size);
\t\terrno = ENOMEM;
\t\treturn nullptr;
\t}
""" + old
    text = text.replace(old, new, 1)
    for inc in ("#include <cstdlib>", "#include <cstdio>", "#include <cerrno>"):
        if inc not in text:
            text = inc + "\n" + text
    hostsys.write_text(text)
    print("LnxHostSys.cpp : fastmem désactivé par Rétrova")

# 6. Avertissement « Fastmem is not enabled » : il n'apparaît que lorsque la PS2 démarre après un autre moteur
#    lourd dans la même session (place mémoire insuffisante, voir 5). Journaux du 6 déc. (build-131) :
#    GTA San Andreas tourne alors quand même à 57-60 i/s. Le message reste dans ps2.log, plus à l'écran.
vmm = ios.parent.parent / "pcsx2" / "VMManager.cpp"
text = vmm.read_text()
if "Rétrova : fastmem absent" not in text:
    old = '\tif (!EmuConfig.Cpu.Recompiler.EnableFastmem)\n\t\tappend(ICON_FA_CIRCLE_EXCLAMATION, TRANSLATE_SV("VMManager", "Fastmem is not enabled, this will reduce performance."));\n'
    if text.count(old) != 1:
        sys.exit("VMManager.cpp : avertissement fastmem introuvable")
    new = '\tif (!EmuConfig.Cpu.Recompiler.EnableFastmem) // Rétrova : fastmem absent, noté dans le journal seulement\n\t\tstd::fprintf(stderr, "@@RETROVA_FASTMEM@@ unavailable (on-screen warning hidden)\\n");\n'
    text = text.replace(old, new, 1)
    if "#include <cstdio>" not in text:
        text = "#include <cstdio>\n" + text
    vmm.write_text(text)
    print("VMManager.cpp : avertissement fastmem dans le journal seulement")

# 7. Arrêt complet de la machine PS2 à la sortie d'un jeu (demande de Kacem, 6 déc. : « tu quittes, tu libères »).
#    ARMSX2 garde son fil de machine (mémoire PS2, caches, ~0,7 à 1,5 Go réels) jusqu'à la fermeture de l'appli :
#    les consoles lancées ensuite manquaient de place (Flycast « nvmem is DISABLED », Dolphin « mmap: Cannot
#    allocate memory »). ARMSX2 a déjà une sortie propre du fil (CPUThreadShutdown, utilisée pour changer de
#    moteur) : Rétrova la déclenche une fois le jeu arrêté. Le jeu PS2 suivant recrée la machine de zéro.
vmthread = ios / "Runtime" / "SceneDelegate+VMThread.mm"
text = vmthread.read_text()
if "ARMSX2_RetrovaReleaseVMThread" not in text:
    if "static std::atomic<bool> s_vmThreadShouldExit{false};" not in text:
        sys.exit("SceneDelegate+VMThread.mm : s_vmThreadShouldExit introuvable")
    text += """

// Rétrova : arrêt complet du fil de la machine PS2 (toute sa mémoire rendue). À appeler une fois le jeu arrêté.
// Renvoie true si le fil est arrêté (ou n'existait pas), false si un jeu tourne encore ou si le délai est dépassé.
extern "C" bool ARMSX2_RetrovaReleaseVMThread(double timeoutSeconds)
{
    std::unique_lock<std::mutex> lk(s_vmMutex);
    if (!s_vmThreadCreated)
        return true;
    if (s_vmThreadActive.load(std::memory_order_acquire))
        return false;
    std::fprintf(stderr, "@@RETROVA_RELEASE@@ vm_thread_exit_requested\\n");
    s_vmThreadShouldExit.store(true);
    s_vmCV.notify_all();
    const bool done = s_vmCV.wait_for(lk, std::chrono::duration<double>(timeoutSeconds), [] { return !s_vmThreadCreated; });
    std::fprintf(stderr, "@@RETROVA_RELEASE@@ vm_thread_exited=%d\\n", done ? 1 : 0);
    return done;
}
"""
    vmthread.write_text(text)
    print("SceneDelegate+VMThread.mm : arrêt complet de la machine PS2 pour Rétrova")

# 8. À l'arrêt complet, la zone de code réservée par Rétrova (bas de la mémoire, voir 4) n'est pas rendue au
#    système mais remise en réserve (sans mémoire réelle) : la machine suivante s'y réinstalle et reste rapide.
darwin = ios.parent.parent / "common" / "Darwin" / "DarwinMisc.cpp"
text = darwin.read_text()
if "Rétrova : zone remise en réserve" not in text:
    old = "\tif (rx_ptr)\n\t\tmunmap(rx_ptr, size);\n#if TARGET_OS_IPHONE\n\ts_legacy_code_base = nullptr;"
    if text.count(old) != 1:
        sys.exit("DarwinMisc.cpp : MunmapCodeDualMap introuvable")
    new = """\tif (rx_ptr)
\t{
\t\t// Rétrova : zone remise en réserve si c'est celle de Rétrova (MAP_FIXED, sans accès ni mémoire réelle)
\t\tconst char* retrova_region = std::getenv("RETROVA_PS2_CODE_REGION");
\t\tconst uintptr_t reserved = retrova_region ? static_cast<uintptr_t>(std::strtoull(retrova_region, nullptr, 16)) : 0;
\t\tif (reserved != 0 && reinterpret_cast<uintptr_t>(rx_ptr) == reserved &&
\t\t\tmmap(rx_ptr, size, PROT_NONE, MAP_ANON | MAP_PRIVATE | MAP_FIXED, -1, 0) != MAP_FAILED)
\t\t\tstd::fprintf(stderr, "@@JIT_ALLOC@@ retrova_rx_rereserved rx=%p size=0x%zx\\n", rx_ptr, size);
\t\telse
\t\t\tmunmap(rx_ptr, size);
\t}
#if TARGET_OS_IPHONE
\ts_legacy_code_base = nullptr;"""
    text = text.replace(old, new, 1)
    darwin.write_text(text)
    print("DarwinMisc.cpp : zone de code remise en réserve à l'arrêt")

# 9. Zone de code de Rétrova GARDÉE d'une machine PS2 à la suivante (remplace la remise en réserve de 8).
#    build-138 : après l'arrêt complet, la seconde PS2 de la session est partie en haut de la mémoire
#    (rx=0x70dab30000), test d'exécution raté, mode lent à 13 i/s. iOS ne laisse pas remplacer ni remettre en
#    réserve une zone déjà préparée par le script JIT ; on la garde donc telle quelle (adresse basse, déjà
#    préparée) et la machine suivante la reprend, avec un nouvel alias d'écriture.
darwin = ios.parent.parent / "common" / "Darwin" / "DarwinMisc.cpp"
text = darwin.read_text()
if "Rétrova : zone gardée" not in text:
    def swap(old, new, what):
        global text
        if text.count(old) != 1:
            sys.exit("DarwinMisc.cpp : " + what + " introuvable")
        text = text.replace(old, new, 1)

    swap("void* DarwinMisc::MmapCodeDualMap(size_t size)\n{",
         "// Rétrova : zone de code gardée entre deux machines PS2\n"
         "static void* s_retrova_kept_rx = nullptr;\n"
         "static size_t s_retrova_kept_size = 0;\n\n"
         "void* DarwinMisc::MmapCodeDualMap(size_t size)\n{", "MmapCodeDualMap")

    swap(r"""		if (reserved != 0 && size <= reserved_size)
			rx_ptr = mmap(reinterpret_cast<void*>(reserved), size, PROT_READ | PROT_EXEC, MAP_ANON | MAP_PRIVATE | MAP_FIXED, -1, 0);
""", r"""		if (reserved != 0 && size <= reserved_size && s_retrova_kept_rx == reinterpret_cast<void*>(reserved) && size <= s_retrova_kept_size)
		{
			// Rétrova : zone gardée de la machine précédente, reprise telle quelle
			if (g_code_rw_base != 0 && g_code_rw_offset != 0)
				vm_deallocate(mach_task_self(), static_cast<vm_address_t>(g_code_rw_base), static_cast<vm_size_t>(g_code_rw_size));
			g_code_rw_offset = 0;
			g_code_rw_base = 0;
			g_code_rw_size = 0;
			rx_ptr = s_retrova_kept_rx;
			retrova_reused = true;
			std::fprintf(stderr, "@@JIT_ALLOC@@ retrova_rx_reused rx=%p size=0x%zx\n", rx_ptr, size);
		}
		else if (reserved != 0 && size <= reserved_size)
		{
			rx_ptr = mmap(reinterpret_cast<void*>(reserved), size, PROT_READ | PROT_EXEC, MAP_ANON | MAP_PRIVATE | MAP_FIXED, -1, 0);
			if (rx_ptr == MAP_FAILED)
				std::fprintf(stderr, "@@JIT_ALLOC@@ retrova_rx_fixed_fail err=%d\n", errno);
		}
""", "placement dans la zone de Rétrova")

    swap("\tvoid* rx_ptr = MAP_FAILED;\n\tconst char* retrova_region",
         "\tvoid* rx_ptr = MAP_FAILED;\n\tbool retrova_reused = false;\n\tconst char* retrova_region", "variable rx_ptr")

    swap("\t\tif (!brk_ok)\n\t\t{\n\t\t\tmunmap(rx_ptr, size);",
         r"""		// Rétrova : zone reprise, déjà préparée ; le test d'exécution qui suit tranche
		if (!brk_ok && retrova_reused)
		{
			std::fprintf(stderr, "@@JIT_ALLOC@@ retrova_rx_reused_prepare_failed (zone already prepared)\n");
			brk_ok = true;
		}
""" + "\t\tif (!brk_ok)\n\t\t{\n\t\t\tmunmap(rx_ptr, size);", "échec de préparation TXM")

    swap('\tstd::fprintf(stderr, "@@JIT_ALLOC@@ dualmap_ok rx=',
         r"""	if (retrova_region && reinterpret_cast<uintptr_t>(rx_ptr) == static_cast<uintptr_t>(std::strtoull(retrova_region, nullptr, 16)))
	{
		s_retrova_kept_rx = rx_ptr;
		s_retrova_kept_size = size;
	}
""" + '\tstd::fprintf(stderr, "@@JIT_ALLOC@@ dualmap_ok rx=', "dualmap_ok")

    # Arrêt : la zone de Rétrova n'est ni rendue ni remise en réserve (remplace 8)
    start = text.index("\t\t// Rétrova : zone remise en réserve")
    begin = text.rindex("\tif (rx_ptr)\n\t{\n", 0, start)
    end = text.index("\t\t\tmunmap(rx_ptr, size);\n\t}\n", start) + len("\t\t\tmunmap(rx_ptr, size);\n\t}\n")
    text = text[:begin] + r"""	if (rx_ptr && rx_ptr == s_retrova_kept_rx)
	{
		// Rétrova : zone gardée pour la machine suivante (adresse basse, déjà préparée)
		std::fprintf(stderr, "@@JIT_ALLOC@@ retrova_rx_kept rx=%p size=0x%zx\n", rx_ptr, size);
		std::fflush(stderr);
	}
	else if (rx_ptr)
		munmap(rx_ptr, size);
""" + text[end:]
    if "#include <cerrno>" not in text:
        text = "#include <cerrno>\n" + text
    darwin.write_text(text)
    print("DarwinMisc.cpp : zone de code gardée d'une machine PS2 à la suivante")
