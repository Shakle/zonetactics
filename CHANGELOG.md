# Changelog

All notable changes to **Global War — Тактика Зоны (Zone Tactics)** are documented in this file.

The format follows [Semantic Versioning](https://semver.org/).

## [1.0.2] - 2026-12-23

### Fixed
- **Crash on pseudogiant spawn (`Can't find variable Run_Attack_Dist in [gigant_strong]` / `[gigant_normal]`) and latent `CControlJump` / `CControlRotationJump` / `CControlManagerCustom` UB:**
  - `control_run_attack.cpp`: guarded `CControlRunAttack::load()` with `line_exist("Run_Attack_Dist") && line_exist("Run_Attack_Delay")` (zeros fields and sets `m_loaded = false` if absent) and short-circuits `check_start_conditions()` when `!m_loaded`.
  - `control_jump.h` / `control_jump.cpp`: default-initialized all `CControlJump` members + added `m_loaded`, guarded all 9 `jump_*` config keys with `line_exist` (fixing latent uninitialized UB on `CAI_Bloodsucker`, whose `Load()` adds `eControlJump` after `inherited::Load()`), and guarded `fis_zero(cur_factor)`, `!motion.valid()`, null `blend`, `fis_zero(blend->speed)`, and `m_jump_time > EPS_S`.
  - `control_rotation_jump.cpp`: guarded `fis_zero(m_accel)` before dividing by `2 * m_accel` in `build_line_first()` / `build_line_second()`.
  - `control_manager_custom.cpp`: guarded null `skel_animated` in `ta_fill_data()` and invalid motions in `ta_activate()` / `seq_run()`.
  - `gamedata/configs/creatures/m_giant.ltx`: restored `Run_Attack_Dist = 4.5, 8.0` and `Run_Attack_Delay = 3000, 6000` so older/unpatched binaries do not fatal on constructor load while C++ still blocks missing `stand_attack_run_0`. (`m_boar.ltx` remains commented to protect unpatched binaries from the original boar crash.)
- **Eliminated 8× `FATAL ERROR` (`CScriptActionWrapper::initialize` / `::execute` on `crouch + free` movement invariant):**
  - Reordered `set_mental_state(anim.danger)` before `set_body_state(move.crouch)` in `xr_wounded.script`, `gw_zombied.script` (3 sites), and `xr_reach_task.script` (`attack_pace`, `:1555`, gather crouch).
  - Added `set_body_state(move.standing)` before `set_mental_state(anim.free)` in `xr_reach_task.script` (`single_execute` and `attack_pace` non-crouch branch).
- **Eliminated 11,494× `CharacterCommunity available only for InventoryOwner` and 13× `cannot access class member active_item!` Lua errors across 21 scripts:**
  - Fixed primary culprit `bind_campfire.script` (skips non-stalkers in `smart.npc_info`), `gw_squad_combat.script:1668` (`enemy:active_item()` and `enemy:best_enemy()` guarded with `IsStalker`, monster fallback to `get_enemy()`), `xr_conditions.script` (uses `character_community()` for client objects and `alife_character_community()` for server `se_obj` in `smart.npc_info` / `smart.arriving_npc`), `alun_utils.script` (`is_trader`), and guarded mutant-reachable `:character_community()` / `:active_item()` / `:best_weapon()` calls across `sr_camp.script`, `gm_faction_leaders.script`, `sim_combat_manager.script`, `npc_death_sound.script`, `dynamic_news_helper.script`, `xrs_facer.script`, `gw_zombied.script`, `gw_squad_tactics.script`, `xr_combat_ignore.script`, `xr_wounded.script`, `xr_reach_task.script`, `sr_light.script`, `xr_effects.script`, `gw_combat_wounds.script`, `xr_cover.script`, `xr_motivator.script`, and `axr_npc_vs_box.script`.
- **Fixed engine shutdown hangs and focus-loss worker stall (`TaskManager`, `Event`, `device.cpp`, `x_ray.cpp`):**
  - `src/xrCore/Threading/TaskManager.cpp` (macOS + Win64): cleared `shouldPause` before `shouldStop` in `TaskManager::~TaskManager()` (backing off `Sleep(0)` to `Sleep(1)`), checked `shouldStop` before sleeping and in the `shouldPause` loop condition of `TaskWorkerStart()`, and relayed `newWorkArrived.Set()` on worker exit — fixes the unfocused-quit livelock when `TaskScheduler->Pause(true)` was active.
  - `src/xrCore/Threading/Event.cpp` (POSIX / macOS only): removed spurious `pthread_cond_signal` from `Event::Reset()`, set `m_id.signaled = true` before `pthread_cond_signal` in `Event::Set()`, and fixed `timespec` nanosecond overflow/off-by-one in `Event::Wait(u32)`.
  - `src/xrEngine/device.cpp` (macOS + Win64): guarded `TaskScheduler->Pause(true)` in `CRenderDevice::OnWindowActivate()` with `if (!b_is_Active)` so `rs_always_active on` does not park all worker threads on focus loss.
  - `src/xrEngine/x_ray.cpp` (macOS + Win64): added clean `g_pGameLevel` and `CPHWorld` physics worker teardown in `CApplication::Run()` after `while (!SDL_QuitRequested())` before `Device.Shutdown()` — fixes direct `SDL_QUIT` (`Cmd+Q` / Dock Quit / OS shutdown) hangs where the physics worker stayed registered in `TaskManager`.
  - *Win64 build note:* Win64 VM rebuild for `1.0.2` must rebuild `xrCore.dll` and `xrEngine.dll` in addition to `xrGame.dll`.

### Verified
- Live all-mutants simulation in macOS ARM64 `xr_3da` on `k00_marsh`: **152/152** concrete spawnable `SM_*` mutant sections across all 17 `m_*.ltx` files spawned, updated, fought, and died cleanly with **0** `FATAL ERROR`, **0** `EXCEPTION_`, **0** `Error! No animation:`, **0** `SCRIPT RUNTIME ERROR`, **0** `CScriptActionWrapper`, **0** `CharacterCommunity available only for InventoryOwner`, and **0** `cannot access class member` errors.
- Live hang/shutdown verification in macOS ARM64 `xr_3da`: **6/6 PASS** — ALife ID stress across `32768` (`22244..33817`, 30/30 online/combat/kill/release + mid-sim focus loss at 25.0–25.9 FPS), **3/3** consecutive `quit` cycles (focused & unfocused), and **2/2** direct `SDL_QUIT` (`NSRunningApplication.terminate()`) cycles under `rs_always_active off` + unfocused (`shouldPause == true`), all exiting cleanly (`rc=0`, 0 errors).
- Automated checks: `luajit -bl` **122/122** scripts OK, `tests/test_gw_ai_medkits.lua` **18/18** PASS (including strict `crouch+free` ordering and mutant-object safety tests), `audit_delta.py --verify --strict` OK.

## [1.0.1] - 2026-12-23

### Fixed
- **Crash on missing mutant animations (`shared_motions::motion_def()` access violation on `CAI_Boar` / `CPseudoGigant`):**
  - Added defensive runtime guards in C++ monster controls (`control_run_attack.cpp`, `control_rotation_jump.cpp`, `control_melee_jump.cpp`, `control_threaten.cpp`, `control_critical_wound.cpp`, `control_manager_custom.cpp`, `control_animation.cpp`): abilities check that required motions actually exist on the visual before activating, `add_rotation_jump_data` skips entries with invalid motions, `check_rotation_jump` guards empty `m_rot_jump_data`, jump/rotation controls guard zero `motion_time`, and `play_part` / `restart` / `motion_time` guard invalid `MotionID` / null `CMotionDef` instead of dereferencing out of bounds in Release builds.
  - Disabled broken `Run_Attack_Dist` / `Run_Attack_Delay` in `gamedata/configs/creatures/m_boar.ltx` and `m_giant.ltx` (models lack `stand_attack_run_0`; boars retain `aom_animation_left/right` run attacks).
  - Replaced dormant missing `critical_hit_torso_0` references with `critical_hit_head_0` in `gamedata/configs/creatures/m_boar.ltx`.
- **Eliminated mutant-combat Lua log warnings** (`CharacterCommunity available only for InventoryOwner`, `CAI_Stalker : cannot access class member wounded!`, `CAI_Stalker : cannot access class member path_type!`) by guarding `:wounded()`, `:character_community()`, and `:path_type()` calls in `gw_squad_combat.script`, `gw_squad_tactics.script`, `gw_smart_cover.script`, `xrs_kill_wounded.script`, `sim_squad_scripted.script`, `xr_reach_task.script`, and fixing the inverted `obj:id() ~= 0` actor guard in `alun_utils.script`.

## [1.0.0] - 2026-12-21

### Added
- Clean, auditable addon delta (`tools/audit_delta.py`) extracted against Global War `0.5.5-patch1..5`.
- Script-based NPC medkit guarantee (`gamedata/scripts/gw_ai_medkits.script`), configurable via `ensure_npc_medkits` and `ensure_npc_medkits_min` in `configs/ai_tweaks/gw_squad_combat.ltx`, fully compatible with vanilla and custom `configs/misc/armament/custom/*.ltx` files.
- Addon version module (`gamedata/scripts/gw_zt_version.script`) and non-intrusive main menu watermark (`ui_main_menu.script`).
- Bidirectional save compatibility: `CSE_SmartCover::can_save()` omits runtime-only `gw_tactical_smart_cover` objects from `.scop` saves so saves remain loadable in vanilla Global War.
- Unit tests (`tests/test_gw_ai_medkits.lua`) verifying medkit guarantees, custom armament compatibility, cleaned `gm_armament.script`, and version metadata.
- Legal and license notices (`LICENSE`, `THIRD-PARTY-LICENSES.txt`, and `templates/README-INSTALL.txt`) covering MIT terms, upstream attributions (OpenXRay, Global War / ChugunovRoman, Call of Chernobyl), and GSC Game World Fan Content Guidelines disclaimer and official store links.
- Native Windows GUI launcher stub (`addons/zonetactics/Start-ZT.exe` via `misc/windows/Start-ZT.cpp` + `.rc`) — self-contained inside `addons/zonetactics/` with zero files added to the Global War root, auto-locates parent `fsgame.ltx`, sets CWD to the game root — launches the addon with no console window, handles non-ASCII/Cyrillic paths via a temporary virtual drive, and falls back to vanilla `bin\` DLLs so Windows players need no second launcher.
- Original S.T.A.L.K.E.R.: Call of Pripyat ownership check before launching Zone Tactics (ZT): Windows Registry check (Steam Classic `41700`, Steam Enhanced Edition `2427430`, Retail GSC, GOG Classic `1207660583`, GOG Enhanced Edition `1525093053`) in `Start-ZT.exe` / `Start-ZT.bat`, and auto-detection + folder picker in `GWD Launcher Mac.app` (and `Start-ZT-Mac.command`) on macOS.
- Official addon branding **Тактика Зоны (Zone Tactics) 1.0.0** and localized amber main-menu badge above the game version (`st_gw_addon_menu_badge` in `rus`/`eng/st_gw_squad_reports.xml`, `gw_zt_version.script`, `ui_main_menu.script`).
- Detailed documentation bundled in release archives: `docs/PATCH-NOTES.md` (feature breakdown & release note summary) and `docs/DEVELOPER-GUIDE.md` (full C++ engine diff map, Lua/config inventory, new API signatures, and porting guide).

### Changed
- Cleaned `gm_armament.script` by removing Clear Sky `check_csky_primary` / `csky_pending` loadout upgrades while preserving `config_file_exists` and `ini:section_exist` crash-safety fixes.

### Excluded (preserved from vanilla / player customization)
- `configs/misc/armament/*.ltx` and `configs/misc/squad_descr/csky_default_squads.ltx`
- `configs/gameplay/character_desc_*.xml`
- `spawns/all.spawn` (keeps saves compatible and archive compact)
- Local user configs (`alife.ltx`, `axr_options.ltx`, `faction_editor_config*.ltx`)
- macOS-only GL shader/texture case fixes kept separately under `macos-overlays/gamedata/`.
