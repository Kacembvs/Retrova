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
