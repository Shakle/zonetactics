# Changelog

All notable changes to **Global War — Тактика Зоны (Zone Tactics) for Windows x64** are documented in this file.

The format follows [Semantic Versioning](https://semver.org/).

## [1.0.1] - 2026-12-23

### Fixed
- **Crash on missing mutant animations (`shared_motions::motion_def()` access violation on `CAI_Boar` / `CPseudoGigant`):**
  - Added defensive runtime guards in C++ monster controls (`control_run_attack.cpp`, `control_rotation_jump.cpp`, `control_melee_jump.cpp`, `control_threaten.cpp`, `control_critical_wound.cpp`, `control_manager_custom.cpp`, `control_animation.cpp`): abilities check that required motions exist on the visual before activating, `add_rotation_jump_data` skips entries with invalid motions, `check_rotation_jump` guards empty `m_rot_jump_data`, jump/rotation controls guard zero `motion_time`, and `play_part` / `restart` / `motion_time` guard invalid `MotionID` / null `CMotionDef` instead of crashing in Release builds.
  - Disabled broken `Run_Attack_Dist` / `Run_Attack_Delay` in `gamedata/configs/creatures/m_boar.ltx` and `m_giant.ltx` (models lack `stand_attack_run_0`; boars retain `aom_animation_left/right` run attacks).
  - Replaced dormant missing `critical_hit_torso_0` references with `critical_hit_head_0` in `gamedata/configs/creatures/m_boar.ltx`.
- **Eliminated mutant-combat Lua log warnings** (`CharacterCommunity available only for InventoryOwner`, `CAI_Stalker : cannot access class member wounded!`, `CAI_Stalker : cannot access class member path_type!`) in `gw_squad_combat.script`, `gw_squad_tactics.script`, `gw_smart_cover.script`, `xrs_kill_wounded.script`, `sim_squad_scripted.script`, `xr_reach_task.script`, and `alun_utils.script`.

## [1.0.0] - 2026-12-22

### Added
- Clean, auditable addon delta (`tools/audit_delta.py`) extracted against Global War `0.5.5-patch1..5`.
- Script-based NPC medkit guarantee (`gamedata/scripts/gw_ai_medkits.script`), configurable via `ensure_npc_medkits`, `ensure_npc_medkits_min`, and `ensure_npc_medkits_keep_vanilla_loot` in `configs/ai_tweaks/gw_squad_combat.ltx`, fully compatible with vanilla and custom `configs/misc/armament/custom/*.ltx` files.
- Addon version module (`gamedata/scripts/gw_zt_version.script`) and non-intrusive amber main menu badge (`Тактика Зоны 1.0.0` / `Zone Tactics 1.0.0` in `ui_main_menu.script` and `st_gw_addon_menu_badge`).
- Bidirectional save compatibility: `CSE_SmartCover::can_save()` omits runtime-only `gw_tactical_smart_cover` objects from `.scop` saves so saves remain loadable in vanilla Global War.
- Unit tests (`tests/test_gw_ai_medkits.lua`) verifying medkit guarantees, custom armament compatibility, cleaned `gm_armament.script`, and version metadata.
- Legal and license notices (`LICENSE`, `THIRD-PARTY-LICENSES.txt`, and `README-INSTALL.txt`) covering MIT terms, upstream attributions (OpenXRay, Global War / ChugunovRoman, Call of Chernobyl), and GSC Game World Fan Content Guidelines disclaimer and official store links.
- Native Windows GUI launcher stub (`addons\zonetactics\Start-ZT.exe` via `misc/windows/Start-ZT.cpp` + `.rc`) — self-contained inside `addons\zonetactics\` with zero files added to the Global War root, auto-locates parent `fsgame.ltx`, sets CWD to the game root — launches the addon with no console window, handles non-ASCII/Cyrillic paths via a temporary virtual drive, and falls back to vanilla `bin\` DLLs so players need no second launcher.
- Separate debug launcher (`addons\zonetactics\Start-ZT-Debug.bat`) launching with `-dbg` (spawner on key `S` in the main menu). Logs (`appdata\logs\openxray_*.log`, `squad_debug.log`) are always written automatically.
- Windows x64 `Release | x64` (shared DLL) engine build preserving all Lua exports and full `XRAY_EXCEPTIONS=1` Luabind diagnostics.
- Detailed documentation included in the release archive: `PATCH-NOTES.md` and `DEVELOPER-GUIDE.md`.

### Fixed
- Added `[hud_font_menu]:hud_font_di` to `gamedata/configs/fonts.ltx` for compatibility with clean `0.5.5-patch5`.
- Fixed strict Luabind errors in `Release | x64` by removing unregistered `clsid.wpn_auto_shotgun` and `clsid.wpn_fort_s` references (`gw_squad_tactics.script`, `gw_squad_combat.script`, `post_combat_idle.script`, `state_mgr_weapon.script`, `xr_reach_task.script`).
- Fixed `CALifeOnlineOfflineGroupBrain returned nil task` during `new_game()` startup (`sim_squad.script`, `smart_terrain.script`).
- Cleaned `gm_armament.script` by removing Clear Sky `check_csky_primary` / `csky_pending` loadout upgrades while preserving `config_file_exists` and `ini:section_exist` crash-safety fixes.

### Excluded (preserved from vanilla / player customization)
- `configs/misc/armament/*.ltx` and `configs/misc/squad_descr/csky_default_squads.ltx`
- `configs/gameplay/character_desc_*.xml`
- `spawns/all.spawn` (keeps saves compatible and archive compact)
- Local user configs (`alife.ltx`, `axr_options.ltx`, `faction_editor_config*.ltx`)
