# Handoff Report — Full Battle, PDA & A-Life QA Acceptance (Stage 1–4)

Date: 2026-11-27  
Program Spec: `/Users/dmytro.andrianov/Documents/FULL-BATTLE-QA.md`  
Previous Handoff: `HANDOFF-PHASE-B-20261126.md`  
Workspace Source: `/Volumes/WD 512GB/Global-War-Mac`  
Installed Runtime: `/Users/Shared/GlobalWarNative-502/3490178010`  

---

## 1. Executive Summary

- **Candidate Native QA Acceptance**: **28 / 28 scenarios across all 9 maps** achieved `EXERCISED / PASS` on real `xr_3da` (`WARN=0, FAIL=0, INCONCLUSIVE=0, FF=0, Ext=0, BlindPacing=0, Stalls8s=0, LuaErr=0`), all verified on identical candidate `gamedata` hashes:
  - **`all` suite (16 scenarios)**: 15/16 passed in `20261127T204746Z-stage4-candidate-all`; `[12/16] pole-pda-capture-neutral` hit a frame-1 C++ cold-load `SIGSEGV` race (`exit_code=-11`, `lua_errors=0`, before `run_start` in preserved run `20261127T212010.565763Z-01-a746b687`) and passed cleanly on its single replacement run `20261127T213438.855899Z-01-c0719a84` (`20261127T213438Z-stage4-candidate-pole-capture-retry`).
  - **`stage2` suite (7 scenarios)**: **7 / 7 `EXERCISED / PASS`** (`20261127T182052Z-stage2-final-green-v3`).
  - **`stage3` suite (5 scenarios)**: **5 / 5 `EXERCISED / PASS`** (`20261127T203630Z-stage3-final-green-v2`).
- **Installed Runtime Verification (`--source-gamedata /Users/Shared/GlobalWarNative-502/3490178010/gamedata`)**: **5 / 5 `EXERCISED / PASS`** (`20261127T222618Z-stage4-installed-verify`) across 3 maps covering combat AI, doorway breach, stairs, PDA order lifecycle, and mid-combat PDA redirect/retreat.
- **Offline Regression & Self-Tests**:
  - `test_ai_fixes_20261122.lua`: **41 / 41 PASS** (`SIM_SMART_COVER=1 luajit`)
  - `gw_squad_combat/sim_dynamics.lua`: **218 / 218 PASS**
  - `native-qa/analyze.py --self-test`: **PASS**
  - `python3 -m unittest discover -s native-qa -p "test_*.py"`: **9 / 9 OK**
- **Production Sync & Hygiene**:
  - Synced all **9 updated AI/PDA/combat scripts** to `/Users/Shared/GlobalWarNative-502/3490178010/gamedata/scripts/` with 100% SHA256 parity across `scripts/`, `shaders/`, `fonts/`, and non-player `configs/`.
  - Intentionally preserved player runtime configs `configs/axr_options.ltx` and `configs/alife.ltx`.
  - Verified `debug = false` in `gw_squad_combat.ltx`, `bare_lf == 0` across all modified scripts, zero `zz_native_battle_qa*` files in `/Users/Shared/GlobalWarNative-502/3490178010`, and clean `appdata/user.ltx`.
- **Disk Hygiene & Self-Contained Checkpoints**:
  - Cleaned `/Users/Shared/GlobalWarNative-502/qa-runs` from **78 GB** down to **2.0 GB** (free space on `/` recovered to **163 GiB**), removed all dependencies on legacy `Documents/ChatGPT/Games`, and added automatic post-run cleanup (`cleanup_ephemeral_run_data` in `macos-native/native-qa/run.py`) so future runs automatically delete `gamedata` copies, symlinks, `cdb_cache`, and temp input saves.

---

## 2. Suite Reports & Verified Run IDs

### 2.1 Candidate `all` Suite (16 Scenes + 1 Frame-1 Replacement)
Suite Report: `/Users/Shared/GlobalWarNative-502/qa-runs/suites/20261127T204746Z-stage4-candidate-all/suite-report.md`  
Replacement Suite Report: `/Users/Shared/GlobalWarNative-502/qa-runs/suites/20261127T213438Z-stage4-candidate-pole-capture-retry/suite-report.md`

