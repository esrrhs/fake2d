#pragma once

// Internal bridge between ScriptHost and the browser-side FakeLua JIT_WASM
// pipeline (page Worker running clang.wasm). See script_host_web_jit.cpp.

#include <string>

#include "fakelua.h"

namespace fake2d::webjit {

/// The owning ScriptHost's state plus pointers to the fields the bridge
/// updates once the page attaches a guest image or falls back.
struct Host {
    fakelua::State *state = nullptr;
    fakelua::JITType *jit = nullptr;
    bool *script_ready = nullptr;
    bool *interp_only = nullptr;
};

/// True when the page asked for the default JIT_WASM mode (web, no --interp).
bool Enabled();
/// Called by ScriptHost::Init with its fresh state.
void RegisterHost(const Host &host);
/// Called by ScriptHost::Shutdown before the state is deleted.
void UnregisterHost(fakelua::State *state);
/// Called by ScriptHost::PreferInterpreter: interpreter stays in charge.
void Disable();
/// Records `path` as waiting for the page-side compiler and bumps the
/// generation. Returns false when JIT_WASM is not enabled.
bool DeferCompile(const std::string &path);
/// True while the current script waits for attach/fallback.
bool Pending();

}  // namespace fake2d::webjit
