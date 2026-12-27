# Cible de Rétrova, à la place de cmake/ios/App.cmake (app XeniOS) : le moteur Xbox 360 en bibliothèque.
# RETROVA_X360KIT : dossier x360kit/ de Rétrova.
set(_ios "${PROJECT_SOURCE_DIR}/src/xenia/ui/ios")
add_library(retrova-x360 SHARED
  "${RETROVA_X360KIT}/RetrovaX360Host.mm"
  "${_ios}/game/ios_metal_view.mm"
  "${_ios}/game/surface_ios.mm"
  "${_ios}/game/window_ios.mm"
  "${_ios}/launcher/zar_converter.cc"
)
set_target_properties(retrova-x360 PROPERTIES OUTPUT_NAME X360Kit)
add_dependencies(retrova-x360 xenia-ios-version)
target_compile_options(retrova-x360 PRIVATE "$<$<COMPILE_LANGUAGE:OBJC,OBJCXX>:-fblocks>" -Wno-nullability-completeness)
target_include_directories(retrova-x360 PRIVATE
  "${PROJECT_SOURCE_DIR}" "${PROJECT_SOURCE_DIR}/src" "${PROJECT_SOURCE_DIR}/third_party"
  "${PROJECT_SOURCE_DIR}/third_party/glslang" "${PROJECT_SOURCE_DIR}/third_party/rapidjson/include")
target_compile_definitions(retrova-x360 PRIVATE XBYAK_NO_OP_NAMES XBYAK_ENABLE_OMITTED_OPERAND)
target_link_libraries(retrova-x360 PRIVATE
  xenia-apu xenia-apu-nop xenia-apu-phase xenia-apu-sdl xenia-apu-voice-apple
  xenia-base xenia-core xenia-cpu xenia-cpu-backend-a64 xenia-gpu xenia-gpu-metal
  xenia-helper-sdl xenia-hid xenia-hid-nop xenia-kernel xenia-patcher
  xenia-ui xenia-ui-metal xenia-vfs
  capstone dxbc fmt imgui libavcodec libavformat libavutil mspack snappy xxhash zarchive zstd z
  "-framework AVFoundation" "-framework AudioToolbox" "-framework CoreFoundation" "-framework Foundation"
  "-framework GameController" "-framework IOSurface" "-framework Metal" "-framework MetalKit" "-framework Network"
  "-framework QuartzCore" "-framework Security" "-framework UIKit"
)
target_link_options(retrova-x360 PRIVATE
  "-Wl,-u,___clear_cache" "-Wl,-dead_strip"
  "-Wl,-exported_symbols_list,${RETROVA_X360KIT}/exports.txt")
