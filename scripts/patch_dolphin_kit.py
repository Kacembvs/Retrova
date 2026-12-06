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

# 4. Zone de code JIT (TXM) : DolphiniOS réserve 512 Mo d'un bloc. Après une partie PS2 ou Dreamcast dans
#    le même processus (ARMSX2 et Flycast gardent leurs grandes réservations), ce bloc ne trouve plus de
#    place : mmap échoue (MAP_FAILED, non testé par l'original), puis vm_remap renvoie 0x4 et le jeu
#    GameCube plante. Rétrova essaie 512 Mo, puis 256, 128 et 64 Mo, et ne garde que la taille obtenue.
text = txm.read_text()
if "Rétrova : taille de zone JIT adaptée" not in text:
    start = text.find("  const size_t size = EXECUTABLE_REGION_SIZE;\n")
    end_marker = "  u8* rw_ptr = reinterpret_cast<u8*>(rw_region);\n"
    end = text.find(end_marker)
    if start < 0 or end < 0 or end < start:
        sys.exit("MemoryUtil_iOS_LuckTXM.cpp : réservation de la zone JIT introuvable")
    new = """  // Rétrova : taille de zone JIT adaptée à la place restante (512, 256, 128 puis 64 Mo)
  constexpr size_t MIN_EXECUTABLE_REGION_SIZE = 64 * 1024 * 1024;
  size_t size = EXECUTABLE_REGION_SIZE;
  u8* rx_ptr = nullptr;
  vm_address_t rw_region = 0;
  kern_return_t retval = KERN_NO_SPACE;
  // Zone réservée par Rétrova dès son démarrage, dans le bas de la mémoire (RetrovaCore.m) : sur les
  // iPhone à TXM, une zone JIT placée haut est préparée mais ne s'exécute pas. Utilisée une seule fois.
  uintptr_t reserved = 0;
  size_t reserved_size = 0;
  if (const char* region = std::getenv("RETROVA_DOLPHIN_CODE_REGION"))
  {
    reserved = static_cast<uintptr_t>(std::strtoull(region, nullptr, 16));
    if (const char* length = std::getenv("RETROVA_DOLPHIN_CODE_SIZE"))
      reserved_size = static_cast<size_t>(std::strtoull(length, nullptr, 16));
    unsetenv("RETROVA_DOLPHIN_CODE_REGION");
  }
  for (; size >= MIN_EXECUTABLE_REGION_SIZE; size /= 2)
  {
    void* mapped = MAP_FAILED;
    if (reserved != 0 && size <= reserved_size)
    {
      mapped = mmap(reinterpret_cast<void*>(reserved), size, PROT_READ | PROT_EXEC, MAP_ANON | MAP_PRIVATE | MAP_FIXED, -1, 0);
      reserved = 0;
    }
    // Sinon, adresse basse d'abord (sous 64 Go), puis n'importe où
    for (uintptr_t hint = 0x140000000ull; mapped == MAP_FAILED && hint + size <= 0x1000000000ull; hint += 0x40000000ull)
    {
      void* candidate = mmap(reinterpret_cast<void*>(hint), size, PROT_READ | PROT_EXEC, MAP_ANON | MAP_PRIVATE, -1, 0);
      if (candidate == MAP_FAILED)
        continue;
      if (reinterpret_cast<uintptr_t>(candidate) + size <= 0x1000000000ull)
      {
        mapped = candidate;
        break;
      }
      munmap(candidate, size);
    }
    if (mapped == MAP_FAILED)
      mapped = mmap(nullptr, size, PROT_READ | PROT_EXEC, MAP_ANON | MAP_PRIVATE, -1, 0);
    if (mapped == MAP_FAILED)
      continue;
    rx_ptr = static_cast<u8*>(mapped);

    // Convention du script universal.js (préparer la zone : x16 = 1)
    asm volatile ("mov x0, %0\\n"
                  "mov x1, %1\\n"
                  "mov x16, #1\\n"
                  "brk #0xf00d" :: "r" (rx_ptr), "r" (size) : "x0", "x1", "x16", "memory");

    vm_address_t target = reinterpret_cast<vm_address_t>(rx_ptr);
    vm_prot_t cur_protection = 0;
    vm_prot_t max_protection = 0;
    rw_region = 0;
    retval = vm_remap(mach_task_self(), &rw_region, size, 0, true, mach_task_self(), target, false,
                      &cur_protection, &max_protection, VM_INHERIT_DEFAULT);
    if (retval == KERN_SUCCESS)
      break;
    munmap(rx_ptr, size);
    rx_ptr = nullptr;
  }
  if (rx_ptr == nullptr)
  {
    PanicAlertFmt("AllocateExecutableMemoryRegion failed! no room for the JIT region (last vm_remap {0:#x})", retval);
    return;
  }
  std::fprintf(stderr, "Rétrova GC: zone JIT de %zu Mo à %p\\n", size / (1024 * 1024), static_cast<void*>(rx_ptr));

"""
    text = text[:start] + new + text[end:]
    if "#include <cstdio>" not in text:
        text = text.replace("#include ", "#include <cstdio>\n#include <cstdlib>\n#include ", 1)
    txm.write_text(text)
    print("MemoryUtil_iOS_LuckTXM.cpp : taille de zone JIT adaptée")
