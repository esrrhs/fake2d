// Browser-side FakeLua JIT_WASM bridge.
//
// The Emscripten build has no in-process C compiler, so in the default web
// mode ScriptHost::CompileFile does not compile the entry script. It records
// the path and a generation counter; the page polls fake2d_jit_pending(),
// asks for the generated C (fake2d_jit_generate_c), compiles it to a guest
// wasm image in a clang.wasm Worker and attaches it (fake2d_jit_attach).
// If anything fails the page calls fake2d_jit_fallback_interp.

#include "script_host_web_jit.h"

#include <emscripten.h>

#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <format>
#include <fstream>
#include <sstream>
#include <string>
#include <string_view>

#include "jit/code_binding.h"
#include "jit/jit_common.h"
#include "jit/vm_function.h"
#include "state/state.h"

#include <memory>

namespace {

fake2d::webjit::Host g_host;
bool g_disabled = false;
bool g_pending = false;
std::string g_path;
std::uint32_t g_generation = 0;
std::string g_c_result;
std::string g_message;

// Mode codes reported to the page through fake2d_jit_mode().
enum Mode { kModeInterp = 0, kModePending = 1, kModeWasm = 2, kModeFallback = 3 };
int g_mode = kModeInterp;

// Must match FlAotFunction emitted by FakeLua's src/compile/c_gen.cpp.
struct FlAotFunction {
    const char *lua_name;
    const void *addr;
    int params_count;
    int is_vararg;
};

// Participates in the VmFunction lifetime contract only; the JS side owns the
// guest WebAssembly.Instance.
class WasmJitHandle final : public fakelua::JITHandle {};

bool ReadFile(const std::string &path, std::string &out) {
    std::ifstream in(path, std::ios::binary);
    if (!in) {
        return false;
    }
    std::ostringstream ss;
    ss << in.rdbuf();
    out = ss.str();
    return true;
}

bool GenerateC(fakelua::State *s, const std::string &source, const std::string &path,
               std::string &c_out, std::string &error_out) {
    fakelua::CompileConfig cfg;
    cfg.debug_mode = false;
    cfg.record_c_code = true;
    cfg.aot_mode = true;
    cfg.disable_jit[fakelua::JIT_TCC] = true;
    cfg.disable_jit[fakelua::JIT_GCC] = true;
    cfg.disable_jit[fakelua::JIT_INTERP] = true;
    cfg.disable_jit[fakelua::JIT_WASM] = true;
    try {
        fakelua::CompileString(s, source, cfg);
    } catch (const std::exception &e) {
        error_out = e.what();
        return false;
    } catch (...) {
        error_out = "unknown C++ exception";
        return false;
    }
    (void)path;
    c_out = fakelua::GetLastGeneratedCCode(s);
    if (c_out.empty()) {
        c_out = fakelua::GetLastRecordedCCode(s);
    }
    if (c_out.empty()) {
        error_out = "compiler returned empty C code";
        return false;
    }
    return true;
}

bool CompileInterpreter(std::string &error_out) {
    fakelua::CompileConfig cfg;
    cfg.debug_mode = false;
    cfg.disable_jit[fakelua::JIT_TCC] = true;
    cfg.disable_jit[fakelua::JIT_GCC] = true;
    cfg.disable_jit[fakelua::JIT_WASM] = true;
    try {
        fakelua::CompileFile(g_host.state, g_path, cfg);
        return true;
    } catch (const std::exception &e) {
        error_out = e.what();
        return false;
    } catch (...) {
        error_out = "unknown C++ exception";
        return false;
    }
}

}  // namespace

namespace fake2d::webjit {

bool Enabled() {
    if (g_disabled) {
        return false;
    }
    static const bool requested = [] {
        const char *v = std::getenv("FAKE2D_WEB_JIT");
        return v != nullptr && std::strcmp(v, "wasm") == 0;
    }();
    return requested;
}

void RegisterHost(const Host &host) {
    g_host = host;
    (void)0;
}

void UnregisterHost(fakelua::State *state) {
    if (g_host.state == state) {
        g_host = Host{};
        g_pending = false;
        // Anything compiled for the dead session is stale from now on.
        ++g_generation;
    }
}

void Disable() {
    g_disabled = true;
}

bool DeferCompile(const std::string &path) {
    if (!Enabled() || g_host.state == nullptr) {
        return false;
    }
    g_path = path;
    ++g_generation;
    if (g_generation == 0) {
        ++g_generation;
    }
    g_pending = true;
    g_mode = kModePending;
    if (g_host.script_ready) {
        *g_host.script_ready = false;
    }
    std::fprintf(stderr, "fake2d web jit: %s queued for JIT_WASM (generation %u)\n", path.c_str(),
                 g_generation);
    return true;
}

bool Pending() { return g_pending; }

}  // namespace fake2d::webjit

