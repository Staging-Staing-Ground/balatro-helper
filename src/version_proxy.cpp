// Balatro Helper version.dll proxy.
//
// Security boundary:
// - Only activates in a process whose executable is named Balatro.exe.
// - Forwards every version.dll export to %SystemRoot%\System32\version.dll,
//   loaded by absolute path.
// - Installs IAT hooks only for luaL_loadbuffer/luaL_loadbufferx.
// - Embeds one reviewed Lua helper; it never loads external Lua or mods.
// - No network, registry, persistence, remote-process, or file-writing code.

#include <windows.h>

#include <cstring>
#include <cwchar>
#include <string>

#include "injector.hpp"

namespace {

HMODULE g_real_version = nullptr;
INIT_ONCE g_real_version_once = INIT_ONCE_STATIC_INIT;

BOOL CALLBACK LoadRealVersion(PINIT_ONCE, PVOID, PVOID*) {
    wchar_t system_dir[MAX_PATH] = {};
    const UINT length = GetSystemDirectoryW(system_dir, MAX_PATH);
    if (length == 0 || length >= MAX_PATH) {
        return TRUE;
    }
    std::wstring path(system_dir, length);
    path += L"\\version.dll";
    g_real_version = LoadLibraryExW(path.c_str(), nullptr,
                                    LOAD_LIBRARY_SEARCH_SYSTEM32);
    return TRUE;
}

template <typename T>
T RealFunction(const char* name) {
    InitOnceExecuteOnce(&g_real_version_once, LoadRealVersion, nullptr, nullptr);
    if (g_real_version == nullptr) {
        return nullptr;
    }
    return reinterpret_cast<T>(GetProcAddress(g_real_version, name));
}

bool IsBalatroProcess() {
    wchar_t path[MAX_PATH] = {};
    const DWORD length = GetModuleFileNameW(nullptr, path, MAX_PATH);
    if (length == 0 || length >= MAX_PATH) {
        return false;
    }
    const wchar_t* base = wcsrchr(path, L'\\');
    base = base ? base + 1 : path;
    return _wcsicmp(base, L"Balatro.exe") == 0;
}

bool HelperDisabledByEnvironment() {
    wchar_t value[8] = {};
    const DWORD length = GetEnvironmentVariableW(
        L"BALATRO_HELPER_DISABLE", value, static_cast<DWORD>(sizeof(value) / sizeof(value[0])));
    return length == 1 && value[0] == L'1';
}

}  // namespace

