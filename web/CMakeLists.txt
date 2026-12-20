# Emscripten browser target: produces fake2d_web.html + fake2d_web.js +
# fake2d_web.wasm. Configure from the repository root with:
#
#   emcmake cmake -S . -B build-web -DFAKE2D_BUILD_WEB=ON \
#       -DFETCHCONTENT_SOURCE_DIR_NLOHMANN_JSON=<local nlohmann-src>
#   cmake --build build-web --target fake2d_web
#
# then serve the output directory over http:// (file:// blocks fetch of .wasm):
#   python3 -m http.server 8080 -d build-web/web

add_executable(fake2d_web web_main.cpp)
target_link_libraries(fake2d_web PRIVATE fake2d::fake2d)

# Emit an .html entry point using our own shell template.
set_target_properties(fake2d_web PROPERTIES SUFFIX ".html")

target_link_options(fake2d_web PRIVATE
    # Browser integration.
    "-sUSE_GLFW=3"
    "-sMIN_WEBGL_VERSION=2"
    "-sMAX_WEBGL_VERSION=2"
    "-sALLOW_MEMORY_GROWTH=1"
    # Engine::Run keeps its desktop while-loop; emscripten_sleep(0) yields to
    # the browser each frame, which requires Asyncify.
    "-sASYNCIFY=1"
    "-sSTACK_SIZE=1048576"
    "--shell-file=${CMAKE_CURRENT_SOURCE_DIR}/shell.html"
    # Keep symbols usable for browser stack traces / quick iteration.
    "$<$<CONFIG:Debug>:-g>"
    "$<$<CONFIG:Release>:-O2>"
)

# The .html/.js/.wasm triplet is written next to the build-tree target.
set_target_properties(fake2d_web PROPERTIES
    RUNTIME_OUTPUT_DIRECTORY "${CMAKE_BINARY_DIR}/web")