| # | Scene | Verdict | Behavior | Rounds | Opp Hits | FF | Ext | Stalls8s | LuaErr | Run ID |
| ---: | --- | --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | --- |
| 1 | `forest-1v1-skirmish` | EXERCISED | PASS | 101 | 40 | 0 | 0 | 0 | 0 | `20261127T204746.100305Z-01-137b6c92` |
| 2 | `forest-2v1-reinforce` | EXERCISED | PASS | 88 | 44 | 0 | 0 | 0 | 0 | `20261127T205011.065694Z-01-5cd39557` |
| 3 | `lugashi-defense` | EXERCISED | PASS | 86 | 60 | 0 | 0 | 0 | 0 | `20261127T205245.452745Z-01-7bdfe57c` |
| 4 | `workshop-doorway-breach` | EXERCISED | PASS | 20 | 14 | 0 | 0 | 0 | 0 | `20261127T205558.732765Z-01-6d9b4257` |
| 5 | `warehouse-multi-entrance` | EXERCISED | PASS | 346 | 68 | 0 | 0 | 0 | 0 | `20261127T205856.480784Z-01-0914939e` |
| 6 | `darkvalley-stairs-up` | EXERCISED | PASS | 63 | 15 | 0 | 0 | 0 | 0 | `20261127T210208.692153Z-01-c6ac3a73` |
| 7 | `darkvalley-stairs-down` | EXERCISED | PASS | 194 | 32 | 0 | 0 | 0 | 0 | `20261127T210512.368794Z-01-45fc0c17` |
| 8 | `predban-multifloor-2v2` | EXERCISED | PASS | 175 | 44 | 0 | 0 | 0 | 0 | `20261127T210802.545731Z-01-aaac6e4f` |
| 9 | `predban-multifloor-3v2-reinforce` | EXERCISED | PASS | 124 | 30 | 0 | 0 | 0 | 0 | `20261127T211126.567678Z-01-b20b6135` |
| 10 | `pole-orders-lifecycle` | EXERCISED | PASS | 0 | 0 | 0 | 0 | 0 | 0 | `20261127T211457.334033Z-01-0370d392` |
| 11 | `pole-pda-commands-matrix` | EXERCISED | PASS | 0 | 0 | 0 | 0 | 0 | 0 | `20261127T211739.125497Z-01-1f8cf142` |
| 12a | `pole-pda-capture-neutral` *(aborted frame-1 cold load)* | ERROR | ERROR | — | — | 0 | 0 | 0 | 0 | `20261127T212010.565763Z-01-a746b687` |
| 12b | `pole-pda-capture-neutral` *(replacement)* | EXERCISED | PASS | 0 | 0 | 0 | 0 | 0 | 0 | `20261127T213438.855899Z-01-c0719a84` |
| 13 | `pole-midcombat-redirect-retreat` | EXERCISED | PASS | 64 | 27 | 0 | 0 | 0 | 0 | `20261127T212123.071471Z-01-d958f6ab` |
| 14 | `pole-pda-reinforce-under-fire` | EXERCISED | PASS | 139 | 79 | 0 | 0 | 0 | 0 | `20261127T212445.460462Z-01-10073911` |
| 15 | `pole-multiwave-garrison-defense` | EXERCISED | PASS | 179 | 51 | 0 | 0 | 0 | 0 | `20261127T212740.407993Z-01-a413ac69` |
| 16 | `warehouse-pda-2squad-regroup-assault` | EXERCISED | PASS | 213 | 100 | 0 | 0 | 0 | 0 | `20261127T213050.069361Z-01-ba04c31d` |

### 2.2 Candidate `stage2` Suite (7 / 7 PASS)
Suite Report: `/Users/Shared/GlobalWarNative-502/qa-runs/suites/20261127T182052Z-stage2-final-green-v3/suite-report.md`

