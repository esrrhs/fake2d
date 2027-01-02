#pragma once

#include <cstddef>
#include <string_view>

namespace fake2d {

/// One entry of the demo catalogue.
///
/// The command line accepts every entry as `--<flag>-demo`, and the launcher
/// lists the same table, so the menu can never offer something the host would
/// not know how to start. Presentation (titles, blurbs, cover art) stays on the
/// script side, keyed by `flag`.
struct DemoInfo {
    const char *flag;
    const char *script;
    /// Coarse grouping used by the launcher tabs: "game" or "engine".
    const char *category;
};

inline constexpr DemoInfo kDemos[] = {
    // --- playable demos --------------------------------------------------
    {"breakout", "scripts/game.lua", "game"},
    {"slingshot", "scripts/slingshot_demo.lua", "game"},
    {"duskward", "scripts/duskward_demo.lua", "game"},
    {"platformer", "scripts/platformer_demo.lua", "game"},
    {"windmill", "scripts/windmill.lua", "game"},
    {"beat-em-up", "scripts/beat_em_up_demo.lua", "game"},
    {"shmup", "scripts/shmup_demo.lua", "game"},
    {"snooker", "scripts/snooker_demo.lua", "game"},
    {"contra", "scripts/contra_demo.lua", "game"},
    {"city", "scripts/city_demo.lua", "game"},
    {"rts", "scripts/rts_demo.lua", "game"},
    {"vn", "scripts/vn_demo.lua", "game"},
    // --- engine feature showcases ----------------------------------------
    {"skeleton", "scripts/skeleton_demo.lua", "engine"},
    {"skeleton-mesh", "scripts/skeleton_mesh_demo.lua", "engine"},
    {"skeleton-light", "scripts/skeleton_light_demo.lua", "engine"},
    {"light", "scripts/light_demo.lua", "engine"},
    {"stack", "scripts/stack_demo.lua", "engine"},
    {"scene", "scripts/scene_demo.lua", "engine"},
    {"slope", "scripts/slope_demo.lua", "engine"},
    {"path", "scripts/path_demo.lua", "engine"},
    {"map", "scripts/map_demo.lua", "engine"},
    {"tile", "scripts/tile_demo.lua", "engine"},
    {"rt", "scripts/rt_demo.lua", "engine"},
    {"ui", "scripts/ui_demo.lua", "engine"},
    {"ui2", "scripts/ui2_demo.lua", "engine"},
    {"ui-layout", "scripts/ui_layout_demo.lua", "engine"},
    {"ui-features", "scripts/ui_features_demo.lua", "engine"},
    {"ui-variable", "scripts/ui_variable_demo.lua", "engine"},
    {"ui-stress", "scripts/ui_stress_demo.lua", "engine"},
    {"ui3", "scripts/ui3_demo.lua", "engine"},
    {"fog", "scripts/fog_demo.lua", "engine"},
    {"post", "scripts/post_demo.lua", "engine"},
    {"fx", "scripts/fx_demo.lua", "engine"},
    {"audio", "scripts/audio_demo.lua", "engine"},
    {"spatial", "scripts/spatial_demo.lua", "engine"},
    {"text", "scripts/text_demo.lua", "engine"},
    {"live2d", "scripts/live2d_demo.lua", "engine"},
};

inline constexpr std::size_t kDemoCount = sizeof(kDemos) / sizeof(kDemos[0]);

/// Catalogue lookup used by both `--<flag>-demo` parsing and the launcher test.
/// Adding an entry to kDemos is therefore the only step needed to make a demo
/// startable; a flag that is not here cannot be launched at all.
inline constexpr const DemoInfo *FindDemo(std::string_view flag) {
    for (const DemoInfo &demo : kDemos) {
        if (flag == demo.flag) {
            return &demo;
        }
    }
    return nullptr;
}

}  // namespace fake2d
