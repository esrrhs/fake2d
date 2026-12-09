#include "fake2d/settings.h"

#include "fake2d/app_paths.h"
#include "fake2d/input.h"
#include "fake2d/save_store.h"

#include <nlohmann/json.hpp>

#include <algorithm>
#include <cmath>
#include <fstream>
#include <filesystem>

namespace fake2d {
namespace {

using json = nlohmann::json;

} // namespace

void Settings::Notify(std::string_view key) {
    if (on_change_) {
        on_change_(key);
    }
}

const Settings::Value *Settings::Find(std::string_view key) const {
    const auto it = values_.find(std::string(key));
    return it == values_.end() ? nullptr : &it->second;
}

bool Settings::Load(std::string_view path) {
    std::error_code ec;
    if (!std::filesystem::exists(std::filesystem::path(std::string(path)), ec)) {
        values_.clear();
        bindings_.clear();
        return true;
    }
    std::ifstream in(std::filesystem::path(std::string(path)), std::ios::binary);
    if (!in) {
        return false;
    }
    json root;
    try {
        in >> root;
    } catch (...) {
        return false;
    }
    if (!root.is_object()) {
        return false;
    }
    std::unordered_map<std::string, Value> next_values;
    std::unordered_map<std::string, std::string> next_bindings;
    for (auto it = root.begin(); it != root.end(); ++it) {
        if (it.key() == "bindings") {
            if (!it.value().is_object()) {
                continue;
            }
            for (auto bit = it.value().begin(); bit != it.value().end(); ++bit) {
                if (bit.value().is_string()) {
                    next_bindings[bit.key()] = bit.value().get<std::string>();
                }
            }
            continue;
        }
        Value v;
        if (it.value().is_boolean()) {
            v.kind = Kind::Bool;
            v.b = it.value().get<bool>();
        } else if (it.value().is_number_integer()) {
            v.kind = Kind::Int;
            v.i = it.value().get<int>();
        } else if (it.value().is_number()) {
            v.kind = Kind::Float;
            v.f = it.value().get<double>();
        } else if (it.value().is_string()) {
            v.kind = Kind::String;
            v.s = it.value().get<std::string>();
        } else {
            continue;
        }
        next_values.emplace(it.key(), std::move(v));
    }
    values_ = std::move(next_values);
    bindings_ = std::move(next_bindings);
    return true;
}

bool Settings::Save(std::string_view path) const {
    json root = json::object();
    for (const auto &kv : values_) {
        switch (kv.second.kind) {
            case Kind::Bool:
                root[kv.first] = kv.second.b;
                break;
            case Kind::Int:
                root[kv.first] = kv.second.i;
                break;
            case Kind::Float:
                root[kv.first] = kv.second.f;
                break;
            case Kind::String:
                root[kv.first] = kv.second.s;
                break;
        }
    }
    if (!bindings_.empty()) {
        json binds = json::object();
        for (const auto &kv : bindings_) {
            binds[kv.first] = kv.second;
        }
        root["bindings"] = std::move(binds);
    }
    const std::string bytes = root.dump(2);
    return SaveStore::AtomicWriteFile(std::string(path), bytes);
}

bool Settings::LoadConfig() {
    return Load(AppPaths::ConfigPath());
}

bool Settings::SaveConfig() const {
    return Save(AppPaths::ConfigPath());
}

void Settings::SetBool(std::string_view key, bool value) {
    Value v;
    v.kind = Kind::Bool;
    v.b = value;
    values_[std::string(key)] = std::move(v);
    Notify(key);
}

void Settings::SetInt(std::string_view key, int value, int min_v, int max_v) {
    if (min_v > max_v) {
        std::swap(min_v, max_v);
    }
    Value v;
    v.kind = Kind::Int;
    v.i = std::clamp(value, min_v, max_v);
    values_[std::string(key)] = std::move(v);
    Notify(key);
}

void Settings::SetFloat(std::string_view key, double value, double min_v, double max_v) {
    if (min_v > max_v) {
        std::swap(min_v, max_v);
    }
    Value v;
    v.kind = Kind::Float;
    v.f = std::clamp(value, min_v, max_v);
    values_[std::string(key)] = std::move(v);
    Notify(key);
}

void Settings::SetString(std::string_view key, std::string_view value) {
    Value v;
    v.kind = Kind::String;
    v.s = std::string(value);
    values_[std::string(key)] = std::move(v);
    Notify(key);
}

bool Settings::GetBool(std::string_view key, bool fallback) const {
    const Value *v = Find(key);
    if (!v) {
        return fallback;
    }
    if (v->kind == Kind::Bool) {
        return v->b;
    }
    if (v->kind == Kind::Int) {
        return v->i != 0;
    }
    if (v->kind == Kind::Float) {
        return v->f != 0.0;
    }
    return fallback;
}

int Settings::GetInt(std::string_view key, int fallback) const {
    const Value *v = Find(key);
    if (!v) {
        return fallback;
    }
    if (v->kind == Kind::Int) {
        return v->i;
    }
    if (v->kind == Kind::Float) {
        return static_cast<int>(std::llround(v->f));
    }
    if (v->kind == Kind::Bool) {
        return v->b ? 1 : 0;
    }
    return fallback;
}

double Settings::GetFloat(std::string_view key, double fallback) const {
    const Value *v = Find(key);
    if (!v) {
        return fallback;
    }
    if (v->kind == Kind::Float) {
        return v->f;
    }
    if (v->kind == Kind::Int) {
        return static_cast<double>(v->i);
    }
    if (v->kind == Kind::Bool) {
        return v->b ? 1.0 : 0.0;
    }
    return fallback;
}

std::string Settings::GetString(std::string_view key, std::string_view fallback) const {
    const Value *v = Find(key);
    if (!v || v->kind != Kind::String) {
        return std::string(fallback);
    }
    return v->s;
}

bool Settings::Has(std::string_view key) const {
    return Find(key) != nullptr;
}

void Settings::Erase(std::string_view key) {
    values_.erase(std::string(key));
    Notify(key);
}

void Settings::SetBinding(std::string_view action, std::string_view key) {
    if (action.empty()) {
        return;
    }
    bindings_[std::string(action)] = std::string(key);
    Notify(std::string("bindings.") + std::string(action));
}

std::string Settings::GetBinding(std::string_view action, std::string_view fallback) const {
    const auto it = bindings_.find(std::string(action));
    if (it == bindings_.end()) {
        return std::string(fallback);
    }
    return it->second;
}

void Settings::ClearBinding(std::string_view action) {
    if (action.empty()) {
        bindings_.clear();
        Notify("bindings");
        return;
    }
    bindings_.erase(std::string(action));
    Notify(std::string("bindings.") + std::string(action));
}

void Settings::ApplyBindings(Input &input) const {
    input.ClearActions();
    for (const auto &kv : bindings_) {
        input.BindAction(kv.first, kv.second);
    }
}

} // namespace fake2d
