#include <cassert>
#include <string>

#include "patch.hpp"

int main() {
    using balatro_helper::IsMainLuaChunk;
    using balatro_helper::PatchMainLua;

    assert(IsMainLuaChunk("@main.lua"));
    assert(IsMainLuaChunk("@./main.lua"));
    assert(IsMainLuaChunk("C:\\Games\\Balatro\\main.lua"));
    assert(!IsMainLuaChunk("@game.lua"));
    assert(!IsMainLuaChunk(""));

    const std::string helper = "-- Balatro Helper (integrated UI build)\nprint('helper')";
    const std::string source =
        "-- G:start_up() in a comment must not be patched\n"
        "function love.load()\n"
        "    G:start_up()\n"
        "    print('after')\n"
        "end\n";
    const auto patched = PatchMainLua(source, helper);
    assert(patched.has_value());
    assert(patched->find("G:start_up()\n;do\n") != std::string::npos);
    assert(patched->find("print('helper')") < patched->find("print('after')"));

    const std::string no_start = "print('main')\n";
    const auto appended = PatchMainLua(no_start, helper);
    assert(appended.has_value());
    assert(appended->find("print('main')") < appended->find("print('helper')"));

    assert(!PatchMainLua("", helper).has_value());
    assert(!PatchMainLua(std::string("\x1bLua bytecode", 13), helper).has_value());
    assert(!PatchMainLua(*patched, helper).has_value());
    return 0;
}