extern "C" {

BOOL WINAPI Proxy_GetFileVersionInfoA(LPCSTR filename, DWORD handle, DWORD len,
                                      LPVOID data) {
    using Fn = BOOL(WINAPI*)(LPCSTR, DWORD, DWORD, LPVOID);
    const Fn fn = RealFunction<Fn>("GetFileVersionInfoA");
    return fn ? fn(filename, handle, len, data) : FALSE;
}

BOOL WINAPI Proxy_GetFileVersionInfoByHandle(DWORD flags, HANDLE file,
                                             LPVOID* data, PDWORD len) {
    using Fn = BOOL(WINAPI*)(DWORD, HANDLE, LPVOID*, PDWORD);
    const Fn fn = RealFunction<Fn>("GetFileVersionInfoByHandle");
    return fn ? fn(flags, file, data, len) : FALSE;
}

BOOL WINAPI Proxy_GetFileVersionInfoExA(DWORD flags, LPCSTR filename, DWORD handle,
                                        DWORD len, LPVOID data) {
    using Fn = BOOL(WINAPI*)(DWORD, LPCSTR, DWORD, DWORD, LPVOID);
    const Fn fn = RealFunction<Fn>("GetFileVersionInfoExA");
    return fn ? fn(flags, filename, handle, len, data) : FALSE;
}

BOOL WINAPI Proxy_GetFileVersionInfoExW(DWORD flags, LPCWSTR filename, DWORD handle,
                                        DWORD len, LPVOID data) {
    using Fn = BOOL(WINAPI*)(DWORD, LPCWSTR, DWORD, DWORD, LPVOID);
    const Fn fn = RealFunction<Fn>("GetFileVersionInfoExW");
    return fn ? fn(flags, filename, handle, len, data) : FALSE;
}

DWORD WINAPI Proxy_GetFileVersionInfoSizeA(LPCSTR filename, LPDWORD handle) {
    using Fn = DWORD(WINAPI*)(LPCSTR, LPDWORD);
    const Fn fn = RealFunction<Fn>("GetFileVersionInfoSizeA");
    return fn ? fn(filename, handle) : 0;
}

DWORD WINAPI Proxy_GetFileVersionInfoSizeExA(DWORD flags, LPCSTR filename,
                                             LPDWORD handle) {
    using Fn = DWORD(WINAPI*)(DWORD, LPCSTR, LPDWORD);
    const Fn fn = RealFunction<Fn>("GetFileVersionInfoSizeExA");
    return fn ? fn(flags, filename, handle) : 0;
}

DWORD WINAPI Proxy_GetFileVersionInfoSizeExW(DWORD flags, LPCWSTR filename,
                                             LPDWORD handle) {
    using Fn = DWORD(WINAPI*)(DWORD, LPCWSTR, LPDWORD);
    const Fn fn = RealFunction<Fn>("GetFileVersionInfoSizeExW");
    return fn ? fn(flags, filename, handle) : 0;
}

DWORD WINAPI Proxy_GetFileVersionInfoSizeW(LPCWSTR filename, LPDWORD handle) {
    using Fn = DWORD(WINAPI*)(LPCWSTR, LPDWORD);
    const Fn fn = RealFunction<Fn>("GetFileVersionInfoSizeW");
    return fn ? fn(filename, handle) : 0;
}

BOOL WINAPI Proxy_GetFileVersionInfoW(LPCWSTR filename, DWORD handle, DWORD len,
                                      LPVOID data) {
    using Fn = BOOL(WINAPI*)(LPCWSTR, DWORD, DWORD, LPVOID);
    const Fn fn = RealFunction<Fn>("GetFileVersionInfoW");
    return fn ? fn(filename, handle, len, data) : FALSE;
}

DWORD WINAPI Proxy_VerFindFileA(DWORD flags, LPCSTR filename, LPCSTR win_dir,
                                LPCSTR app_dir, LPSTR cur_dir, PUINT cur_dir_len,
                                LPSTR dest_dir, PUINT dest_dir_len) {
    using Fn = DWORD(WINAPI*)(DWORD, LPCSTR, LPCSTR, LPCSTR, LPSTR, PUINT, LPSTR, PUINT);
    const Fn fn = RealFunction<Fn>("VerFindFileA");
    return fn ? fn(flags, filename, win_dir, app_dir, cur_dir, cur_dir_len, dest_dir,
                   dest_dir_len)
              : 0;
}

DWORD WINAPI Proxy_VerFindFileW(DWORD flags, LPCWSTR filename, LPCWSTR win_dir,
                                LPCWSTR app_dir, LPWSTR cur_dir, PUINT cur_dir_len,
                                LPWSTR dest_dir, PUINT dest_dir_len) {
    using Fn = DWORD(WINAPI*)(DWORD, LPCWSTR, LPCWSTR, LPCWSTR, LPWSTR, PUINT, LPWSTR, PUINT);
    const Fn fn = RealFunction<Fn>("VerFindFileW");
    return fn ? fn(flags, filename, win_dir, app_dir, cur_dir, cur_dir_len, dest_dir,
                   dest_dir_len)
              : 0;
}

DWORD WINAPI Proxy_VerInstallFileA(DWORD flags, LPCSTR src_filename,
                                   LPCSTR dest_filename, LPCSTR src_dir,
                                   LPCSTR dest_dir, LPCSTR cur_dir, LPSTR tmp_file,
                                   PUINT tmp_file_len) {
    using Fn = DWORD(WINAPI*)(DWORD, LPCSTR, LPCSTR, LPCSTR, LPCSTR, LPCSTR, LPSTR, PUINT);
    const Fn fn = RealFunction<Fn>("VerInstallFileA");
    return fn ? fn(flags, src_filename, dest_filename, src_dir, dest_dir, cur_dir,
                   tmp_file, tmp_file_len)
              : 0;
}

DWORD WINAPI Proxy_VerInstallFileW(DWORD flags, LPCWSTR src_filename,
                                   LPCWSTR dest_filename, LPCWSTR src_dir,
                                   LPCWSTR dest_dir, LPCWSTR cur_dir, LPWSTR tmp_file,
                                   PUINT tmp_file_len) {
    using Fn = DWORD(WINAPI*)(DWORD, LPCWSTR, LPCWSTR, LPCWSTR, LPCWSTR, LPCWSTR, LPWSTR, PUINT);
    const Fn fn = RealFunction<Fn>("VerInstallFileW");
    return fn ? fn(flags, src_filename, dest_filename, src_dir, dest_dir, cur_dir,
                   tmp_file, tmp_file_len)
              : 0;
}

DWORD WINAPI Proxy_VerLanguageNameA(DWORD language, LPSTR lang, DWORD size) {
    using Fn = DWORD(WINAPI*)(DWORD, LPSTR, DWORD);
    const Fn fn = RealFunction<Fn>("VerLanguageNameA");
    return fn ? fn(language, lang, size) : 0;
}

DWORD WINAPI Proxy_VerLanguageNameW(DWORD language, LPWSTR lang, DWORD size) {
    using Fn = DWORD(WINAPI*)(DWORD, LPWSTR, DWORD);
    const Fn fn = RealFunction<Fn>("VerLanguageNameW");
    return fn ? fn(language, lang, size) : 0;
}

BOOL WINAPI Proxy_VerQueryValueA(LPCVOID block, LPCSTR sub_block, LPVOID* buffer,
                                 PUINT len) {
    using Fn = BOOL(WINAPI*)(LPCVOID, LPCSTR, LPVOID*, PUINT);
    const Fn fn = RealFunction<Fn>("VerQueryValueA");
    return fn ? fn(block, sub_block, buffer, len) : FALSE;
}

BOOL WINAPI Proxy_VerQueryValueW(LPCVOID block, LPCWSTR sub_block, LPVOID* buffer,
                                 PUINT len) {
    using Fn = BOOL(WINAPI*)(LPCVOID, LPCWSTR, LPVOID*, PUINT);
    const Fn fn = RealFunction<Fn>("VerQueryValueW");
    return fn ? fn(block, sub_block, buffer, len) : FALSE;
}

}  // extern "C"

BOOL WINAPI DllMain(HINSTANCE instance, DWORD reason, LPVOID) {
    if (reason == DLL_PROCESS_ATTACH) {
        DisableThreadLibraryCalls(instance);
        // Resolve the real system DLL before any export can be called.
        InitOnceExecuteOnce(&g_real_version_once, LoadRealVersion, nullptr, nullptr);
        if (IsBalatroProcess() && !HelperDisabledByEnvironment()) {
            balatro_helper::InstallLuaHooks();
        }
    }
    return TRUE;
}
