cmake_minimum_required(VERSION 3.24)
project(BalatroHelper LANGUAGES CXX)

if(NOT WIN32)
  message(FATAL_ERROR "Balatro Helper injector is Windows-only")
endif()
if(NOT CMAKE_SIZEOF_VOID_P EQUAL 8)
  message(FATAL_ERROR "Balatro Helper injector must be built as x64")
endif()

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)
set(CMAKE_MSVC_RUNTIME_LIBRARY "MultiThreaded$<$<CONFIG:Debug>:Debug>")

# Embed lua/helper.lua exactly as reviewed. The generated header lives only in
# the build directory; CI also publishes helper.lua and its SHA-256.
set_property(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS
  "${CMAKE_CURRENT_SOURCE_DIR}/lua/helper.lua")
file(READ "${CMAKE_CURRENT_SOURCE_DIR}/lua/helper.lua" HELPER_LUA_HEX HEX)
string(REGEX REPLACE "([0-9a-f][0-9a-f])" "0x\\1," HELPER_LUA_BYTES "${HELPER_LUA_HEX}")
file(MAKE_DIRECTORY "${CMAKE_CURRENT_BINARY_DIR}/generated")
file(WRITE "${CMAKE_CURRENT_BINARY_DIR}/generated/helper_lua.hpp"
"#pragma once\n"
"#include <cstddef>\n"
"namespace balatro_helper::generated {\n"
"inline constexpr unsigned char kHelperLua[] = {${HELPER_LUA_BYTES}};\n"
"inline constexpr std::size_t kHelperLuaSize = sizeof(kHelperLua);\n"
"}  // namespace balatro_helper::generated\n")

add_library(balatro_helper_patch STATIC src/patch.cpp)
target_include_directories(balatro_helper_patch PUBLIC src)

add_library(version SHARED
  src/version_proxy.cpp
  src/injector.cpp
  src/version.def
  src/version.rc
)
set_target_properties(version PROPERTIES
  OUTPUT_NAME "version"
  PREFIX ""
  MSVC_RUNTIME_LIBRARY "MultiThreaded$<$<CONFIG:Debug>:Debug>"
)
target_include_directories(version PRIVATE src "${CMAKE_CURRENT_BINARY_DIR}")
target_link_libraries(version PRIVATE balatro_helper_patch)
target_compile_definitions(version PRIVATE
  WIN32_LEAN_AND_MEAN
  NOMINMAX
  UNICODE
  _UNICODE
)

if(MSVC)
  target_compile_options(version PRIVATE /W4 /WX /permissive- /GS /guard:cf)
  target_compile_options(balatro_helper_patch PRIVATE /W4 /WX /permissive- /GS /guard:cf)
  target_link_options(version PRIVATE /guard:cf /Brepro /DEBUG:NONE /INCREMENTAL:NO)
endif()

enable_testing()
add_executable(patch_tests tests/test_patch.cpp)
target_link_libraries(patch_tests PRIVATE balatro_helper_patch)
add_test(NAME patch_tests COMMAND patch_tests)
