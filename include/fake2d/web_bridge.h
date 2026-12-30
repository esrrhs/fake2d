#pragma once

#include <cstdint>
#include <string>
#include <string_view>

namespace fake2d {

/// Generic browser platform bridge (WebSocket, page location, localStorage).
/// On Emscripten/Web builds, backed by browser WebSocket, window.location, and
/// window.localStorage. On native builds, clean no-op stubs so cross-platform
/// scripts compile and run without errors.
namespace web_bridge {

// --- WebSocket ---------------------------------------------------------------

/// Standard WebSocket readyState values (matching the browser WebSocket API).
constexpr std::int64_t kWsConnecting = 0;
constexpr std::int64_t kWsOpen = 1;
constexpr std::int64_t kWsClosing = 2;
constexpr std::int64_t kWsClosed = 3;

/// Open a WebSocket connection to `url`. Returns a positive handle (>= 1) on
/// success, or 0 on failure / native builds.
std::int64_t WsConnect(std::string_view url);

/// Send a UTF-8 text message on an open WebSocket. Returns true if sent.
bool WsSend(std::int64_t handle, std::string_view text);

/// Pop the next queued incoming text message payload, or empty string if none.
/// Any non-message lifecycle events ahead of it in the queue are skipped.
std::string WsPoll(std::int64_t handle);

/// Pop the next queued lifecycle or message event as a prefixed string:
///   ""                        — queue is empty
///   "open"                    — socket opened
///   "message:<payload>"       — incoming text message
///   "close:<code>:<reason>"   — socket closed
///   "error:<detail>"          — transport error
std::string WsPollEvent(std::int64_t handle);

/// Number of queued events waiting to be polled on `handle`.
[[nodiscard]] std::int64_t WsPendingCount(std::int64_t handle);

/// Current readyState (0=CONNECTING, 1=OPEN, 2=CLOSING, 3=CLOSED).
[[nodiscard]] std::int64_t WsState(std::int64_t handle);

/// Close the WebSocket and cancel any keepalive timer on `handle`.
void WsClose(std::int64_t handle);

/// Configure a browser-side `setInterval` keepalive that sends `payload`
/// every `interval_ms` milliseconds while the socket is OPEN — even when a
/// background tab throttles `requestAnimationFrame`. Pass `interval_ms <= 0`
/// or an empty `payload` to disable the timer. Returns true if handle exists.
bool WsSetKeepalive(std::int64_t handle, std::int64_t interval_ms, std::string_view payload);

// --- Browser environment & localStorage --------------------------------------

/// True when running in a browser (Emscripten), false on native platforms.
[[nodiscard]] bool IsBrowser();

[[nodiscard]] std::string GetHref();
[[nodiscard]] std::string GetProtocol();
[[nodiscard]] std::string GetHost();
[[nodiscard]] std::string GetHostname();
[[nodiscard]] std::string GetPathname();
[[nodiscard]] std::string GetSearch();

[[nodiscard]] std::string StorageGet(std::string_view key);
[[nodiscard]] bool StorageHas(std::string_view key);
bool StorageSet(std::string_view key, std::string_view value);
bool StorageRemove(std::string_view key);

}  // namespace web_bridge
}  // namespace fake2d
