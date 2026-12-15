cmake_minimum_required(VERSION 3.24)
file(STRINGS "${CMAKE_CURRENT_SOURCE_DIR}/../src/Version.h" version_lines REGEX "^#define VER_(MAJOR|MINOR|PATCH) [0-9]+")
foreach(part MAJOR MINOR PATCH)
    foreach(line IN LISTS version_lines)
        if(line MATCHES "^#define VER_${part} ([0-9]+)$")
            set(version_${part} "${CMAKE_MATCH_1}")
        endif()
    endforeach()
    if(NOT DEFINED version_${part})
        message(FATAL_ERROR "Missing version part ${part}")
    endif()
endforeach()
set(CMAKE_OSX_DEPLOYMENT_TARGET "15.0" CACHE STRING "Minimum macOS deployment target")
if(CMAKE_OSX_DEPLOYMENT_TARGET VERSION_LESS "15.0")
    message(FATAL_ERROR "Everon requires macOS 15 or newer")
endif()
project(Everon VERSION "${version_MAJOR}.${version_MINOR}.${version_PATCH}" LANGUAGES OBJC)
option(EVERON_WARNINGS_AS_ERRORS "Treat compiler warnings as errors" ON)
file(READ "${CMAKE_CURRENT_SOURCE_DIR}/../windows/zig/update_public_key.hex" everon_update_key_file)
string(REGEX REPLACE "\n$" "" everon_update_key "${everon_update_key_file}")
string(LENGTH "${everon_update_key}" everon_update_key_length)
if(NOT everon_update_key STREQUAL "UNCONFIGURED")
    if(NOT everon_update_key_length EQUAL 768 OR NOT everon_update_key MATCHES "^[89abcdef][0-9a-f]+[13579bdf]$")
        message(FATAL_ERROR "Invalid pinned update public key")
    endif()
endif()

add_executable(Everon MACOSX_BUNDLE
    src/main.m
    src/AppDelegate.m
    src/PowerManager.m
    src/HotkeyManager.m
    src/Localization.m
    src/RuntimePolicy.m
    src/UpdateManifest.m
    src/UpdateCheck.m
    src/UpdateSchedule.m
    src/UpdateStage.m
    src/UpdateInstall.m
)

target_include_directories(Everon PRIVATE src)
target_compile_definitions(Everon PRIVATE EVERON_UPDATE_PUBLIC_MODULUS="${everon_update_key}")
target_compile_options(Everon PRIVATE -Wall -Wextra -Wpedantic -Wno-deprecated-declarations -fobjc-arc)
if(EVERON_WARNINGS_AS_ERRORS)
    target_compile_options(Everon PRIVATE -Werror)
endif()

target_link_libraries(Everon PRIVATE
    "-framework AppKit"
    "-framework Foundation"
    "-framework IOKit"
    "-framework ServiceManagement"
    "-framework UserNotifications"
    "-framework CoreGraphics"
    "-framework Carbon"
    "-framework Security"
    z
)

set_target_properties(Everon PROPERTIES
    MACOSX_BUNDLE_INFO_PLIST "${CMAKE_CURRENT_SOURCE_DIR}/Info.plist.in"
    MACOSX_BUNDLE_BUNDLE_NAME "Everon"
    MACOSX_BUNDLE_GUI_IDENTIFIER "io.github.stanleyll0yd.everon"
    MACOSX_BUNDLE_SHORT_VERSION_STRING "${PROJECT_VERSION}"
    MACOSX_BUNDLE_BUNDLE_VERSION "${PROJECT_VERSION}"
    OUTPUT_NAME "Everon"
)

add_custom_command(TARGET Everon POST_BUILD
    COMMAND "${CMAKE_COMMAND}" -E copy_directory
            "${CMAKE_CURRENT_SOURCE_DIR}/resources"
            "$<TARGET_BUNDLE_DIR:Everon>/Contents/Resources"
    COMMAND "${CMAKE_COMMAND}" -E copy_if_different
            "${CMAKE_CURRENT_SOURCE_DIR}/../assets/Everon.icns"
            "$<TARGET_BUNDLE_DIR:Everon>/Contents/Resources/Everon.icns"
)
enable_testing()
add_executable(EveronStateTests tests/StateTests.m src/RuntimePolicy.m src/PowerManager.m)
target_include_directories(EveronStateTests PRIVATE src)
target_compile_options(EveronStateTests PRIVATE -Wall -Wextra -Wpedantic -Werror -fobjc-arc)
target_link_libraries(EveronStateTests PRIVATE "-framework Foundation" "-framework IOKit")
add_test(NAME NativeState COMMAND EveronStateTests)


add_executable(EveronUpdateTests tests/UpdateTests.m src/UpdateManifest.m src/UpdateCheck.m src/UpdateSchedule.m src/UpdateStage.m)
target_include_directories(EveronUpdateTests PRIVATE src)
target_compile_definitions(EveronUpdateTests PRIVATE EVERON_UPDATE_PUBLIC_MODULUS="${everon_update_key}")
target_compile_options(EveronUpdateTests PRIVATE -Wall -Wextra -Wpedantic -Werror -fobjc-arc)
target_link_libraries(EveronUpdateTests PRIVATE "-framework Foundation" "-framework Security" z)
add_test(NAME NativeUpdateManifest COMMAND EveronUpdateTests)
