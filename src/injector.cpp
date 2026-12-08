#include "injector.hpp"

#include <atomic>
#include <cstdint>
#include <cstring>
#include <string>
#include <string_view>
#include <utility>

#include "generated/helper_lua.hpp"
#include "patch.hpp"

namespace balatro_helper {
namespace {

using LuaState = void;
using LoadBufferFn = int(__cdecl*)(LuaState*, const char*, std::size_t, const char*);
using LoadBufferXFn = int(__cdecl*)(LuaState*, const char*, std::size_t, const char*, const char*);

LoadBufferFn g_original_load_buffer = nullptr;
LoadBufferXFn g_original_load_buffer_x = nullptr;
std::atomic<bool> g_patched_main{false};

void DebugLog(const char* message) {
    OutputDebugStringA("[BalatroHelper] ");
    OutputDebugStringA(message);
    OutputDebugStringA("\n");
}

std::string_view HelperLua() {
    return {reinterpret_cast<const char*>(generated::kHelperLua),
            generated::kHelperLuaSize};
}

// Returns a patched copy only for the first main.lua chunk. All other chunks
// are passed through byte-for-byte.
bool TryPatchChunk(const char* buffer, std::size_t size, const char* name,
                   std::string* patched) {
    if (buffer == nullptr || name == nullptr || patched == nullptr) {
        return false;
    }
    if (!IsMainLuaChunk(name) || g_patched_main.load(std::memory_order_acquire)) {
        return false;
    }
    auto result = PatchMainLua(std::string_view(buffer, size), HelperLua());
    if (!result) {
        return false;
    }
    bool expected = false;
    if (!g_patched_main.compare_exchange_strong(expected, true,
                                                std::memory_order_acq_rel)) {
        return false;
    }
    *patched = std::move(*result);
    DebugLog("patched main.lua after G:start_up()");
    return true;
}

int __cdecl HookLoadBuffer(LuaState* state, const char* buffer, std::size_t size,
                           const char* name) {
    std::string patched;
    if (TryPatchChunk(buffer, size, name, &patched)) {
        return g_original_load_buffer(state, patched.data(), patched.size(), name);
    }
    return g_original_load_buffer(state, buffer, size, name);
}

int __cdecl HookLoadBufferX(LuaState* state, const char* buffer, std::size_t size,
                            const char* name, const char* mode) {
    std::string patched;
    if (TryPatchChunk(buffer, size, name, &patched)) {
        return g_original_load_buffer_x(state, patched.data(), patched.size(), name, mode);
    }
    return g_original_load_buffer_x(state, buffer, size, name, mode);
}

bool EqualInsensitive(const char* a, const char* b) {
    return a != nullptr && b != nullptr && _stricmp(a, b) == 0;
}

template <typename T>
T* RvaToPointer(std::uintptr_t base, DWORD rva) {
    return reinterpret_cast<T*>(base + rva);
}

// Patches one module's import address table entries for lua51.dll. This is
// deliberately narrower than inline detouring: no executable code bytes are
// rewritten and no third-party hooking library is linked.
bool PatchModuleIat(HMODULE module) {
    if (module == nullptr) {
        return false;
    }
    const auto base = reinterpret_cast<std::uintptr_t>(module);
    const auto* dos = reinterpret_cast<const IMAGE_DOS_HEADER*>(base);
    if (dos->e_magic != IMAGE_DOS_SIGNATURE) {
        return false;
    }
    const auto* nt = RvaToPointer<IMAGE_NT_HEADERS64>(base, static_cast<DWORD>(dos->e_lfanew));
    if (nt->Signature != IMAGE_NT_SIGNATURE ||
        nt->OptionalHeader.Magic != IMAGE_NT_OPTIONAL_HDR64_MAGIC) {
        return false;
    }
    const IMAGE_DATA_DIRECTORY& imports =
        nt->OptionalHeader.DataDirectory[IMAGE_DIRECTORY_ENTRY_IMPORT];
    if (imports.VirtualAddress == 0 || imports.Size == 0) {
        return false;
    }

    bool patched_any = false;
    auto* descriptor = RvaToPointer<IMAGE_IMPORT_DESCRIPTOR>(base, imports.VirtualAddress);
    for (; descriptor->Name != 0; ++descriptor) {
        const char* dll_name = RvaToPointer<char>(base, descriptor->Name);
        if (!EqualInsensitive(dll_name, "lua51.dll")) {
            continue;
        }
        const DWORD lookup_rva = descriptor->OriginalFirstThunk != 0
                                     ? descriptor->OriginalFirstThunk
                                     : descriptor->FirstThunk;
        auto* lookup = RvaToPointer<IMAGE_THUNK_DATA64>(base, lookup_rva);
        auto* iat = RvaToPointer<IMAGE_THUNK_DATA64>(base, descriptor->FirstThunk);
        for (; lookup->u1.AddressOfData != 0; ++lookup, ++iat) {
            if (IMAGE_SNAP_BY_ORDINAL64(lookup->u1.Ordinal)) {
                continue;
            }
            const auto* import_by_name = RvaToPointer<IMAGE_IMPORT_BY_NAME>(
                base, static_cast<DWORD>(lookup->u1.AddressOfData));
            const char* function_name = reinterpret_cast<const char*>(import_by_name->Name);
            void* replacement = nullptr;
            if (EqualInsensitive(function_name, "luaL_loadbuffer")) {
                replacement = reinterpret_cast<void*>(&HookLoadBuffer);
            } else if (EqualInsensitive(function_name, "luaL_loadbufferx")) {
                replacement = reinterpret_cast<void*>(&HookLoadBufferX);
            } else {
                continue;
            }

            DWORD old_protect = 0;
            if (!VirtualProtect(&iat->u1.Function, sizeof(iat->u1.Function),
                                PAGE_READWRITE, &old_protect)) {
                continue;
            }
            iat->u1.Function = reinterpret_cast<ULONGLONG>(replacement);
            DWORD ignored = 0;
            VirtualProtect(&iat->u1.Function, sizeof(iat->u1.Function), old_protect,
                           &ignored);
            patched_any = true;
        }
    }
    return patched_any;
}

}  // namespace

bool InstallLuaHooks() {
    HMODULE lua = GetModuleHandleW(L"lua51.dll");
    if (lua == nullptr) {
        DebugLog("lua51.dll is not loaded; helper disabled");
        return false;
    }
    g_original_load_buffer = reinterpret_cast<LoadBufferFn>(
        GetProcAddress(lua, "luaL_loadbuffer"));
    g_original_load_buffer_x = reinterpret_cast<LoadBufferXFn>(
        GetProcAddress(lua, "luaL_loadbufferx"));
    if (g_original_load_buffer == nullptr || g_original_load_buffer_x == nullptr) {
        DebugLog("lua51.dll loadbuffer exports not found; helper disabled");
        return false;
    }

    bool patched = false;
    patched = PatchModuleIat(GetModuleHandleW(nullptr)) || patched;
    patched = PatchModuleIat(GetModuleHandleW(L"love.dll")) || patched;
    DebugLog(patched ? "Lua IAT hooks installed" : "no Lua IAT entries found");
    return patched;
}

}  // namespace balatro_helper
