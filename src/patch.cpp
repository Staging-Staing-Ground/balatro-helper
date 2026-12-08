#include "patch.hpp"

#include <algorithm>
#include <cctype>

namespace balatro_helper {
namespace {

std::string Basename(std::string_view path) {
    while (!path.empty() && (path.front() == '@' || path.front() == '=')) {
        path.remove_prefix(1);
    }
    const std::size_t slash = path.find_last_of("/\\");
    if (slash != std::string_view::npos) {
        path.remove_prefix(slash + 1);
    }
    std::string result(path);
    std::transform(result.begin(), result.end(), result.begin(),
                   [](unsigned char c) { return static_cast<char>(std::tolower(c)); });
    return result;
}

bool IsStandaloneCall(std::string_view source, std::size_t pos) {
    // Find the start of this line and ensure only whitespace precedes the
    // call. This avoids matching comments and most string literals.
    std::size_t line_start = source.rfind('\n', pos);
    line_start = (line_start == std::string_view::npos) ? 0 : line_start + 1;
    for (std::size_t i = line_start; i < pos; ++i) {
        if (source[i] != ' ' && source[i] != '\t' && source[i] != '\r') {
            return false;
        }
    }
    return true;
}

}  // namespace

bool IsMainLuaChunk(std::string_view chunk_name) {
    return Basename(chunk_name) == "main.lua";
}

std::optional<std::string> PatchMainLua(std::string_view source,
                                        std::string_view helper_lua) {
    if (source.empty() || helper_lua.empty()) {
        return std::nullopt;
    }
    // Lua bytecode starts with ESC "Lua". Never try to patch bytecode as text.
    if (source.size() >= 4 && source[0] == '\x1b' && source.substr(1, 3) == "Lua") {
        return std::nullopt;
    }
    constexpr std::string_view kMarker = "Balatro Helper (integrated UI build)";
    if (source.find(kMarker) != std::string_view::npos) {
        return std::nullopt;
    }

    constexpr std::string_view kNeedle = "G:start_up()";
    std::size_t insert_at = std::string_view::npos;
    std::size_t search_from = 0;
    while (search_from < source.size()) {
        const std::size_t pos = source.find(kNeedle, search_from);
        if (pos == std::string_view::npos) {
            break;
        }
        if (IsStandaloneCall(source, pos)) {
            insert_at = pos + kNeedle.size();
            break;
        }
        search_from = pos + kNeedle.size();
    }

    std::string patched;
    patched.reserve(source.size() + helper_lua.size() + 32);
    if (insert_at == std::string_view::npos) {
        patched.append(source);
        patched.append("\n;do\n");
        patched.append(helper_lua);
        patched.append("\nend\n");
    } else {
        patched.append(source.substr(0, insert_at));
        patched.append("\n;do\n");
        patched.append(helper_lua);
        patched.append("\nend\n");
        patched.append(source.substr(insert_at));
    }
    return patched;
}

}  // namespace balatro_helper
