// Browser platform glue shared by the web entry points.
#pragma once

#include <string>

namespace fake2d {
class Engine;
}

/// Defined in examples/hello/main.cpp.
struct SessionHooks;

namespace fake2d::web {

/// Mounts IDBFS at the user directory (initial load is done by shell.html
/// before main()).
void InitPersistentStorage();

/// Flush MEMFS user data (saves/settings) to IndexedDB asynchronously.
void SyncPersistentFiles();

/// Entry point of the browser demo host (examples/hello).
int StartBrowserHost(int argc, char **argv);

/// Runs one engine session on the browser animation-frame loop (used by the
/// C++ showcase web_main.cpp).
int RunSessionInBrowser(Engine &engine, int max_frames);

std::string TakeRequestedDemo();
void NotifyStopped();

}  // namespace fake2d::web
