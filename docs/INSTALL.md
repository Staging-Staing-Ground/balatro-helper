# Install

## Before installing

1. Back up your Balatro profile folders (`1`, `2`, and/or `3`) from
   `%AppData%\Balatro`.
2. Remove other injectors from the Balatro game folder first. In particular,
   do not combine this with Lovely's `winmm.dll` or an old Lovely
   `version.dll`.
3. Review the source commit on GitHub, especially:
   - `src/version_proxy.cpp`
   - `src/injector.cpp`
   - `src/patch.cpp`
   - `lua/helper.lua`
   - `.github/workflows/build.yml`
4. Open the GitHub Actions run for that exact commit and download the
   `balatro-helper-<commit>` artifact from GitHub.

## Verify the download

In PowerShell, from the extracted artifact folder:

```powershell
Get-FileHash .\version.dll -Algorithm SHA256
Get-Content .\SHA256SUMS.txt
Get-Content .\BUILD-INFO.txt
```

The `version.dll` hash must match `SHA256SUMS.txt`, and `BUILD-INFO.txt` must
name the repository and commit you reviewed.

For a public repository, also verify provenance:

```powershell
gh attestation verify .\version.dll --repo OWNER/REPO
```

## Install

1. In Steam, right-click Balatro → Manage → Browse local files.
2. Copy only `version.dll` into that folder, beside `Balatro.exe`.
3. Launch Balatro through Steam.
4. Start or continue a run. The helper UI appears above your hand.
5. Press `F8` to hide/show it. Press `F9` only if you want exact next draws.

Antivirus software may flag the DLL because DLL proxying and IAT hooking look
like malware techniques. Do not disable antivirus globally. If you do not
trust the reviewed source and GitHub build enough to make a narrow exception,
do not install it.

## Disable without uninstalling

Set this environment variable before launching Balatro:

```powershell
$env:BALATRO_HELPER_DISABLE = "1"
```

The DLL still forwards `version.dll` calls, but it does not install Lua hooks.

## Uninstall

Close Balatro and delete `version.dll` from the Balatro game folder. No game
files were modified and no registry entries were created.
