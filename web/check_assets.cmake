# Fails the web build early when generated demo assets are missing.
foreach (_f windmill.json platformer.json slope.json path.json music.wav white.png lang/en.tsv vn/bg/gate.png)
    if (NOT EXISTS "${ASSET_DIR}/${_f}")
        message(FATAL_ERROR
            "Web assets incomplete: ${ASSET_DIR}/${_f} is missing. Build the native "
            "fake2d_hello and run it with --generate-assets from the repository root first.")
    endif ()
endforeach ()
