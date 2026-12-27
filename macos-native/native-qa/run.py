#!/usr/bin/env python3
"""Prepare and optionally run isolated native battle QA probes on macOS."""
from __future__ import annotations

import argparse
from dataclasses import dataclass
from datetime import datetime, timezone
import hashlib
import importlib.util
import json
import math
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import time
import uuid

HERE = Path(__file__).resolve().parent
LUA_DIR = HERE / 'lua'
PROBE = LUA_DIR / 'zz_native_battle_qa.script'
SETUP = LUA_DIR / 'zz_native_battle_qa_setup.script'
OBSERVER = LUA_DIR / 'zz_native_battle_qa_observer.script'
TRANSFER = LUA_DIR / 'zz_native_battle_qa_transfer.script'
DOOR_PROBE = LUA_DIR / 'zz_native_door_qa.script'
SCENARIOS_FILE = HERE / 'scenarios.json'
PREPARE_RESOURCES_PATH = HERE.parent / 'prepare-resources.py'

DEFAULT_RUNTIME = Path('/Users/Shared/GlobalWarNative-502/3490178010')
DEFAULT_SOURCE_GAMEDATA = HERE.parent.parent / 'gamedata'
DEFAULT_RUNS_DIR = Path('/Users/Shared/GlobalWarNative-502/qa-runs')
LEGACY_RUNS_DIRS: tuple[Path, ...] = ()

MANAGED = ('configs', 'scripts', 'shaders', 'fonts')
QA_SAVE = 'qa_input'
SCENE_SAVE = 'qa_scene'
SAVE_EXTENSIONS = ('.scop', '.scoc')
TRANSFER_SCENARIO = 'prepare-scene-save'
DOOR_SCENARIO = 'door-qa'
DESTINATION_LEVELS = (
    'l02_garbage', 'l04_darkvalley', 'k01_darkscape', 'predban',
    'k00_marsh', 'jupiter_underground', 'l05_bar',
    'k02_trucks_cemetery', 'l10_limansk', 'l03u_agr_underground',
    'pripyat', 'jupiter', 'zaton', 'l08_yantar',
)
PREPARED_SCENARIOS = ('prepared-group-assault', 'prepared-defense')
SCENARIOS = (
    'preflight', 'invisible-preflight', 'existing-skirmish', 'new-order-skirmish',
    'group-assault', *PREPARED_SCENARIOS, 'staged-skirmish', 'orders-lifecycle',
    'pda-ops', 'pda-combat-ops', 'pda-saveload-ops', 'alife-transition-ops', 'micro-episodes',
    DOOR_SCENARIO, TRANSFER_SCENARIO,
)
_LUA_IDENT_RE = re.compile(r'^[A-Za-z_][A-Za-z0-9_]*$')
_RUN_ID_RE = re.compile(r'^[0-9]{8}T[0-9]{6}\.[0-9]{6}Z-[0-9]{2}-[0-9a-f]{8}$')


class QAError(Exception):
    pass


@dataclass(frozen=True)
class Checkpoint:
    root: Path
    level: str
    hashes: dict[str, str]


def _load_prepare_resources():
    if not PREPARE_RESOURCES_PATH.is_file():
        raise QAError(f'Missing prepare-resources.py at {PREPARE_RESOURCES_PATH}')
    spec = importlib.util.spec_from_file_location('gw_prepare_resources', PREPARE_RESOURCES_PATH)
    if spec is None or spec.loader is None:
        raise QAError(f'Cannot load {PREPARE_RESOURCES_PATH}')
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    if not hasattr(module, 'native_content'):
        raise QAError(f'{PREPARE_RESOURCES_PATH} does not define native_content')
    return module


_PREPARE_RESOURCES = _load_prepare_resources()
native_content = _PREPARE_RESOURCES.native_content


def load_scenarios_catalog() -> dict:
    if not SCENARIOS_FILE.is_file():
        raise QAError(f'Missing scenario catalog: {SCENARIOS_FILE}')
    try:
        data = json.loads(SCENARIOS_FILE.read_text(encoding='utf-8'))
    except ValueError as exc:
        raise QAError(f'Invalid JSON in {SCENARIOS_FILE}: {exc}') from exc
    if not isinstance(data, dict) or not isinstance(data.get('scenarios'), dict):
        raise QAError(f'Malformed scenario catalog: {SCENARIOS_FILE}')
    return data


