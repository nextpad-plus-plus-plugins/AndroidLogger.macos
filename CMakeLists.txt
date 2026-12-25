cmake_minimum_required(VERSION 3.20)
set(CMAKE_OSX_DEPLOYMENT_TARGET "11.0" CACHE STRING "Minimum macOS version")
set(CMAKE_OSX_ARCHITECTURES "arm64;x86_64" CACHE STRING "Universal binary")

project(AndroidLogger VERSION 1.0.0 LANGUAGES CXX OBJCXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_OBJCXX_STANDARD 17)
set(CMAKE_CXX_VISIBILITY_PRESET hidden)

# Host plugin interface + Scintilla/Lexilla (READ ONLY). The ILexer5 the
# factory returns crosses the dylib boundary into the host's
# NppExternalLexerManager, so it compiles against the host's own headers and
# lexlib sources (GedcomLexer.macos precedent).
set(NPP_MACOS_ROOT "${CMAKE_CURRENT_SOURCE_DIR}/../../notepad-plus-plus-macos"
    CACHE PATH "Path to the notepad-plus-plus-macos checkout")
set(LEXILLA_DIR "${NPP_MACOS_ROOT}/lexilla")

add_library(AndroidLogger SHARED
    src/AndroidLoggerPlugin.mm
    src/LogLexer.cpp
    "${LEXILLA_DIR}/lexlib/DefaultLexer.cxx"
    "${LEXILLA_DIR}/lexlib/LexAccessor.cxx"
    "${LEXILLA_DIR}/lexlib/PropSetSimple.cxx"
    "${LEXILLA_DIR}/lexlib/WordList.cxx"
    "${LEXILLA_DIR}/lexlib/CharacterSet.cxx"
    "${LEXILLA_DIR}/lexlib/InList.cxx"
    "${LEXILLA_DIR}/lexlib/CharacterCategory.cxx"
)
set_target_properties(AndroidLogger PROPERTIES PREFIX "" SUFFIX ".dylib")

target_compile_options(AndroidLogger PRIVATE
    -Wall -Wno-unused-parameter -fvisibility=hidden
    $<$<COMPILE_LANGUAGE:OBJCXX>:-fobjc-arc>)

target_include_directories(AndroidLogger PRIVATE
    src
    "${NPP_MACOS_ROOT}/src"
    "${NPP_MACOS_ROOT}/scintilla/include"
    "${LEXILLA_DIR}/include"
    "${LEXILLA_DIR}/lexlib")

target_link_libraries(AndroidLogger PRIVATE "-framework Cocoa")
target_link_options(AndroidLogger PRIVATE "-Wl,-current_version,${PROJECT_VERSION}")

set(PLUGIN_INSTALL_DIR
    "$ENV{HOME}/Library/Application Support/Nextpad++/plugins/AndroidLogger")
install(TARGETS AndroidLogger DESTINATION "${PLUGIN_INSTALL_DIR}")
install(FILES resources/AndroidLogger.xml LICENSE
        DESTINATION "${PLUGIN_INSTALL_DIR}/resources")
# Load-bearing: the host refuses the lexer half without
# plugins/Config/<module>.xml (release zips ship it top-level as Config/).
install(FILES resources/AndroidLogger.xml
        DESTINATION "$ENV{HOME}/Library/Application Support/Nextpad++/plugins/Config")