| # | Scene | Verdict | Behavior | Rounds | Opp Hits | FF | Ext | Stalls8s | LuaErr | Run ID |
| ---: | --- | --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | --- |
| 17 | `pole-pda-4v2-redirect-operation` | EXERCISED | PASS | 291 | 116 | 0 | 0 | 0 | 0 | `20261127T182052.441320Z-01-99f98bd3` |
| 18 | `pole-pda-5v2-mass-operation` | EXERCISED | PASS | 367 | 122 | 0 | 0 | 0 | 0 | `20261127T182357.431975Z-01-b550d95b` |
| 19 | `warehouse-pda-single-gate-queue` | EXERCISED | PASS | 181 | 113 | 0 | 0 | 0 | 0 | `20261127T182705.358550Z-01-b2a56391` |
| 20 | `pole-pda-saveload-midbattle` | EXERCISED | PASS | 48 | 24 | 0 | 0 | 0 | 0 | `20261127T183010.043226Z-01-013303ce` |
| 21 | `pole-alife-online-offline-transition` | EXERCISED | PASS | 36 | 14 | 0 | 0 | 0 | 0 | `20261127T183313.250369Z-01-7a2c2c36` |
| 22 | `pole-micro-perception-lane-ammo` | EXERCISED | PASS | 34 | 3 | 0 | 0 | 0 | 0 | `20261127T183502.274782Z-01-f04edb76` |
| 23 | `pole-micro-wounded-medic-hostage` | EXERCISED | PASS | 14 | 8 | 0 | 0 | 0 | 0 | `20261127T183633.199445Z-01-198c93a7` |

### 2.3 Candidate `stage3` Suite (5 / 5 PASS Across 5 Additional Maps)
Suite Report: `/Users/Shared/GlobalWarNative-502/qa-runs/suites/20261127T203630Z-stage3-final-green-v2/suite-report.md`

| # | Scene | Map | Verdict | Behavior | Rounds | Opp Hits | FF | Ext | Stalls8s | LuaErr | Run ID |
| ---: | --- | --- | --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | --- |
| 24 | `marsh-detour-rally-skirmish` | `k00_marsh` | EXERCISED | PASS | 3 | 2 | 0 | 0 | 0 | 0 | `20261127T203630.454833Z-01-81b14c04` |
| 25 | `underpass-tunnel-gate-breach` | `jupiter_underground` | EXERCISED | PASS | 5 | 2 | 0 | 0 | 0 | 0 | `20261127T203928.484118Z-01-cae03e19` |
| 26 | `bar-alert-barman-continuity` | `l05_bar` | EXERCISED | PASS | 15 | 1 | 0 | 0 | 0 | 0 | `20261127T204049.361878Z-01-d7229008` |
| 27 | `trucks-containers-peek-lane` | `k02_trucks_cemetery` | EXERCISED | PASS | 5 | 3 | 0 | 0 | 0 | 0 | `20261127T204310.348699Z-01-d12adc49` |
| 28 | `limansk-twofloor-courtyard-assault` | `l10_limansk` | EXERCISED | PASS | 50 | 49 | 0 | 0 | 0 | 0 | `20261127T204458.283530Z-01-a678d6d5` |

### 2.4 Installed Runtime Verification (`--source-gamedata /Users/Shared/GlobalWarNative-502/3490178010/gamedata`)
Suite Report: `/Users/Shared/GlobalWarNative-502/qa-runs/suites/20261127T222618Z-stage4-installed-verify/suite-report.md`

