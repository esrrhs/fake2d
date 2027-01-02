# Emscripten browser targets.
#
#   fake2d_hello_web  the full demo host (launcher + all catalogue demos, FakeLua)
#                     -> build-web/web/fake2d_hello.html/.js/.wasm/.data
#   fake2d_web        the original zero-asset C++ showcase kept from the first port
#
# Configure from the repository root with:
#
#   emcmake cmake -S . -B build-web -DFAKE2D_BUILD_WEB=ON \
#       -DFAKE2D_FAKELUA_SOURCE_DIR=/path/to/fakelua -DCMAKE_BUILD_TYPE=Release
#   cmake --build build-web --target fake2d_hello_web -j
#   python3 -m http.server 8123 -d build-web/web
#   open http://127.0.0.1:8123/fake2d_hello.html[?demo=windmill]

# The demo asset tree must be complete: generated maps/sheets/clips are made by
# a native fake2d_hello --generate-assets run (generated files are not in git).
set(FAKE2D_WEB_ASSET_DIR "${CMAKE_SOURCE_DIR}/assets" CACHE PATH
    "Asset directory preloaded into the web build")

set(FAKE2D_WEB_COMMON_LINK_OPTIONS
    "-sUSE_GLFW=3"
    "-sMIN_WEBGL_VERSION=2"
    "-sMAX_WEBGL_VERSION=2"
    "-sALLOW_MEMORY_GROWTH=1"
    "-sSTACK_SIZE=4MB"
    "-fwasm-exceptions"
    "-sFORCE_FILESYSTEM=1"
    "-lidbfs.js"
    "-sEXPORTED_RUNTIME_METHODS=FS,ccall,UTF8ToString,wasmMemory,wasmTable"
    "-sEXPORTED_FUNCTIONS=_main,_malloc,_free"
    "-sEXIT_RUNTIME=0"
    "--shell-file=${CMAKE_CURRENT_SOURCE_DIR}/shell.html"
    "$<$<CONFIG:Debug>:-g>"
    "$<$<CONFIG:Release>:-O2;-g0>"
)
set(FAKE2D_WEB_COMMON_COMPILE_OPTIONS
    "-fwasm-exceptions"
    "$<$<CONFIG:Release>:-O2;-g0>"
)

# FakeLua JIT_WASM: the page compiles the generated C with clang.wasm into a
# guest wasm image that shares this module's memory and indirect function
# table, so the table must be growable and every host/libc symbol the guest C
# may import must stay exported (mirrors fakelua web/CMakeLists.txt).
set(FAKE2D_WEB_JIT_EXPORTED_FUNCTIONS
    "_fake2d_jit_pending"
    "_fake2d_jit_generation"
    "_fake2d_jit_mode"
    "_fake2d_jit_script"
    "_fake2d_jit_message"
    "_fake2d_jit_generate_c"
    "_fake2d_jit_attach"
    "_fake2d_jit_fallback_interp"
    "_FakeluaAlloc"
    "_FakeluaThrowError"
    "_FakeluaThrowSpec"
    "_FakeluaCallByName"
    "_FakeluaCallByNameCached"
    "_FakeluaCallNativeCached"
    "_FlEvalLoadClosure"
    "_FakeluaInterpCall"
    "_FakeluaAllocMultiCVar"
    "_FakeluaSetMultiCVarElement"
    "_FakeluaJitContextPush"
    "_FakeluaJitContextPop"
    "_FakeluaLogLua"
    "_GetLogLevel"
    "_FlEnsureNativeSpecSnapshot"
    "_FakeluaRegisterLuaLoc"
    "_FakeluaRegisterFnMap"
    "_FakeluaPromoteConstBoxValue"
    "_FlHostStringLower"
    "_FlHostStringUpper"
    "_FlHostStringReverse"
    "_snprintf"
    "_memchr"
    "_rand"
    "_srand")
list(JOIN FAKE2D_WEB_JIT_EXPORTED_FUNCTIONS "," FAKE2D_WEB_JIT_EXPORTED_FUNCTIONS_ARG)

