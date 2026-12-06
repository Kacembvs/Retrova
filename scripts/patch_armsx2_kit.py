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
\t\tunsetenv("RETROVA_PS2_CODE_REGION");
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

# 5. Accès mémoire rapide (fastmem) : ARMSX2 réserve 4 Go d'un seul tenant au premier démarrage de la PS2.
#    Journal du 6 déc. (build-127) : PS2 lancée après une partie GameCube, Dreamcast et Wii → réservation
#    refusée (@@HOST_MMAP_FAIL@@ op=reserve size=4295032832 err=12) → fastmem coupé pour toute la session,
#    PS2 lente. Rétrova réserve cette place dès son démarrage (RetrovaCore.m, sans mémoire réelle) et la
#    transmet (RETROVA_PS2_FASTMEM_REGION / _SIZE) ; ARMSX2 s'y installe (MAP_FIXED sur la réserve), une fois.
hostsys = ios.parent.parent / "common" / "Linux" / "LnxHostSys.cpp"
text = hostsys.read_text()
if "Rétrova : réserve fastmem" not in text:
    old = "\tif (alloc == MAP_FAILED)\n\t\talloc = mmap(nullptr, size, prot, flags, -1, 0);\n"
    if text.count(old) != 1:
        sys.exit("LnxHostSys.cpp : réservation de SharedMemoryMappingArea introuvable")
    new = """\t// Rétrova : réserve fastmem faite au démarrage de Rétrova (4 Go introuvables plus tard dans la session)
\tif (alloc == MAP_FAILED && !jit && fixed_base_hint == 0)
\t{
\t\tconst char* retrova_region = std::getenv("RETROVA_PS2_FASTMEM_REGION");
\t\tconst char* retrova_size = std::getenv("RETROVA_PS2_FASTMEM_SIZE");
\t\tif (retrova_region && retrova_size)
\t\t{
\t\t\tconst uintptr_t reserved = static_cast<uintptr_t>(std::strtoull(retrova_region, nullptr, 16));
\t\t\tconst size_t reserved_size = static_cast<size_t>(std::strtoull(retrova_size, nullptr, 16));
\t\t\tif (reserved != 0 && size <= reserved_size && size >= (static_cast<size_t>(1) << 32))
\t\t\t{
\t\t\t\talloc = mmap(reinterpret_cast<void*>(reserved), size, prot, flags | MAP_FIXED, -1, 0);
\t\t\t\tunsetenv("RETROVA_PS2_FASTMEM_REGION");
\t\t\t\tstd::fprintf(stderr, "@@RETROVA_FASTMEM@@ reserved=%p size=%zu ok=%d\\n", reinterpret_cast<void*>(reserved), size, alloc != MAP_FAILED);
\t\t\t}
\t\t}
\t}
""" + old
    text = text.replace(old, new, 1)
    if "#include <cstdlib>" not in text:
        text = "#include <cstdlib>\n" + text
    if "#include <cstdio>" not in text:
        text = "#include <cstdio>\n" + text
    hostsys.write_text(text)
    print("LnxHostSys.cpp : fastmem dans la réserve de Rétrova")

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
