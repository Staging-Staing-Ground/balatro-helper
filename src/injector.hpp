#pragma once

#include <windows.h>

namespace balatro_helper {

// Installs IAT hooks for luaL_loadbuffer/luaL_loadbufferx in the already
// loaded Balatro/love modules. Returns true if at least one hook was
// installed. Failure is non-fatal: Balatro continues without the helper.
bool InstallLuaHooks();

}  // namespace balatro_helper
