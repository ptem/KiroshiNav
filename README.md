# KiroshiNav

In-world Kiroshi Optics AR navigation and 3D spatial AudioXL audio cues for Cyberpunk 2077, built for Cyber Engine Tweaks (CET).

- **Nexus Mods:** https://www.nexusmods.com/cyberpunk2077/mods/40085
- **Source:** https://github.com/ptem/KiroshiNav

## Features

- **World-Space AR Route Beams:** Terrain-following 3-layer beams (Center Line, Center Glow, Outer Rails) with traveling pulse waves, smooth route recalculation cross-fades, and automatic midday auto-exposure boost.
- **Turn & Waypoint Indicators:** Floating 3D turn icons or road-projected ground chevrons, optional distance text, destination ground ring, elevation cues on stairs/elevators, and an on-screen wrong-way U-turn indicator.
- **Presets & Custom Profiles:** 10 Driving presets, 10 Walking presets, and 4 Audio presets built in, plus custom profile Save/Update/Delete in `profiles.json` and live beam/envelope previews in CET.
- **Obstacle Occlusion:** Raycast line-of-sight occlusion (`Ghost`, `Hide`, or `Off`) with selectable targets (`All`, `Buildings & Vehicles`, or `Buildings & Terrain Only` for maximum FPS), including 3rd-person player vehicle hull occlusion.
- **Context-Aware Auto-Hide & Mod Integrations:** Optional auto-hide during combat, dialogue, ADS, indoors, Autodrive/Delamain, passenger rides, NCART metro, phone, radial wheel, **Enhanced Vehicle System** ignition off, and **Immersive Cyberware** unequipped radar lens. Supports **Let There Be Flight** 3D aerial routing, swimming/diving routes, and official **Street Race Track Mode** (with optional Codeware vanilla chevron hiding).
- **Pause-Menu Settings & Controller Support:** Optional **Native Settings UI** integration (`Settings -> Mods -> KiroshiNav`) with live bidirectional CET sync, dynamic custom profile selection, per-section Reset buttons, and optional **Codeware** keyboard/gamepad bindings (unbound by default; supports Tap, Hold, Modifier + Button chords, and analog triggers).
- **3D Spatial Audio (Optional):** Positional AudioXL chiptune synth tracer for turns, S-bends, U-turns, and arrivals with an AHDSR synth designer and live audition controls in CET.

## Requirements

- **Required:**
  - [Cyber Engine Tweaks (CET)](https://github.com/maximegmd/CyberEngineTweaks)
  - [In-World Navigation](https://github.com/jackhumbert/in_world_navigation) 0.2.4+ (requires [RED4ext](https://github.com/WopsS/RED4ext) and [redscript](https://github.com/jac3km4/redscript))
- **Optional:**
  - [Native Settings UI](https://www.nexusmods.com/cyberpunk2077/mods/3518) — native pause-menu settings (`Mods -> KiroshiNav`) with full controller navigation
  - [Codeware](https://github.com/psiberx/cp2077-codeware) — controller/keyboard bindings inside Native Settings UI (`Tap`, `Hold`, `Modifier + Button`, analog triggers) and hiding vanilla street-race chevrons
  - [AudioXL](https://github.com/psiberx/cp2077-audio-xl) 0.10+ — 3D spatial audio navigation cues

## Manual Install

Copy the three asset directories into your Cyberpunk 2077 game folder (a full game restart is required for the Redscript bridge to compile):

- `src/*` -> `Cyberpunk 2077/bin/x64/plugins/cyber_engine_tweaks/mods/KiroshiNav/`
- `r6/scripts/KiroshiNav/*` -> `Cyberpunk 2077/r6/scripts/KiroshiNav/`
- `audioxl/*` -> `Cyberpunk 2077/red4ext/plugins/AudioXL/sounds/KiroshiNav/`

`config.json` and `profiles.json` are generated at runtime from `Config.DEFAULTS` in `src/config.lua` and `src/profiles.lua`.

## External Mod API

Other CET mods can trigger pulses or toggle KiroshiNav via `GetMod("KiroshiNav")` (supports both dot and colon calls):

```lua
local kn = GetMod("KiroshiNav")
if kn then
    kn.triggerPulse("my_mod", false) -- reason, visualOnly
    kn.isEnabled()
    kn.setEnabled(true)
    kn.toggleEnabled()
end
```

## Repository Layout

```text
src/                     CET Lua mod modules (deployed to bin/x64/plugins/cyber_engine_tweaks/mods/KiroshiNav/)
r6/scripts/KiroshiNav/   Redscript mappin bridge (deployed to r6/scripts/KiroshiNav/)
audioxl/                 AudioXL sound manifest and oscillator WAV (deployed to red4ext/plugins/AudioXL/sounds/KiroshiNav/)
tests/                   LuaJIT 2.1 verification suites (profiles/audio/UI, route/geometry/occlusion, Native Settings & input)
scripts/                 Local test, deploy, and release packaging scripts
```

## Development & Tests

Requires LuaJIT 2.1. With Nix flakes enabled:

```bash
nix develop --command ./scripts/test.sh
```

Or with `luajit` on `PATH` (or via `LUAJIT=/path/to/luajit`):

```bash
./scripts/test.sh
```

Deploy to a local game install (without overwriting `config.json` or `profiles.json`) and build a release archive:

```bash
./scripts/deploy.sh
./scripts/package.sh <version>
```
