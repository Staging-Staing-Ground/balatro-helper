# Security and review notes

## Trust model

Installing any DLL beside `Balatro.exe` means trusting native code running
with your Windows user privileges. Building on GitHub Actions does not make
the code inherently safe; it makes the build traceable to a specific reviewed
commit and workflow run.

You are trusting:

- The source code in the reviewed commit.
- GitHub's hosted Windows runner and Microsoft compiler toolchain.
- The pinned GitHub Actions used by the workflow.
- GitHub account security and repository permissions.

You are not asked to trust a DLL compiled on the author's machine.

## Review checklist

Before approving a build, review the full diff for:

- New network, file-writing, registry, process, or shell APIs.
- New external dependencies or downloaded build tools.
- Changes to `.github/workflows/build.yml`, especially action SHAs,
  permissions, triggers, and packaging steps.
- Changes to export forwarding in `src/version_proxy.cpp`.
- Changes to hook scope in `src/injector.cpp`.
- Any Lua that loads external code, writes files, or changes game state
  beyond card highlighting from the helper buttons.

CI includes a simple forbidden-pattern scan. That scan is a guardrail, not a
proof of safety.

## Repository hardening

Recommended repository settings:

- Require pull requests and review before merging to `main`.
- Require the build workflow to pass before merging.
- Restrict who can push to `main` and who can edit workflows.
- Enable Dependabot for GitHub Actions so pinned SHAs are updated through
  reviewed pull requests.
- Keep workflow permissions read-only except for attestation permissions.
- Do not add repository secrets; the build needs none.

## Private vs public repository

A private repository is better for reviewing source before release, but
GitHub artifact attestations are not available for every private personal
repository. The workflow therefore attests only for public repositories and
always publishes commit/build metadata plus SHA-256 hashes in the artifact.

If public provenance matters more than private review, make the repository
public after review and build from `main` or a tag.

## Known risks

- Antivirus may quarantine `version.dll`.
- A Balatro update may change `main.lua`, `love.dll`, or `lua51.dll` imports
  and break the helper. The injector is designed to fail closed and leave the
  game running without the helper if hooks cannot be installed.
- Score estimates can be wrong for chance, copy, scaling, or modded effects.
- Exact next-draw display is a cheat feature and is off by default.
