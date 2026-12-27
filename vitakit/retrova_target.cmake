# Cible de Rétrova, à la place de ios_target.cmake (app Hinoki) : le moteur PS Vita en bibliothèque, sans son interface.
# RETROVA_VITAKIT : dossier vitakit/ de Rétrova.
add_library(vita3k SHARED
	"${RETROVA_VITAKIT}/RetrovaVitaHost.cpp"
	"${RETROVA_VITAKIT}/RetrovaVitaPlatform.mm"
	ios/controls/virtual_pad.cpp
	ios/jit/ios_jit.cpp
	interface.cpp
	performance.cpp
)
set_source_files_properties("${RETROVA_VITAKIT}/RetrovaVitaPlatform.mm" PROPERTIES COMPILE_FLAGS "-fobjc-arc")
target_include_directories(vita3k PRIVATE ${CMAKE_CURRENT_SOURCE_DIR} "${RETROVA_VITAKIT}")
target_link_libraries(vita3k PRIVATE
	net savestate SDL3::SDL3 pugixml::pugixml moltenvk_static codec crypto miniz
	"-framework Foundation" "-framework UIKit" "-framework AVFoundation" "-framework GameController"
	"-framework CoreMotion" "-framework Security" "-framework VideoToolbox" "-framework Metal" "-framework QuartzCore")
target_link_options(vita3k PRIVATE
	"-Wl,-exported_symbols_list,${RETROVA_VITAKIT}/exports.txt" "-Wl,-dead_strip"
	# Annonces facultatives de l'interface de Hinoki (déclarées « weak ») : absentes ici
	"-Wl,-U,_v3k_trophy_unlocked" "-Wl,-U,_v3k_pipeline_warmup_started")
