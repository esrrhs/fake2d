#include "fake2d/web_bridge.h"

#include <cstdlib>
#include <string>

#if defined(__EMSCRIPTEN__)
#include <emscripten.h>
#endif

namespace fake2d::web_bridge {

#if defined(__EMSCRIPTEN__)

namespace {

std::string TakeOwnedJsString(char *ptr) {
    if (!ptr) {
        return {};
    }
    std::string out(ptr);
    std::free(ptr);
    return out;
}

// clang-format off
EM_JS(int, js_ws_connect, (const char *url_ptr), {
    try {
        var url = UTF8ToString(url_ptr);
        var state = globalThis.__fake2dWs;
        if (!state) {
            state = globalThis.__fake2dWs = { nextId: 1, sockets: new Map() };
        }
        var id = state.nextId++;
        var ws = new WebSocket(url);
        var entry = { ws: ws, queue: [], keepalive: 0 };
        state.sockets.set(id, entry);
        var pushEvent = function (type, data) {
            if (entry.queue.length >= 4096) entry.queue.shift();
            entry.queue.push({ type: type, data: data });
        };
        ws.onopen = function () {
            pushEvent('open', '');
        };
        ws.onmessage = function (ev) {
            var payload = (typeof ev.data === 'string') ? ev.data : '';
            pushEvent('message', payload);
        };
        ws.onerror = function () {
            pushEvent('error', 'websocket error');
        };
        ws.onclose = function (ev) {
            if (entry.keepalive) {
                clearInterval(entry.keepalive);
                entry.keepalive = 0;
            }
            var code = (ev && typeof ev.code === 'number') ? ev.code : 1006;
            var reason = (ev && typeof ev.reason === 'string') ? ev.reason : '';
            pushEvent('close', String(code) + ':' + reason);
        };
        return id;
    } catch (e) {
        return 0;
    }
});

EM_JS(int, js_ws_send, (int handle, const char *text_ptr), {
    var state = globalThis.__fake2dWs;
    if (!state) return 0;
    var entry = state.sockets.get(handle);
    if (!entry || !entry.ws || entry.ws.readyState !== 1) return 0;
    try {
        entry.ws.send(UTF8ToString(text_ptr));
        return 1;
    } catch (e) {
        return 0;
    }
});

EM_JS(char *, js_ws_poll, (int handle), {
    var state = globalThis.__fake2dWs;
    if (!state) return 0;
    var entry = state.sockets.get(handle);
    if (!entry) return 0;
    while (entry.queue.length > 0) {
        var ev = entry.queue.shift();
        if (ev.type === 'message') {
            var s = ev.data || '';
            var len = lengthBytesUTF8(s) + 1;
            var ptr = _malloc(len);
            if (!ptr) return 0;
            stringToUTF8(s, ptr, len);
            return ptr;
        }
    }
    return 0;
});

EM_JS(char *, js_ws_poll_event, (int handle), {
    var state = globalThis.__fake2dWs;
    if (!state) return 0;
    var entry = state.sockets.get(handle);
    if (!entry || entry.queue.length === 0) return 0;
    var ev = entry.queue.shift();
    var s = ev.type === 'open' ? 'open' : (ev.type + ':' + (ev.data || ''));
    var len = lengthBytesUTF8(s) + 1;
    var ptr = _malloc(len);
    if (!ptr) return 0;
    stringToUTF8(s, ptr, len);
    return ptr;
});

EM_JS(int, js_ws_pending_count, (int handle), {
    var state = globalThis.__fake2dWs;
    if (!state) return 0;
    var entry = state.sockets.get(handle);
    return entry ? entry.queue.length : 0;
});

EM_JS(int, js_ws_state, (int handle), {
    var state = globalThis.__fake2dWs;
    if (!state) return 3;
    var entry = state.sockets.get(handle);
    if (!entry || !entry.ws) return 3;
    return entry.ws.readyState | 0;
});

EM_JS(void, js_ws_close, (int handle), {
    var state = globalThis.__fake2dWs;
    if (!state) return;
    var entry = state.sockets.get(handle);
    if (!entry) return;
    if (entry.keepalive) {
        clearInterval(entry.keepalive);
        entry.keepalive = 0;
    }
    try {
        if (entry.ws && (entry.ws.readyState === 0 || entry.ws.readyState === 1)) {
            entry.ws.close();
        }
    } catch (e) {}
    state.sockets.delete(handle);
});

EM_JS(int, js_ws_set_keepalive, (int handle, int interval_ms, const char *payload_ptr), {
    var state = globalThis.__fake2dWs;
    if (!state) return 0;
    var entry = state.sockets.get(handle);
    if (!entry) return 0;
    if (entry.keepalive) {
        clearInterval(entry.keepalive);
        entry.keepalive = 0;
    }
    var payload = UTF8ToString(payload_ptr);
    if (interval_ms > 0 && payload.length > 0) {
        entry.keepalive = setInterval(function () {
            if (!entry.ws || entry.ws.readyState === 2 || entry.ws.readyState === 3) {
                clearInterval(entry.keepalive);
                entry.keepalive = 0;
                return;
            }
            if (entry.ws.readyState === 1) {
                try { entry.ws.send(payload); } catch (e) {}
            }
        }, interval_ms);
    }
    return 1;
});

EM_JS(char *, js_web_location_part, (int part), {
    try {
        var loc = (typeof window !== 'undefined' && window.location) ? window.location : null;
        if (!loc) return 0;
        var s = '';
        if (part === 0) s = String(loc.href || '');
        else if (part === 1) s = String(loc.protocol || '');
        else if (part === 2) s = String(loc.host || '');
        else if (part === 3) s = String(loc.hostname || '');
        else if (part === 4) s = String(loc.pathname || '');
        else if (part === 5) s = String(loc.search || '');
        var len = lengthBytesUTF8(s) + 1;
        var ptr = _malloc(len);
        if (!ptr) return 0;
        stringToUTF8(s, ptr, len);
        return ptr;
    } catch (e) {
        return 0;
    }
});

EM_JS(char *, js_web_storage_get, (const char *key_ptr), {
    try {
        if (typeof window === 'undefined' || !window.localStorage) return 0;
        var val = window.localStorage.getItem(UTF8ToString(key_ptr));
        if (val === null || val === undefined) return 0;
        var s = String(val);
        var len = lengthBytesUTF8(s) + 1;
        var ptr = _malloc(len);
        if (!ptr) return 0;
        stringToUTF8(s, ptr, len);
        return ptr;
    } catch (e) {
        return 0;
    }
});

EM_JS(int, js_web_storage_has, (const char *key_ptr), {
    try {
        if (typeof window === 'undefined' || !window.localStorage) return 0;
        return window.localStorage.getItem(UTF8ToString(key_ptr)) !== null ? 1 : 0;
    } catch (e) {
        return 0;
    }
});

EM_JS(int, js_web_storage_set, (const char *key_ptr, const char *val_ptr), {
    try {
        if (typeof window === 'undefined' || !window.localStorage) return 0;
        window.localStorage.setItem(UTF8ToString(key_ptr), UTF8ToString(val_ptr));
        return 1;
    } catch (e) {
        return 0;
    }
});

EM_JS(int, js_web_storage_remove, (const char *key_ptr), {
    try {
        if (typeof window === 'undefined' || !window.localStorage) return 0;
        window.localStorage.removeItem(UTF8ToString(key_ptr));
        return 1;
    } catch (e) {
        return 0;
    }
});
// clang-format on

}  // namespace

std::int64_t WsConnect(std::string_view url) {
    std::string url_str(url);
    return static_cast<std::int64_t>(js_ws_connect(url_str.c_str()));
}

bool WsSend(std::int64_t handle, std::string_view text) {
    std::string text_str(text);
    return js_ws_send(static_cast<int>(handle), text_str.c_str()) != 0;
}

std::string WsPoll(std::int64_t handle) {
    return TakeOwnedJsString(js_ws_poll(static_cast<int>(handle)));
}

std::string WsPollEvent(std::int64_t handle) {
    return TakeOwnedJsString(js_ws_poll_event(static_cast<int>(handle)));
}

std::int64_t WsPendingCount(std::int64_t handle) {
    return static_cast<std::int64_t>(js_ws_pending_count(static_cast<int>(handle)));
}

std::int64_t WsState(std::int64_t handle) {
    return static_cast<std::int64_t>(js_ws_state(static_cast<int>(handle)));
}

void WsClose(std::int64_t handle) {
    js_ws_close(static_cast<int>(handle));
}

bool WsSetKeepalive(std::int64_t handle, std::int64_t interval_ms, std::string_view payload) {
    std::string payload_str(payload);
    return js_ws_set_keepalive(static_cast<int>(handle), static_cast<int>(interval_ms),
                               payload_str.c_str()) != 0;
}

bool IsBrowser() {
    return true;
}

std::string GetHref() { return TakeOwnedJsString(js_web_location_part(0)); }
std::string GetProtocol() { return TakeOwnedJsString(js_web_location_part(1)); }
std::string GetHost() { return TakeOwnedJsString(js_web_location_part(2)); }
std::string GetHostname() { return TakeOwnedJsString(js_web_location_part(3)); }
std::string GetPathname() { return TakeOwnedJsString(js_web_location_part(4)); }
std::string GetSearch() { return TakeOwnedJsString(js_web_location_part(5)); }

std::string StorageGet(std::string_view key) {
    std::string key_str(key);
    return TakeOwnedJsString(js_web_storage_get(key_str.c_str()));
}

bool StorageHas(std::string_view key) {
    std::string key_str(key);
    return js_web_storage_has(key_str.c_str()) != 0;
}

bool StorageSet(std::string_view key, std::string_view value) {
    std::string key_str(key);
    std::string val_str(value);
    return js_web_storage_set(key_str.c_str(), val_str.c_str()) != 0;
}

bool StorageRemove(std::string_view key) {
    std::string key_str(key);
    return js_web_storage_remove(key_str.c_str()) != 0;
}

#else

std::int64_t WsConnect(std::string_view) { return 0; }
bool WsSend(std::int64_t, std::string_view) { return false; }
std::string WsPoll(std::int64_t) { return {}; }
std::string WsPollEvent(std::int64_t) { return {}; }
std::int64_t WsPendingCount(std::int64_t) { return 0; }
std::int64_t WsState(std::int64_t) { return kWsClosed; }
void WsClose(std::int64_t) {}
bool WsSetKeepalive(std::int64_t, std::int64_t, std::string_view) { return false; }

bool IsBrowser() { return false; }
std::string GetHref() { return {}; }
std::string GetProtocol() { return {}; }
std::string GetHost() { return {}; }
std::string GetHostname() { return {}; }
std::string GetPathname() { return {}; }
std::string GetSearch() { return {}; }

std::string StorageGet(std::string_view) { return {}; }
bool StorageHas(std::string_view) { return false; }
bool StorageSet(std::string_view, std::string_view) { return false; }
bool StorageRemove(std::string_view) { return false; }

#endif

}  // namespace fake2d::web_bridge
