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

# 4. Zone de code PS2 dans les 64 premiers Go d'adresses. Journaux du 6 déc. : chaque fois que mmap a placé la
#    zone haut (0x70xxxxxxxx), le script l'a bien préparée mais le test d'exécution d'ARMSX2 a échoué
#    (SIGBUS) et la PS2 est passée en mode lent ; placée bas (0x151d00000), tout marchait. Rétrova demande
#    donc d'abord une adresse basse (indice, sans MAP_FIXED), puis laisse le système choisir en dernier recours.
text = darwin.read_text()
if "Rétrova : zone de code basse" not in text:
    old = "\tvoid* rx_ptr = mmap(nullptr, size, PROT_READ | PROT_EXEC, MAP_ANON | MAP_PRIVATE, -1, 0);\n\tif (rx_ptr == MAP_FAILED)\n\t{\n\t\tstd::fprintf(stderr, \"@@JIT_ALLOC@@ dualmap_rx_fail"
    if text.count(old) != 1:
        sys.exit("DarwinMisc.cpp : réservation de la zone de code (dualmap) introuvable")
    new = """\t// Rétrova : zone de code basse (sous 64 Go), là où le test d'exécution TXM réussit
\tconstexpr uintptr_t kRetrovaLowLimit = 0x1000000000ull;
\tconstexpr uintptr_t kRetrovaHintStep = 0x40000000ull;
\tvoid* rx_ptr = MAP_FAILED;
\tfor (uintptr_t hint = 0x140000000ull; hint + size <= kRetrovaLowLimit; hint += kRetrovaHintStep)
\t{
\t\tvoid* candidate = mmap(reinterpret_cast<void*>(hint), size, PROT_READ | PROT_EXEC, MAP_ANON | MAP_PRIVATE, -1, 0);
\t\tif (candidate == MAP_FAILED)
\t\t\tcontinue;
\t\tif (reinterpret_cast<uintptr_t>(candidate) + size <= kRetrovaLowLimit)
\t\t{
\t\t\trx_ptr = candidate;
\t\t\tbreak;
\t\t}
\t\tmunmap(candidate, size);
\t}
\tif (rx_ptr == MAP_FAILED)
\t\trx_ptr = mmap(nullptr, size, PROT_READ | PROT_EXEC, MAP_ANON | MAP_PRIVATE, -1, 0);
\tstd::fprintf(stderr, "@@JIT_ALLOC@@ retrova_rx_placement rx=%p low=%d\\n", rx_ptr,
\t\trx_ptr != MAP_FAILED && reinterpret_cast<uintptr_t>(rx_ptr) + size <= kRetrovaLowLimit);
\tif (rx_ptr == MAP_FAILED)
\t{
\t\tstd::fprintf(stderr, "@@JIT_ALLOC@@ dualmap_rx_fail"""
    text = text.replace(old, new, 1)
    darwin.write_text(text)
    print("DarwinMisc.cpp : zone de code basse")
