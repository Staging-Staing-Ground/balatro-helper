# Balatro Helper Injector

A small, auditable Windows x64 DLL injector for Balatro that adds integrated
deckbuilding and score-calculation UI without Lovely or Steamodded.

The final DLL is intended to be built by GitHub Actions from a reviewed
commit. Do not install a DLL sent through chat or downloaded from an unknown
mirror.

## What it does

- Ships as `version.dll`, placed beside `Balatro.exe`.
- Forwards all 17 `version.dll` exports to the real
  `%SystemRoot%\System32\version.dll`, loaded by absolute path.
- Activates only when the host executable is named `Balatro.exe`.
- Hooks only `luaL_loadbuffer` and `luaL_loadbufferx` import-table entries in
  Balatro/`love.dll`.
- Inserts the embedded `lua/helper.lua` immediately after `G:start_up()` in
  Balatro's `main.lua`.
- Shows native Balatro UI above the hand: selected/best/cheapest-win score
  estimates, play-vs-discard advice, shop and pack rankings, build tips, and
  buttons to select the suggested play or discard.
- In shops and at Blind select, shows a build forecast: archetype match and
  missing pieces from prior-knowledge tables, sampled score distribution from
  the current deck, Boss stress tests (Needle/Eye/Psychic), Ante 8 or Endless
  scaling projection, and a Pursue / Pursue with fix / Pivot / Desperate
  verdict. Sampling uses a local RNG only.
- `F8` toggles the helper UI.
- `F9` toggles exact next-draw display. This cheat feature is off by default.

Score estimates are approximate for chance effects, Blueprint/Brainstorm-style
copying, unusual scaling, and modded Jokers. The estimator reads game state;
it does not call Joker calculate functions or consume RNG.

## What it deliberately does not do

- No Lovely or Steamodded dependency.
- No arbitrary mod loading and no external Lua loading.
- No network access.
- No registry or persistence mechanism.
- No remote-process injection.
- No game-file modification.
- No save-file writing by the injector or helper Lua.
- No console window or telemetry.

The helper buttons change card highlighting only when clicked. Otherwise the
Lua is read-only with respect to cards, money, score, and saves.

## Source layout

- `src/version_proxy.cpp` — `version.dll` export forwarding and activation
  checks.
- `src/injector.cpp` — narrow IAT hook installation and Lua chunk handling.
- `src/patch.cpp` — pure, tested `main.lua` patching logic.
- `lua/helper.lua` — the complete embedded helper/UI source.
- `.github/workflows/build.yml` — pinned-action GitHub Actions build, tests,
  hashes, artifact upload, and public-repo provenance attestation.

## Build provenance

GitHub Actions builds the DLL on a Windows worker, runs the patch tests,
packages `version.dll` with `helper.lua`, `BUILD-INFO.txt`, and
`SHA256SUMS.txt`, and uploads the result as a workflow artifact.

For a public repository, the workflow also creates a GitHub build-provenance
attestation for `version.dll`. Verify it with:

```powershell
gh attestation verify .\version.dll --repo OWNER/REPO
```

Artifact attestations are not available for every private personal
repository. In that case, provenance is the private repository's Actions run,
the commit SHA in `BUILD-INFO.txt`, and the SHA-256 manifest. Review the
commit and workflow run before downloading the artifact.

## Local build

Local builds are for development only; the trusted install path is the
GitHub Actions artifact from a reviewed commit.

```powershell
cmake -S . -B build -A x64
cmake --build build --config Release --parallel
ctest --test-dir build -C Release --output-on-failure
```

## Status

This is a first build. It has unit tests for the Lua patching logic, but it
still needs in-game verification against the exact Balatro build being used.
If the helper does not appear, remove `version.dll` and Balatro returns to
vanilla; no game files are modified.
