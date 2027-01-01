# Builds the shared C engine (Core/) and the Android bridge into libcleanpage.so.
cmake_minimum_required(VERSION 3.22.1)
project(cleanpage C)

set(CORE_DIR ${CMAKE_CURRENT_SOURCE_DIR}/../../../../../Core)

add_library(cleanpage SHARED
    ${CORE_DIR}/cleanpage_core.c
    cp_session.c
    cleanpage_jni.c)
target_include_directories(cleanpage PRIVATE ${CORE_DIR} ${CMAKE_CURRENT_SOURCE_DIR})
target_compile_options(cleanpage PRIVATE -O2)
set_source_files_properties(cp_session.c cleanpage_jni.c PROPERTIES COMPILE_OPTIONS "-Wall;-Werror")
target_link_libraries(cleanpage jnigraphics m log)