| # | Scene | Verdict | Behavior | Rounds | Opp Hits | FF | Ext | Stalls8s | LuaErr | Run ID |
| ---: | --- | --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | --- |
| 1 | `forest-1v1-skirmish` | EXERCISED | PASS | 141 | 53 | 0 | 0 | 0 | 0 | `20261127T222619.042502Z-01-bd5469a4` |
| 2 | `workshop-doorway-breach` | EXERCISED | PASS | 78 | 38 | 0 | 0 | 0 | 0 | `20261127T222850.852077Z-01-d73a9f44` |
| 3 | `darkvalley-stairs-up` | EXERCISED | PASS | 98 | 22 | 0 | 0 | 0 | 0 | `20261127T223202.103134Z-01-6fd8876d` |
| 4 | `pole-orders-lifecycle` | EXERCISED | PASS | 0 | 0 | 0 | 0 | 0 | 0 | `20261127T223520.320956Z-01-8ea56116` |
| 5 | `pole-midcombat-redirect-retreat` | EXERCISED | PASS | 40 | 37 | 0 | 0 | 0 | 0 | `20261127T223816.207976Z-01-8aa4de2c` |

---

## 3. Production Scripts Synced to `/Users/Shared/GlobalWarNative-502/3490178010`

All 9 updated scripts were promoted into `/Users/Shared/GlobalWarNative-502/3490178010/gamedata/scripts/` and verified via SHA256 parity audit against `/Volumes/WD 512GB/Global-War-Mac/gamedata`:

| Script (`gamedata/scripts/...`) | Pre-Sync SHA256 (`3490178010`) | Synced SHA256 (Candidate = Installed) | Summary of Changes |
| --- | --- | --- | --- |
| `gw_squad_combat.script` | `bee22a0b3a3b6dd4a97643b50d97e8d664a27e2ba80731a193ca8fe237a50f65` | `6f2af3dc4ffd0a617662c5ea98190f0e17303b94d59d70cc40b9bd643357d485` | `pair_wait_ms`, defense leash per base/point, `set_debug` hook, multi-squad/entry/assault fixes |
| `gw_squad_tactics.script` | `bc075edd7bfa9d79759a6429c7a4f7734e4597bcfa3ee5991d278cc58feca432` | `1ecaeb4061489cfb73bb42cb695d443823390202c6e224cda0fe037f0fc6e35f` | `safe_lane` backstop extension up to ~77–110 m cross-yard pincer safety; confirmed hit vs shooter alert; hostage/captive protection |
| `rx_ff.script` | `9651e8f6ec572a824c4370c535806545c175a4d6546baa488d395b8e1ce9de5e` | `95b62f5c51ff75a26c6012c8bb865ef52c07196efe8c621ac513097282b8d4f9` | `DONT_SHOOT_MAX_CHECK_DIST_SQR = 9025` (95 m) backstop check & unseen `eFire` gating |
| `sim_squad.script` | `577d77fd77668130eea1ed844c8cd87474ab92c101bcf4242e2783c0296e0db6` | `44ef33ede17386fa464bf8270951741d6acc72528190d0bb801e7b9d033f7b13` | Immediate `assigned_target_id` restore in `restore_player_order` & unregister stale `sim_combat_manager` on `set_target` |
| `sim_squad_scripted.script` | `2dc76e7eeff3eb26fc91dc8c44788e47a15c573bc817e75d925351252628e16d` | `9fa177b38c7fd903c58142ebde8b37020be817061fc4eaccaffb4c82645001e9` | Disband active `sim_combat_manager` cleanly in `switch_online()` + follower hijacking guard |
| `state_mgr.script` | `cc600abcca7c9ccca5306d955fb8a3de5e2861b009bc29fea9031e3c423c5cc1` | `baa1a15a4bab72def11d943e5e752e7510b18cf13e868e72c0a52da8ddb2e964` | Stop `eFire` burst on retarget & enforce `head_orientation` alignment (`dot >= 0.992`) in `_retarget_until` |
| `xr_danger.script` | `dc42bee8c414cfcb5dbf1dbb79a4c431e7894fc556fe5f346c7ab3d907beb548` | `bc2b82111882223b64cabeaa0b3cdd4ceed0b82ce5f4b589101d2578934a0950` | `clear_for_order` cleanup & `get_cached_is_enemy` check |
| `xr_reach_task.script` | `7f33cc5eece93e83c42ed5217a715daa68204afd4ee16508c5048f443f50b6a6` | `c144b9b00aea6bbcca506f2d675c6505efb5923b12011a8925ccc51155e4a23d` | Same-level `level_path` vs cross-level `game_path`, sentinel vertex guards |
| `xrs_kill_wounded.script` | `cd9353cf5ae96c86d82ecc14ac33a819c66be8c2b18fafcf1ec6657f95d54b92` | `39f0a6e8cf5bab5dc3e9657797aedec9322176501399838c2c1b829e615ca2e7` | `help_wounded` yield & surrogate/hostage protection (`victim_surrender`) |

