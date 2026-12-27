cmake_minimum_required(VERSION 3.18)
project(PaneoScenes LANGUAGES C CXX)

set(CMAKE_MSVC_RUNTIME_LIBRARY "MultiThreaded$<$<CONFIG:Debug>:Debug>")
set(qjs vendor/quickjs)
add_library(paneo_scene STATIC
    src/scene.cpp src/physics.cpp
    ${qjs}/quickjs.c ${qjs}/libregexp.c ${qjs}/libunicode.c ${qjs}/dtoa.c)
target_compile_features(paneo_scene PRIVATE c_std_11 cxx_std_17)
target_include_directories(paneo_scene PUBLIC include PRIVATE ${qjs})
target_compile_definitions(paneo_scene PRIVATE
    QUICKJS_NG_BUILD _GNU_SOURCE QJS_ENABLE_REF_COUNT_SATURATION)
if(MSVC)
    target_compile_definitions(paneo_scene PRIVATE
        _CRT_SECURE_NO_WARNINGS WIN32_LEAN_AND_MEAN NOMINMAX _WIN32_WINNT=0x0A00)
    target_compile_options(paneo_scene PRIVATE /utf-8 /bigobj /fp:precise
        "$<$<COMPILE_LANGUAGE:C>:/experimental:c11atomics>")
    target_link_options(paneo_scene INTERFACE /STACK:8388608)
else()
    target_compile_options(paneo_scene PRIVATE -ffp-contract=off
        "$<$<COMPILE_LANGUAGE:C>:-funsigned-char>")
    find_package(Threads REQUIRED)
    target_link_libraries(paneo_scene PUBLIC Threads::Threads m)
endif()

if(PROJECT_IS_TOP_LEVEL OR CMAKE_SOURCE_DIR STREQUAL PROJECT_SOURCE_DIR)
    include(CTest)
endif()
if(BUILD_TESTING)
    add_executable(scene_tests tests/runtime.cpp)
    target_link_libraries(scene_tests PRIVATE paneo_scene)
    add_test(NAME scene_runtime COMMAND scene_tests)
    add_executable(physics_tests tests/physics.cpp)
    target_compile_features(physics_tests PRIVATE cxx_std_17)
    target_include_directories(physics_tests PRIVATE src)
    target_link_libraries(physics_tests PRIVATE paneo_scene)
    add_test(NAME scene_physics COMMAND physics_tests)
endif()