# --- fake2d_hello (full engine + demos) ------------------------------------
if (TARGET fake2d_hello)
    # Stage the runtime scripts from their tracked source directory so the
    # preload does not depend on the gitignored working-dir copy.
    set(_web_scripts "${CMAKE_SOURCE_DIR}/examples/hello/scripts")

    add_custom_target(fake2d_web_check_assets
        COMMAND ${CMAKE_COMMAND}
            -DASSET_DIR=${FAKE2D_WEB_ASSET_DIR}
            -P ${CMAKE_CURRENT_SOURCE_DIR}/check_assets.cmake
        COMMENT "Checking web demo assets are generated"
        VERBATIM)

    add_executable(fake2d_hello_web
        "${CMAKE_SOURCE_DIR}/examples/hello/main.cpp"
        web_platform.cpp)
    target_include_directories(fake2d_hello_web PRIVATE
        "${CMAKE_SOURCE_DIR}/examples/hello"
        "${CMAKE_SOURCE_DIR}/third_party/stb"
        "${CMAKE_SOURCE_DIR}/src"
        "${CMAKE_CURRENT_SOURCE_DIR}")
    target_compile_options(fake2d_hello_web PRIVATE
        -Wno-deprecated-declarations ${FAKE2D_WEB_COMMON_COMPILE_OPTIONS})
    target_link_libraries(fake2d_hello_web PRIVATE fake2d::fake2d)
    add_dependencies(fake2d_hello_web fake2d_web_check_assets)
    set_target_properties(fake2d_hello_web PROPERTIES
        OUTPUT_NAME fake2d_hello
        SUFFIX ".html"
        RUNTIME_OUTPUT_DIRECTORY "${CMAKE_BINARY_DIR}/web")
    target_link_options(fake2d_hello_web PRIVATE
        ${FAKE2D_WEB_COMMON_LINK_OPTIONS}
        "-sALLOW_TABLE_GROWTH=1"
        "-sEXPORTED_FUNCTIONS=_main,_malloc,_free,_fake2d_web_launch,_fake2d_web_sync_fs,_fake2d_web_touch_event,_fake2d_web_set_safe_area,_fake2d_web_virtual_key,_fake2d_web_set_touch_device,_fake2d_web_text_input,_fake2d_web_ime_composition,_fake2d_web_has_focused_text_input,${FAKE2D_WEB_JIT_EXPORTED_FUNCTIONS_ARG}"
        "--preload-file=${FAKE2D_WEB_ASSET_DIR}@/assets"
        "--preload-file=${_web_scripts}@/scripts"
        # Browser has no system fonts: ship DejaVu Sans as the default face and a
        # Noto Sans CJK SC subset (characters used by the demos) at the Linux
        # system paths the engine and demo scripts probe.
        "--preload-file=${CMAKE_CURRENT_SOURCE_DIR}/fonts/DejaVuSans.ttf@/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf"
        "--preload-file=${CMAKE_CURRENT_SOURCE_DIR}/fonts/NotoSansCJKsc-demo-subset.otf@/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc")
    set_property(TARGET fake2d_hello_web APPEND PROPERTY
        LINK_DEPENDS "${CMAKE_CURRENT_SOURCE_DIR}/shell.html;${CMAKE_CURRENT_SOURCE_DIR}/fonts/DejaVuSans.ttf;${CMAKE_CURRENT_SOURCE_DIR}/fonts/NotoSansCJKsc-demo-subset.otf")
endif ()

# --- fake2d_web (C++ showcase) ----------------------------------------------
add_executable(fake2d_web web_main.cpp web_platform.cpp)
target_include_directories(fake2d_web PRIVATE "${CMAKE_CURRENT_SOURCE_DIR}")
target_link_libraries(fake2d_web PRIVATE fake2d::fake2d)
target_compile_options(fake2d_web PRIVATE ${FAKE2D_WEB_COMMON_COMPILE_OPTIONS})
set_target_properties(fake2d_web PROPERTIES
    SUFFIX ".html"
    RUNTIME_OUTPUT_DIRECTORY "${CMAKE_BINARY_DIR}/web")
target_link_options(fake2d_web PRIVATE ${FAKE2D_WEB_COMMON_LINK_OPTIONS})
