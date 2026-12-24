cmake_minimum_required(VERSION 3.12 FATAL_ERROR)
project(parser-clang)

# Without a build type, CMake doesn't optimize.
if(NOT CMAKE_BUILD_TYPE)
  set(CMAKE_BUILD_TYPE Release)
endif()

include(crystal.cmake)

######################
# Configure sources
######################

# Setup sources
# The build directory's generated.hpp goes first, as an in-tree build may have
# left another in include/.
include_directories(${PROJECT_BINARY_DIR}/include)
include_directories(${PROJECT_SOURCE_DIR}/src)
include_directories(${PROJECT_SOURCE_DIR}/include)

file(GLOB source_files "${PROJECT_SOURCE_DIR}/src/*.cpp")
add_executable(parser ${source_files})

# bindgen looks for the tool next to its sources, wherever it was built.
set_target_properties(parser PROPERTIES RUNTIME_OUTPUT_DIRECTORY ${PROJECT_SOURCE_DIR})

# Link against clang libraries
target_link_libraries(parser ${clang_libs})
if ("${CMAKE_BUILD_TYPE}" STREQUAL "Debug")
  message(STATUS "CLang Libs: ${clang_libs}")
endif()

# Link against LLVM libraries
target_link_libraries(parser ${llvm_libs})

# Look up the libraries LLVM depends on, as they may be outside the linker's
# default search paths (e.g. Homebrew on macOS)
foreach (lib ${system_libs})
  if ("${lib}" MATCHES "^-l(.+)$")
    find_library(system_lib_${CMAKE_MATCH_1} NAMES ${CMAKE_MATCH_1})
    if (system_lib_${CMAKE_MATCH_1})
      set(lib ${system_lib_${CMAKE_MATCH_1}})
    endif ()
  endif ()
  target_link_libraries(parser ${lib})
endforeach ()

# Newer Clang drivers ask libxcselect for the SDK, which llvm-config omits
if (APPLE)
  find_library(xcselect_library xcselect)
  if (xcselect_library)
    target_link_libraries(parser ${xcselect_library})
  endif ()
endif ()

if ("${CMAKE_BUILD_TYPE}" STREQUAL "Debug")
  message(STATUS "LLVM Libs: ${llvm_libs}")
endif ()

message(STATUS "CMake System Name: ${CMAKE_SYSTEM_NAME}")

# Enable threads
set(THREADS_PREFER_PTHREAD_FLAG ON)
find_package(Threads REQUIRED)
target_link_libraries(parser Threads::Threads)

# PCRE2 may live outside the default search paths (e.g. Homebrew on macOS)
find_path(pcre2_include_dir pcre2.h)
find_library(pcre2_library pcre2-8 HINTS ${pcre2_include_dir}/../lib)
if (NOT pcre2_include_dir OR NOT pcre2_library)
  message(FATAL_ERROR "PCRE2 not found")
endif ()

target_include_directories(parser PRIVATE ${pcre2_include_dir})
target_link_libraries(parser ${pcre2_library})
