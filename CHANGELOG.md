# Changelog

All notable changes to **Global War — Тактика Зоны (Zone Tactics)** are documented in this file.

The format follows [Semantic Versioning](https://semver.org/).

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
