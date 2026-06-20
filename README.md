# DK Buff Alert

A lightweight World of Warcraft (retail, **Midnight 12.0**) addon that warns a Death Knight when key buffs fall off **while in combat**.

## Features

- **Festering Scythe** — when the buff is missing in combat, shows the *Backlash Green* proc texture. Fully configurable position, size and opacity (drag-to-place).
- **Lesser Ghoul** — when the buff is missing in combat:
  - plays a **repeating sound** (every N seconds) chosen from a scrollable list of built-in game sounds **and** any installed [LibSharedMedia](https://www.curseforge.com/wow/addons/libsharedmedia-3-0) sounds, each with a preview button;
  - flashes an **icon** in the middle of the screen (configurable position, size, opacity and flash speed).
- Every numeric option has a slider **and** a type-in box for exact values.
- Config window: **`/dkba`** (or `/dkbuffalert`).

## Slash commands

| Command | Purpose |
|---|---|
| `/dkba` | Open/close the config window |
| `/dkba status` | Show whether each tracked buff is currently detected |
| `/dkba cdm` | Dump the Cooldown Manager buff items (diagnostics) |
| `/dkba debug` | List all current player buffs |
| `/dkba test` | Force the texture + sound for 5s |

## Installation

Copy the `DKBuffAlert` folder into `World of Warcraft/_retail_/Interface/AddOns/` and `/reload`.

## How buff detection works (Midnight 12.0)

Patch 12.0 introduced **"secret values"**: live aura fields (`spellId`, `name`, `applications`) can be *displayed* by addons but **not compared**, and the usual aura APIs (`GetPlayerAuraBySpellID` / `GetUnitAuraBySpellID`) return `nil` for these combat buffs. So detection reads Blizzard's **Cooldown Manager** instead, which resolves the auras in secure code:

- `C_CooldownViewer.GetCooldownViewerCooldownInfo(cooldownID).spellID` is non-secret config data we can match;
- the live item frame's `.auraInstanceID` is set while the buff is active.

Because the Cooldown Manager can report a *display* spellID that differs from the applied-aura id, each buff is matched against a **set** of accepted cooldownIDs and spellIDs. The tracked buffs must be present in the Cooldown Manager (Edit Mode → Cooldown Manager → Tracked Buffs/Bars).

## Requirements

- The tracked buffs (Festering Scythe, Lesser Ghoul) must be enabled in the Blizzard Cooldown Manager.
- Optional: LibSharedMedia-3.0 for extra sounds.