def sha256_bytes(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def sha256(path: Path) -> str:
    for attempt in range(10):
        try:
            h = hashlib.sha256()
            with path.open('rb') as source:
                for chunk in iter(lambda: source.read(1024 * 1024), b''):
                    h.update(chunk)
            return h.hexdigest()
        except OSError:
            if attempt == 9:
                raise
            time.sleep(1.0)


def to_lua(value) -> str:
    if value is None:
        return 'nil'
    if isinstance(value, bool):
        return 'true' if value else 'false'
    if isinstance(value, int):
        return str(value)
    if isinstance(value, float):
        if not math.isfinite(value):
            raise QAError(f'Non-finite number cannot be serialized to Lua: {value}')
        return repr(value)
    if isinstance(value, str):
        return json.dumps(value, ensure_ascii=True)
    if isinstance(value, (list, tuple)):
        return '{' + ', '.join(to_lua(item) for item in value) + '}'
    if isinstance(value, dict):
        items = []
        for k, v in value.items():
            if not isinstance(k, str):
                raise QAError(f'Lua table key must be string, got {type(k).__name__}')
            key_repr = k if _LUA_IDENT_RE.fullmatch(k) else f'[{json.dumps(k, ensure_ascii=True)}]'
            items.append(f'{key_repr} = {to_lua(v)}')
        return '{' + ', '.join(items) + '}'
    raise QAError(f'Unsupported type for Lua serialization: {type(value).__name__}')


def probe_scripts(probe: Path, scenario: str) -> dict[str, Path]:
    if scenario == TRANSFER_SCENARIO:
        return {TRANSFER.name: TRANSFER}
    if scenario == DOOR_SCENARIO:
        return {DOOR_PROBE.name: DOOR_PROBE}
    return {probe.name: probe, SETUP.name: SETUP, OBSERVER.name: OBSERVER}


def source_manifest(runtime: Path, source_gamedata: Path, saves: list[Path], scripts: dict[str, Path]) -> dict[str, str]:
    base_paths = [
        runtime / 'fsgame.ltx',
        runtime / 'openxray_plus.ltx',
        runtime / 'bin/xr_3da',
        runtime / 'appdata/user.ltx',
        *saves,
        *scripts.values(),
    ]
    tmp = runtime / 'appdata/tmp.ltx'
    if tmp.is_file():
        base_paths.append(tmp)
    for attempt in range(10):
        try:
            if not source_gamedata.is_dir():
                raise QAError(f'Missing source gamedata directory: {source_gamedata}')
            paths = list(base_paths)
            for folder in MANAGED:
                root = source_gamedata / folder
                if not root.is_dir():
                    raise QAError(f'Missing source gamedata directory: {root}')
                paths.extend(p for p in sorted(root.rglob('*')) if p.is_file() and p.name != '.DS_Store')
            result = {}
            for path in paths:
                if not path.is_file():
                    raise QAError(f'Missing required source file: {path}')
                result[str(path)] = sha256(path)
            return result
        except (OSError, QAError):
            if attempt == 9:
                raise
            time.sleep(1.0)


def write_json(path: Path, value: object) -> None:
    temp = path.with_name(path.name + '.tmp')
    temp.write_text(json.dumps(value, ensure_ascii=False, indent=2) + '\n', encoding='utf-8')
    os.replace(temp, path)


def read_local_json(path: Path) -> dict:
    if path.is_symlink() or not path.is_file():
        raise QAError(f'Expected a local JSON file: {path}')
    try:
        data = json.loads(path.read_text(encoding='utf-8'))
    except ValueError as exc:
        raise QAError(f'Invalid JSON in {path}: {exc}') from exc
    if not isinstance(data, dict):
        raise QAError(f'Expected a JSON object in {path}')
    return data


def require_local_directories(*directories: Path) -> None:
    for directory in directories:
        if directory.is_symlink() or not directory.is_dir():
            raise QAError(f'Expected a local directory: {directory}')


def scene_save_files(root: Path) -> list[Path]:
    appdata = root / 'appdata'
    saves = appdata / 'savedgames'
    require_local_directories(root.parent, root, appdata, saves)
    files = [saves / (SCENE_SAVE + extension) for extension in SAVE_EXTENSIONS]
    for path in files:
        if path.is_symlink() or not path.is_file() or path.stat().st_size == 0:
            raise QAError(f'Expected a nonempty local save: {path}')
    return files


def transfer_evidence(root: Path, destination_level: str) -> dict:
    evidence = read_local_json(root / 'native-scene-transfer.json')
    if (evidence.get('run_id') != root.name or evidence.get('destination_level') != destination_level or
            evidence.get('level_name') != destination_level or evidence.get('status') != 'saved_requested'):
        raise QAError(f'Native transfer evidence did not confirm a save on {destination_level}.')
    saves = evidence.get('game_saves')
    if not isinstance(saves, str) or Path(saves.replace('\\', '/')) != root.resolve() / 'appdata/savedgames':
        raise QAError('Native transfer reported a game_saves path outside the isolated run.')
    return evidence


def _verify_checkpoint_dir(root: Path) -> Checkpoint:
    run_id = root.name
    files = scene_save_files(root)
    prepared = read_local_json(root / 'prepared.json')
    result = read_local_json(root / 'launcher-result.json')
    level = prepared.get('destination_level')
    if (prepared.get('run_id') != run_id or prepared.get('mode') != TRANSFER_SCENARIO or
            Path(str(prepared.get('root', ''))).name != run_id or level not in DESTINATION_LEVELS or
            result.get('run_id') != run_id or result.get('mode') != TRANSFER_SCENARIO or
            result.get('destination_level') != level or result.get('result') != 'completed' or
            type(result.get('exit_code')) is not int or result['exit_code'] != 0 or
            result.get('timed_out') is not False or result.get('source_unchanged') is not True):
        raise QAError(f'Checkpoint has no successful verified transfer: {run_id}')
    if transfer_evidence(root, level) != result.get('transfer'):
        raise QAError(f'Checkpoint transfer evidence differs from the launcher result: {run_id}')
    before = read_local_json(root / 'source-before.json')
    if not before or before != read_local_json(root / 'source-after.json'):
        raise QAError(f'Checkpoint source manifests differ: {run_id}')
    hashes = {path.name: sha256(path) for path in files}
    if result.get('checkpoint_sha256') != hashes:
        raise QAError(f'Checkpoint save hashes differ from the launcher result: {run_id}')
    return Checkpoint(root, level, hashes)


def resolve_checkpoint(spec: str, runs_dir: Path, catalog: dict | None = None) -> Checkpoint:
    aliases = (catalog or {}).get('checkpoints', {})
    token = aliases.get(spec, spec)
    search_roots = [runs_dir, *LEGACY_RUNS_DIRS]
    if token.startswith('latest:'):
        wanted_level = token.split(':', 1)[1]
        if wanted_level not in DESTINATION_LEVELS:
            raise QAError(f'Unsupported checkpoint level in {token!r}')
        candidates: list[Path] = []
        for parent in search_roots:
            if parent.is_dir():
                for child in parent.iterdir():
                    if child.is_dir() and _RUN_ID_RE.fullmatch(child.name):
                        candidates.append(child)
        candidates.sort(key=lambda p: p.name, reverse=True)
        for cand in candidates:
            prep_file = cand / 'prepared.json'
            if not prep_file.is_file():
                continue
            try:
                prep = read_local_json(prep_file)
                if prep.get('mode') == TRANSFER_SCENARIO and prep.get('destination_level') == wanted_level:
                    return _verify_checkpoint_dir(cand)
            except QAError:
                continue
        raise QAError(f'No verified checkpoint found for level {wanted_level} in {[str(p) for p in search_roots]}')
    if not _RUN_ID_RE.fullmatch(token):
        raise QAError(f'Checkpoint must be a run ID, alias, or latest:<level>, got: {spec}')
    for parent in search_roots:
        candidate = parent / token
        if candidate.is_dir():
            return _verify_checkpoint_dir(candidate)
    raise QAError(f'Checkpoint run directory {token} not found in {[str(p) for p in search_roots]}')


def input_saves(runtime: Path, save: str, checkpoint: Checkpoint | None) -> list[Path]:
    if checkpoint is not None:
        return scene_save_files(checkpoint.root)
    return [runtime / 'appdata/savedgames' / (save + extension) for extension in SAVE_EXTENSIONS]


def validate_save_name(name: str) -> str:
    if name in ('.', '..') or not name.strip() or not re.fullmatch(r'[\w .-]{1,64}', name):
        raise QAError('Save name must be a simple filename (letters, digits, spaces, _, - or .; no paths).')
    return name


def require_no_running_game() -> None:
    try:
        result = subprocess.run(['/usr/bin/pgrep', '-x', 'xr_3da'], capture_output=True, text=True, check=False)
    except OSError as exc:
        raise QAError(f'Cannot check running game processes: {exc}') from exc
    if result.returncode == 0:
        raise QAError('An xr_3da process is already running; close the game before starting QA.')
    if result.returncode != 1:
        raise QAError(f'Process check failed ({result.returncode}): {result.stderr.strip()}')


def assert_fsgame_is_local(path: Path) -> None:
    aliases = {}
    for line in path.read_text(encoding='utf-8-sig').splitlines():
        text = line.strip()
        if not text or text.startswith(';') or '=' not in text:
            continue
        name, value = text.split('=', 1)
        aliases[name.strip()] = [part.strip() for part in value.split('|')]
    expected = {
        '$app_data_root$': ('$fs_root$', 'appdata/'),
        '$game_data$': ('$fs_root$', 'gamedata/'),
        '$game_saves$': ('$app_data_root$', 'savedgames/'),
    }
    for name, (parent, relative) in expected.items():
        fields = aliases.get(name, [])
        if len(fields) < 4 or fields[2] != parent or fields[3].replace('\\', '/') != relative:
            raise QAError(f'Unsafe or unexpected {name} in copied fsgame.ltx')


def lua_string(value: str) -> str:
    return json.dumps(value, ensure_ascii=True)


def validate_transfer_options(scenario: str, destination_level: str | None) -> None:
    if (scenario == TRANSFER_SCENARIO) != (destination_level is not None):
        raise QAError('--scenario prepare-scene-save and --destination-level must be used together.')
    if destination_level is not None and destination_level not in DESTINATION_LEVELS:
        raise QAError(f'Unsupported destination level: {destination_level}')


def prepare_attempt(
    runtime: Path, source_gamedata: Path, probe: Path, parent: Path,
    scenario: str, save: str, duration: int, seed: int, number: int,
    observer: str = 'invisible-freecam', resolution: str = '384x216',
    scene: str | None = None, staging_smart: str | None = None, target_smart: str | None = None,
    friendly_squads: int = 2, opposing_min_npcs: int = 10, *,
    destination_level: str | None = None, checkpoint: Checkpoint | None = None,
    ff_pick_cut_behind: int | None = None, reinforce: bool = False,
    isolate_arena: bool = True, isolate_radius_m: int = 220,
    fixture: dict | None = None, assertions: dict | None = None,
    cinematic: bool = False, video_fps: int = 0,
) -> tuple[Path, dict[str, str]]:
    prepare_start = time.monotonic()
    validate_transfer_options(scenario, destination_level)
    if ff_pick_cut_behind is not None and (scenario == TRANSFER_SCENARIO or not 1 <= ff_pick_cut_behind <= 50):
        raise QAError('Friendly-fire pick distance must be 1–50 m in a battle run.')
    has_reinforce_fixture = isinstance(fixture, dict) and (
        isinstance(fixture.get('reinforcement'), dict) or isinstance(fixture.get('packed_reinforcement'), dict)
    )
    if reinforce and (scenario not in ('staged-skirmish', 'pda-combat-ops', 'alife-transition-ops', 'micro-episodes') or not has_reinforce_fixture):
        raise QAError('--reinforce requires a staged/pda-combat-ops scene with fixture.reinforcement or packed_reinforcement.')
    if destination_level is not None or checkpoint is not None:
        require_local_directories(parent)

    run_id = f'{datetime.now(timezone.utc):%Y%m%dT%H%M%S.%fZ}-{number:02d}-{uuid.uuid4().hex[:8]}'
    qa = parent / run_id
    qa.mkdir(parents=True, exist_ok=False)
    for rel in ('appdata/savedgames', 'appdata/logs', 'appdata/screenshots', 'appdata/cache',
                'appdata/cdb_cache', 'appdata/tmp', 'gamedata'):
        (qa / rel).mkdir(parents=True, exist_ok=True)

    saves = input_saves(runtime, save, checkpoint)
    scripts = probe_scripts(probe, scenario)
    before = source_manifest(runtime, source_gamedata, saves, scripts)
    write_json(qa / 'source-before.json', before)
    if checkpoint is not None and {path.name: before[str(path)] for path in saves} != checkpoint.hashes:
        raise QAError(f'Checkpoint save hashes changed while preparing {qa}.')

    shutil.copy2(runtime / 'fsgame.ltx', qa / 'fsgame.ltx')
    assert_fsgame_is_local(qa / 'fsgame.ltx')
    shutil.copy2(runtime / 'openxray_plus.ltx', qa / 'openxray_plus.ltx')
    for name in ('user.ltx', 'tmp.ltx'):
        source = runtime / 'appdata' / name
        if source.is_file():
            shutil.copy2(source, qa / 'appdata' / name)
    for source in saves:
        shutil.copy2(source, qa / 'appdata/savedgames' / (QA_SAVE + source.suffix))

    expected_managed_hashes: dict[Path, str] = {}
    for folder in MANAGED:
        source_root = source_gamedata / folder
        dest_root = qa / 'gamedata' / folder
        dest_root.mkdir(parents=True, exist_ok=True)
        for src in sorted(source_root.rglob('*')):
            if not src.is_file() or src.name == '.DS_Store':
                continue
            relative = src.relative_to(source_root)
            if folder == 'fonts':
                relative = Path(str(relative).lower())
            key = f'{folder}/{relative.as_posix()}'
            raw = src.read_bytes()
            if sha256_bytes(raw) != before[str(src)]:
                raise QAError(f'Source changed while copying {src}')
            output = native_content(key, raw)
            dest = qa / 'gamedata' / key
            dest.parent.mkdir(parents=True, exist_ok=True)
            dest.write_bytes(output)
            expected_managed_hashes[dest] = sha256_bytes(output)

    # Link remaining non-managed assets (meshes, textures, sounds, levels) read-only.
    seen_assets: set[str] = set()
    for base_dir in (source_gamedata, runtime / 'gamedata'):
        if not base_dir.is_dir():
            continue
        for asset in sorted(base_dir.iterdir()):
            if asset.name in MANAGED or asset.name == '.DS_Store' or asset.name in seen_assets:
                continue
            seen_assets.add(asset.name)
            resolved = asset.resolve(strict=True)
            (qa / 'gamedata' / asset.name).symlink_to(resolved, target_is_directory=resolved.is_dir())
    (qa / 'database').symlink_to((runtime / 'database').resolve(strict=True), target_is_directory=True)

    after_copy = source_manifest(runtime, source_gamedata, input_saves(runtime, save, checkpoint), scripts)
    if before != after_copy:
        write_json(qa / 'source-after-prepare.json', after_copy)
        raise QAError(f'Source files changed while preparing {qa}; refusing to run.')
    for dest, expected_hash in expected_managed_hashes.items():
        if sha256(dest) != expected_hash:
            raise QAError(f'Copied/adapted resource differs: {dest}')
    for source in saves:
        if sha256(qa / 'appdata/savedgames' / (QA_SAVE + source.suffix)) != before[str(source)]:
            raise QAError('Copied save failed integrity verification.')

    copies = [
        (runtime / 'fsgame.ltx', qa / 'fsgame.ltx'),
        (runtime / 'openxray_plus.ltx', qa / 'openxray_plus.ltx'),
        (runtime / 'appdata/user.ltx', qa / 'appdata/user.ltx'),
    ]
    script_dir = qa / 'gamedata/scripts'
    config = f'mode = {lua_string(scenario)}\r\nrun_id = {lua_string(run_id)}\r\n'
    if destination_level is not None:
        for name in (PROBE.name, SETUP.name, OBSERVER.name):
            (script_dir / name).unlink(missing_ok=True)
        config += f'destination_level = {lua_string(destination_level)}\r\n'
    else:
        config += (
            f'duration_ms = {duration * 1000}\r\n'
            f'seed = {seed}\r\n'
            f'observer_mode = {lua_string(observer)}\r\n'
            f'scene = {lua_string(scene) if scene is not None else "nil"}\r\n'
            f'staging_smart = {lua_string(staging_smart) if staging_smart is not None else "nil"}\r\n'
            f'target_smart = {lua_string(target_smart) if target_smart is not None else "nil"}\r\n'
            f'friendly_squads = {friendly_squads}\r\n'
            f'opposing_min_npcs = {opposing_min_npcs}\r\n'
            f'reinforce = {"true" if reinforce else "false"}\r\n'
            f'isolate_arena = {"true" if isolate_arena else "false"}\r\n'
            f'isolate_radius_m = {isolate_radius_m}\r\n'
            f'boot_phase = 1\r\n'
            f'cinematic = {"true" if cinematic else "false"}\r\n'
            f'video_fps = {video_fps}\r\n'
        )
        if checkpoint is not None:
            config += f'checkpoint_level = {lua_string(checkpoint.level)}\r\n'
        if ff_pick_cut_behind is not None:
            config += f'ff_pick_cut_behind = {ff_pick_cut_behind}\r\n'
        if fixture is not None:
            config += f'fixture = {to_lua(fixture)}\r\n'

    for name, source in scripts.items():
        copied = script_dir / name
        shutil.copy2(source, copied)
        copies.append((source, copied))
    (script_dir / 'zz_native_battle_qa_config.script').write_bytes(config.encode('utf-8'))
    if (runtime / 'appdata/tmp.ltx').is_file():
        copies.append((runtime / 'appdata/tmp.ltx', qa / 'appdata/tmp.ltx'))
    for source, copied in copies:
        if sha256(copied) != before[str(source)]:
            raise QAError(f'Copied file differs: {copied}')

    user_file = qa / 'appdata/user.ltx'
    text = user_file.read_bytes().decode('utf-8-sig')
    overrides = {
        'rs_fullscreen': 'off', 'vid_mode': resolution, 'rs_always_active': 'on',
        'keypress_on_start': '0', 'snd_volume_eff': '0', 'snd_volume_music': '0',
    }
    if ff_pick_cut_behind is not None:
        overrides['npc_ff_pick_cut_behind'] = str(ff_pick_cut_behind)
    originals = {}
    lines = text.splitlines()
    for key, value in overrides.items():
        matches = [i for i, line in enumerate(lines) if re.match(r'^\s*' + re.escape(key) + r'\s+', line)]
        originals[key] = [lines[i] for i in matches]
        for i in reversed(matches):
            lines.pop(i)
        lines.append(key + ' ' + value)
    user_file.write_bytes(('\r\n'.join(lines) + '\r\n').encode('utf-8'))
    write_json(qa / 'profile-overrides.json', {'original_lines': originals, 'applied': overrides})

    prepared = {
        'run_id': run_id, 'mode': scenario, 'duration_s': duration,
        'seed': seed, 'save': SCENE_SAVE if checkpoint is not None else save, 'engine_save': QA_SAVE,
        'root': str(qa), 'source_gamedata': str(source_gamedata), 'observer_mode': observer,
        'scene': scene, 'staging_smart': staging_smart, 'target_smart': target_smart,
        'friendly_squads': friendly_squads, 'opposing_min_npcs': opposing_min_npcs,
        'isolate_arena': isolate_arena, 'isolate_radius_m': isolate_radius_m,
        'resolution': resolution, 'prepare_elapsed_s': round(time.monotonic() - prepare_start, 3),
        'engine': str(runtime / 'bin/xr_3da'), 'execute': False,
    }
    if ff_pick_cut_behind is not None:
        prepared['ff_pick_cut_behind'] = ff_pick_cut_behind
    if reinforce:
        prepared['reinforce'] = True
    if destination_level is not None:
        prepared['destination_level'] = destination_level
    if checkpoint is not None:
        prepared.update(checkpoint=checkpoint.root.name, checkpoint_level=checkpoint.level)
    if assertions:
        prepared['assertions'] = assertions
    write_json(qa / 'prepared.json', prepared)
    return qa, before


def _unlink_tree_no_symlink_follow(path: Path) -> None:
    if path.is_symlink() or path.is_file():
        path.unlink(missing_ok=True)
        return
    if path.is_dir():
        for child in list(path.iterdir()):
            _unlink_tree_no_symlink_follow(child)
        path.rmdir()


def cleanup_ephemeral_run_data(qa: Path) -> None:
    """Remove per-run gamedata copies, symlinks, engine caches, and input saves while keeping reports, logs, demos, and qa_scene checkpoints."""
    db_link = qa / 'database'
    if db_link.is_symlink() or db_link.is_file():
        db_link.unlink(missing_ok=True)
    elif db_link.is_dir():
        _unlink_tree_no_symlink_follow(db_link)

    gamedata_dir = qa / 'gamedata'
    if gamedata_dir.is_symlink() or gamedata_dir.is_file():
        gamedata_dir.unlink(missing_ok=True)
    elif gamedata_dir.is_dir():
        for child in list(gamedata_dir.iterdir()):
            if child.is_symlink():
                child.unlink(missing_ok=True)
        shutil.rmtree(gamedata_dir, ignore_errors=True)

    appdata = qa / 'appdata'
    if appdata.is_dir():
        for rel in ('cdb_cache', 'cache', 'tmp'):
            target = appdata / rel
            if target.exists() or target.is_symlink():
                _unlink_tree_no_symlink_follow(target)
        for sc in list(appdata.glob('shaders_cache*')):
            _unlink_tree_no_symlink_follow(sc)
        saves = appdata / 'savedgames'
        if saves.is_dir():
            for stem in (QA_SAVE, 'qa_midbattle'):
                for ext in SAVE_EXTENSIONS:
                    (saves / (stem + ext)).unlink(missing_ok=True)


def finish_transfer(qa: Path, destination_level: str, result: dict) -> bool:
    transfer = None
    transfer_error = None
    hashes = None
    try:
        transfer = transfer_evidence(qa, destination_level)
        hashes = {path.name: sha256(path) for path in scene_save_files(qa)}
    except (QAError, OSError) as exc:
        transfer_error = str(exc)
    okay = bool(hashes and result['source_unchanged'] and result['exit_code'] == 0 and not result['timed_out'])
    result.update(
        run_id=qa.name, mode=TRANSFER_SCENARIO, destination_level=destination_level,
        transfer=transfer, transfer_error=transfer_error, checkpoint_sha256=hashes if okay else None,
        result='completed' if okay else 'inconclusive_or_failed',
    )
    write_json(qa / 'launcher-result.json', result)
    if okay:
        print(f'{qa}: completed: checkpoint {qa.name} on {destination_level}')
    else:
        print(f'{qa}: failed/inconclusive: {transfer_error or "native exit or source integrity check failed"}')
    return okay


def _launch_engine(
    engine: Path, qa: Path, env: dict[str, str], source_gamedata: Path,
    save_stem: str, watchdog: int, log_path: Path,
) -> tuple[int, bool, float, list[str]]:
    cmd = [str(engine), '-fsltx', 'fsgame.ltx', '-ltx', 'user.ltx',
           '-nosplash', '-dbg', '-start', f'server({save_stem}/single/alife/load)']
    write_json(qa / 'launch.json', {'argv': cmd, 'cwd': str(qa), 'watchdog_s': watchdog})
    timed_out = False
    engine_start = time.monotonic()
    with log_path.open('wb') as output:
        process = subprocess.Popen(cmd, cwd=qa, env=env, stdout=output, stderr=subprocess.STDOUT)
        write_json(qa / 'process.json', {'pid': process.pid, 'cwd': str(qa)})
        deadline = engine_start + watchdog
        last_keepalive = engine_start
        database_dir = source_gamedata.parent / 'database'
        while True:
            ret = process.poll()
            if ret is not None:
                exit_code = ret
                break
            now_mono = time.monotonic()
            if now_mono - last_keepalive >= 15.0:
                last_keepalive = now_mono
                for keep_path in (source_gamedata, database_dir):
                    try:
                        keep_path.stat()
                    except OSError:
                        pass
            if now_mono >= deadline:
                timed_out = True
                try:
                    subprocess.run(['/usr/bin/sample', str(process.pid), '1', '1', '-file', str(qa / 'native-thread-sample.txt')],
                                   capture_output=True, timeout=10)
                except (OSError, subprocess.TimeoutExpired) as exc:
                    write_json(qa / 'sample-error.json', {'error': str(exc)})
                process.terminate()
                try:
                    process.wait(timeout=5)
                except subprocess.TimeoutExpired:
                    process.kill()
                    process.wait()
                exit_code = process.returncode
                break
            time.sleep(0.5)
    return exit_code, timed_out, round(time.monotonic() - engine_start, 3), cmd


def _encode_video_and_clean(qa: Path, video_fps: int, video_out: Path | None) -> dict | None:
    if video_fps <= 0:
        return None
    shots_dir = qa / 'appdata/screenshots'
    encoder = HERE / 'encode_video.swift'
    mp4_path = qa / 'battle-video.mp4'
    info: dict = {'requested_fps': video_fps, 'ok': False}
    try:
        proc = subprocess.run(
            ['/usr/bin/swift', str(encoder), str(shots_dir), str(mp4_path), str(video_fps)],
            capture_output=True, text=True, check=False, timeout=300,
        )
        if proc.returncode != 0:
            info['error'] = (proc.stderr or proc.stdout or f'exit {proc.returncode}').strip()
            return info
        last_line = [ln.strip() for ln in proc.stdout.splitlines() if ln.strip()][-1]
        parsed = json.loads(last_line)
        info.update(parsed)
        info['video_path'] = str(mp4_path)
        if video_out is not None and mp4_path.is_file():
            video_out.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(mp4_path, video_out)
            info['copied_to'] = str(video_out)
    except (OSError, ValueError, IndexError, subprocess.SubprocessError) as exc:
        info['error'] = str(exc)
    finally:
        if shots_dir.is_dir():
            for raw in shots_dir.glob('vid_*.jpg'):
                raw.unlink(missing_ok=True)
            (shots_dir / 'vid_manifest.tsv').unlink(missing_ok=True)
    return info


def run_attempt(
    runtime: Path, source_gamedata: Path, qa: Path, before: dict[str, str],
    scenario: str, save: str, duration: int, *,
    destination_level: str | None = None, checkpoint: Checkpoint | None = None,
    assertions: dict | None = None, keep_ephemeral: bool = False,
    video_fps: int = 0, video_out: Path | None = None,
) -> bool:
    validate_transfer_options(scenario, destination_level)
    require_no_running_game()
    engine = runtime / 'bin/xr_3da'
    if not engine.is_file():
        raise QAError(f'Missing engine: {engine}')
    if ' ' in str(qa):
        raise QAError('QA path has spaces; the native -fsltx parser cannot safely handle them.')
    if destination_level is not None:
        require_local_directories(qa.parent, qa, qa / 'appdata', qa / 'appdata/savedgames',
                                  qa / 'appdata/tmp', qa / 'gamedata', qa / 'gamedata/scripts')
        fsgame = qa / 'fsgame.ltx'
        if fsgame.is_symlink():
            raise QAError(f'Expected a local fsgame.ltx: {fsgame}')
        assert_fsgame_is_local(fsgame)

    run_id = qa.name
    env = os.environ.copy()
    env['SDL_MAC_BACKGROUND_APP'] = '1'
    env['TMPDIR'] = str(qa / 'appdata/tmp')
    watchdog = duration + (480 if destination_level is not None else 240)
    exit_code, timed_out, elapsed_s, _ = _launch_engine(
        engine, qa, env, source_gamedata, QA_SAVE, watchdog, qa / 'console.log',
    )

    boot1_info = None
    if scenario == 'pda-saveload-ops':
        boot1_snap = qa / 'saveload-snapshot.json'
        mid_saves = [qa / 'appdata/savedgames' / ('qa_midbattle' + ext) for ext in SAVE_EXTENSIONS]
        snap_ok = False
        snap_err = None
        try:
            snap_data = read_local_json(boot1_snap)
            if snap_data.get('status') != 'saved_midbattle' or snap_data.get('run_id') != run_id:
                snap_err = f'unexpected snapshot status/run_id: {snap_data.get("status")}'
            elif not all(p.is_file() and p.stat().st_size > 0 for p in mid_saves):
                snap_err = 'missing or empty qa_midbattle save files'
            else:
                snap_ok = True
        except QAError as exc:
            snap_err = str(exc)
        boot1_info = {
            'exit_code': exit_code, 'timed_out': timed_out,
            'elapsed_s': elapsed_s, 'snapshot_ok': snap_ok, 'snapshot_error': snap_err,
        }
        if not timed_out and exit_code == 0 and snap_ok:
            if (qa / 'console.log').is_file():
                shutil.move(str(qa / 'console.log'), str(qa / 'console-boot1.log'))
            if (qa / 'native-battle.jsonl').is_file():
                shutil.move(str(qa / 'native-battle.jsonl'), str(qa / 'native-battle-boot1.jsonl'))
            (qa / 'native-battle-summary.json').unlink(missing_ok=True)
            cfg_file = qa / 'gamedata/scripts/zz_native_battle_qa_config.script'
            cfg_bytes = cfg_file.read_bytes().replace(b'boot_phase = 1\r\n', b'boot_phase = 2\r\n')
            if b'boot_phase = 2' not in cfg_bytes:
                cfg_bytes += b'boot_phase = 2\r\n'
            cfg_file.write_bytes(cfg_bytes)
            exit_code, timed_out, elapsed2_s, _ = _launch_engine(
                engine, qa, env, source_gamedata, 'qa_midbattle', duration + 240, qa / 'console.log',
            )
            elapsed_s = round(elapsed_s + elapsed2_s, 3)

    source_error = None
    try:
        after = source_manifest(runtime, source_gamedata, input_saves(runtime, save, checkpoint), probe_scripts(PROBE, scenario))
        write_json(qa / 'source-after.json', after)
        unchanged = before == after
    except (QAError, OSError) as exc:
        source_error = str(exc)
        unchanged = False

    result = {
        'exit_code': exit_code, 'timed_out': timed_out,
        'engine_elapsed_s': elapsed_s, 'source_unchanged': unchanged,
    }
    if boot1_info is not None:
        result['boot1'] = boot1_info
    if source_error is not None:
        result['source_error'] = source_error
        print(f'Could not verify source integrity: {source_error}', file=sys.stderr)
    elif not unchanged:
        print('Source files changed during the run; inspect source-before.json and source-after.json.', file=sys.stderr)

    try:
        if destination_level is not None:
            return finish_transfer(qa, destination_level, result)

        summary_file = qa / 'native-battle-summary.json'
        summary = None
        summary_error = None
        demo_files = []
        try:
            summary = json.loads(summary_file.read_text(encoding='utf-8'))
            if not isinstance(summary, dict) or summary.get('run_id') != run_id or summary.get('mode') != scenario:
                raise ValueError('summary identity does not match this attempt')
            if summary.get('verdict') not in ('EXERCISED', 'INCONCLUSIVE', 'ERROR'):
                raise ValueError('unknown or absent verdict')
            for key, expected in {'app_data_root': qa / 'appdata', 'game_saves': qa / 'appdata/savedgames',
                                  'game_scripts': qa / 'gamedata/scripts'}.items():
                value = summary.get('paths', {}).get(key)
                if not isinstance(value, str) or Path(value.replace('\\', '/')).resolve() != expected.resolve():
                    raise ValueError(f'native path isolation failed: {key}')
            demo_files = [str(p.relative_to(qa)) for p in (qa / 'appdata/savedgames').glob('qa_observer_*.xrdemo')]
            if summary.get('free_camera_observed') is True and not demo_files:
                raise ValueError('free-camera telemetry has no corresponding native demo file')
        except (OSError, ValueError, json.JSONDecodeError) as exc:
            summary_error = str(exc)
            summary = None

        boot1_failed = boot1_info is not None and not (boot1_info['exit_code'] == 0 and not boot1_info['timed_out'] and boot1_info['snapshot_ok'])
        okay = bool(not boot1_failed and not timed_out and exit_code == 0 and unchanged and summary and
                    (summary['verdict'] == 'EXERCISED' or
                     scenario == 'preflight' and summary['verdict'] == 'INCONCLUSIVE' and summary.get('reason') == 'preflight_completed'))

        if scenario == DOOR_SCENARIO:
            try:
                sys.path.insert(0, str(HERE))
                import analyze as analyzer
                door_jsonl = qa / 'native-door-qa.jsonl'
                console_paths = [p for p in (qa / 'console.log',) if p.is_file()]
                clog = analyzer.parse_console_log(console_paths or None)
                if door_jsonl.is_file():
                    door_rep = analyzer.analyze_doors(door_jsonl, summary=summary, console_log=clog, assertions=assertions)
                    (qa / 'report.json').write_text(
                        json.dumps(door_rep, indent=2, ensure_ascii=False, allow_nan=False) + '\n', encoding='utf-8'
                    )
                    (qa / 'report.md').write_text(analyzer.markdown_doors(door_rep), encoding='utf-8')
                    result['analysis_verdict'] = door_rep.get('verdict')
                    result['behavior_verdict'] = door_rep.get('behavior_verdict')
                    result['assertion_checks'] = door_rep.get('assertion_checks')
                    result['door_metrics'] = door_rep.get('metrics')
                    result['lua_errors'] = (clog.get('lua_errors') or {}).get('count') if clog else None
                    okay = okay and door_rep.get('verdict') == 'EXERCISED'
                elif summary is not None:
                    result['analysis_error'] = 'missing native-door-qa.jsonl'
            except (OSError, ValueError, ImportError, AttributeError) as exc:
                result['analysis_error'] = str(exc)
                okay = False
            result.update(
                summary=summary, summary_error=summary_error, demo_files=demo_files,
                result='completed' if okay else 'inconclusive_or_failed',
            )
            video_info = _encode_video_and_clean(qa, video_fps, video_out)
            if video_info is not None:
                result['video'] = video_info
            if checkpoint is not None:
                result.update(checkpoint=checkpoint.root.name, checkpoint_level=checkpoint.level)
            write_json(qa / 'launcher-result.json', result)
            desc = f"{summary['verdict']} ({summary.get('reason', '')})" if summary else 'no valid native summary'
            if result.get('behavior_verdict'):
                desc += f" [behavior={result['behavior_verdict']}]"
            if 'analysis_error' in result:
                desc += f", door analysis failed: {result['analysis_error']}"
            print(f"{qa}: {'completed' if okay else 'failed/inconclusive'}: {desc}")
            return okay

        # Run independent telemetry & behavioral assertion analysis on every battle/orders run.
        try:
            sys.path.insert(0, str(HERE))
            import analyze as analyzer

            jsonl_path = qa / 'native-battle.jsonl'
            if jsonl_path.is_file():
                with jsonl_path.open(encoding='utf-8') as stream:
                    events, issues = analyzer.parse_lines(stream)
                console_paths = [p for p in (qa / 'console-boot1.log', qa / 'console.log') if p.is_file()]
                clog = analyzer.parse_console_log(console_paths or None)
                report = analyzer.analyze(events, issues, summary, console_log=clog, assertions=assertions)
                key_names = (
                    'gw_squad_combat.script', 'gw_squad_tactics.script', 'sim_squad.script',
                    'sim_smart.script', 'smart_terrain.script', 'xr_reach_task.script',
                    'gw_squad_combat.ltx',
                )
                key_hashes = {}
                engine_hash = None
                save_hashes = {}
                for path_str, digest in sorted(before.items()):
                    norm = path_str.replace('\\', '/')
                    bname = Path(norm).name
                    if norm.endswith('/bin/xr_3da'):
                        engine_hash = digest
                    elif bname in key_names:
                        key_hashes[bname] = digest
                    elif bname.endswith(('.scop', '.scoc')):
                        save_hashes[bname] = digest
                passport = {
                    'run_id': run_id,
                    'scenario_mode': scenario,
                    'source_gamedata': str(source_gamedata),
                    'runtime': str(runtime),
                    'save': save,
                    'checkpoint': checkpoint.root.name if checkpoint else None,
                    'checkpoint_level': checkpoint.level if checkpoint else None,
                    'duration_s': duration,
                    'source_unchanged': unchanged,
                    'engine_sha256': engine_hash,
                    'key_resource_sha256': key_hashes,
                    'save_sha256': save_hashes,
                }
                report['passport'] = passport
                (qa / 'report.json').write_text(
                    json.dumps(report, indent=2, ensure_ascii=False, allow_nan=False) + '\n', encoding='utf-8'
                )
                (qa / 'report.md').write_text(analyzer.markdown(report), encoding='utf-8')
                (qa / 'timeline.svg').write_text(analyzer.render_timeline_svg(events, report), encoding='utf-8')
                result['passport'] = passport
                result['analysis_verdict'] = report['verdict']
                result['behavior_verdict'] = report['behavior_verdict']
                result['assertion_checks'] = report['assertion_checks']
                result['diagnostics'] = report['diagnostics']
                result['lua_errors'] = clog['lua_errors']['count'] if clog else None
                if scenario != 'preflight':
                    okay = okay and report['verdict'] == 'EXERCISED'
            elif summary is not None:
                result['analysis_error'] = 'missing native-battle.jsonl'
        except (OSError, ValueError, ImportError) as exc:
            result['analysis_error'] = str(exc)
            okay = False

        result.update(
            summary=summary, summary_error=summary_error, demo_files=demo_files,
            result='completed' if okay else 'inconclusive_or_failed',
        )
        video_info = _encode_video_and_clean(qa, video_fps, video_out)
        if video_info is not None:
            result['video'] = video_info
        if checkpoint is not None:
            result.update(checkpoint=checkpoint.root.name, checkpoint_level=checkpoint.level)
        write_json(qa / 'launcher-result.json', result)
        description = f"{summary['verdict']} ({summary.get('reason', '')})" if summary else 'no valid native summary'
        if result.get('behavior_verdict'):
            description += f" [behavior={result['behavior_verdict']}]"
        if result.get('analysis_verdict') and summary and result['analysis_verdict'] != summary['verdict']:
            description += f", independent analysis: {result['analysis_verdict']}"
        if 'analysis_error' in result:
            description += f", independent analysis failed: {result['analysis_error']}"
        print(f"{qa}: {'completed' if okay else 'failed/inconclusive'}: {description}")
        return okay
    finally:
        if not keep_ephemeral:
            cleanup_ephemeral_run_data(qa)


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--scenario', choices=SCENARIOS, help='scenario mode (auto-filled when --scene matches catalog)')
    inputs = parser.add_mutually_exclusive_group()
    inputs.add_argument('--save', help='input save name in the live profile (default last)')
    inputs.add_argument('--checkpoint', metavar='RUN_OR_ALIAS', help='checkpoint run ID, alias, or latest:<level>')
    parser.add_argument('--destination-level', choices=DESTINATION_LEVELS, help='required for prepare-scene-save')
    parser.add_argument('--duration', type=int, default=None, help='scenario duration in seconds (1–3600)')
    parser.add_argument('--repeat', type=int, default=1, help='independent repetitions (1–20)')
    parser.add_argument('--seed', type=int, default=42, help='Lua seed; native execution is not deterministic')
    parser.add_argument('--observer', choices=('player', 'invisible', 'invisible-freecam', 'freecam-cover'), default=None)
    parser.add_argument('--resolution', default='384x216', help='window size, minimum 256x192; default 384x216')
    parser.add_argument('--scene', help='catalog scene slug or custom scene label')
    parser.add_argument('--staging-smart', help='exact staging smart name (prepared scenarios)')
    parser.add_argument('--target-smart', help='exact target smart name (prepared scenarios)')
    parser.add_argument('--friendly-squads', type=int, default=None)
    parser.add_argument('--opposing-min-npcs', type=int, default=None)
    parser.add_argument('--ff-pick-cut-behind', type=int)
    parser.add_argument('--reinforce', action='store_true')
    parser.add_argument('--no-isolate-arena', action='store_true', help='disable automatic cleanup of external squads')
    parser.add_argument('--isolate-radius-m', type=int, default=None)
    parser.add_argument('--source-gamedata', type=Path, default=DEFAULT_SOURCE_GAMEDATA)
    parser.add_argument('--runtime', type=Path, default=DEFAULT_RUNTIME)
    parser.add_argument('--runs-dir', type=Path, default=DEFAULT_RUNS_DIR)
    parser.add_argument('--keep-ephemeral', action='store_true', help='keep per-run gamedata copy and engine caches after --run')
    parser.add_argument('--cinematic', action='store_true', help='enable smooth flying AI director camera and hide HUD')
    parser.add_argument('--video-fps', type=int, default=0, help='capture MP4 video frames inside xr_3da (0=off, 1–60)')
    parser.add_argument('--video-out', type=Path, default=None, help='optional output .mp4 path to copy recorded video')
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument('--prepare-only', action='store_true')
    mode.add_argument('--run', action='store_true')
    args = parser.parse_args(argv)

    try:
        catalog = load_scenarios_catalog()
        scene_cfg = catalog['scenarios'].get(args.scene) if args.scene else None
        scenario = args.scenario or (scene_cfg['mode'] if scene_cfg else None)
        if not scenario:
            raise QAError('Specify --scenario or a known --scene from scenarios.json.')

        fixture = scene_cfg.get('fixture') if scene_cfg else None
        assertions = scene_cfg.get('assertions') if scene_cfg else None
        duration = args.duration if args.duration is not None else (scene_cfg.get('duration', 90) if scene_cfg else 90)
        observer = args.observer or (scene_cfg.get('observer', 'invisible-freecam') if scene_cfg else 'invisible-freecam')
        reinforce = args.reinforce or bool(scene_cfg and scene_cfg.get('reinforce') is True)
        isolate_arena = False if args.no_isolate_arena else (
            bool(scene_cfg.get('isolate_arena', True)) if scene_cfg else True
        )
        if scenario == TRANSFER_SCENARIO:
            isolate_arena = False
        isolate_radius_m = args.isolate_radius_m if args.isolate_radius_m is not None else (
            int(scene_cfg.get('isolate_radius_m', 220)) if scene_cfg else 220
        )

        checkpoint_spec = args.checkpoint
        if checkpoint_spec is None and args.save is None and scene_cfg and scene_cfg.get('checkpoint'):
            checkpoint_spec = scene_cfg['checkpoint']
        save_name = args.save or (scene_cfg.get('save', 'last') if (scene_cfg and checkpoint_spec is None) else 'last')
        save = validate_save_name(save_name)

        validate_transfer_options(scenario, args.destination_level)
        if scenario in ('staged-skirmish', 'orders-lifecycle') and not fixture and args.scene is None:
            raise QAError(f'{scenario} requires --scene from scenarios.json.')
        if scenario == TRANSFER_SCENARIO and checkpoint_spec is not None:
            raise QAError('--checkpoint requires a battle scenario.')
        if args.scene is not None and not re.fullmatch(r'[a-z0-9]+(?:-[a-z0-9]+)*', args.scene, flags=re.ASCII):
            raise QAError('Scene must be a lowercase ASCII slug (letters, digits and single hyphens).')
        for name, value in (('staging-smart', args.staging_smart), ('target-smart', args.target_smart)):
            if value is not None and not re.fullmatch(r'[A-Za-z_][A-Za-z0-9_]*', value, flags=re.ASCII):
                raise QAError(f'{name} must be an ASCII identifier.')
        if (args.staging_smart is None) != (args.target_smart is None):
            raise QAError('--staging-smart and --target-smart must be supplied together.')
        if scenario not in PREPARED_SCENARIOS and any(value is not None for value in
                (args.staging_smart, args.target_smart, args.friendly_squads, args.opposing_min_npcs)):
            raise QAError('Smart names and force sizes are only supported for prepared scenarios.')
        if args.friendly_squads is not None and not 1 <= args.friendly_squads <= 8:
            raise QAError('Friendly squads must be 1–8.')
        if args.opposing_min_npcs is not None and not 1 <= args.opposing_min_npcs <= 24:
            raise QAError('Opposing minimum NPCs must be 1–24.')
        friendly_squads = args.friendly_squads if args.friendly_squads is not None else 2
        opposing_min_npcs = args.opposing_min_npcs if args.opposing_min_npcs is not None else 10

        match = re.fullmatch(r'(\d{3,4})x(\d{3,4})', args.resolution)
        if not match or not (256 <= int(match[1]) <= 3840 and 192 <= int(match[2]) <= 2160):
            raise QAError('Resolution must be WxH within 256x192–3840x2160.')
        if not 1 <= duration <= 3600 or not 1 <= args.repeat <= 20:
            raise QAError('Duration must be 1–3600 seconds and repeat must be 1–20.')
        if not 0 <= args.video_fps <= 60:
            raise QAError('--video-fps must be 0–60.')
        if not -(2 ** 31) <= args.seed < 2 ** 31:
            raise QAError('Seed must fit in a signed 32-bit integer.')

        runs_dir = args.runs_dir.resolve()
        runtime = args.runtime.resolve()
        source_gamedata = args.source_gamedata.resolve()
        if ' ' in str(runs_dir):
            raise QAError(f'Runs directory must not contain spaces: {runs_dir}')
        checkpoint = resolve_checkpoint(checkpoint_spec, runs_dir, catalog) if checkpoint_spec is not None else None
        if args.run:
            require_no_running_game()
        runs_dir.mkdir(parents=True, exist_ok=True)
        okay = True
        baseline = None
        for number in range(1, args.repeat + 1):
            qa, before = prepare_attempt(
                runtime, source_gamedata, PROBE, runs_dir, scenario, save, duration,
                args.seed, number, observer, args.resolution, args.scene,
                args.staging_smart, args.target_smart, friendly_squads, opposing_min_npcs,
                destination_level=args.destination_level, checkpoint=checkpoint,
                ff_pick_cut_behind=args.ff_pick_cut_behind, reinforce=reinforce,
                isolate_arena=isolate_arena, isolate_radius_m=isolate_radius_m,
                fixture=fixture, assertions=assertions,
                cinematic=args.cinematic, video_fps=args.video_fps,
            )
            if baseline is None:
                baseline = before
            elif before != baseline:
                raise QAError('Source changed between repetitions; refusing to run different inputs.')
            print(f'Prepared: {qa}', flush=True)
            if args.run:
                okay = run_attempt(
                    runtime, source_gamedata, qa, before, scenario, save, duration,
                    destination_level=args.destination_level, checkpoint=checkpoint,
                    assertions=assertions, keep_ephemeral=args.keep_ephemeral,
                    video_fps=args.video_fps, video_out=args.video_out,
                ) and okay
        return 0 if okay else 2
    except (QAError, OSError, subprocess.SubprocessError) as exc:
        print(f'NativeQA: {exc}', file=sys.stderr)
        return 2


if __name__ == '__main__':
    raise SystemExit(main())
