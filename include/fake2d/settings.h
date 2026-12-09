#pragma once

#include <functional>
#include <string>
#include <string_view>
#include <unordered_map>

namespace fake2d {

class Input;

/// Typed settings layered on a JSON document (default: AppPaths::ConfigPath()).
/// Numbers can declare a clamp range; changes optionally notify a listener.
/// Key bindings live under the JSON "bindings" object as action -> key name.
class Settings {
public:
    using ChangeCallback = std::function<void(std::string_view key)>;

    Settings() = default;

    /// Replace in-memory state from a UTF-8 JSON file. Missing file => empty
    /// defaults (returns true). Corrupt JSON returns false and leaves state.
    bool Load(std::string_view path);
    /// Atomic write of the current document to `path`.
    [[nodiscard]] bool Save(std::string_view path) const;

    /// Convenience: Load/Save AppPaths::ConfigPath().
    bool LoadConfig();
    [[nodiscard]] bool SaveConfig() const;

    void SetChangeCallback(ChangeCallback cb) { on_change_ = std::move(cb); }

    void SetBool(std::string_view key, bool value);
    /// Clamp `value` into [min_v, max_v] before storing.
    void SetInt(std::string_view key, int value, int min_v, int max_v);
    void SetFloat(std::string_view key, double value, double min_v, double max_v);
    void SetString(std::string_view key, std::string_view value);

    [[nodiscard]] bool GetBool(std::string_view key, bool fallback) const;
    [[nodiscard]] int GetInt(std::string_view key, int fallback) const;
    [[nodiscard]] double GetFloat(std::string_view key, double fallback) const;
    [[nodiscard]] std::string GetString(std::string_view key,
                                        std::string_view fallback) const;
    [[nodiscard]] bool Has(std::string_view key) const;
    void Erase(std::string_view key);

    /// Bind `action` to a key name (same vocabulary as Input::BindAction).
    void SetBinding(std::string_view action, std::string_view key);
    [[nodiscard]] std::string GetBinding(std::string_view action,
                                         std::string_view fallback = {}) const;
    /// Clear one action, or every binding when `action` is empty.
    void ClearBinding(std::string_view action = {});
    /// Clear Input actions and re-bind from the stored table.
    void ApplyBindings(Input &input) const;
    [[nodiscard]] const std::unordered_map<std::string, std::string> &Bindings() const {
        return bindings_;
    }

    [[nodiscard]] std::size_t Size() const { return values_.size(); }

private:
    enum class Kind { Bool, Int, Float, String };
    struct Value {
        Kind kind = Kind::String;
        bool b = false;
        int i = 0;
        double f = 0.0;
        std::string s;
    };

    void Notify(std::string_view key);
    const Value *Find(std::string_view key) const;

    std::unordered_map<std::string, Value> values_;
    std::unordered_map<std::string, std::string> bindings_;
    ChangeCallback on_change_;
};

} // namespace fake2d
