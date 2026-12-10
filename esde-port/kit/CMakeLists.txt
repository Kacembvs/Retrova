# Rétrova — ESDEKit.framework : le moteur d'ES-DE (es-core + es-app, MIT) compilé pour iOS, chargé par Rétrova.
cmake_minimum_required(VERSION 3.20)
project(ESDEKit LANGUAGES C CXX OBJC OBJCXX)

set(E "${ESDE_SRC}")
set(D "${DEPS}")
set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)

file(GLOB_RECURSE ESDE_SOURCES "${E}/es-core/src/*.cpp" "${E}/es-app/src/*.cpp")
list(FILTER ESDE_SOURCES EXCLUDE REGEX "Android|Windows")

add_library(ESDEKit SHARED ${ESDE_SOURCES} glue/ESDEGlue.mm glue/ConvertPDF.mm glue/InputOverlay.cpp)

target_compile_definitions(ESDEKit PRIVATE __IOS__ USE_OPENGLES GLM_FORCE_CXX17 GLM_FORCE_XYZW_ONLY
    USE_BUNDLED_CERTIFICATES FREEIMAGE_LIB GLES_SILENCE_DEPRECATION NDEBUG)
target_compile_options(ESDEKit PRIVATE -O2 -w)
set_source_files_properties(glue/ESDEGlue.mm glue/ConvertPDF.mm PROPERTIES COMPILE_OPTIONS "-fobjc-arc")

target_include_directories(ESDEKit PRIVATE
    ${CMAKE_CURRENT_SOURCE_DIR}/../stubs
    ${E}/es-core/src ${E}/es-app/src ${E}/es-pdf-converter/src
    ${E}/external/CImg ${E}/external/glm ${E}/external/lunasvg/include ${E}/external/rapidjson/include
    ${E}/external/rlottie/inc ${E}/external/utfcpp/source
    ${D}/include ${D}/include/freetype2 ${D}/include/harfbuzz)

target_link_options(ESDEKit PRIVATE "-F${LIBS_DIR}")
target_link_libraries(ESDEKit PRIVATE
    ${D}/lib/libSDL2.a ${D}/lib/libfreetype.a ${D}/lib/libharfbuzz.a ${D}/lib/libpugixml.a
    ${D}/lib/libgit2.a ${D}/lib/libcurl.a ${D}/lib/libfreeimage.a
    ${D}/lib/libicui18n.a ${D}/lib/libicuuc.a ${D}/lib/libicudata.a
    ${D}/lib/librlottie.a ${D}/lib/liblunasvg.a ${D}/lib/libplutovg.a
    "-framework ESDELibs"
    "-framework Foundation" "-framework UIKit" "-framework CoreFoundation" "-framework CoreGraphics"
    "-framework QuartzCore" "-framework OpenGLES" "-framework Metal" "-framework GameController"
    "-framework CoreHaptics" "-framework CoreMotion" "-framework AVFoundation" "-framework AudioToolbox"
    "-framework CoreAudio" "-framework CoreBluetooth" "-framework CoreVideo" "-framework CoreMedia"
    "-framework Security" "-framework SystemConfiguration" "-framework Network" "-framework CoreTelephony" "-framework ImageIO" "-framework CoreText"
    z iconv c++)

set_target_properties(ESDEKit PROPERTIES
    FRAMEWORK TRUE
    MACOSX_FRAMEWORK_IDENTIFIER com.kacembvs.retrova.esdekit
    MACOSX_FRAMEWORK_BUNDLE_VERSION 1
    MACOSX_FRAMEWORK_SHORT_VERSION_STRING 1.0
    INSTALL_NAME_DIR "@rpath"
    BUILD_WITH_INSTALL_RPATH ON
    INSTALL_RPATH "@loader_path/..;@executable_path/Frameworks")
