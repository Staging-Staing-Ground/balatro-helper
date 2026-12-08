#pragma once

#include <optional>
#include <string>
#include <string_view>

namespace balatro_helper {

// Returns true only for Balatro's top-level main.lua chunk. Chunk names from
// Lua commonly look like "@main.lua" or "@./main.lua".
bool IsMainLuaChunk(std::string_view chunk_name);

// Inserts the embedded helper immediately after the first standalone
// G:start_up() call. If that call is not present, appends the helper to the
// chunk so it can wrap Game:update/Controller input after definitions load.
// Returns std::nullopt for bytecode, empty input, or already-patched input.
std::optional<std::string> PatchMainLua(std::string_view source,
                                        std::string_view helper_lua);

}  // namespace balatro_helper
