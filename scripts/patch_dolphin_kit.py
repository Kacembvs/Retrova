#!/usr/bin/env python3
"""Adapte DolphiniOS (Dolphin pour iPhone) pour qu'il se construise en moteur chargé par Rétrova.

1. Source/iOS/Library/CMakeLists.txt : la bibliothèque « dolphin » reçoit l'hôte Rétrova (gckit/).
2. Common/FileUtil.cpp : le dossier Sys (données de Dolphin) est lu dans le framework, désigné par la
   variable d'environnement RETROVA_DOLPHIN_SYS, et non à la racine de l'app.
Le script est idempotent.
"""
import sys
from pathlib import Path

root = Path(sys.argv[1])
kit = Path(sys.argv[2]).resolve()

lib = root / "Source/iOS/Library/CMakeLists.txt"
text = lib.read_text()
if "RETROVA" not in text:
    old = """add_library(dolphin SHARED
  Host.mm
  HostQueue.h
  HostQueue.mm
)"""
    if old not in text:
        sys.exit("Library/CMakeLists.txt : add_library(dolphin …) introuvable (version de DolphiniOS différente ?)")
    new = f"""# Rétrova : hôte du moteur (fonctions retrova_gc_*), compilé avec ARC
set(RETROVA_GC_KIT_DIR "{kit}")
file(GLOB RETROVA_GC_SOURCES "${{RETROVA_GC_KIT_DIR}}/*.mm")
set_source_files_properties(${{RETROVA_GC_SOURCES}} PROPERTIES COMPILE_FLAGS "-fobjc-arc")
add_library(dolphin SHARED
  Host.mm
  HostQueue.h
  HostQueue.mm
  ${{RETROVA_GC_SOURCES}}
)
target_include_directories(dolphin PRIVATE ${{CMAKE_CURRENT_SOURCE_DIR}})
target_link_libraries(dolphin PRIVATE "-framework UIKit" "-framework MetalKit" "-framework AVFoundation")"""
    lib.write_text(text.replace(old, new, 1))
    print("Library/CMakeLists.txt : hôte Rétrova ajouté")

fu = root / "Source/Core/Common/FileUtil.cpp"
text = fu.read_text()
if "RETROVA_DOLPHIN_SYS" not in text:
    old = """#if defined(__APPLE__)
  const std::string sys_directory = GetBundleDirectory() + DIR_SEP SYSDATA_DIR DIR_SEP;"""
    if old not in text:
        sys.exit("FileUtil.cpp : chemin du dossier Sys introuvable")
    new = """#if defined(IPHONEOS)
  // Rétrova : Sys est livré dans DolphinKit.framework
  const char* retrova_sys = getenv("RETROVA_DOLPHIN_SYS");
  const std::string sys_directory = (retrova_sys && *retrova_sys) ?
                                        std::string(retrova_sys) + DIR_SEP :
                                        GetBundleDirectory() + DIR_SEP SYSDATA_DIR DIR_SEP;
#elif defined(__APPLE__)
  const std::string sys_directory = GetBundleDirectory() + DIR_SEP SYSDATA_DIR DIR_SEP;"""
    text = text.replace(old, new, 1)
    if "#include <cstdlib>" not in text:
        text = text.replace("#include <string>", "#include <cstdlib>\n#include <string>", 1)
    fu.write_text(text)
    print("FileUtil.cpp : dossier Sys de Rétrova")

# 3. JIT sur iOS 26 (TXM) : Rétrova est lancée par StikDebug avec le script universal.js (le même pour
#    Flycast, ARMSX2 et Dolphin). DolphiniOS demande sa zone de code avec « brk #0x69 », la convention du
#    script legacy.js, que universal.js ne traite pas (le jeu reste bloqué au démarrage). On utilise la
#    convention de universal.js : x0 = adresse, x1 = taille, x16 = 1 (préparer la zone), brk #0xf00d.
txm = root / "Source/Core/Common/MemoryUtil_iOS_LuckTXM.cpp"
text = txm.read_text()
if "0xf00d" not in text:
    old = """  asm ("mov x0, %0\\n"
       "mov x1, %1\\n"
       "brk #0x69" :: "r" (rx_ptr), "r" (size) : "x0", "x1");"""
    if old not in text:
        sys.exit("MemoryUtil_iOS_LuckTXM.cpp : demande de zone JIT (brk #0x69) introuvable")
    new = """  // Rétrova : convention du script universal.js de StikDebug (préparer la zone : x16 = 1)
  asm volatile ("mov x0, %0\\n"
                "mov x1, %1\\n"
                "mov x16, #1\\n"
                "brk #0xf00d" :: "r" (rx_ptr), "r" (size) : "x0", "x1", "x16", "memory");"""
    txm.write_text(text.replace(old, new, 1))
    print("MemoryUtil_iOS_LuckTXM.cpp : JIT par universal.js")