Preserved player runtime configs in `/Users/Shared/GlobalWarNative-502/3490178010/gamedata/configs/`:
- `configs/axr_options.ltx` (New Game & player menu options)
- `configs/alife.ltx` (player's `bound_spawn_squads_value = 100`, `time_factor = 20`)

---

## 4. QA Harness, Checkpoints & Disk Hygiene Upgrades

- **`macos-native/native-qa/run.py`**:
  - Expanded `DESTINATION_LEVELS` across all 9 maps.
  - Cleared `LEGACY_RUNS_DIRS` so QA has zero dependencies on legacy `/Users/dmytro.andrianov/Documents/ChatGPT/Games`.
  - Added `cleanup_ephemeral_run_data` (with `--keep-ephemeral` opt-out) in `run_attempt`: automatically removes per-run `gamedata`, symlinks (`database`, asset dirs), `appdata/cdb_cache`, `appdata/cache`, `appdata/tmp`, `shaders_cache*`, and temporary saves `qa_input.*`/`qa_midbattle.*` after run completion while keeping checkpoints (`qa_scene.*`), `*.xrdemo`, logs, and reports.
- **`macos-native/native-qa/analyze.py`**:
  - Disqualified `critically_wounded is True` (standing hit-stagger after melee/heavy impact) in `path_condition` and `idle_condition`, preventing false `5s` fire-stall `WARN`s in close combat (`test --self-test` positive & negative controls added).
- **`macos-native/native-qa/scenarios.json` & `zz_native_battle_qa*.script`**:
  - Added `stage2` (7 scenes), `stage3` (5 scenes), self-contained `"latest:<level>"` checkpoints across all 8 non-`predban`/9 total maps, `preserve_story_ids` support (`l05_bar`), `add_restrictions(out, in)` gate lock/breach handling (`jupiter_underground`), C++ `squad_members()` safe kill-id collection, and two-step settle in `k02_trucks_cemetery`.
- **Self-Contained Checkpoints Verified in `/Users/Shared/GlobalWarNative-502/qa-runs/`**:
  - `darkscape_base` (`k01_darkscape`): `20261127T222047.953882Z-01-8a61e4b5`
  - `darkvalley_early` (`l04_darkvalley`): `20261127T222322.320641Z-01-3af9797f`
  - `predban_base` (`predban`): `20261124T141040.091964Z-01-1a0c7061`
  - `marsh_base` (`k00_marsh`): `20261127T185421.623313Z-01-185f3928`
  - `underpass_base` (`jupiter_underground`): `20261127T185609.546982Z-01-2dff6d93`
  - `bar_base` (`l05_bar`): `20261127T185747.831399Z-01-04b480e1`
  - `trucks_base` (`k02_trucks_cemetery`): `20261127T195150.288454Z-01-1e965d38`
  - `limansk_base` (`l10_limansk`): `20261127T195401.003888Z-01-df1ee9af`

---

## 5. Remaining Owner / Manual Acceptance Steps (`FULL-BATTLE-QA.md`)

Automated engineering QA (Stages 1–4) is **100% complete**. The remaining items from `/Users/dmytro.andrianov/Documents/FULL-BATTLE-QA.md` (lines 192, 207–234) require direct human gameplay evaluation:
1. **Long organic campaign soak test (2 × ~2h)** with save/load, level transitions, skirmishes, and garrison rotations.
2. **Owner blind quality & pacing evaluation** (5-point rubric across intent legibility, squad cooperation, natural pacing, perception fairness, and tactical variety) + manual 3–5 squad PDA battle playtest.
