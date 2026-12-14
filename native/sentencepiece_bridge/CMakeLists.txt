cmake_minimum_required(VERSION 3.20)
project(sentencepiece_bridge LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_POSITION_INDEPENDENT_CODE ON)

include(FetchContent)

# CMake 4.x removed compatibility with cmake_minimum_required(< 3.5), which
# sentencepiece v0.2.0 and its bundled subprojects still declare.
set(CMAKE_POLICY_VERSION_MINIMUM "3.5" CACHE STRING "Minimum policy version for FetchContent subprojects" FORCE)

if(WIN32)
  # Prevent parent Flutter runner -DUNICODE/-D_UNICODE from breaking third-party Win32 ANSI calls.
  remove_definitions(-DUNICODE -D_UNICODE)
endif()

set(SPM_ENABLE_SHARED OFF CACHE BOOL "" FORCE)
set(SPM_BUILD_TEST OFF CACHE BOOL "" FORCE)
set(SPM_ENABLE_TCMALLOC OFF CACHE BOOL "" FORCE)
set(SPM_USE_BUILTIN_PROTOBUF ON CACHE BOOL "" FORCE)

FetchContent_Declare(
  sentencepiece
  GIT_REPOSITORY https://github.com/google/sentencepiece.git
  GIT_TAG v0.2.0
  GIT_SHALLOW TRUE
)

# Skip sentencepiece's own install() rules so `cmake --install` / INSTALL.vcxproj
# never attempts to write into Program Files or pollute the app bundle.
set(CMAKE_SKIP_INSTALL_RULES TRUE)
FetchContent_MakeAvailable(sentencepiece)
set(CMAKE_SKIP_INSTALL_RULES FALSE)

add_library(sentencepiece_bridge SHARED
  sentencepiece_bridge.cpp
  sentencepiece_bridge.h
)

target_include_directories(sentencepiece_bridge PRIVATE
  ${CMAKE_CURRENT_SOURCE_DIR}
  ${sentencepiece_SOURCE_DIR}/src
)

target_link_libraries(sentencepiece_bridge PRIVATE
  sentencepiece-static
)

if(MSVC)
  target_compile_options(sentencepiece_bridge PRIVATE /W3 $<$<CONFIG:Release>:/O2> /EHsc /utf-8)
  target_compile_definitions(sentencepiece_bridge PRIVATE _CRT_SECURE_NO_WARNINGS)
else()
  target_compile_options(sentencepiece_bridge PRIVATE -O3 -fvisibility=hidden)
  if(ANDROID)
    # Required for 16 KB page size compatibility on Android 15+
    target_link_options(sentencepiece_bridge PRIVATE "-Wl,-z,max-page-size=16384")
  endif()
endif()
