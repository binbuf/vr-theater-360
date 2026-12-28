cmake_minimum_required(VERSION 3.20)
project(vrplayer_core LANGUAGES CXX)
if(NOT CMAKE_BINARY_DIR STREQUAL CMAKE_SOURCE_DIR)
    file(TOUCH "${CMAKE_BINARY_DIR}/.gdignore")
endif()

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)

add_library(vrplayer_core STATIC
    src/core/player_core.cpp
    src/core/home_core.cpp
    src/core/media_core.cpp
    src/core/input_policy.cpp
    src/core/settings.cpp
)
target_include_directories(vrplayer_core PUBLIC src/core)

if(MSVC)
    target_compile_options(vrplayer_core PRIVATE /W4)
else()
    target_compile_options(vrplayer_core PRIVATE -Wall -Wextra -Wpedantic)
endif()

add_executable(vrplayer_core_tests tests/core/test_main.cpp)
target_link_libraries(vrplayer_core_tests PRIVATE vrplayer_core)
if(MSVC)
    target_compile_options(vrplayer_core_tests PRIVATE /W4)
else()
    target_compile_options(vrplayer_core_tests PRIVATE -Wall -Wextra -Wpedantic)
endif()

enable_testing()
add_test(NAME vrplayer_core_tests COMMAND vrplayer_core_tests)
