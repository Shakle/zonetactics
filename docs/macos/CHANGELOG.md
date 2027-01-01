# Changelog

All notable changes to **Global War — Тактика Зоны (Zone Tactics) for macOS ARM64** are documented in this file.

The format follows [Semantic Versioning](https://semver.org/).

## [1.0.8] - 2027-01-01

For Global War 2026.12.31-Dev. The package has `GWD Launcher Mac.app` with the engine and the addon `zone_tactics_extra` 1.0.8, its changes are in the main `CHANGELOG.md`. The addon was played on a Mac, the finished package was checked by its files only.

### Changed
- **`GWD Launcher Mac.app` is rebuilt on the Global War launcher 1.0.3:** the new interface, the addon manager (catalog, sources, slots, load order, updates, file conflicts), news, patches and the workshop. The Mac parts are kept: the prepared runtime, the OpenGL renderer, the settings changed in the game read back into the launcher, `Global War.app` in the Dock.
- **One launcher for games with different engines:** a game folder with a complete `macos-native` runs on its own engine, the engine inside the launcher is only for games without one.
- **Addons stay in the game folder:** `addons` of the runtime is a link to `<game>/addons`.
- **Moving a game in the launcher** moves its settings and saves along.
- **Patches of Global War install on macOS without their engine step:** no engine is published for macOS, so the game stays on ours. The launcher asks first when a patch wants a newer engine.
- **The game added by the launcher is called `Global War macOS`**, without "(local)"; the entry of an earlier launcher is renamed.
- **The normals fix of models without skinning (`shaders/gl/iostructs/v_model_*.h`)** is applied while the runtime is prepared, so a patch cannot undo it.
- **Settings of the official addon `gw_eoc`:** its macOS library reads them from the former folder `configs/misc/gw_eoc`; the runtime gets a copy that follows the patches.
- **The fonts of the new base are kept:** RobotoCondensed and Graffiti1CTT are replaced by Arial only on a base without a menu font.
- **The launcher has a macOS title bar:** the native window buttons, the name and version in the centre, an RU/EN switch without flags.

### Fixed
- **"Could not check for updates" for a game folder that is not a release of Global War** (e.g. with Zone Tactics built in): the launcher looked for a release with the name of the folder. Now it says that this is a separate build and that patches of Global War are not installed on it.
- **The launcher restarted itself during a game:** it took a long delay of its background timer for a wake from sleep, so the game lost the focus and the session timer started anew. Now it stays while a game started from it is launching or running.

- **A game straight from Global War starts on a Mac without files made by hand:**
  - `openal-soft` is installed together with the other Homebrew libraries.
  - The Mac copy of `shaders/gl/shadow.h` has no `textureGatherOffset` with a changing offset, Apple GLSL refuses it.
  - The water texture `textures/water/water_sbumpvolume.dds` in the game folder is unpacked once: OpenGL on macOS takes no compressed 3D textures. Only the known file is changed, the original is kept in `.native-backups` of the runtime.

### Removed
- Installing Zone Tactics from a `.zip` into `addons/zonetactics/` and its on/off switch: addons are installed by the addon manager.

## [1.0.6-patch1] - 2026-12-30

Only scripts and texts have changed, the engine and the launcher are the ones of 1.0.6. Saves of 1.0.5 and 1.0.6 can be used. In the menu: `Тактика Зоны 1.0.6 - Патч 1` / `Zone Tactics 1.0.6 - Patch 1`.

### Fixed
- **macOS: the campaign did not load from the released archive (`_g.script`):** since 1.0.5 the archive lacked the lines that let the scripts of the game find the parts of the faction editor on macOS, so the game closed while loading a campaign or a save. The lines are back and a test checks them. The editor on macOS now also uses its fixed file from the addon. Windows was not affected.
- **Crash in or right after a big fight (`move_mgr.script`):** a fighter who got another post while his squad was leading him kept getting route points of the old post from the engine. If the new route had no point with that number, the game closed with a `CPatrolPoint` error. Points of another route are now ignored. The error came with 1.0.6, on Windows and macOS.
- **Arena mode: every level fights its own war (`sim_smart.script`):** with "Arena mode" on, bases produced squads only on the level of the player, so elsewhere points stayed neutral and some bases lost their owner. Now bases of all levels produce defenders and attackers, whose limits and targets are counted on their own level. Squads still do not cross between levels, as in the original mod, and only bases on the level of the player send squads that hunt him. Away from the player, a base on the "Defense" tactic that has no other point to help refills its own garrison up to the limit, because in this mode the enemy squads of the level never leave it and all attack that base.

## [1.0.6] - 2026-12-29

Storms with more fire, no more fighters frozen at posts, on stairs and at ladders, squads that fight mutants together. Includes **rebuilt engine binaries** (`xr_3da`, SHA-256 `311f513a08026c618956b11b4928e1b916b179f897a32ae8886946d9aec4ee7e`) and a rebuilt `GWD Launcher Mac.app`. Saves of 1.0.5 can be used.

### Added
- **Defenders answer far shooters (`gw_squad_combat.script`):** under fire from 85-200 m, beyond their own sight, rifles, machine guns and sniper rifles answer in short bursts and duck in between, the others stay in shelter. Works against the player and against NPCs with scopes. Settings: `far_answer`, `far_answer_dist`, `far_answer_npc`.
- **A squad fights a mutant together:** a mutant that attacks a member of the squad is a target for the whole squad up to 70 m, also on the march. Settings: `monster_help`, `monster_help_dist`.
- **Hired companions react to fire at the player (`gw_companion_alert.script`):** they learn about the shooter from each other, crouch and take cover close by; "Wait" keeps their position.
- **Detailed combat log (`gw_combat_log.script`, `docs/COMBAT-LOG.md`):** who fights whom, with what weapon and from where, shots, hits, losses and totals of every fight, written to the usual `openxray_*.log`. It only reads; `debug = false` in `ai_tweaks/gw_squad_combat.ltx` switches it off.
- **Sound follows the macOS output device:** headphones connected during the game are picked up without a restart; a device picked by the player is kept.
- **Launcher:** the game runs as its own app `Global War.app` with its name and icon in the Dock, and the launcher shows "Preparing to launch" until the main menu appears.

### Changed
- **Attackers fire more during a storm:** they fire on the run while breaching a base and on narrow walkways, and rifles and machine guns keep firing at a noticed but hidden enemy up to 100 m (was 70-85 m). Settings: `breach_run_fire`, `causeway_run_fire`, `suppress_auto_dist`.
- **NPC pistols are steadier (`ai_stalker_fire.cpp`, `m_stalker.ltx`):** the spread of an NPC with a pistol is multiplied by `disp_pistol_k = 0.7`. Zombied and the player's own pistols are unchanged.
- **Offline fights:** the bonus for numbers is capped, so a full garrison of weak squads no longer holds a base against far better ones, and the scientists' bunker on Yantar can change hands again.
- **Levels load faster on macOS:** the engine is built with `-O2`, textures are read ahead by several threads on fast disks. A start with a save takes about 20 s instead of 48 s on the test machine.

### Fixed
- **Fighters frozen at their posts:** soldiers on guard and sniper posts could stand under fire in the peaceful pose of the post, because other scripts kept giving them orders during the fight. Such orders are now ignored while the squad leads the fight (`gw_squad_combat.script`, `state_mgr.script`, `move_mgr.script`).
- **Slow reactions far from the camera:** a fighter up to 200 m from the camera gets the orders of his squad at once instead of waiting several seconds. Setting: `far_order_dist`.
- **Stairs and wall ladders:** NPCs no longer get stuck on stairs and at the edge of a wall ladder when somebody stands next to them, and a man waiting at a busy wide stair no longer runs from one side to the other.
- **Fire of the player from beyond 60 m:** guards who are being hit answer it.
- **After a fight:** stale threats are cleared, squads calm down one by one, and an NPC under crossfire finishes his run to cover.
- **New game:** `xr_conditions: attempt to compare number with nil` in the first seconds is gone.
- **Weapon icons and interface textures:** the icon size and the texture lookup no longer depend on code that release builds leave out.
- **Black weapon icons after changing attachments (OpenGL)** and **faction editor files that could not be saved again on macOS**.

### Verified
- `macos-native/tests/run_all.py`: 128 of 128 Lua tests; 12 of 12 engine tests in `macos-native/tests/engine` that need no level files; `test_prepare_resources.py` 2 of 2; `audit_delta.py --verify --strict` OK.
- Played on macOS on 2026-12-29: several storms of the Cordon blockpost without Lua errors and without frozen fighters.

## [1.0.5-patch1] - 2026-12-27

Includes **rebuilt macOS ARM64 engine binary** (`xr_3da`, SHA-256 `8a747ee1e39aacc46425d5ddab7cd71261edf10ff997e03491c2ee607256caf6`, updated in `macos-native/manifest.json` and `macos-native/macos-common.sh`) and rebuilt `GWD Launcher Mac.app`.

### Fixed
- **Difficulty reset to «Опытный» (`gd_stalker`) on restart, save load, & level change (`ui_main_menu.script`, `ui_mm_faction_select.script`):** removed eager `faction_ui` construction in `main_menu:__init()`, removed `g_game_difficulty gd_stalker` in `OnButton_credits_clicked()`, and stopped `LoadDifficulty()`/`OnSelectDifficulty()` from executing `g_game_difficulty` (applied only in `OnStartGame()`).
- **Cached Options menu, `axr_options.ltx` leakage, & `check_hud_draw` (`ui_mm_opt_main.script`, `ui_mm_opt_gameplay.script`, `ui_mm_opt_interface.script`, `ui_mm_opt.xml`, `ui_mm_opt_16.xml`):** marked 18 engine-backed rows `not_option = true`, moved `tab_interface:check_hud_draw` to `group="mm_opt_interface"`, refreshed generated `TAB_OPTION_GROUPS` on re-open, and updated backups on `OnBtnAccept()`.
- **`hardcore_ai_aim` key mismatch & tuned radians preset (`bind_stalker_ext.script`, `ui_mm_opt_gameplay.script`):** reads `"enable_hardcore_ai_aim"`, aligned both scripts to `1.0 / 0.25 / 0.36 / 0.34` (off: `0.7854 / 0.19635 / 0.24 / 0.40`).
- **Engine UI, `cfg_save`, & token validation (`UIListBox.cpp`, `UIComboBox.cpp`, `UISpinText.cpp`, `xr_ioc_cmd.{h,cpp}`, `xrRender_console.cpp`, `console_commands.cpp`, `user-macos.seed.ltx`):** `GetIdxByTAG()` returns `-1` on miss, `CUIComboBox` sets `TAG` and drops hardcoded `m_itoken_id = 1`, `CUISpinText` clears/clamps, atomic POSIX `cfg_save` + separator-safe `.ltx` stripping, strict int/float parsing, `CCC_Token::IsValidArg()` guards, cleaned `user-macos.seed.ltx` debug flags (`rs_fps off`).
- **Launcher settings fixes (`launcher-src`):** preserved `zt_enabled`/`original_cop_path`, coherent `vid_window_mode` + `rs_fullscreen` (borderless preserved), `sync_run_params_from_ltx` on exit/startup, clean macOS defaults (`show_fps = false`, `check_spawner = false`) syncing existing `user.ltx`, macOS runtime-root paths (`userltx_set_path`, `resolve_user_ltx_path`, `process.rs`, `Keybindings.svelte`), `bind_sec`-only keybinds & `.ltx` map keys, same-`WxH` max-Hz `reconcile_vid_modes`, custom `rs_fps_limit`, and local-version path guard in `Settings.svelte`.
- **Version & badge (`gw_zt_version.script`, `configs/text/{rus,eng}/st_gw_squad_reports.xml`):** `1.0.5-patch1` (`Тактика Зоны 1.0.5 (Патч 1)` / `Zone Tactics 1.0.5 (Patch 1)`).

## [1.0.5] - 2026-12-27

Includes **rebuilt macOS ARM64 engine binary** (`xr_3da`, SHA-256 `dfa32ccb1d2c9ab0856e5ce61688232ab6c1d382e83392ab8c0070fa40755b81`, pins updated in `macos-native/manifest.json` and `macos-native/macos-common.sh`), eliminating the `l08_yantar` level-graph infinite-loop freeze/silent crash, secondary C++ crash/UB hazards, engine/Lua performance spikes & log spam, NPC door/dialog edge cases, combat AI bugs, and 25 broken trader/stash/weapon/scope/armament configs.

### Fixed
- **100%-reproducible `l08_yantar` combat freeze / silent termination & level-graph cycle traps (`src/xrAICore/Navigation/level_graph_inline.h`, `level_graph_vertex.cpp`, `src/xrGame/level_script.cpp`):** added bounded `DirectionWalkGuard` cycle detection across all 7 directional level-graph walkers, breaking 4-cycle AI-mesh loops such as `yan_ecolog_bunker` trap vertices `72768/73108/74227 -> 72417` and `73106 -> 74734`.
- **Secondary C++ crash, bounds, & UB safety fixes (`Explosive.cpp`, `Level_Bullet_Manager*.cpp`, `cover_manager.{h,cpp}`, `detail_path_manager_smooth.cpp`, `stalker_movement_manager_obstacles.cpp`, `quadtree.h`, `script_game_object.cpp`, `damage_manager.cpp`, `entity_alive.cpp`, `ai_stalker_fire.cpp`, `visual_memory_manager.cpp`, `Weapon.cpp`, `smart_cover_*.cpp`, `script_engine.hpp`):** hardened invalid vertex ID (`invalid_vid`), null/bounds checks, obstacle/path/cover safety, bullet/explosive/damage checks, and script edge cases.
- **Engine performance & log-spam elimination (`PerfMetrics.cpp`, `GameObject.cpp`, `Level.cpp`, `log.{h,cpp}`, `XR_IOConsole.cpp`, `Text_Console.cpp`, `IGame_Level.cpp`, `xr_ioc_cmd.cpp`, `console_commands.cpp`, `SoundRender_Core*.{h,cpp}`, `SoundRender_Source.cpp`, `UIActorMenuInventory.cpp`, `stalker_animation_torso.cpp`, `WeaponMagazined*.{h,cpp}`, `Missile.cpp`):** defaulted `perf_metrics = 0` / `perf_spike_us = 0` (preserving on-demand `perf_metrics 3` and `[frame]` summaries), capped startup log history to 8 MiB tail and in-memory `LogFile` to `8192 -> 4096` lines under `LogScopeLock`, gated `ResourcesDumpMemoryUsage()` behind `rs_dump_level_textures` (default `0`), added thread-safe `s_missing_sources` negative sound cache + single `FS.exist()`, removed `item place [%d]` UB and `special danger animations` spam, and switched `ActiveItem() == nullptr` to log-once per weapon.
- **NPC doors, dialog movement hold, & post-1.0.4 refinements (`doors_actor.cpp`, `doors_door.cpp`, `doors_manager.cpp`, `PhysicObject.h`, `script_game_object_inventory_owner.cpp`, `xr_efflensflare.cpp`, `ph_door.script`, `xr_motivator.script`, `xr_meet.script`, `xr_danger.script`, `xr_reach_task.script`, `xr_help_wounded.script`, `xr_corpse_detection.script`, `xr_gather_items.script`, `axr_npc_vs_box.script`, `post_combat_idle.script`, `bind_physic_object.script`, `axr_radio_in_heli.script`, `_g.script`):** improved C++/Lua door crowd transit (`250 ms` near polling) and added `LAG.should_hold_for_talk` dialog movement pause while keeping `xr_reach_task` `col0 = 29`.
- **Lua & config performance/spam fixes (`bind_stalker.script`, `xr_conditions.script`, `sim_offline_control.script`, `gw_smart_cover.script`, `gm_orders.script`, `sound_theme.script`, `yan_ecolog_bunker.ltx`, `axr_main.script`, `gw_zombied.script`, `axr_dynamic_spawn.script`):** removed 15 s stop-the-world `first_update_deferred_gc`, nil-guarded `xr_conditions.actor_enemy()`, smoothed `sim_offline_control` to `400ms / 2 active + 1 idle`, switched `gw_smart_cover` to per-level `registered_smartcovers_by_lv_id` + vector reuse, allowed `-` in `gm_orders.script` section regex, silenced `snd is nil!`, removed 4 nonexistent `yan_ecolog_bunker_camp_work_1..4` jobs, added 0–4 arg fast-path in `axr_main.SendScriptCallback`, removed duplicate `actor_on_update_slow` raise timer, and fixed inverted throttle in `axr_dynamic_spawn.script`.
- **Combat AI & script regression fixes (`gw_squad_combat.script`, `xr_reach_task.script`, `sim_squad_scripted.script`):** vertical-ladder `6.5m` yield check, closed 500 ms `entry.uncovered` race window, `shared_cover` reservation on `covering`/`join_line`, `hold` defender `st.take_cover_at` anti-oscillation guard, `on_hit` `just_seen < 2000`, `sample_fire_watch` enemy-switch baseline seeding, and `IsStalker(npc)` guards.
- **25 trader, stash, scope, weapon, silencer, ammo, & armament config fixes:** fixed invalid item/scope/silencer/ammo/weapon references across 20 configs and 5 armament configs (`alfa`, `killer`, `monolith`, `velhan`, `vgr`; remaining 28 local armament configs stay excluded).

### Verified
- `135/135` Lua tests (`sim_dynamics` 218/218, `test_ai_fixes_20261122` 110/110, `sim_multisquad_topologies` 9/9, `sim_urban_combat` 8/8), `20/20` `test_gw_ai_medkits.lua`, `5/5` Python/shell tests, `41/41` `check_armament_sections.py`, `3/3` C++ engine tests, `129/129` `luajit -bl`, `audit_delta.py --verify --strict` OK, plus live macOS ARM64 Yantar repro + 5 live `native-qa` scenarios (0 crashes, 0 FATAL/Lua errors, 0 spam, ~2× lower p95 on Pripyat/Jupiter, `-29%` to `-68%` smaller logs).

## [1.0.4] - 2026-12-25

Includes **rebuilt macOS ARM64 engine binary** (`xr_3da`) for the F1 grenade / active explosive fuse & scheduler urgency fix (`engine/xray-16-zt.patch`), alongside Phase 1 + Phase 2 script fixes.

### Fixed
- **F1 grenade & active explosive fuse timing under load (`src/xrEngine/xrSheduler.cpp`, `src/xrGame/Grenade.{h,cpp}`, `src/xrGame/ExplosiveItem.{h,cpp}`):** classified thrown grenades and active-fuse world explosives (`!H_Parent()` + active fuse) as `shedule_Urgent()` in `CSheduler` (`ShedNearExplosive`) while keeping sleeping barrels in `ItemsNear`, and triggered `CGrenade::Destroy()` from `CGrenade::UpdateCL()` when `m_dwDestroyTime <= Level().timeServer()`, preventing delayed or stuck F1 detonations during busy combat. Rebuilt macOS ARM64 `xr_3da` (updated SHA-256 pins in `macos-native/manifest.json` and `macos-native/macos-common.sh`).
- **NPC doors Lua fallback & anti-oscillation cooldown (`ph_door.script`, `xr_motivator.script`):** restored `ph_door.try_to_open_door` / `try_to_close_door` in `xr_motivator.script` (500 ms near lane, slow-tick medium lane, skipped far lane; profiled as `motivator/doors`), added a 1500 ms `DOOR_TOGGLE_COOLDOWN_MS` guard blocking non-actor rapid double-toggles while letting `db.actor` bypass immediately, and compared initiators strictly by numeric `:id()` (avoiding OpenXRay Luabind `CScriptGameObject*` missing `__eq` crash).
- **Faction Hegemony full off-level/unpack/respawn/team absorption (`gm_faction_leaders.script`, `gm_faction_leaders_events_after_dead.script`, `sim_garrison_pack.script`, `sim_squad_scripted.script`, `sim_squad.script`, `sim_smart.script`, `smart_terrain.script`, `gm_actor_hunter.script`):** fixed `actor_` prefix stripping (`sub(community, 7)`), guarded nil `who` in `npc_on_death`, added `make_offline_killer_stub(faction)` (`id() == -1`) for packed-garrison leader kills, absorbed/purged live union squads, off-level packed garrisons (`convert_packed_faction` / `purge_packed_faction`), smart owners, hunters, and counters, persisted `eliminated_factions`, pruned stale `registered_squads` IDs, enforced `entry.faction` on `unpack_level`, skipped eliminated factions in `refill_packed_smart`, and refreshed `registered_squads`, member `team`, and map spots in `set_squad_community`.
- **Reload timer corruption (`utils.script`, `sim_brain.script`, `sim_smart.script`):** `utils.deserialize_timer_map()` now restores valid saved CTime tables/userdata directly during `load_state` (which runs in C++ before `time_manager().load()`) instead of overwriting every timer with `start_time + 1h` (causing mass instant spawns after reload). Added `utils.sanitize_timer_map(timer_map, now)` executed post-load once game time is loaded (`actor_on_first_update`, callback-order independent, plus defensive pre-init pass) to clamp only genuinely future/corrupt/NaN timers to `now`.
- **Same-session reload premature `sim_brain` init & defense spawns (`sim_brain.script`, `sim_smart.script`):** gated loading/precache frames (`device().precache_frame > 0`), initialized `last_actor_update = nil`, rebuilt `squads_by_level` on `actor_on_first_update`, added a 5 s post-load settle window and `post_load_await_brain_init` so `check_owner` cannot transiently wipe saved timers before `sim_brain.initialized`. In `spawn_defense_squad` on the actor's level, bases under attack always redirect to a safe same-level base or defer (`"under attack"`, `"wait"`) without consuming `defense_timers`; bases with `actor <= 70m` redirect to a safe alternate base when available and defer (`"actor nearby"`, `"wait"`) only when the actor is hostile, allowing peaceful non-hostile single bases to spawn normally (`R17_1`).
- **False pauses in service NPC respawn (`sim_smart.script`):** `service_point_under_attack()` now ignores distant unrelated fights (140 m), established neighbor-smart garrisons (e.g. behind `pri_shop_books`), and service squads, while still pausing on real attacks, active captures, and own combat garrison fights (including named 1-man combat officers). Save/load does not bypass pause.
- **Service NPC behavior around ambient fights (`xr_combat_ignore.script`, `gw_squad_combat.script`, `xr_danger.script`, `xr_meet.script`):** traders, mechanics, medics, barmen, and explorers (excluding faction leaders, story NPCs, and companions) stay anchored at their animpoint during walled/courtyard fights, engage only visible `<= 9m` threats or a specific direct-hit attacker via a 12 s runtime `service_self_defense` window (never disabling persistent `xr_combat_ignore_enabled` in pstor, respecting `combat_ignore_keep_when_attacked`), and auto-heal stale old-save `xr_combat_ignore_enabled == false`. `xr_danger` suppresses ambient/indirect dangers and hear callbacks, clamps inertion to `<= 4.5s`, holds `hide_na` in place on allowed service dangers (`grenade <= 8m`, `attacked`, `hit`, `visual <= 8m`) without leaking to the C++ `action_danger_planner`, and anchors leash to the `xr_gulag` job position (`4m`). `gw_squad_combat` marks all service squads `duty_area = {kind = "service"}`, skips `npc_on_hear_callback` alarms, anchors `service_post` / `leash_center` to the `xr_gulag` job position when present, and `xr_meet.evaluator_contact` keeps service NPCs talkable when `best_enemy() == nil`.
- **Peaceful ladder and squad-order branches in `post_combat_idle.script`:** `on_ladder_now` and `order_active` branches now disarm `self.st.timer = 0` instead of arming `nil` (and `on_ladder_now` also stops/clears `self.st.animation`), preventing infinite ladder/scaffolding ping-pong and bogus post-march idle waits while preserving real combat waits.
- **Invalid weapon scope filter in `gm_armament.script`:** added `is_valid_attachable_scope()` filtering out `wpn_addon_scope*`, dummy `slot_type` (`99999`/`65545`), and entries absent or non-`scope` in `[addons_table]`.

### Added
- **`tests/test_post_combat_idle.lua`:** 9 regression tests for ladder/order/combat idle transitions.
- **`macos-native/tests/test_reload_and_service_spawn_104.lua`:** 11 regression tests covering post-load timer restoration/sanitization, same-session reload guards, `spawn_defense_squad` siege/hostile/peaceful rules, and `service_point_under_attack` filtering.
- **`macos-native/tests/test_service_npc_behavior_104.lua`:** 5 regression tests covering service NPC `xr_combat_ignore`, `gw_squad_combat`, `xr_danger`, and `xr_meet` invariants.
- **`macos-native/tests/test_doors_fallback_104.lua`:** 7 regression tests covering NPC door fallback, locked/`not_for_npc` handling, 1500 ms cooldown vs `db.actor` bypass with Luabind-strict `__eq` guard, and lane throttling.
- **`macos-native/tests/test_hegemony_104.lua`:** 8 regression tests covering hegemony absorption, off-level packed garrisons, unpack/refill guards, `set_squad_community`, offline packed-garrison leader killer stub, persistence, and stale `registered_squads` pruning.

### Verified
- `luajit tests/test_gw_ai_medkits.lua gamedata/scripts`: **20/20 PASS**.
- `luajit tests/test_gw_offline_garrison.lua gamedata/scripts`: **16/16 PASS**.
- `luajit tests/test_post_combat_idle.lua gamedata/scripts`: **9/9 PASS**.
- `luajit macos-native/tests/test_reload_and_service_spawn_104.lua gamedata/scripts`: **11/11 PASS**.
- `luajit macos-native/tests/test_service_npc_behavior_104.lua`: **5/5 PASS**.
- `luajit macos-native/tests/test_doors_fallback_104.lua`: **7/7 PASS**.
- `luajit macos-native/tests/test_hegemony_104.lua gamedata/scripts`: **8/8 PASS**.
- `luajit macos-native/tests/npc_map_spawn/test_base_occupation.lua gamedata/scripts`: **33/33 PASS**.
- `luajit macos-native/tests/npc_map_spawn/test_service_respawn.lua gamedata/scripts`: **24/24 PASS**.
- `luajit macos-native/tests/npc_map_spawn/test_r17_pripyat_fixes.lua gamedata/scripts`: **7/7 PASS**.
- `luajit macos-native/tests/offline_combat/test_offline_combat.lua gamedata/scripts`: **PASS** (case 9 updated for the 1.0.4 packed-killer stub contract).
- `luajit -bl` bytecode check passes across all scripts; `audit_delta.py --verify --strict` OK.

## [1.0.3] - 2026-12-23

Pure script/config release (zero C++ engine changes; reuses verified `1.0.2` macOS ARM64 `xr_3da` binary).

### Fixed
- **Clear Sky regular squads reverted to config-driven `3,3` (`sim_squad_scripted.script`):** removed hardcoded `csky_regular_sections` table, `full_size()` 5-man override, `create_npc()` forced `5,5` override, and `[map_spawn] csky section` debug prints. (`gm_armament.script` remains clean with zero Clear Sky overrides; local Mac Clear Sky configs `csky_default_squads.ltx`, `armament/csky.ltx`, and `character_desc_general_csky.xml` `<supplies>` restored to vanilla GW `0.5.5` — excluded from the addon archive as usual.)
- **`meta_combat_tick` garrison-destroyed purge (`sim_offline_control.script`):** immediately re-checks `first_hostile_entry_index` on the final combat roll (`wiped`), purges defeated packed non-leader service NPCs (preserving `_leader`), resets empty bases to owner `none` via `check_smart_owner(smart)` even when no service entries existed, logs `over (garrison destroyed)`, and avoids accessing released `squad` userdata after `remove_npc()`. `estimate_npc_count()` now respects `misc\squad_descr\custom\<faction>.ltx` overrides (cache cleared in `load_state`), and `estimate_squad_power()` scales power by `npc_count_override`.
- **Named 1-man officer/unique squads exempt from regular combat garrison slots (`sim_garrison_pack.script`, `sim_smart.script`, `gw_garrison_balance.script`):** exported `is_named_single_section()` (covers 27 sections in `default.ltx` including `jup_factory` Alfa officers and `jup_south_bunker` Dead officers; 66 named singles matched across all vanilla `squad_descr/*.ltx` with zero false matches), exempting them from regular `5/5` combat slots, `native_used`, `squads_on_the_way`, and `gw_garrison_balance` / `check_owner` trim/dismissal while keeping them counted as defenders for ownership and `squad_people`.
- **PDA `squad_people` overcount (`sim_smart.script`, `sim_garrison_pack.script`):** switched `squad_people` to `get_combat_meta_npc_count()` (with fallback) so packed service NPCs are no longer counted as combat fighters.
- **Service-squad wounded claims (`gw_squad_combat.script`):** `wounded_taken()` and `wounded_movement_allowed()` now block service squads (`trader`/`barmen`/`medik`/`medic`/`doctor`/`mechanic`/`explorer`) from claiming or stealing wounded enemies from combat squads while preserving self-defense against active threats.

### Added
- **Campfire chatter & jokes frequency (`sr_camp.script`):** increased `idle` state duration from `12–20 s` to `25–40 s`, removed `story -> story` self-transition (`{"idle", "idle", "harmonica", "guitar"}`), removed doubled `story` selection weight in `set_next_state()`, and added a camp-wide `12–22 s` cooldown (`next_idle_talk_tg`, `4–10 s` on entering idle) between `"state"` idle remarks (also preventing retry spam when per-NPC cooldown rejects a remark). Preserves all existing campfire anti-freeze and non-`stalker` faction joke fixes.
- **Calm offline garrison replenishment (`sim_garrison_pack.refill_packed_smart`, hooked in `sim_smart.smart_terrain_on_update`):** replenishes damaged packed regular combat entries by +1 fighter per 60 s calm interval with zero server objects, zero IDs allocated, and zero save-format changes. Starts a fresh 60 s calm grace on first sight / after `load_state` (no instant heal on reload), and is hardened with `IsSquad(sq)` guards for recycled IDs, `is_squad_monster[faction]` rejection, backwards `time_global()` guards, and timer/cache resets in `load_state`.

### Verified
- `luajit tests/test_gw_ai_medkits.lua gamedata/scripts`: **19/19 PASS**.
- `luajit tests/test_gw_offline_garrison.lua gamedata/scripts`: **16/16 PASS**.
- `luajit -bl` bytecode check passes across all scripts; `audit_delta.py --verify --strict` OK.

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
  - `src/xrCore/Threading/TaskManager.cpp`: cleared `shouldPause` before `shouldStop` in `TaskManager::~TaskManager()` (backing off `Sleep(0)` to `Sleep(1)`), checked `shouldStop` before sleeping and in the `shouldPause` loop condition of `TaskWorkerStart()`, and relayed `newWorkArrived.Set()` on worker exit — fixes the unfocused-quit livelock when `TaskScheduler->Pause(true)` was active.
  - `src/xrCore/Threading/Event.cpp` (POSIX / macOS): removed spurious `pthread_cond_signal` from `Event::Reset()`, set `m_id.signaled = true` before `pthread_cond_signal` in `Event::Set()`, and fixed `timespec` nanosecond overflow/off-by-one in `Event::Wait(u32)`.
  - `src/xrEngine/device.cpp`: guarded `TaskScheduler->Pause(true)` in `CRenderDevice::OnWindowActivate()` with `if (!b_is_Active)` so `rs_always_active on` does not park all worker threads on focus loss.
  - `src/xrEngine/x_ray.cpp`: added clean `g_pGameLevel` and `CPHWorld` physics worker teardown in `CApplication::Run()` after `while (!SDL_QuitRequested())` before `Device.Shutdown()` — fixes direct `SDL_QUIT` (`Cmd+Q` / Dock Quit / OS shutdown) hangs where the physics worker stayed registered in `TaskManager`.

### Verified
- Live all-mutants simulation in macOS ARM64 `xr_3da` on `k00_marsh`: **152/152** concrete spawnable `SM_*` mutant sections across all 17 `m_*.ltx` files spawned, updated, fought, and died cleanly with **0** `FATAL ERROR`, **0** `EXCEPTION_`, **0** `Error! No animation:`, **0** `SCRIPT RUNTIME ERROR`, **0** `CScriptActionWrapper`, **0** `CharacterCommunity available only for InventoryOwner`, and **0** `cannot access class member` errors.
- Live hang/shutdown verification in macOS ARM64 `xr_3da`: **6/6 PASS** — ALife ID stress across `32768` (`22244..33817`, 30/30 online/combat/kill/release + mid-sim focus loss at 25.0–25.9 FPS), **3/3** consecutive `quit` cycles (focused & unfocused), and **2/2** direct `SDL_QUIT` (`NSRunningApplication.terminate()`) cycles under `rs_always_active off` + unfocused (`shouldPause == true`), all exiting cleanly (`rc=0`, 0 errors).
- Automated checks: `luajit -bl` **122/122** scripts OK, `tests/test_gw_ai_medkits.lua` **18/18** PASS (including strict `crouch+free` ordering and mutant-object safety tests), `audit_delta.py --verify --strict` OK.

## [1.0.1] - 2026-12-23

### Fixed
- **Crash on missing mutant animations (`shared_motions::motion_def()` access violation on `CAI_Boar` / `CPseudoGigant`):**
  - Added defensive runtime guards in C++ monster controls (`control_run_attack.cpp`, `control_rotation_jump.cpp`, `control_melee_jump.cpp`, `control_threaten.cpp`, `control_critical_wound.cpp`, `control_manager_custom.cpp`, `control_animation.cpp`): abilities check that required motions exist on the visual before activating, `add_rotation_jump_data` skips entries with invalid motions, `check_rotation_jump` guards empty `m_rot_jump_data`, jump/rotation controls guard zero `motion_time`, and `play_part` / `restart` / `motion_time` guard invalid `MotionID` / null `CMotionDef` instead of crashing in ReleaseMasterGold builds.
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
- Separate debug CLI launcher (`addons/zonetactics/Start-ZT-Debug-Mac.command`) launching with `-dbg` (spawner on key `S` in the main menu). Logs (`appdata/logs/openxray_*.log`, `squad_debug.log`) are always written automatically.
- macOS-only GL shader, font (`Arial` + `[hud_font_menu]`), and texture case fixes under `macos-overlays/gamedata/`.
- Detailed documentation included in the release archive: `PATCH-NOTES.md` and `DEVELOPER-GUIDE.md`.

### Fixed
- Added `[hud_font_menu]:hud_font_di` to `gamedata/configs/fonts.ltx` and `macos-overlays/gamedata/configs/fonts.ltx` for compatibility with clean `0.5.5-patch5`.
- Removed unregistered `clsid.wpn_auto_shotgun` and `clsid.wpn_fort_s` references (`gw_squad_tactics.script`, `gw_squad_combat.script`, `post_combat_idle.script`, `state_mgr_weapon.script`, `xr_reach_task.script`).
- Fixed `CALifeOnlineOfflineGroupBrain returned nil task` during `new_game()` startup (`sim_squad.script`, `smart_terrain.script`).
- Cleaned `gm_armament.script` by removing Clear Sky `check_csky_primary` / `csky_pending` loadout upgrades while preserving `config_file_exists` and `ini:section_exist` crash-safety fixes.

### Excluded (preserved from vanilla / player customization)
- `configs/misc/armament/*.ltx` and `configs/misc/squad_descr/csky_default_squads.ltx`
- `configs/gameplay/character_desc_*.xml`
- `spawns/all.spawn` (keeps saves compatible and archive compact)
- Local user configs (`alife.ltx`, `axr_options.ltx`, `faction_editor_config*.ltx`)