extern "C" {

// Generation of the script waiting for the page compiler, or 0 when none.
EMSCRIPTEN_KEEPALIVE std::uint32_t fake2d_jit_pending() {
    return g_pending ? g_generation : 0u;
}

EMSCRIPTEN_KEEPALIVE std::uint32_t fake2d_jit_generation() { return g_generation; }

EMSCRIPTEN_KEEPALIVE int fake2d_jit_mode() { return g_mode; }

EMSCRIPTEN_KEEPALIVE const char *fake2d_jit_script() { return g_path.c_str(); }

EMSCRIPTEN_KEEPALIVE const char *fake2d_jit_message() { return g_message.c_str(); }

// Generates the AOT C translation unit for the pending script. Returns
// "OK\n<c>" or "ERROR\n<msg>"; valid until the next call.
EMSCRIPTEN_KEEPALIVE const char *fake2d_jit_generate_c(std::uint32_t gen) {
    g_c_result.clear();
    if (!g_pending || gen != g_generation || g_host.state == nullptr) {
        g_c_result = "ERROR\nstale generation\n";
        return g_c_result.c_str();
    }
    std::string source;
    if (!ReadFile(g_path, source)) {
        g_c_result = "ERROR\ncannot read " + g_path + "\n";
        return g_c_result.c_str();
    }
    std::string c_code;
    std::string error;
    if (!GenerateC(g_host.state, source, g_path, c_code, error)) {
        g_c_result = "ERROR\n" + error + "\n";
        return g_c_result.c_str();
    }
    g_c_result = "OK\n";
    g_c_result += c_code;
    return g_c_result.c_str();
}

// Attaches a browser-compiled guest image. Returns 1 on success, 0 when the
// generation is stale (result dropped), -1 on error (caller falls back).
EMSCRIPTEN_KEEPALIVE int fake2d_jit_attach(int bind_table_idx, int manifest_addr, unsigned int count,
                                          std::uint32_t gen) {
    g_message.clear();
    if (!g_pending || gen != g_generation || g_host.state == nullptr) {
        g_message = "stale generation";
        return 0;
    }
    if (bind_table_idx <= 0 || manifest_addr == 0 || count == 0) {
        g_message = "invalid attach arguments";
        return -1;
    }
    try {
        fakelua::State *s = g_host.state;
        const auto *manifest =
            reinterpret_cast<const FlAotFunction *>(static_cast<std::uintptr_t>(manifest_addr));
        fakelua::BindGeneratedCode(reinterpret_cast<void *>(static_cast<std::intptr_t>(bind_table_idx)), s,
                                   fakelua::JIT_WASM, g_path);
        const auto handle = std::make_shared<WasmJitHandle>();
        const std::uint64_t anon_seq = s->NextAnonFnSeq();
        void *init_ptr = nullptr;
        for (unsigned int i = 0; i < count; ++i) {
            const FlAotFunction &e = manifest[i];
            if (e.lua_name == nullptr || e.addr == nullptr) {
                continue;
            }
            const std::string_view lua_name(e.lua_name);
            const std::string vm_name = lua_name.starts_with("__fl_func_")
                                            ? std::format("{}#{}", lua_name, anon_seq)
                                            : std::string(lua_name);
            s->GetVM().RegisterFunction(fakelua::VmFunction(vm_name, e.params_count, fakelua::JIT_WASM,
                                                            const_cast<void *>(e.addr), handle,
                                                            e.is_vararg != 0));
            if (lua_name == "__fakelua_init") {
                init_ptr = const_cast<void *>(e.addr);
            }
        }
        if (g_host.jit) {
            *g_host.jit = fakelua::JIT_WASM;
        }
        if (init_ptr != nullptr) {
            fakelua::State::ConstAllocScope const_alloc(s);
            fakelua::inter::DispatchCall(s, init_ptr, nullptr, 0, fakelua::JIT_WASM);
        }
        if (g_host.script_ready) {
            *g_host.script_ready = true;
        }
        g_pending = false;
        g_mode = kModeWasm;
        std::fprintf(stderr, "fake2d web jit: %s running on JIT_WASM (%u functions)\n", g_path.c_str(),
                     count);
        return 1;
    } catch (const std::exception &e) {
        g_message = e.what();
        std::fprintf(stderr, "fake2d web jit: attach failed: %s\n", e.what());
        return -1;
    } catch (...) {
        g_message = "unknown C++ exception during JIT attach";
        return -1;
    }
}

// Runs the pending script on the interpreter instead. Returns 1 when the
// script is ready, 0 when stale, -1 when even the interpreter failed.
EMSCRIPTEN_KEEPALIVE int fake2d_jit_fallback_interp(std::uint32_t gen) {
    g_message.clear();
    if (!g_pending || gen != g_generation || g_host.state == nullptr) {
        g_message = "stale generation";
        return 0;
    }
    std::string error;
    g_pending = false;
    if (!CompileInterpreter(error)) {
        g_message = error;
        g_mode = kModeInterp;
        if (g_host.script_ready) {
            *g_host.script_ready = false;
        }
        std::fprintf(stderr, "fake2d web jit: interpreter fallback failed for %s: %s\n", g_path.c_str(),
                     error.c_str());
        return -1;
    }
    if (g_host.jit) {
        *g_host.jit = fakelua::JIT_INTERP;
    }
    if (g_host.script_ready) {
        *g_host.script_ready = true;
    }
    g_mode = kModeFallback;
    std::fprintf(stderr, "fake2d web jit: %s running on JIT_INTERP (fallback)\n", g_path.c_str());
    return 1;
}

}  // extern "C"
