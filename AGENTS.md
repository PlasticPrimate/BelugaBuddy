# BelugaBuddy: rules for agents

**First read `~/Vibecoding Rules/AGENTS.md`** (the owner, machine rules, doc hygiene). Overview and user controls are in [README.md](README.md).

## Build & run (no Xcode needed)
- **Run in place:** `swift run`
- **Package standalone app:** `swift build -c release && ./Tools/package_app.sh` (outputs `dist/BelugaBuddy.app`)
- **Convert watercolor animation mattes to transparent HEVC-with-alpha clips:** `swift Tools/matte_to_hevc_alpha.swift`

## Architecture & constraints
- Borderless, floating native macOS prototype (`Sources/BelugaBuddy`) using a single-layer frame-exact ring-buffer engine for seamless watercolor clip transitions (`Eyes Closed`, `Tail Swish`, double-click watercolor bubbles) and free top-of-screen dragging.
- Preserve zero alpha-edge leaks across clip transitions when changing video rendering or trim boundaries; verify frame boundaries offline before handing visual motion checks to the owner.
- Repo is **public** (`PlasticPrimate/BelugaBuddy`): never commit personal details, keys, or build artifacts (`dist/`, `.build/`). If promoted from prototype to distributed Mac app, wire Sparkle 2 per `~/Vibecoding Rules/macos-sparkle-updates.md`.

## Hygiene & hooks
- Keep `AGENTS.md` under ~60 lines and put any multi-step open work in `HANDOFF.md` (under ~30 lines, deleting finished items).
- `.githooks/pre-commit` blocks leaked secrets/build artifacts and warns on doc budgets and broken local markdown links. Enable in fresh clones: `git config core.hooksPath .githooks`.
