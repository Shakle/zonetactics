#!/usr/bin/env python3
"""Analyze native battle telemetry. Evaluates behavioral metrics and scenario assertions."""
from __future__ import annotations

import argparse
from collections import Counter, defaultdict
import json
import math
from pathlib import Path
import sys

EVENTS = {
    'run_start', 'actor_ready', 'observer', 'observer_pose', 'observer_hit',
    'point', 'point_status', 'setup', 'setup_candidate', 'setup_ready',
    'setup_excluded', 'spawn', 'arena_isolated', 'order', 'order_check',
    'reinforcement', 'sample', 'hit', 'synthetic_death_hit', 'hear',
    'death', 'net_destroy', 'summary',
}
FIELDS = (
    'id', 'squad_id', 'side', 'pos', 'alive', 'health', 'state', 'role',
    'enemy_id', 'see_enemy', 'see_actor', 'weapon_id', 'ammo', 'weapon_state',
    'in_smart_cover', 'movement_type', 'target_movement_type', 'wounded', 'gathering',
    'online', 'name', 'assigned_target_id', 'current_target_id', 'active_scheme',
    'critically_wounded', 'talking', 'enemy_alive', 'enemy_health', 'enemy_relation',
    'objective_id', 'objective_owner', 'distance_to_objective',
    'enemy_static_bullet_block_m', 'enemy_vision_transparency', 'level_vertex_id',
    'enemy_level_vertex_id', 'objective_level_vertex_id',
    # v6 deep state_mgr + gw_squad_combat telemetry
    'npc_action_id', 'sm_target_state', 'sm_action_id', 'sm_combat', 'sm_alife',
    'sm_dir_ok', 'sm_wpn_ok', 'sm_move_ok', 'sm_body_ok', 'sm_locked',
    'sm_look_obj', 'sm_has_look_pos', 'sm_fire1_ready',
    'is_body_turning', 'weapon_unstrapped', 'weapon_locked', 'body_state',
    'gw_pos_kind', 'gw_at_cover', 'gw_phase', 'gw_vid', 'gw_anchor',
    'gw_fire_idle_ms', 'gw_fire_retries', 'gw_fire_recovery_attempts',
    'gw_smart_cover_owns', 'gw_pinned', 'gw_safe_lane', 'gw_fire_target_id',
)
MAX_GAP_MS = 2500
WINDOW_MS = 5000
STALL_WINDOW_8S_MS = 8000
ACT_GW_SQUAD_COMBAT = 188130
ACT_RX_FF = 18803
SM_OPERATOR_END = 1
RESTING_ROLES = {'hold', 'cover', 'watch', 'gather', 'gathering', 'rest', 'sweep'}
FIRE_STATES = {
    'patrol_fire', 'raid_fire', 'sneak_fire', 'assault_fire', 'guard_fire',
    'threat_fire', 'threat_sniper_fire', 'hide_fire', 'hide_sniper_fire',
    'psy_shoot', 'prone_fire', 'prone_sniper_fire',
}
LUA_ERROR_PATTERNS = (
    'FATAL ERROR',
    'LUA error',
    'stack traceback:',
    'attempt to ',
    'No such operator defined',
)


def number(value):
    return isinstance(value, (int, float)) and not isinstance(value, bool) and math.isfinite(value)


def position(value):
    try:
        if isinstance(value, dict) and all(number(value.get(k)) for k in ('x', 'y', 'z')):
            return tuple(float(value[k]) for k in ('x', 'y', 'z'))
    except OverflowError:
        return None
    return None


def distance(a, b):
    return math.sqrt(sum((x - y) ** 2 for x, y in zip(a, b)))


def reload_state(value):
    if value is None:
        return None
    if number(value):
        return value == 14
    if isinstance(value, str) and value.isdecimal():
        return int(value) == 14
    if isinstance(value, str) and 'reload' in value.lower():
        return True
    return None


def weapon_draw_holster_state(value):
    if number(value):
        return int(value) in (2, 3)
    if isinstance(value, str) and value.isdecimal():
        return int(value) in (2, 3)
    return False


def movement(value, mapping):
    if value is None or isinstance(value, bool) or not mapping:
        return None
    if value == mapping['walk'] or value == mapping['run']:
        return True
    if value == mapping['stand']:
        return False
    return None


def movement_mapping(start):
    mapping = start.get('movement_enum') if isinstance(start, dict) else None
    if not isinstance(mapping, dict) or not all(number(mapping.get(k)) for k in ('walk', 'run', 'stand')):
        return None
    if len({mapping['walk'], mapping['run'], mapping['stand']}) != 3:
        return None
    return {key: mapping[key] for key in ('walk', 'run', 'stand')}


def blocked_state(state):
    return isinstance(state, str) and any(x in state.lower() for x in ('wound', 'reload', 'smartcover', 'help_victim', 'help_wounded'))


def is_fire_state(state):
    return isinstance(state, str) and (state in FIRE_STATES or state.endswith('_fire'))


def path_condition(sample, mapping):
    """Conservative: unknown medical, gather or cover context disqualifies the sample."""
    if sample.get('alive') is not True or sample.get('wounded') is not False or sample.get('critically_wounded') is True:
        return False
    if sample.get('gathering') is not False or sample.get('in_smart_cover') is not False:
        return False
    if reload_state(sample.get('weapon_state')) is not False:
        return False
    if sample.get('state') is None or blocked_state(sample.get('state')):
        return False
    if sample.get('role') in RESTING_ROLES:
        return False
    if movement(sample.get('movement_type'), mapping) is not True:
        return False
    desired = movement(sample.get('target_movement_type'), mapping)
    return desired is not False and position(sample.get('pos')) is not None


def idle_condition(sample, wounded_at=None):
    if sample.get('alive') is not True or sample.get('wounded') is not False or sample.get('critically_wounded') is True:
        return False
    if sample.get('see_enemy') is not True or sample.get('enemy_id') is None:
        return False
    if sample.get('enemy_alive') is False:
        return False
    if wounded_at and (str(sample.get('enemy_id')), sample.get('t_ms')) in wounded_at:
        return False
    if reload_state(sample.get('weapon_state')) is not False or weapon_draw_holster_state(sample.get('weapon_state')) or blocked_state(sample.get('state')):
        return False
    if sample.get('npc_action_id') == 18815:
        return False
    if sample.get('role') == 'move' and (sample.get('sm_target_state') or sample.get('state')) in ('assault', 'sprint', 'rush'):
        return False
    return sample.get('weapon_id') is not None and number(sample.get('ammo'))


def spans(samples, predicate, duration=WINDOW_MS, extra=None):
    """Find non-overlapping windows within contiguous valid samples."""
    result = []
    for i, first in enumerate(samples):
        if not predicate(first) or (result and first['t_ms'] <= result[-1]['end_ms']):
            continue
        run = [first]
        for event in samples[i + 1:]:
            dt = event['t_ms'] - run[-1]['t_ms']
            if not predicate(event) or dt <= 0 or dt > MAX_GAP_MS:
                break
            run.append(event)
            if event['t_ms'] - first['t_ms'] < duration:
                continue
            value = extra(run) if extra else {}
            if value is not None:
                result.append({'start_ms': first['t_ms'], 'end_ms': event['t_ms'], **value})
            break
    return result


def no_motion(run):
    origin = position(run[0]['pos'])
    points = [position(e['pos']) for e in run]
    farthest = max(distance(origin, p) for p in points)
    if farthest >= 0.5:
        return None
    return {'max_displacement_m': round(farthest, 3),
            'path_length_m': round(sum(distance(a, b) for a, b in zip(points, points[1:])), 3)}


def _dominant(values):
    cleaned = [v for v in values if v is not None]
    if not cleaned:
        return None
    return Counter(cleaned).most_common(1)[0][0]


def classify_fire_stall(run, valid_probes, blocked):
    if valid_probes and blocked > 0 and blocked >= len(valid_probes) * 0.5:
        return 'static_occluded'
    safe_lanes = [e.get('gw_safe_lane') for e in run if isinstance(e.get('gw_safe_lane'), bool)]
    ff_held = sum(e.get('gw_safe_lane') is False or e.get('npc_action_id') == ACT_RX_FF for e in run)
    if (safe_lanes and safe_lanes.count(False) > len(safe_lanes) / 2) or (run and ff_held * 4 >= len(run)):
        return 'safe_lane_blocked'
    v6_keys = ('npc_action_id', 'sm_action_id', 'sm_target_state', 'sm_fire1_ready', 'sm_dir_ok')
    if not any(e.get(k) is not None for e in run for k in v6_keys):
        return 'unknown_legacy'
    npc_actions = [e.get('npc_action_id') for e in run if number(e.get('npc_action_id'))]
    if npc_actions and sum(a != ACT_GW_SQUAD_COMBAT for a in npc_actions) > len(npc_actions) / 2:
        return 'scheme_not_gw'
    states = [e.get('sm_target_state') or e.get('state') for e in run if isinstance(e.get('sm_target_state') or e.get('state'), str)]
    if states and sum(not is_fire_state(s) for s in states) > len(states) / 2:
        return 'state_not_fire'
    dir_ok = [e.get('sm_dir_ok') for e in run if isinstance(e.get('sm_dir_ok'), bool)]
    if dir_ok and dir_ok.count(False) > len(dir_ok) / 2:
        return 'state_mgr_direction_not_ready'
    wpn_blocked = sum(
        (e.get('sm_wpn_ok') is False or e.get('weapon_unstrapped') is False or
         e.get('weapon_locked') is True or e.get('sm_locked') is True)
        for e in run
    )
    if wpn_blocked > len(run) / 2:
        return 'state_mgr_weapon_or_locked'
    sm_actions = [e.get('sm_action_id') for e in run if number(e.get('sm_action_id'))]
    if sm_actions and sum(a != SM_OPERATOR_END for a in sm_actions) > len(sm_actions) / 2:
        return 'state_mgr_not_at_end'
    fire1_ready = [e.get('sm_fire1_ready') for e in run if isinstance(e.get('sm_fire1_ready'), bool)]
    if fire1_ready and fire1_ready.count(True) >= len(fire1_ready) / 2:
        return 'engine_fire1_no_shot'
    if sm_actions and sum(a == SM_OPERATOR_END for a in sm_actions) >= len(sm_actions) / 2:
        return 'engine_fire1_no_shot'
    return 'unknown_v6'


def no_shots(run):
    if any(e.get('enemy_id') != run[0].get('enemy_id') or e.get('weapon_id') != run[0].get('weapon_id') for e in run):
        return None
    # Reload or a weapon switch must not be counted as continuing aim.
    if any(b['ammo'] != a['ammo'] for a, b in zip(run, run[1:])):
        return None
    reposition_roles = ('move', 'cover', 'hold', 'deploy')
    reposition_states = ('assault', 'sprint', 'rush', 'sneak_run', 'raid')
    reposition_samples = sum(
        e.get('role') in reposition_roles
        and (e.get('sm_target_state') or e.get('state')) in reposition_states
        and e.get('gw_vid') is not None
        and e.get('gw_vid') != e.get('level_vertex_id')
        for e in run
    )
    if reposition_samples * 2 >= len(run):
        p0, p1 = position(run[0].get('pos')), position(run[-1].get('pos'))
        if p0 is not None and p1 is not None and distance(p0, p1) >= 1.5:
            return None
    if run[-1]['t_ms'] - run[0]['t_ms'] < STALL_WINDOW_8S_MS:
        unstrap_completed = run[-1].get('weapon_unstrapped') is True
        justified = sum(
            (unstrap_completed and e.get('weapon_unstrapped') is False)
            or (
                e.get('role') in reposition_roles
                and (e.get('sm_target_state') or e.get('state')) in reposition_states
                and e.get('gw_vid') is not None
                and e.get('gw_vid') != e.get('level_vertex_id')
            )
            or (e.get('gw_safe_lane') is False or e.get('npc_action_id') == ACT_RX_FF)
            or (number(e.get('enemy_static_bullet_block_m')) and e.get('enemy_static_bullet_block_m') >= 0)
            for e in run
        )
        if justified * 4 >= len(run) * 3:
            return None
    probes = [e.get('enemy_static_bullet_block_m') for e in run]
    valid = [v for v in probes if number(v)]
    blocked = sum(v >= 0 for v in valid)
    cause = classify_fire_stall(run, valid, blocked)
    return {
        'enemy_id': run[0]['enemy_id'],
        'weapon_id': run[0]['weapon_id'],
        'cause': cause,
        'dominant_state': _dominant([e.get('sm_target_state') or e.get('state') for e in run]),
        'dominant_npc_action_id': _dominant([e.get('npc_action_id') for e in run]),
        'dominant_sm_action_id': _dominant([e.get('sm_action_id') for e in run]),
        'dominant_role': _dominant([e.get('role') for e in run]),
        'gw_fire_target_id': _dominant([e.get('gw_fire_target_id') for e in run]),
        'static_probe': {
            'valid': len(valid), 'blocked': blocked, 'clear': len(valid) - blocked,
            'unavailable': len(probes) - len(valid),
        },
        'note': 'Observed own sight with no magazine change; clear muzzle line is not established.',
    }


def parse_lines(lines):
    events, issues = [], []
    last_t = -1
    for line_no, line in enumerate(lines, 1):
        if not line.strip():
            continue
        try:
            event = json.loads(line)
        except (ValueError, TypeError) as exc:
            issues.append(f'line {line_no}: invalid JSON: {exc}')
            continue
        if not isinstance(event, dict) or event.get('event') not in EVENTS:
            issues.append(f'line {line_no}: invalid or unknown event')
            continue
        t = event.get('t_ms')
        if not number(t) or t < 0:
            issues.append(f'line {line_no}: missing or invalid t_ms')
            continue
        if t < last_t:
            issues.append(f'line {line_no}: timestamps went backwards')
        last_t = t
        if event['event'] == 'sample' and event.get('id') is None:
            issues.append(f'line {line_no}: sample requires id')
            continue
        if event['event'] == 'sample' and event.get('pos') is not None and position(event.get('pos')) is None:
            issues.append(f'line {line_no}: position must be finite xyz when present')
            continue
        events.append(event)
    return events, issues


NON_SKIRMISH_OPS_MODES = (
    'orders-lifecycle', 'pda-ops', 'pda-saveload-ops', 'alife-transition-ops', 'micro-episodes',
)


def parse_console_log(path: Path | list[Path] | None) -> dict | None:
    if path is None:
        return None
    paths = [path] if isinstance(path, Path) else [p for p in path if p is not None]
    existing = [p for p in paths if p.is_file()]
    if not existing:
        return None
    error_lines = []
    error_count = 0
    tags = ('gw_squad_combat', 'gw_squad_tactics', 'gw_smart_cover', 'squad_order', 'native_battle_qa')
    gw_stats = {tag: 0 for tag in tags}
    gw_stats.update({'fire_recovery': 0, 'cease': 0})
    for log_path in existing:
        with log_path.open('r', encoding='utf-8', errors='replace') as stream:
            for line_no, raw in enumerate(stream, 1):
                line = raw.rstrip('\r\n')
                if any(pat in line for pat in LUA_ERROR_PATTERNS):
                    error_count += 1
                    if len(error_lines) < 20:
                        error_lines.append(f'{log_path.name}:L{line_no}: {line[:220]}')
                for tag in tags:
                    if f'[{tag}]' in line:
                        gw_stats[tag] += 1
                if 'fire_recovery' in line:
                    gw_stats['fire_recovery'] += 1
                if 'cease_gw_fire' in line or 'cease fire' in line.lower():
                    gw_stats['cease'] += 1
    return {
        'path': str(existing[-1]),
        'paths': [str(p) for p in existing],
        'lua_errors': {'count': error_count, 'samples': error_lines},
        'gw_log_stats': gw_stats,
    }


def in_region(point, minimum, maximum):
    return point is not None and all(lo <= value <= hi for value, lo, hi in zip(point, minimum, maximum))


def map_coverage(start, sample_events, opponent_hits):
    """Summarize optional inclusive XYZ regions from recorded positions."""
    supplied_regions = start.get('scene_regions')
    if not isinstance(supplied_regions, dict):
        return {}
    regions = {}
    for name, bounds in supplied_regions.items():
        if not isinstance(name, str) or not name.strip() or not isinstance(bounds, dict):
            continue
        minimum, maximum = position(bounds.get('min')), position(bounds.get('max'))
        if minimum is not None and maximum is not None and all(lo <= hi for lo, hi in zip(minimum, maximum)):
            regions[name] = (minimum, maximum)
    if not regions:
        return {}

    sides = ('attacker', 'defender')
    samples = [(e, point) for e in sample_events
               if e.get('side') in sides and e.get('online') is True and e.get('alive') is True
               and (point := position(e.get('pos'))) is not None]
    hit_positions = [(e, position(e.get('victim_pos')), position(e.get('attacker_pos'))) for e in opponent_hits]
    coverage = {}
    for name, (minimum, maximum) in sorted(regions.items()):
        visits = [(e, point[1]) for e, point in samples if in_region(point, minimum, maximum)]
        reached = {side: sorted({str(e['id']) for e, _ in visits if e['side'] == side}) for side in sides}
        times = [e['t_ms'] for e, _ in visits]
        heights = [height for _, height in visits]
        either_inside, both_inside, hit_objectives = 0, 0, set()
        for event, victim, attacker in hit_positions:
            victim_inside = in_region(victim, minimum, maximum)
            attacker_inside = in_region(attacker, minimum, maximum)
            if victim_inside or attacker_inside:
                either_inside += 1
                objective = event.get('objective_id')
                if type(objective) in (int, str):
                    hit_objectives.add(str(objective))
            both_inside += victim_inside and attacker_inside
        coverage[name] = {
            'bounds': {corner: dict(zip(('x', 'y', 'z'), point)) for corner, point in (('min', minimum), ('max', maximum))},
            'online_live_samples': len(visits),
            'unique_npcs_by_side': {side: len(ids) for side, ids in reached.items()},
            'reached_ids_by_side': reached,
            'first_ms': min(times, default=None),
            'last_ms': max(times, default=None),
            'height_y_range_m': [min(heights), max(heights)] if heights else None,
            'selected_opponent_hits_either_inside': either_inside,
            'selected_opponent_hits_both_inside': both_inside,
            'hit_objective_ids': sorted(hit_objectives),
        }
    return {
        'regions': coverage,
        'selected_opponent_hits_with_positions': sum(v is not None or a is not None for _, v, a in hit_positions),
        'selected_opponent_hits_with_both_positions': sum(v is not None and a is not None for _, v, a in hit_positions),
    }


def gate_transit(by_id, opponent_hits, regions, config):
    names = (config['approach'], config['threshold'], config['interior'], *config['lanes'])
    if any(name not in regions for name in names):
        return None
    bounds = {name: (position(regions[name]['bounds']['min']), position(regions[name]['bounds']['max']))
              for name in names}

    def inside(point, name):
        return in_region(point, *bounds[name])

    approaches, thresholds = set(), set()
    crossings = {}
    lanes_at = defaultdict(set)
    lane_visitors = {lane: set() for lane in config['lanes']}
    max_dwell_ms = 0
    for ident, samples in by_id.items():
        gate_entered_ms = dwell_start = prev_sample_ms = None
        for e in samples:
            point, t = position(e.get('pos')), e['t_ms']
            live = e.get('side') == 'attacker' and e.get('online') is True and e.get('alive') is True
            if (not live or point is None or
                    (prev_sample_ms is not None and t - prev_sample_ms > MAX_GAP_MS)):
                gate_entered_ms = dwell_start = None
            if not live or point is None:
                prev_sample_ms = None
                continue
            prev_sample_ms = t
            if inside(point, config['approach']):
                approaches.add(ident)
                gate_entered_ms = None
            if inside(point, config['threshold']) and ident in approaches:
                thresholds.add(ident)
                if gate_entered_ms is None:
                    gate_entered_ms = t
                if dwell_start is None:
                    dwell_start = t
                max_dwell_ms = max(max_dwell_ms, t - dwell_start)
            else:
                dwell_start = None
            if (ident not in crossings and gate_entered_ms is not None and t > gate_entered_ms and
                    inside(point, config['interior'])):
                crossings[ident] = {
                    'squad_id': e.get('squad_id'), 'gate_ms': gate_entered_ms,
                    'interior_ms': t, 'transit_ms': t - gate_entered_ms,
                }
            if ident in crossings:
                for lane in config['lanes']:
                    if inside(point, lane):
                        lanes_at[t].add(lane)
                        lane_visitors[lane].add(ident)
                        break

    hits_inside = 0
    for e in opponent_hits:
        crossing = crossings.get(str(e.get('attacker_id')))
        if (crossing and e['t_ms'] >= crossing['interior_ms'] and
                inside(position(e.get('attacker_pos')), config['interior'])):
            hits_inside += 1
    return {
        'approaching_attackers': len(approaches),
        'threshold_attackers': len(thresholds),
        'crossings': crossings,
        'crossing_squads': len({c['squad_id'] for c in crossings.values() if c['squad_id'] is not None}),
        'max_threshold_dwell_ms': max_dwell_ms,
        'simultaneous_lanes': max(map(len, lanes_at.values()), default=0),
        'lane_visitors': {name: sorted(ids) for name, ids in lane_visitors.items()},
        'opponent_hits_from_inside': hits_inside,
    }


def reinforcement_evidence(events, opponent_hits, scene_regions=None):
    phase_names = ('triggered', 'spawned', 'ordered', 'contact', 'stopped')
    phases = {event['phase']: (index, event) for index, event in enumerate(events)
              if event['event'] == 'reinforcement' and event.get('phase') in phase_names}
    trigger_index, trigger = phases.get('triggered', (-1, {}))
    spawn_index, spawned = phases.get('spawned', (-1, {}))
    order_index, ordered = phases.get('ordered', (-1, {}))
    contact_index, marked_contact = phases.get('contact', (-1, {}))
    squad_id = spawned.get('squad_id')
    roster = spawned.get('member_ids')
    members = {str(ident) for ident in roster if number(ident)} if isinstance(roster, list) else set()
    trigger_ms, spawn_ms, order_ms = (row.get('t_ms') for row in (trigger, spawned, ordered))
    delay = trigger.get('delay_ms')
    hit_ids = {id(hit) for hit in opponent_hits}
    indexed_hits = [(i, event) for i, event in enumerate(events) if id(event) in hit_ids]
    trigger_observed = any(trigger_index < i < spawn_index and hit.get('attacker_id') == trigger.get('attacker_id') and
                           hit.get('id') == trigger.get('victim_id') for i, hit in indexed_hits)
    valid_order = (0 <= trigger_index < spawn_index < order_index and
                   all(number(value) for value in (squad_id, trigger_ms, spawn_ms, order_ms, delay)) and
                   0 <= delay <= spawn_ms - trigger_ms and spawn_ms <= order_ms and ordered.get('squad_id') == squad_id and
                   any(event['event'] == 'order' and event.get('target_kind') in ('point', 'squad') and
                       event.get('squad_id') == squad_id and event.get('accepted') is True and
                       isinstance(event.get('player_order'), bool) for event in events[spawn_index + 1:order_index]))
    contact = [(i, hit) for i, hit in indexed_hits if valid_order and i > order_index and
               (str(hit.get('id')) in members or str(hit.get('attacker_id')) in members)]
    first_index, first_hit = contact[0] if contact else (-1, {})
    marked = (order_index < contact_index < first_index and marked_contact.get('squad_id') == squad_id and
              marked_contact.get('attacker_id') == first_hit.get('attacker_id') and
              marked_contact.get('victim_id') == first_hit.get('id'))
    alive = marked_contact.get('initial_alive') if marked else None
    overlap = isinstance(alive, dict) and all(number(alive.get(side)) and alive[side] > 0 for side in ('attacker', 'defender'))
    regions_entered = set()
    region_hits = {}
    if isinstance(scene_regions, dict) and members:
        parsed_regions = {}
        for rname, bounds in scene_regions.items():
            if isinstance(rname, str) and isinstance(bounds, dict):
                mn, mx = position(bounds.get('min')), position(bounds.get('max'))
                if mn is not None and mx is not None:
                    parsed_regions[rname] = (mn, mx)
        if parsed_regions:
            for ev in events:
                if ev.get('event') == 'sample' and str(ev.get('id')) in members and ev.get('online') is True and ev.get('alive') is True:
                    pt = position(ev.get('pos'))
                    if pt:
                        for rname, (mn, mx) in parsed_regions.items():
                            if in_region(pt, mn, mx):
                                regions_entered.add(rname)
            for _, hit in contact:
                pt = position(hit.get('attacker_pos') if str(hit.get('attacker_id')) in members else hit.get('victim_pos'))
                if pt:
                    for rname, (mn, mx) in parsed_regions.items():
                        if in_region(pt, mn, mx):
                            region_hits[rname] = region_hits.get(rname, 0) + 1
    return {
        'squad_id': squad_id, 'trigger_ms': trigger_ms, 'spawn_ms': spawn_ms, 'order_ms': order_ms,
        'first_contact_ms': first_hit.get('t_ms'),
        'initial_alive_at_order': ordered.get('initial_alive'),
        'initial_alive_at_contact': alive,
        'hits_received': sum(str(hit.get('id')) in members for _, hit in contact),
        'hits_delivered': sum(str(hit.get('attacker_id')) in members for _, hit in contact),
        'observed_contact': bool(contact), 'trigger_hit_verified': trigger_observed,
        'overlapped_initial_battle': overlap,
        'regions_entered': sorted(regions_entered),
        'region_hits': region_hits,
        'failure': phases.get('stopped', (-1, {}))[1].get('reason'),
    }


def circular_spread_deg(bearings):
    if len(bearings) < 2:
        return 0.0
    ordered = sorted(b % 360.0 for b in bearings)
    gaps = [b - a for a, b in zip(ordered, ordered[1:])]
    gaps.append(360.0 + ordered[0] - ordered[-1])
    return round(360.0 - max(gaps), 1)


def _compute_squad_contacts(sample_events, opponent_hits, by_id, order_events=()):
    target_pts = []
    for e in sample_events:
        if e.get('side') == 'defender' and e.get('online') is True and e.get('alive') is True:
            pt = position(e.get('pos'))
            if pt:
                target_pts.append(pt)
    if target_pts:
        cx = sum(p[0] for p in target_pts) / len(target_pts)
        cz = sum(p[2] for p in target_pts) / len(target_pts)
    else:
        cx, cz = None, None

    npc_squad = {}
    for ident, samples in by_id.items():
        if samples and samples[-1].get('side') == 'attacker' and samples[-1].get('squad_id') is not None:
            npc_squad[ident] = str(samples[-1]['squad_id'])

    followed_squads = set()
    attack_since_by_squad = {}
    follow_split_ms = None
    for e in order_events:
        if e.get('accepted', True) is True and e.get('squad_id') is not None and number(e.get('t_ms')):
            sq_key = str(e['squad_id'])
            act = e.get('pda_action')
            if act == 'follow':
                followed_squads.add(sq_key)
            elif act in ('attack', 'pda:packed:attack'):
                attack_since_by_squad[sq_key] = e['t_ms']
                if sq_key in followed_squads:
                    follow_split_ms = e['t_ms'] if follow_split_ms is None else max(follow_split_ms, e['t_ms'])

    squad_stats = {}
    first_pos_by_squad = {}
    first_contact_post = {}
    first_shot_post = {}
    engaged_pts_by_squad = {}
    maneuver_pts_by_squad = {}
    for e in sample_events:
        if e.get('side') != 'attacker' or e.get('squad_id') is None:
            continue
        sq = str(e['squad_id'])
        attack_since = attack_since_by_squad.get(sq, 0)
        row = squad_stats.setdefault(sq, {
            'squad_id': e['squad_id'],
            'first_sample_pos': None,
            'first_shot_pos': None,
            'first_shot_ms': None,
            'first_contact_ms': None,
            'first_contact_pos': None,
            'rounds_observed': 0,
            'opponent_hits_delivered': 0,
            'saw_enemy': False,
            'bearing_deg': None,
            'engaged_bearing_deg': None,
            'maneuver_bearing_deg': None,
        })
        pt = position(e.get('pos')) if e.get('online') is True and e.get('alive') is True else None
        if pt and sq not in first_pos_by_squad:
            first_pos_by_squad[sq] = pt
            row['first_sample_pos'] = {'x': round(pt[0], 2), 'y': round(pt[1], 2), 'z': round(pt[2], 2)}
        if e.get('see_enemy') is True:
            row['saw_enemy'] = True
            if row['first_contact_ms'] is None:
                row['first_contact_ms'] = e['t_ms']
                if pt:
                    row['first_contact_pos'] = {'x': round(pt[0], 2), 'y': round(pt[1], 2), 'z': round(pt[2], 2)}
            if pt and e['t_ms'] >= attack_since and sq not in first_contact_post:
                first_contact_post[sq] = (e['t_ms'], {'x': round(pt[0], 2), 'y': round(pt[1], 2), 'z': round(pt[2], 2)})

    for ident, samples in by_id.items():
        sq = npc_squad.get(ident)
        if not (sq and sq in squad_stats):
            continue
        row = squad_stats[sq]
        attack_since = attack_since_by_squad.get(sq, 0)
        for a, b in zip(samples, samples[1:]):
            dt = b['t_ms'] - a['t_ms']
            if dt <= 0 or dt > MAX_GAP_MS or a.get('online') is False or b.get('online') is False:
                continue
            if a.get('weapon_id') is not None and a.get('weapon_id') == b.get('weapon_id') and \
               number(a.get('ammo')) and number(b.get('ammo')) and 0 <= b['ammo'] < a['ammo'] and \
               reload_state(a.get('weapon_state')) is False and reload_state(b.get('weapon_state')) is False:
                pt = position(a.get('pos')) or position(b.get('pos'))
                if pt:
                    if row['first_shot_ms'] is None or a['t_ms'] < row['first_shot_ms']:
                        row['first_shot_ms'] = a['t_ms']
                        row['first_shot_pos'] = {'x': round(pt[0], 2), 'y': round(pt[1], 2), 'z': round(pt[2], 2)}
                    if a['t_ms'] >= attack_since:
                        engaged_pts_by_squad.setdefault(sq, []).append(pt)
                        prev_post = first_shot_post.get(sq)
                        if prev_post is None or a['t_ms'] < prev_post[0]:
                            first_shot_post[sq] = (a['t_ms'], {'x': round(pt[0], 2), 'y': round(pt[1], 2), 'z': round(pt[2], 2)})
                    if follow_split_ms is not None and a['t_ms'] >= follow_split_ms + 15000:
                        maneuver_pts_by_squad.setdefault(sq, []).append(pt)

    for hit in opponent_hits:
        atk = str(hit.get('attacker_id'))
        sq = npc_squad.get(atk)
        if sq and sq in squad_stats:
            row = squad_stats[sq]
            attack_since = attack_since_by_squad.get(sq, 0)
            row['opponent_hits_delivered'] += 1
            apt = position(hit.get('attacker_pos'))
            if row['first_contact_ms'] is None or hit['t_ms'] < row['first_contact_ms']:
                row['first_contact_ms'] = hit['t_ms']
                if apt:
                    row['first_contact_pos'] = {'x': round(apt[0], 2), 'y': round(apt[1], 2), 'z': round(apt[2], 2)}
            if apt and hit['t_ms'] >= attack_since:
                engaged_pts_by_squad.setdefault(sq, []).append(apt)
                prev_c = first_contact_post.get(sq)
                if prev_c is None or hit['t_ms'] < prev_c[0]:
                    first_contact_post[sq] = (hit['t_ms'], {'x': round(apt[0], 2), 'y': round(apt[1], 2), 'z': round(apt[2], 2)})
            if apt and follow_split_ms is not None and hit['t_ms'] >= follow_split_ms + 15000:
                maneuver_pts_by_squad.setdefault(sq, []).append(apt)

    for sq, row in squad_stats.items():
        if sq in first_contact_post:
            row['first_contact_ms'], row['first_contact_pos'] = first_contact_post[sq]
        if sq in first_shot_post:
            row['first_shot_ms'], row['first_shot_pos'] = first_shot_post[sq]

    # Add per-squad rounds
    return squad_stats, first_pos_by_squad, engaged_pts_by_squad, maneuver_pts_by_squad, cx, cz


def evaluate_assertions(assertions, *, result_verdict, battle_evidence, fire_stall_summary_8s,
                        unoccluded_fire_stalls_8s, unoccluded_fire_stalls_5s,
                        shooter_ratio, blind_pacing_npcs, per_npc, map_cov,
                        reinforcement, squad_contact_summary, order_checks,
                        lua_error_count, passive_alert_npcs=0, by_id=None, summary=None,
                        run_mode=None, in_smart_cover_alive_ms=0, max_frame_dt_ms=None, gate=None):
    checks = []

    def check(name, passed, actual, expected):
        checks.append({'name': name, 'passed': bool(passed), 'actual': actual, 'expected': expected})

    if isinstance(assertions, dict) and assertions:
        if 'max_same_side_hits' in assertions:
            exp = assertions['max_same_side_hits']
            act = battle_evidence['same_side_hits']
            check('max_same_side_hits', act <= exp, act, f'<= {exp}')
        if 'max_external_hits' in assertions:
            exp = assertions['max_external_hits']
            act = battle_evidence['external_hits']
            check('max_external_hits', act <= exp, act, f'<= {exp}')
        if 'max_fire_stall_8s' in assertions:
            exp = assertions['max_fire_stall_8s']
            act = unoccluded_fire_stalls_8s
            check('max_fire_stall_8s', act <= exp, act, f'<= {exp}')
        if 'min_shooter_ratio' in assertions:
            exp = assertions['min_shooter_ratio']
            check('min_shooter_ratio', shooter_ratio is not None and shooter_ratio >= exp, shooter_ratio, f'>= {exp}')
        if 'max_blind_pacing_npcs' in assertions:
            exp = assertions['max_blind_pacing_npcs']
            check('max_blind_pacing_npcs', blind_pacing_npcs <= exp, blind_pacing_npcs, f'<= {exp}')
        if 'max_passive_alert_npcs' in assertions:
            exp = assertions['max_passive_alert_npcs']
            check('max_passive_alert_npcs', passive_alert_npcs <= exp, passive_alert_npcs, f'<= {exp}')
        if assertions.get('forbid_total_attacker_wipeout') is True:
            attackers = [n for n in per_npc if n.get('side') == 'attacker']
            survivors = []
            for n in attackers:
                s_list = (by_id or {}).get(str(n['id']), [])
                last_alive = next((s.get('alive') for s in reversed(s_list) if s.get('alive') is not None), None)
                if n.get('death_events', 0) == 0 and last_alive is not False:
                    survivors.append(n['id'])
            check('forbid_total_attacker_wipeout', len(attackers) > 0 and len(survivors) > 0,
                  f'{len(survivors)}/{len(attackers)} alive', '>= 1 attacker alive')
        if 'max_walking_suspects' in assertions:
            exp = assertions['max_walking_suspects']
            act = sum(len(n['walking_in_place_suspects']) for n in per_npc)
            check('max_walking_suspects', act <= exp, act, f'<= {exp}')
        if 'max_lua_errors' in assertions:
            exp = assertions['max_lua_errors']
            act = lua_error_count if lua_error_count is not None else 0
            check('max_lua_errors', act <= exp, act, f'<= {exp}')
        if 'min_smart_cover_ms' in assertions:
            exp = assertions['min_smart_cover_ms']
            check('min_smart_cover_ms', in_smart_cover_alive_ms >= exp, in_smart_cover_alive_ms, f'>= {exp}')
        if 'max_frame_dt_ms' in assertions:
            exp = assertions['max_frame_dt_ms']
            check('max_frame_dt_ms', max_frame_dt_ms is not None and max_frame_dt_ms <= exp, max_frame_dt_ms, f'<= {exp}')
        if 'max_defender_objective_dist_m' in assertions:
            exp = assertions['max_defender_objective_dist_m']
            worst = None
            worst_limit = exp
            for n in per_npc:
                if n.get('side') != 'defender' or not number(n.get('max_distance_to_objective_m')):
                    continue
                d_max = n['max_distance_to_objective_m']
                d_init = n.get('initial_distance_to_objective_m')
                eff_limit = max(exp, (d_init + 6.0) if number(d_init) else exp)
                margin = d_max - eff_limit
                if worst is None or margin > (worst - worst_limit):
                    worst, worst_limit = d_max, round(eff_limit, 2)
            act = round(worst, 2) if worst is not None else None
            check('max_defender_objective_dist_m', act is not None and act <= worst_limit, act, f'<= {worst_limit}')
        if assertions.get('require_reinforcement_overlap') is True:
            act = bool(reinforcement and reinforcement.get('trigger_hit_verified') and reinforcement.get('overlapped_initial_battle'))
            check('require_reinforcement_overlap', act, act, True)
        if isinstance(assertions.get('min_region_attackers'), dict):
            regions = map_cov.get('regions', {})
            for rname, exp in assertions['min_region_attackers'].items():
                act = regions.get(rname, {}).get('unique_npcs_by_side', {}).get('attacker', 0)
                check(f'min_region_attackers:{rname}', act >= exp, act, f'>= {exp}')
        if isinstance(assertions.get('min_region_hits_either'), dict):
            regions = map_cov.get('regions', {})
            for rname, exp in assertions['min_region_hits_either'].items():
                act = regions.get(rname, {}).get('selected_opponent_hits_either_inside', 0)
                check(f'min_region_hits_either:{rname}', act >= exp, act, f'>= {exp}')
        gate_config = assertions.get('gate_transit')
        if gate_config:
            check('gate_transit:regions', gate is not None, gate is not None, True)
            if gate is not None:
                for label, actual, bound in (
                    ('attackers', len(gate['crossings']), 'min_attackers'),
                    ('squads', gate['crossing_squads'], 'min_squads'),
                    ('simultaneous_lanes', gate['simultaneous_lanes'], 'min_simultaneous_lanes'),
                    ('opponent_hits_from_inside', gate['opponent_hits_from_inside'], 'min_hits_from_inside'),
                ):
                    minimum = gate_config[bound]
                    check(f'gate_transit:{label}', actual >= minimum, actual, f'>= {minimum}')
                maximum = gate_config['max_threshold_dwell_ms']
                dwell = gate['max_threshold_dwell_ms']
                check('gate_transit:threshold_dwell_ms', dwell <= maximum, dwell, f'<= {maximum}')
        if 'min_attacking_squads_contact' in assertions:
            exp = assertions['min_attacking_squads_contact']
            act = squad_contact_summary.get('attacking_squads_contact', 0)
            check('min_attacking_squads_contact', act >= exp, act, f'>= {exp}')
        if 'min_contact_bearing_spread_deg' in assertions:
            exp = assertions['min_contact_bearing_spread_deg']
            act = squad_contact_summary.get('contact_bearing_spread_deg')
            check('min_contact_bearing_spread_deg', act is not None and act >= exp, act, f'>= {exp}')
        has_required_checks = 'required_order_checks' in assertions
        if assertions.get('require_all_order_checks_pass') is True or has_required_checks:
            total = len(order_checks)
            passed = sum(c.get('passed') is True for c in order_checks)
            check('require_all_order_checks_pass', total > 0 and passed == total,
                  f'{passed}/{total}', 'all pass')
            if has_required_checks:
                required = assertions['required_order_checks']
                # Lua emits several checks in one tick, so use event order even when timestamps tie.
                observed = [c['name'] for c in order_checks if c['name'] in required] if isinstance(required, list) else []
                check('required_order_checks', bool(observed) and observed == required, observed, required)
                for name, expected in (('order_checks_total', total), ('order_checks_passed', passed)):
                    actual = (summary or {}).get(name)
                    check(name, type(actual) is int and actual == expected, actual, expected)

    if result_verdict == 'ERROR':
        return 'ERROR', checks
    if result_verdict != 'EXERCISED':
        return 'INCONCLUSIVE', checks
    if any(not c['passed'] for c in checks):
        return 'FAIL', checks
    # Advisory warnings even when all explicit assertions pass (or none were supplied)
    walking = sum(len(n['walking_in_place_suspects']) for n in per_npc)
    if (battle_evidence['same_side_hits'] > 0 or unoccluded_fire_stalls_8s > 0 or
            (run_mode not in NON_SKIRMISH_OPS_MODES and unoccluded_fire_stalls_5s > 0) or
            blind_pacing_npcs > 0 or walking > 0 or
            (lua_error_count or 0) > 0):
        return 'WARN', checks
    return 'PASS', checks


def analyze(events, issues=None, sentinel=None, sentinel_issue=None, console_log=None, assertions=None):
    issues = list(issues or [])
    if sentinel_issue:
        issues.append(sentinel_issue)
    counts = Counter(e['event'] for e in events)
    summaries = [e for e in events if e['event'] == 'summary']
    starts = [e for e in events if e['event'] == 'run_start']
    if len(starts) != 1:
        issues.append(f'expected one run_start, got {len(starts)}')
    if len(summaries) != 1:
        issues.append(f'expected one summary, got {len(summaries)}')
    if summaries and events[-1] is not summaries[-1]:
        issues.append('summary is not the last event')
    declared = summaries[-1] if summaries else None
    if declared and declared.get('verdict') not in {'EXERCISED', 'INCONCLUSIVE', 'ERROR'}:
        issues.append('summary verdict is missing or invalid')
    if starts and declared and starts[0].get('run_id') is not None and declared.get('run_id') is not None and \
       starts[0]['run_id'] != declared['run_id']:
        issues.append('run_start and event summary run_id disagree')
    if sentinel is not None:
        if not isinstance(sentinel, dict):
            issues.append('sentinel is not a JSON object')
        elif declared:
            if sentinel.get('verdict') != declared.get('verdict'):
                issues.append('sentinel and event summary verdict disagree')
            if sentinel.get('run_id') is not None and declared.get('run_id') is not None and \
               sentinel['run_id'] != declared['run_id']:
                issues.append('sentinel and event summary run_id disagree')
    mapping = movement_mapping(starts[0]) if starts else None
    sample_events = [e for e in events if e['event'] == 'sample']
    by_id = defaultdict(list)
    for e in sample_events:
        by_id[str(e['id'])].append(e)
    wounded_at = {(str(e['id']), e['t_ms']) for e in sample_events if e.get('wounded') is True}
    coverage = {field: sum(e.get(field) is not None for e in sample_events) for field in FIELDS}

    per_npc, total_rounds, total_health, sample_gaps = [], 0, 0.0, 0
    rounds_by_squad = Counter()
    fire_stall_causes_5s = Counter()
    fire_stall_causes_8s = Counter()
    unoccluded_fire_stalls_5s = 0
    unoccluded_fire_stalls_8s = 0
    blind_pacing_npcs = 0
    passive_alert_npcs = 0

    run_mode = starts[0].get('mode') if starts else (declared.get('mode') if declared else None)
    for ident, samples in sorted(by_id.items()):
        rounds, damage, path, active_ms, see_enemy_ms, cover_ms, gaps = 0, 0.0, 0.0, 0, 0, 0, 0
        observed_live_ms = 0
        anchor_changes = 0
        prev_anchor = None
        first_live_pos, last_live_pos = None, None
        first_combat_pos, last_combat_pos = None, None
        combat_path = 0.0
        active_samples = 0
        camper_active_samples = 0
        role_active_samples = 0
        init_obj_dist = None
        max_obj_dist = None
        for idx_s, s_ev in enumerate(samples):
            if s_ev.get('online') is True and s_ev.get('alive') is True:
                p_live = position(s_ev.get('pos'))
                in_combat = (s_ev.get('enemy_id') is not None or s_ev.get('role') is not None or
                             s_ev.get('see_enemy') is True)
                if p_live is not None:
                    if first_live_pos is None:
                        first_live_pos = p_live
                    last_live_pos = p_live
                    if in_combat:
                        if first_combat_pos is None:
                            first_combat_pos = p_live
                        last_combat_pos = p_live
                if s_ev.get('see_enemy') is True or s_ev.get('enemy_id') is not None:
                    active_samples += 1
                    if s_ev.get('active_scheme') == 'camper':
                        camper_active_samples += 1
                    if s_ev.get('role') is not None:
                        role_active_samples += 1
                anc = s_ev.get('gw_anchor')
                if anc is not None:
                    if prev_anchor is not None and anc != prev_anchor:
                        anchor_changes += 1
                    prev_anchor = anc
                d_obj = s_ev.get('distance_to_objective')
                if number(d_obj):
                    if init_obj_dist is None:
                        init_obj_dist = d_obj
                    if max_obj_dist is None or d_obj > max_obj_dist:
                        max_obj_dist = d_obj

        for a, b in zip(samples, samples[1:]):
            dt = b['t_ms'] - a['t_ms']
            pa, pb = position(a.get('pos')), position(b.get('pos'))
            if dt <= 0 or dt > MAX_GAP_MS or pa is None or pb is None or a.get('online') is False or b.get('online') is False:
                gaps += 1
                continue
            observed_live_ms += dt
            step_dist = distance(pa, pb)
            path += step_dist
            if (a.get('enemy_id') is not None or a.get('role') is not None or a.get('see_enemy') is True) and \
               (b.get('enemy_id') is not None or b.get('role') is not None or b.get('see_enemy') is True):
                combat_path += step_dist
            if a.get('alive') is True and (a.get('see_enemy') is True or a.get('enemy_id') is not None):
                active_ms += dt
            if a.get('alive') is True and a.get('see_enemy') is True:
                see_enemy_ms += dt
            if a.get('alive') is True and a.get('in_smart_cover') is True:
                cover_ms += dt
            if a.get('weapon_id') is not None and a.get('weapon_id') == b.get('weapon_id') and \
               number(a.get('ammo')) and number(b.get('ammo')) and 0 <= b['ammo'] < a['ammo'] and \
               reload_state(a.get('weapon_state')) is False and reload_state(b.get('weapon_state')) is False:
                rounds += a['ammo'] - b['ammo']
            if number(a.get('health')) and number(b.get('health')) and b['health'] < a['health']:
                # Stalker death may publish -1 as a sentinel, not an extra full health bar.
                damage += max(0.0, min(1.0, a['health'])) - max(0.0, min(1.0, b['health']))
        total_rounds += rounds
        total_health += damage
        sample_gaps += gaps
        if samples[-1].get('squad_id') is not None:
            rounds_by_squad[str(samples[-1]['squad_id'])] += rounds

        stalls_5s = spans(samples, lambda s: idle_condition(s, wounded_at), duration=WINDOW_MS, extra=no_shots)
        stalls_8s = spans(samples, lambda s: idle_condition(s, wounded_at), duration=STALL_WINDOW_8S_MS, extra=no_shots)
        for st in stalls_5s:
            fire_stall_causes_5s[st['cause']] += 1
            if st['cause'] not in ('static_occluded', 'safe_lane_blocked'):
                unoccluded_fire_stalls_5s += 1
        for st in stalls_8s:
            fire_stall_causes_8s[st['cause']] += 1
            if st['cause'] not in ('static_occluded', 'safe_lane_blocked'):
                unoccluded_fire_stalls_8s += 1

        anchor_churn_per_10s = round(anchor_changes / (observed_live_ms / 10000.0), 3) if observed_live_ms > 0 else 0.0
        net_disp = distance(first_live_pos, last_live_pos) if (first_live_pos and last_live_pos) else None
        combat_net_disp = distance(first_combat_pos, last_combat_pos) if (first_combat_pos and last_combat_pos) else None
        is_stationary_camper = active_samples > 0 and camper_active_samples > active_samples * 0.5 and role_active_samples == 0
        is_blind_pacing = (run_mode not in NON_SKIRMISH_OPS_MODES) and (
            (samples[-1].get('side') == 'defender' and active_ms == 0 and path >= 25.0 and
             (anchor_churn_per_10s >= 1.0 or (net_disp is not None and path >= max(40.0, net_disp * 2.0))))
            or (active_ms >= 25000 and rounds == 0 and see_enemy_ms < 1000 and
                combat_net_disp is not None and combat_path >= max(55.0, combat_net_disp * 3.0) and
                ((samples[-1].get('side') == 'defender' and anchor_churn_per_10s >= 1.5) or
                 anchor_churn_per_10s >= 2.2))
        )
        if is_blind_pacing:
            blind_pacing_npcs += 1
        is_passive_alert = (
            not is_stationary_camper and
            active_ms >= 35000 and see_enemy_ms == 0 and rounds == 0 and damage == 0 and path < 2.0
        )
        if is_passive_alert:
            passive_alert_npcs += 1

        per_npc.append({
            'id': ident, 'squad_id': samples[-1].get('squad_id'), 'side': samples[-1].get('side'),
            'samples': len(samples), 'first_ms': samples[0]['t_ms'], 'last_ms': samples[-1]['t_ms'],
            'active_enemy_ms': active_ms, 'see_enemy_ms': see_enemy_ms, 'rounds_observed': rounds,
            'health_loss_observed': round(damage, 5),
            'death_events': sum(str(e.get('id')) == ident for e in events if e['event'] == 'death'),
            'in_smart_cover_ms': cover_ms, 'path_length_m': round(path, 3), 'sample_gaps': gaps,
            'anchor_changes': anchor_changes, 'anchor_churn_per_10s': anchor_churn_per_10s,
            'blind_pacing': is_blind_pacing, 'passive_alert': is_passive_alert,
            'initial_distance_to_objective_m': round(init_obj_dist, 2) if init_obj_dist is not None else None,
            'max_distance_to_objective_m': round(max_obj_dist, 2) if max_obj_dist is not None else None,
            'walking_in_place_suspects': spans(samples, lambda e: path_condition(e, mapping), extra=no_motion),
            'visible_enemy_no_ammo_change': stalls_5s,
            'fire_stalls_8s': stalls_8s,
        })

    synthetic_death_hits = [e for e in events if e['event'] == 'synthetic_death_hit' or
                            e['event'] == 'hit' and e.get('bone') == 'from_death_callback']
    hits = [e for e in events if e['event'] == 'hit' and e.get('bone') != 'from_death_callback' and
            number(e.get('amount')) and e['amount'] > 0]
    sides = {}
    for ident, samples in by_id.items():
        known = {e.get('side') for e in samples if e.get('side') in ('attacker', 'defender')}
        names = {e.get('name') for e in samples if isinstance(e.get('name'), str)}
        if len(known) == 1 and len(names) <= 1:
            sides[ident] = next(iter(known))

    opponent_hits = [e for e in hits if str(e.get('id')) in sides and str(e.get('attacker_id')) in sides and
                     sides[str(e.get('id'))] != sides[str(e.get('attacker_id'))]]
    same_side_list = [e for e in hits if str(e.get('id')) in sides and sides[str(e.get('id'))] == sides.get(str(e.get('attacker_id')))]
    same_side_hits = len(same_side_list)
    same_side_hit_details = [
        {
            't_ms': e.get('t_ms'), 'victim_id': e.get('id'), 'side': e.get('side'),
            'attacker_id': e.get('attacker_id'), 'attacker_name': e.get('attacker_name'),
            'attacker_faction': e.get('attacker_faction'), 'attacker_scheme': e.get('attacker_scheme'),
            'attacker_role': e.get('attacker_role'), 'attacker_state': e.get('attacker_state'),
            'attacker_gw_fire_target_id': e.get('attacker_gw_fire_target_id'),
            'attacker_sm_action_id': e.get('attacker_sm_action_id'),
            'attacker_body_turning': e.get('attacker_body_turning'),
            'attacker_safe_lane': e.get('attacker_safe_lane'),
            'attacker_enemy_id': e.get('attacker_enemy_id'),
            'attacker_victim_relation': e.get('attacker_victim_relation'),
            'distance_m': e.get('distance_m'), 'bone': e.get('bone'), 'amount': e.get('amount'),
        }
        for e in same_side_list
    ]
    external_hits = sum(
        1 for e in hits
        if (e.get('category') == 'external' or
            (e.get('category') is None and e.get('attacker_id') is not None and
             str(e.get('id')) in sides and str(e.get('attacker_id')) not in sides))
    )

    reinforcement = (
        reinforcement_evidence(events, opponent_hits, scene_regions=starts[0].get('scene_regions'))
        if starts and starts[0].get('reinforcement_requested') is True else None
    )
    online_sides = sorted({e.get('side') for e in sample_events if e.get('online') is True and
                           e.get('side') in ('attacker', 'defender')})
    mode = starts[0].get('mode') if starts else (declared.get('mode') if declared else None)
    order_checks = [
        {'name': e.get('name'), 'passed': e.get('passed') is True, 'detail': e.get('detail'), 't_ms': e.get('t_ms')}
        for e in events if e['event'] == 'order_check'
    ]

    if mode in NON_SKIRMISH_OPS_MODES:
        observed_battle = bool(order_checks) and 'attacker' in online_sides
    else:
        observed_battle = total_rounds > 0 and bool(opponent_hits) and set(online_sides) == {'attacker', 'defender'}

    observer_mode = starts[0].get('observer_mode', 'player') if starts else 'unknown'
    actor_targets = sum(e.get('alive') is True and number(e.get('enemy_id')) and e['enemy_id'] == 0 for e in sample_events)
    actor_seen = sum(e.get('see_actor') is True for e in sample_events)
    actor_hits = counts['observer_hit']
    actor_hit_available = bool(declared and declared.get('actor_hit_available') is True)
    observer_actions = declared.get('observer_interventions', 0) if declared else 0
    requested_cameras = [position(e.get('camera')) for e in events if e['event'] == 'observer' and e.get('mode') in ('free_camera', 'free_camera_hidden_body')]
    requested_cameras = [p for p in requested_cameras if p is not None]
    camera_poses = [position(e.get('camera')) for e in events if e['event'] == 'observer_pose']
    camera_confirmed = any(p is not None and distance(p, wanted) < 1 for p in camera_poses for wanted in requested_cameras)
    contaminated = actor_targets > 0 or actor_hits > 0 or observer_actions > 0
    observer_invalid = observer_mode != 'player' and (contaminated or not actor_hit_available) or observer_mode in ('invisible-freecam', 'freecam-cover') and not camera_confirmed
    if issues or (declared and declared.get('verdict') == 'ERROR'):
        result = 'ERROR'
    elif not declared or declared.get('verdict') != 'EXERCISED' or not observed_battle or observer_invalid or \
            (reinforcement is not None and not (reinforcement['trigger_hit_verified'] and
                                               reinforcement['overlapped_initial_battle'])):
        result = 'INCONCLUSIVE'
    else:
        result = 'EXERCISED'

    eligible_fighters = [n for n in per_npc if n['active_enemy_ms'] >= 3000]
    shooters_count = sum(1 for n in eligible_fighters if n['rounds_observed'] > 0)
    shooter_ratio = round(shooters_count / len(eligible_fighters), 3) if eligible_fighters else None

    order_events = [e for e in events if e['event'] == 'order']
    squad_stats, first_pos_by_squad, engaged_pts_by_squad, maneuver_pts_by_squad, cx, cz = _compute_squad_contacts(
        sample_events, opponent_hits, by_id, order_events=order_events
    )
    contact_bearings = []
    engaged_bearings = []
    maneuver_bearings = []
    attacking_squads_contact = 0
    for sq, row in squad_stats.items():
        row['rounds_observed'] = rounds_by_squad.get(sq, 0)
        in_contact = row['opponent_hits_delivered'] > 0 or row['rounds_observed'] > 0
        pt = None
        if row['first_contact_pos']:
            pt = (row['first_contact_pos']['x'], row['first_contact_pos']['y'], row['first_contact_pos']['z'])
        elif row['first_shot_pos']:
            pt = (row['first_shot_pos']['x'], row['first_shot_pos']['y'], row['first_shot_pos']['z'])
        elif sq in first_pos_by_squad:
            pt = first_pos_by_squad[sq]
        if pt is not None and cx is not None and (abs(pt[0] - cx) > 0.5 or abs(pt[2] - cz) > 0.5):
            bearing = round(math.degrees(math.atan2(pt[2] - cz, pt[0] - cx)) % 360.0, 1)
            row['bearing_deg'] = bearing
            if in_contact:
                contact_bearings.append(bearing)
        e_pts = engaged_pts_by_squad.get(sq) or []
        if e_pts and cx is not None:
            ex = sum(p[0] for p in e_pts) / len(e_pts)
            ez = sum(p[2] for p in e_pts) / len(e_pts)
            if abs(ex - cx) > 0.5 or abs(ez - cz) > 0.5:
                eb = round(math.degrees(math.atan2(ez - cz, ex - cx)) % 360.0, 1)
                row['engaged_bearing_deg'] = eb
                if in_contact:
                    engaged_bearings.append(eb)
        m_pts = maneuver_pts_by_squad.get(sq) or []
        if in_contact and len(m_pts) >= 3 and cx is not None:
            mx = sum(p[0] for p in m_pts) / len(m_pts)
            mz = sum(p[2] for p in m_pts) / len(m_pts)
            if abs(mx - cx) > 0.5 or abs(mz - cz) > 0.5:
                mb = round(math.degrees(math.atan2(mz - cz, mx - cx)) % 360.0, 1)
                row['maneuver_bearing_deg'] = mb
                maneuver_bearings.append(mb)
        if in_contact:
            attacking_squads_contact += 1
    spreads = []
    if contact_bearings:
        spreads.append(circular_spread_deg(contact_bearings))
    if engaged_bearings:
        spreads.append(circular_spread_deg(engaged_bearings))
    if len(maneuver_bearings) == attacking_squads_contact and len(maneuver_bearings) >= 2:
        spreads.append(circular_spread_deg(maneuver_bearings))
    squad_contact_summary = {
        'attacking_squads_total': len(squad_stats),
        'attacking_squads_contact': attacking_squads_contact,
        'contact_bearing_spread_deg': max(spreads) if spreads else None,
        'squads': [squad_stats[k] for k in sorted(squad_stats)],
    }

    isolation_events = [e for e in events if e['event'] == 'arena_isolated']
    isolation = {
        'isolated': bool(isolation_events),
        'removed_count': isolation_events[-1].get('removed_count', 0) if isolation_events else 0,
        'skipped_protected': isolation_events[-1].get('skipped_protected', 0) if isolation_events else 0,
        'radius_m': isolation_events[-1].get('radius_m') if isolation_events else (starts[0].get('isolate_radius_m') if starts else None),
    }

    battle_evidence = {
        'rounds_observed': total_rounds, 'positive_hit_events': len(hits),
        'synthetic_death_callbacks': len(synthetic_death_hits),
        'selected_opponent_hits': len(opponent_hits),
        'external_or_unattributed_hits': len(hits) - len(opponent_hits),
        'external_hits': external_hits,
        'same_side_hits': same_side_hits,
        'online_sides_observed': online_sides,
        'health_loss_observed': round(total_health, 5),
        'death_events': counts['death'],
        'both_rounds_and_opponent_hit_observed': observed_battle,
    }
    map_cov = map_coverage(starts[0], sample_events, opponent_hits) if starts else {}
    gate_config = assertions.get('gate_transit') if isinstance(assertions, dict) else None
    gate = gate_transit(by_id, opponent_hits, map_cov.get('regions', {}), gate_config) if gate_config else None
    lua_err_count = console_log['lua_errors']['count'] if console_log else None
    in_smart_cover_alive_ms = sum(n['in_smart_cover_ms'] for n in per_npc)
    open_combat_samples = sum(
        1 for e in sample_events
        if e.get('alive') is True and (e.get('see_enemy') is True or e.get('enemy_id') is not None)
        and e.get('gw_pos_kind') == 'open'
    )
    crouch_open_samples = sum(
        1 for e in sample_events
        if e.get('alive') is True and (e.get('see_enemy') is True or e.get('enemy_id') is not None)
        and e.get('gw_pos_kind') == 'open'
        and (e.get('body_state') == 1 or any(tok in str(e.get('state') or '') for tok in ('hide', 'crouch', 'sneak')))
    )
    crouch_in_open_ratio = round(crouch_open_samples / open_combat_samples, 3) if open_combat_samples else None
    max_frame_dt_ms = (declared or {}).get('max_frame_dt_ms')

    behavior_verdict, assertion_checks = evaluate_assertions(
        assertions,
        result_verdict=result,
        battle_evidence=battle_evidence,
        fire_stall_summary_8s=dict(fire_stall_causes_8s),
        unoccluded_fire_stalls_8s=unoccluded_fire_stalls_8s,
        unoccluded_fire_stalls_5s=unoccluded_fire_stalls_5s,
        shooter_ratio=shooter_ratio,
        blind_pacing_npcs=blind_pacing_npcs,
        passive_alert_npcs=passive_alert_npcs,
        by_id=by_id,
        per_npc=per_npc,
        map_cov=map_cov,
        reinforcement=reinforcement,
        squad_contact_summary=squad_contact_summary,
        order_checks=order_checks,
        lua_error_count=lua_err_count,
        summary=declared,
        run_mode=mode,
        in_smart_cover_alive_ms=in_smart_cover_alive_ms,
        max_frame_dt_ms=max_frame_dt_ms,
        gate=gate,
    )

    return {
        'verdict': result,
        'behavior_verdict': behavior_verdict,
        'assertion_checks': assertion_checks,
        'producer_verdict': declared.get('verdict') if declared else None,
        'scenario': {key: starts[0].get(key) if starts else None for key in
                     ('scene', 'mode', 'requested_staging_smart', 'requested_target_smart', 'level_name',
                      'render_width', 'render_height', 'config_duration_ms', 'ff_pick_cut_behind', 'telemetry_version')},
        'reason': declared.get('reason') if declared else None,
        'issues': issues,
        'isolation': isolation,
        'observer': {
            'mode': observer_mode, 'actor_target_samples': actor_targets,
            'actor_seen_samples': actor_seen, 'actor_hit_events': actor_hits,
            'observer_interventions': observer_actions, 'contaminated': contaminated,
            'actor_hit_available': actor_hit_available,
            'free_camera_position_confirmed': camera_confirmed,
        },
        'completeness': {
            'event_counts': dict(counts), 'sample_count': len(sample_events),
            'unique_npcs': len(by_id), 'field_non_null': coverage, 'sample_gaps': sample_gaps,
            'sentinel_checked': sentinel is not None, 'movement_enum': mapping, 'movement_gap_limit_ms': MAX_GAP_MS,
        },
        'battle_evidence': battle_evidence,
        'diagnostics': {
            'shooter_ratio': shooter_ratio,
            'shooters_count': shooters_count,
            'eligible_fighters_count': len(eligible_fighters),
            'blind_pacing_npcs': blind_pacing_npcs,
            'passive_alert_npcs': passive_alert_npcs,
            'in_smart_cover_alive_ms': in_smart_cover_alive_ms,
            'crouch_in_open_ratio': crouch_in_open_ratio,
            'max_frame_dt_ms': max_frame_dt_ms,
            'fire_stalls_5s_total': sum(fire_stall_causes_5s.values()),
            'fire_stalls_8s_total': sum(fire_stall_causes_8s.values()),
            'unoccluded_fire_stalls_5s': unoccluded_fire_stalls_5s,
            'unoccluded_fire_stalls_8s': unoccluded_fire_stalls_8s,
            'fire_stall_causes_5s': dict(fire_stall_causes_5s),
            'fire_stall_causes_8s': dict(fire_stall_causes_8s),
        },
        'same_side_hit_details': same_side_hit_details,
        'squad_contact_stats': squad_contact_summary,
        'order_checks': order_checks,
        'console_log': console_log,
        'map_coverage': map_cov,
        **({'gate_transit': gate} if gate is not None else {}),
        'reinforcement': reinforcement,
        'npcs': per_npc,
        'limitations': [
            'EXERCISED confirms observed battle/orders evidence, not correct tactical behavior.',
            'Position samples are a lower bound on path length; sparse gaps are omitted.',
            'Magazine decreases are inferred rounds, not direct ballistics or proof of a hit.',
            'A selected ID with multiple names or sides is excluded from opponent-hit proof.',
            'Synthetic from_death_callback hit notifications are counted separately and do not prove a hit.',
            'Walking-in-place windows are SUSPECT only; engine animation and path intent need review.',
            'Fire-stall classification uses majority state_mgr/GOAP/static-ray telemetry across the window.',
            'Missing movement enum, gathering, wounded, smart-cover or reload data prevents walking-in-place classification.',
        ],
    }


def markdown(r):
    evidence, complete = r['battle_evidence'], r['completeness']
    diag = r['diagnostics']
    out = [
        '# Native battle telemetry', '',
        f"**Verdict: {r['verdict']}** | **Behavior: {r['behavior_verdict']}** (producer: {r['producer_verdict'] or 'missing'})", '',
        f"Events: {complete['event_counts']}; samples: {complete['sample_count']}; NPCs: {complete['unique_npcs']}; gaps: {complete['sample_gaps']}.",
        f"Observed rounds: {evidence['rounds_observed']}; positive hit callbacks: {evidence['positive_hit_events']} "
        f"(opponent hits: {evidence['selected_opponent_hits']}, external: {evidence['external_hits']}, "
        f"same-side hits: {evidence['same_side_hits']}, total non-opponent: {evidence['external_or_unattributed_hits']}); "
        f"synthetic death callbacks excluded: {evidence['synthetic_death_callbacks']}; "
        f"sampled health loss: {evidence['health_loss_observed']}; deaths: {evidence['death_events']}.",
        f"Shooters: {diag['shooters_count']}/{diag['eligible_fighters_count']} (ratio: {diag['shooter_ratio']}); "
        f"blind-pacing defenders: {diag['blind_pacing_npcs']}; "
        f"unoccluded fire stalls: 5s={diag['unoccluded_fire_stalls_5s']}, 8s={diag['unoccluded_fire_stalls_8s']} "
        f"(8s causes: {diag['fire_stall_causes_8s']}).",
        '',
    ]
    scenario = r.get('scenario', {})
    if any(v is not None for v in scenario.values()):
        out += ['Scenario: ' + '; '.join(f'{k}: {v}' for k, v in scenario.items() if v is not None), '']
    if r['reason']:
        out += [f"Producer reason: {r['reason']}", '']
    iso = r.get('isolation', {})
    if iso.get('isolated'):
        out += [f"Arena isolation: removed {iso['removed_count']} external squads within {iso['radius_m']} m (skipped protected: {iso['skipped_protected']}).", '']
    observer = r['observer']
    out += [
        f"Observer: {observer['mode']}; actor targeted in {observer['actor_target_samples']} samples, "
        f"seen in {observer['actor_seen_samples']} samples; actor hit callbacks: "
        f"{observer['actor_hit_events'] if observer['actor_hit_available'] else 'unavailable (god mode or no coverage metadata)'}; "
        f"free-camera position confirmed: {observer['free_camera_position_confirmed']}.", '',
    ]
    if r.get('assertion_checks'):
        out += ['## Behavioral assertions', '', '| Check | Result | Actual | Expected |', '| --- | --- | --- | --- |']
        for c in r['assertion_checks']:
            out.append(f"| {c['name']} | {'PASS' if c['passed'] else 'FAIL'} | {c['actual']} | {c['expected']} |")
        out.append('')
    if r.get('order_checks'):
        out += ['## Orders lifecycle checks', '', '| Check | Result | t_ms | Detail |', '| --- | --- | ---: | --- |']
        for c in r['order_checks']:
            detail = str(c.get('detail') or '').replace('|', '/')
            out.append(f"| {c['name']} | {'PASS' if c['passed'] else 'FAIL'} | {c.get('t_ms')} | {detail} |")
        out.append('')
    clog = r.get('console_log')
    if clog:
        lerrs = clog['lua_errors']
        out += [
            '## Console log check', '',
            f"Lua/engine errors: {lerrs['count']}; log tags: {clog['gw_log_stats']}.",
        ]
        for sample in lerrs['samples']:
            out.append(f"- `{sample}`")
        out.append('')
    if r.get('same_side_hit_details'):
        out += ['## Friendly fire details', '']
        for ff in r['same_side_hit_details']:
            out.append(
                f"- t={ff['t_ms']} ms: {ff['attacker_id']} ({ff['attacker_name']}, scheme={ff['attacker_scheme']}, "
                f"role={ff['attacker_role']}, state={ff['attacker_state']}, gw_tgt={ff['attacker_gw_fire_target_id']}, "
                f"safe_lane={ff['attacker_safe_lane']}, turning={ff['attacker_body_turning']}) -> "
                f"victim={ff['victim_id']} dist={ff['distance_m']} bone={ff['bone']} amt={ff['amount']}"
            )
        out.append('')
    sq_contact = r.get('squad_contact_stats', {})
    if sq_contact.get('squads'):
        out += [
            '## Squad contacts', '',
            f"Attacking squads in contact: {sq_contact['attacking_squads_contact']}/{sq_contact['attacking_squads_total']}; "
            f"bearing spread: {sq_contact['contact_bearing_spread_deg']} deg.",
            '',
            '| Squad | First contact ms | Rounds | Opponent hits | Bearing deg |',
            '| --- | ---: | ---: | ---: | ---: |',
        ]
        for sq in sq_contact['squads']:
            out.append(f"| {sq['squad_id']} | {sq['first_contact_ms']} | {sq['rounds_observed']} | {sq['opponent_hits_delivered']} | {sq['bearing_deg']} |")
        out.append('')
    if r['issues']:
        out += ['## Data issues', ''] + [f'- {x}' for x in r['issues']] + ['']
    wave = r.get('reinforcement')
    if wave:
        out += [
            '## Reinforcement', '',
            f"Squad {wave['squad_id']} | Trigger {wave['trigger_ms']} ms | Spawn {wave['spawn_ms']} ms | "
            f"Order {wave['order_ms']} ms | First verified contact {wave['first_contact_ms']} ms",
            f"Hits delivered {wave['hits_delivered']}, received {wave['hits_received']}. "
            f"Initial fighters alive at order {wave['initial_alive_at_order']}, at contact {wave['initial_alive_at_contact']}.",
        ]
        if wave.get('regions_entered') or wave.get('region_hits'):
            out.append(f"Regions entered: {wave.get('regions_entered')}; region hits: {wave.get('region_hits')}.")
        out.append('')
    gate = r.get('gate_transit')
    if gate is not None:
        out += [
            '## Gate transit', '',
            f"{gate['threshold_attackers']}/{gate['approaching_attackers']} attackers reached the threshold. "
            f"{len(gate['crossings'])} continued into the interior from {gate['crossing_squads']} squads. "
            f"Longest continuous observed threshold stay: {gate['max_threshold_dwell_ms'] / 1000:.1f} s.",
            f"Simultaneous occupied lanes: {gate['simultaneous_lanes']}. "
            f"Confirmed opponent hits by attackers after entry: {gate['opponent_hits_from_inside']}.",
            '',
            '| NPC | Squad | Threshold (ms) | Interior (ms) | Transit (s) |',
            '| --- | --- | ---: | ---: | ---: |',
        ]
        for ident, crossing in gate['crossings'].items():
            out.append(f"| {ident} | {crossing['squad_id']} | {crossing['gate_ms']} | "
                       f"{crossing['interior_ms']} | {crossing['transit_ms'] / 1000:.1f} |")
        out.append('')
    spatial = r.get('map_coverage', {})
    if spatial:
        out += [
            '## Map coverage', '',
            f"Of {evidence['selected_opponent_hits']} selected-opponent hits, "
            f"{spatial['selected_opponent_hits_with_positions']} had at least one recorded position and "
            f"{spatial['selected_opponent_hits_with_both_positions']} had both. "
            'Either-inside counts include hits with both participants inside. Shared boundaries count in each region. '
            'Routes between observations are unknown.', '',
            '| Region | Live online samples | Attacker NPCs | Defender NPCs | First–last sample (ms) | Sample Y range (m) | Hits either inside | Hits both inside |',
            '| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |',
        ]
        for name, region in spatial['regions'].items():
            name = ' '.join(name.split()).replace('|', r'\|')
            times = f"{region['first_ms']}–{region['last_ms']}" if region['first_ms'] is not None else '—'
            heights = '–'.join(f'{y:g}' for y in region['height_y_range_m']) if region['height_y_range_m'] else '—'
            npcs = region['unique_npcs_by_side']
            out.append(f"| {name} | {region['online_live_samples']} | {npcs['attacker']} | {npcs['defender']} | "
                       f"{times} | {heights} | {region['selected_opponent_hits_either_inside']} | "
                       f"{region['selected_opponent_hits_both_inside']} |")
        out.append('')
    out += [
        '## NPC observations', '',
        '| NPC | Side | Samples | Enemy active s | Rounds | Health loss | Cover s | Path m | Churn/10s | Walking SUSPECT | 5s stalls | 8s stalls |',
        '| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |',
    ]
    for n in r['npcs']:
        out.append(
            f"| {n['id']} | {n['side'] or 'unknown'} | {n['samples']} | {n['active_enemy_ms']/1000:.1f} | "
            f"{n['rounds_observed']} | {n['health_loss_observed']} | {n['in_smart_cover_ms']/1000:.1f} | "
            f"{n['path_length_m']} | {n['anchor_churn_per_10s']} | {len(n['walking_in_place_suspects'])} | "
            f"{len(n['visible_enemy_no_ammo_change'])} | {len(n['fire_stalls_8s'])} |"
        )
    out += ['', '## Observed intervals', '']
    any_intervals = False
    for n in r['npcs']:
        for e in n['walking_in_place_suspects']:
            any_intervals = True
            out.append(f"- NPC {n['id']}: walking SUSPECT {e['start_ms']}–{e['end_ms']} ms; max displacement {e['max_displacement_m']} m, sampled path {e['path_length_m']} m.")
        for e in n['visible_enemy_no_ammo_change']:
            any_intervals = True
            probe = e['static_probe']
            out.append(
                f"- NPC {n['id']}: fire stall 5s+ cause={e['cause']} enemy={e['enemy_id']} state={e['dominant_state']} "
                f"role={e['dominant_role']} {e['start_ms']}–{e['end_ms']} ms; "
                f"static probes: {probe['valid']} valid ({probe['blocked']} blocked, {probe['clear']} clear), "
                f"{probe['unavailable']} unavailable."
            )
    if not any_intervals:
        out.append('No qualifying intervals were observed; unavailable data is not evidence of absence.')
    out += ['', '## Field coverage', '', 'Non-null samples per field: ' + ', '.join(f'{k}: {v}' for k, v in complete['field_non_null'].items()),
            '', '## Limits', ''] + [f'- {x}' for x in r['limitations']]
    return '\n'.join(out) + '\n'


def render_timeline_svg(events, report):
    import html
    pts_by_npc = {}
    deaths = {}
    regions = {}
    for ev in events:
        if ev.get('event') == 'run_start' and isinstance(ev.get('scene_regions'), dict):
            regions = ev['scene_regions']
        elif ev.get('event') == 'sample' and ev.get('online') is True:
            p = position(ev.get('pos'))
            if p is not None:
                nid = str(ev.get('id'))
                pts_by_npc.setdefault(nid, []).append((ev['t_ms'], p[0], p[2], ev.get('side'), ev.get('squad_id')))
        elif ev.get('event') == 'death':
            deaths[str(ev.get('id'))] = ev.get('t_ms')

    all_x, all_z = [], []
    for rows in pts_by_npc.values():
        for _, x, z, _, _ in rows:
            all_x.append(x)
            all_z.append(z)
    for bounds in regions.values():
        if isinstance(bounds, dict):
            for c in ('min', 'max'):
                p = position(bounds.get(c))
                if p is not None:
                    all_x.append(p[0])
                    all_z.append(p[2])
    if not all_x:
        all_x, all_z = [0.0, 10.0], [0.0, 10.0]
    min_x, max_x = min(all_x) - 8.0, max(all_x) + 8.0
    min_z, max_z = min(all_z) - 8.0, max(all_z) + 8.0
    span = max(max_x - min_x, max_z - min_z, 10.0)
    w, h, pad, top = 640.0, 440.0, 24.0, 46.0
    scale = min((w - 2 * pad) / span, (h - top - pad) / span)

    def sx(x):
        return round(pad + (x - min_x) * scale, 1)

    def sz(z):
        return round(h - pad - (z - min_z) * scale, 1)

    sc = (report or {}).get('scenario') or {}
    be = (report or {}).get('battle_evidence') or {}
    di = (report or {}).get('diagnostics') or {}
    title = html.escape(
        f"{sc.get('scene') or sc.get('mode') or 'qa'} | {report.get('verdict')}/{report.get('behavior_verdict')} | "
        f"rounds={be.get('rounds_observed', 0)} hits={be.get('selected_opponent_hits', 0)} "
        f"ff={be.get('same_side_hits', 0)} stalls8s={di.get('unoccluded_fire_stalls_8s', 0)}"
    )
    parts = [
        f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {int(w)} {int(h)}" width="{int(w)}" height="{int(h)}">',
        '<rect width="100%" height="100%" fill="#0f172a"/>',
        f'<text x="16" y="28" fill="#e2e8f0" font-family="monospace" font-size="13">{title}</text>',
    ]
    for rname, bounds in sorted(regions.items()):
        if isinstance(bounds, dict):
            mn, mx = position(bounds.get('min')), position(bounds.get('max'))
            if mn is not None and mx is not None:
                rx, ry = sx(mn[0]), sz(mx[2])
                rw, rh = max(2.0, round(sx(mx[0]) - rx, 1)), max(2.0, round(sz(mn[2]) - ry, 1))
                parts.append(f'<rect x="{rx}" y="{ry}" width="{rw}" height="{rh}" fill="none" stroke="#475569" stroke-dasharray="4 3"/>')
                parts.append(f'<text x="{rx + 3}" y="{ry + 12}" fill="#94a3b8" font-family="monospace" font-size="10">{html.escape(rname)}</text>')
    atk_palette = ('#38bdf8', '#22d3ee', '#818cf8', '#34d399', '#60a5fa')
    def_palette = ('#f87171', '#fb923c', '#f472b6', '#fbbf24')
    squad_color = {}
    atk_i, def_i = 0, 0
    for nid, rows in sorted(pts_by_npc.items()):
        side, sq = rows[0][3], rows[-1][4]
        key = (side, sq)
        if key not in squad_color:
            if side == 'attacker':
                squad_color[key] = atk_palette[atk_i % len(atk_palette)]
                atk_i += 1
            else:
                squad_color[key] = def_palette[def_i % len(def_palette)]
                def_i += 1
        col = squad_color[key]
        poly = ' '.join(f'{sx(x)},{sz(z)}' for _, x, z, _, _ in rows)
        parts.append(f'<polyline fill="none" stroke="{col}" stroke-width="1.6" stroke-opacity="0.85" points="{poly}"/>')
        x0, z0 = rows[0][1], rows[0][2]
        x1, z1 = rows[-1][1], rows[-1][2]
        parts.append(f'<circle cx="{sx(x0)}" cy="{sz(z0)}" r="2.5" fill="{col}"/>')
        if nid in deaths:
            parts.append(f'<rect x="{sx(x1) - 3}" y="{sz(z1) - 3}" width="6" height="6" fill="none" stroke="#ef4444" stroke-width="1.5"/>')
    parts.append('</svg>')
    return '\n'.join(parts) + '\n'


def self_test():
    def s(t, **kw):
        e = {'event': 'sample', 't_ms': t, 'id': 1, 'squad_id': 7, 'side': 'attacker', 'pos': {'x': 0, 'y': 0, 'z': 0},
             'alive': True, 'health': 1, 'state': 'raid', 'role': 'move', 'enemy_id': 2, 'see_enemy': True,
             'see_actor': False, 'weapon_id': 42, 'ammo': 30, 'weapon_state': 1, 'in_smart_cover': False,
             'movement_type': 1, 'target_movement_type': 1, 'wounded': False, 'gathering': False, 'online': True}
        e.update(kw); return e

    start = {'event': 'run_start', 't_ms': 0, 'movement_enum': {'walk': 0, 'run': 1, 'stand': 2}}
    mapping = movement_mapping(start)
    end = {'event': 'summary', 't_ms': 7000, 'verdict': 'EXERCISED'}
    sample = [s(t) for t in range(0, 7000, 1000)]
    sample[3]['ammo'] = 29
    for e in sample[4:]:
        e['ammo'] = 29
    events = [start, s(0, id=2, side='defender', see_enemy=False, enemy_id=None), *sample, {'event': 'hit', 't_ms': 6500, 'id': 2, 'attacker_id': 1, 'amount': 0.2}, end]
    r = analyze(events)
    assert r['verdict'] == 'EXERCISED' and r['battle_evidence']['rounds_observed'] == 1
    invisible_start = {**start, 'observer_mode': 'invisible'}
    invisible_events = [invisible_start, *events[1:-1], {**end, 'actor_hit_available': True}]
    assert analyze(invisible_events)['verdict'] == 'EXERCISED'
    assert analyze([invisible_start, *events[1:]])['verdict'] == 'INCONCLUSIVE'
    actor_targeted = [invisible_start, *[({**e, 'enemy_id': 0} if e['event'] == 'sample' else e) for e in invisible_events[1:]]]
    assert analyze(actor_targeted)['verdict'] == 'INCONCLUSIVE'
    assert analyze([{**start, 'observer_mode': 'invisible-freecam'}, *events[1:]])['verdict'] == 'INCONCLUSIVE'
    dummy = {'event': 'hit', 't_ms': 6500, 'id': 2, 'attacker_id': 1, 'amount': 1, 'bone': 'from_death_callback'}
    dummy_only = analyze([start, s(0, id=2, side='defender'), *sample, dummy, end])
    assert dummy_only['verdict'] == 'INCONCLUSIVE'
    assert dummy_only['battle_evidence']['synthetic_death_callbacks'] == 1
    assert dummy_only['battle_evidence']['positive_hit_events'] == 0 and dummy_only['battle_evidence']['selected_opponent_hits'] == 0
    dedicated_dummy = analyze([start, s(0, id=2, side='defender'), *sample, {**dummy, 'event': 'synthetic_death_hit'}, end])
    assert dedicated_dummy['verdict'] == 'INCONCLUSIVE' and dedicated_dummy['battle_evidence']['synthetic_death_callbacks'] == 1
    _, new_event_errors = parse_lines([json.dumps({'event': kind, 't_ms': 0}) for kind in (
        'observer_pose', 'observer_hit', 'point', 'point_status', 'setup', 'setup_candidate',
        'setup_ready', 'setup_excluded', 'spawn', 'synthetic_death_hit', 'arena_isolated', 'order_check')])
    assert not new_event_errors
    with_dummy = analyze([start, s(0, id=2, side='defender'), *sample, events[-2], dummy, end])
    assert with_dummy['verdict'] == 'EXERCISED'
    assert with_dummy['battle_evidence']['synthetic_death_callbacks'] == 1 and with_dummy['battle_evidence']['selected_opponent_hits'] == 1
    assert len(r['npcs'][0]['walking_in_place_suspects']) == 1
    assert analyze([start, *sample, {**end, 'verdict': 'INCONCLUSIVE'}])['verdict'] == 'INCONCLUSIVE'
    bad, errors = parse_lines(['{"event":"run_start","t_ms":0}', '{bad'])
    assert errors and analyze(bad, errors)['verdict'] == 'ERROR'
    for field_name, val in [('wounded', True), ('gathering', True), ('in_smart_cover', True), ('weapon_state', 14), ('wounded', None)]:
        assert not spans([s(t, **{field_name: val}) for t in range(0, 7000, 1000)], lambda e: path_condition(e, mapping), extra=no_motion), field_name
    assert not spans([s(0), s(6000)], lambda e: path_condition(e, mapping), extra=no_motion)
    moved = [s(t, pos={'x': t / 1000, 'y': 0, 'z': 0}) for t in range(0, 7000, 1000)]
    assert not spans(moved, lambda e: path_condition(e, mapping), extra=no_motion)
    assert not spans([s(t, ammo=30 if t < 3000 else 29) for t in range(0, 7000, 1000)], idle_condition, extra=no_shots)
    probe_samples = [s(t, enemy_static_bullet_block_m=v) for t, v in zip(range(0, 6000, 1000), [-1, 0, 3.5, None, 'bad', -0.1])]
    probe = spans(probe_samples, idle_condition, extra=no_shots)[0]['static_probe']
    assert probe == {'valid': 4, 'blocked': 2, 'clear': 2, 'unavailable': 2}
    legacy_probe = spans([s(t) for t in range(0, 6000, 1000)], idle_condition, extra=no_shots)[0]['static_probe']
    assert legacy_probe == {'valid': 0, 'blocked': 0, 'clear': 0, 'unavailable': 6}
    assert not spans([s(t, enemy_alive=False) for t in range(0, 7000, 1000)], idle_condition, extra=no_shots)
    assert len(spans([s(t, role=None) for t in range(0, 7000, 1000)], lambda e: path_condition(e, mapping), extra=no_motion)) == 1
    assert not analyze([{**start, 'movement_enum': None}, *sample, events[-2], end])['npcs'][0]['walking_in_place_suspects']
    external = [start, *sample, {'event': 'hit', 't_ms': 6500, 'id': 1, 'attacker_id': 999, 'amount': 0.2}, end]
    assert analyze(external)['verdict'] == 'INCONCLUSIVE'
    unknown = [start, *sample, {'event': 'hit', 't_ms': 6500, 'id': 1, 'attacker_id': None, 'amount': 0.2}, end]
    assert analyze(unknown)['verdict'] == 'INCONCLUSIVE'
    offline = {'event': 'sample', 't_ms': 1000, 'id': 8, 'squad_id': 7, 'side': 'attacker', 'online': False}
    parsed, bad = parse_lines([json.dumps(offline)])
    assert parsed and not bad
    missing_online = [start, s(0, id=2, side='defender', online=None), *sample, events[-2], end]
    assert analyze(missing_online)['verdict'] == 'INCONCLUSIVE'
    assert analyze(events, sentinel={'verdict': 'ERROR'})['verdict'] == 'ERROR'
    mixed = [s(t, pos={'x': 0 if t <= 5000 else t / 1000, 'y': 0, 'z': 0}) for t in range(0, 8000, 1000)]
    assert spans(mixed, lambda e: path_condition(e, mapping), extra=no_motion)
    assert analyze([start, s(0, health=1), s(1000, health=-1), end])['battle_evidence']['health_loss_observed'] == 1

    # Legacy map coverage and reinforcement self-tests
    lower = {'x': 0, 'y': 0, 'z': 0}
    upper = {'x': 1, 'y': 2, 'z': 1}
    outside = {'x': 1.01, 'y': 0, 'z': 0}
    regional_start = {**start, 'scene_regions': {
        'ground': {'min': lower, 'max': upper},
        'unused': {'min': {'x': 3, 'y': 3, 'z': 3}, 'max': {'x': 3, 'y': 3, 'z': 3}},
        'descending': {'min': upper, 'max': lower},
        'nonfinite': {'min': lower, 'max': {'x': float('inf'), 'y': 2, 'z': 1}},
        'incomplete': {'min': lower, 'max': {'x': 1, 'y': 2}},
    }}
    hit = events[-2]
    inside_hit = {**hit, 'victim_pos': upper, 'attacker_pos': lower, 'objective_id': 71}
    regional_events = [regional_start, *events[1:-2],
                       s(6100, id=3, pos=lower, alive=False), s(6200, id=4, pos=lower, online=False),
                       s(6300, id=6, pos=outside), s(6400, id=2, side='defender', pos=upper),
                       inside_hit, {**hit, 'victim_pos': {'x': True, 'y': 0, 'z': 0}, 'attacker_pos': upper},
                       {**hit, 'victim_pos': lower, 'attacker_pos': outside, 'objective_id': '71'}, hit,
                       {**inside_hit, 'attacker_id': 999}, {**inside_hit, 'amount': 0},
                       {**inside_hit, 'bone': 'from_death_callback'}, end]
    parsed, parse_issues = parse_lines(map(json.dumps, regional_events))
    regional = analyze(parsed, parse_issues)
    spatial = regional['map_coverage']
    assert not parse_issues and regional['verdict'] == r['verdict']
    assert set(spatial['regions']) == {'ground', 'unused'}
    assert spatial['regions']['ground']['unique_npcs_by_side'] == {'attacker': 1, 'defender': 1}
    assert '| ground | 9 | 1 | 1 | 0–6400 | 0–2 | 3 | 1 |' in markdown(regional)

    initial_hit = {'event': 'hit', 't_ms': 1000, 'attacker_id': 1, 'id': 2}
    early_wave_hit = {'event': 'hit', 't_ms': 2500, 'attacker_id': 3, 'id': 2}
    late_wave_hit = {**early_wave_hit, 't_ms': 2600}
    contact_marker = {'event': 'reinforcement', 'phase': 'contact', 't_ms': 2600, 'squad_id': 9,
                      'attacker_id': 3, 'victim_id': 2, 'initial_alive': {'attacker': 1, 'defender': 1}}
    wave_events = [
        {'event': 'reinforcement', 'phase': 'triggered', 't_ms': 1000, 'delay_ms': 1000,
         'attacker_id': 1, 'victim_id': 2}, initial_hit,
        {'event': 'reinforcement', 'phase': 'spawned', 't_ms': 2000, 'squad_id': 9, 'member_ids': [3]},
        early_wave_hit, {'event': 'order', 't_ms': 2500, 'squad_id': 9, 'target_kind': 'squad',
                         'accepted': True, 'player_order': True},
        {'event': 'reinforcement', 'phase': 'ordered', 't_ms': 2500, 'squad_id': 9}, contact_marker, late_wave_hit,
    ]
    observation = reinforcement_evidence(wave_events, [initial_hit, early_wave_hit, late_wave_hit])
    assert observation['overlapped_initial_battle'] and observation['hits_delivered'] == 1

    # v6 self-tests: fire-stall classification, blind-pacing, shooter_ratio, assertions, order_checks
    def s8(extra_fn):
        rows = []
        for t in range(0, 9000, 1000):
            base = {
                'enemy_static_bullet_block_m': -1, 'npc_action_id': 188130, 'sm_action_id': 1,
                'sm_dir_ok': True, 'sm_wpn_ok': True, 'weapon_unstrapped': True,
                'weapon_locked': False, 'sm_locked': False, 'sm_target_state': 'threat_fire',
                'sm_fire1_ready': True, 'gw_safe_lane': True,
            }
            base.update(extra_fn(t))
            rows.append(s(t, **base))
        return rows

    assert spans(s8(lambda t: {}), idle_condition, duration=8000, extra=no_shots)[0]['cause'] == 'engine_fire1_no_shot'
    assert spans(s8(lambda t: {'sm_dir_ok': False, 'sm_fire1_ready': False}), idle_condition, duration=8000, extra=no_shots)[0]['cause'] == 'state_mgr_direction_not_ready'
    assert spans(s8(lambda t: {'sm_target_state': 'threat', 'sm_fire1_ready': False}), idle_condition, duration=8000, extra=no_shots)[0]['cause'] == 'state_not_fire'
    assert spans(s8(lambda t: {'npc_action_id': 999}), idle_condition, duration=8000, extra=no_shots)[0]['cause'] == 'scheme_not_gw'
    assert spans(s8(lambda t: {'gw_safe_lane': False}), idle_condition, duration=8000, extra=no_shots)[0]['cause'] == 'safe_lane_blocked'
    assert spans(s8(lambda t: {'npc_action_id': ACT_RX_FF}), idle_condition, duration=8000, extra=no_shots)[0]['cause'] == 'safe_lane_blocked'
    assert spans(s8(lambda t: {'weapon_locked': True}), idle_condition, duration=8000, extra=no_shots)[0]['cause'] == 'state_mgr_weapon_or_locked'
    assert spans(s8(lambda t: {'sm_action_id': 22}), idle_condition, duration=8000, extra=no_shots)[0]['cause'] == 'state_mgr_not_at_end'
    assert spans(s8(lambda t: {'enemy_static_bullet_block_m': 2.5}), idle_condition, duration=8000, extra=no_shots)[0]['cause'] == 'static_occluded'
    assert spans(s8(lambda t: {'critically_wounded': 4000 <= t <= 5000}), idle_condition, duration=5000, extra=no_shots) == []
    assert len(spans(s8(lambda t: {'critically_wounded': False}), idle_condition, duration=5000, extra=no_shots)) == 1

    # Blind-pacing defender check + assertions FAIL
    pacing_def = [
        s(t, id=2, side='defender', see_enemy=False, enemy_id=None,
          pos={'x': 15.0 if (t // 1000) % 2 else 0.0, 'y': 0, 'z': 0},
          gw_anchor=(t // 1000) % 2)
        for t in range(0, 6000, 1000)
    ]
    paced = analyze(
        [start, *pacing_def, *sample, events[-2], end],
        assertions={'max_blind_pacing_npcs': 0, 'min_shooter_ratio': 0.5},
    )
    assert paced['diagnostics']['blind_pacing_npcs'] == 1
    assert paced['diagnostics']['shooter_ratio'] == 1.0
    assert paced['behavior_verdict'] == 'FAIL'

    # orders-lifecycle verdict + PASS
    ord_start = {'event': 'run_start', 't_ms': 0, 'mode': 'orders-lifecycle', 'movement_enum': {'walk': 0, 'run': 1, 'stand': 2}}
    ord_events = [
        ord_start,
        s(0, id=1, side='attacker', see_enemy=False, enemy_id=None),
        s(1000, id=1, side='attacker', see_enemy=False, enemy_id=None, pos={'x': 5, 'y': 0, 'z': 0}),
        {'event': 'order_check', 't_ms': 1000, 'name': 'manual_point_order', 'passed': True, 'detail': 'ok'},
        {'event': 'summary', 't_ms': 2000, 'verdict': 'EXERCISED', 'mode': 'orders-lifecycle'},
    ]
    ord_res = analyze(ord_events, assertions={'require_all_order_checks_pass': True})
    assert ord_res['verdict'] == 'EXERCISED' and ord_res['behavior_verdict'] == 'PASS'
    pda_res = analyze([
        {**ord_start, 'mode': 'pda-ops'},
        *ord_events[1:-1],
        {'event': 'summary', 't_ms': 2000, 'verdict': 'EXERCISED', 'mode': 'pda-ops'},
    ], assertions={'require_all_order_checks_pass': True})
    assert pda_res['verdict'] == 'EXERCISED' and pda_res['behavior_verdict'] == 'PASS'
    pda_moved = [s(t, pos={'x': t / 1000, 'y': 0, 'z': 0}, ammo=30 if t < 3000 else 29) for t in range(0, 7000, 1000)]
    pda_combat_base = [
        {**start, 'mode': 'pda-combat-ops'},
        s(0, id=2, side='defender', see_enemy=False, enemy_id=None),
        *pda_moved,
        {'event': 'hit', 't_ms': 6500, 'id': 2, 'attacker_id': 1, 'amount': 0.2},
    ]
    pda_combat_pass = analyze([
        *pda_combat_base,
        {'event': 'order_check', 't_ms': 6600, 'name': 'midcombat_redirect', 'passed': True, 'detail': 'ok'},
        {'event': 'summary', 't_ms': 7000, 'verdict': 'EXERCISED', 'mode': 'pda-combat-ops'},
    ], assertions={'require_all_order_checks_pass': True})
    assert pda_combat_pass['verdict'] == 'EXERCISED' and pda_combat_pass['behavior_verdict'] == 'PASS'
    pda_combat_fail = analyze([
        *pda_combat_base,
        {'event': 'order_check', 't_ms': 6600, 'name': 'midcombat_redirect', 'passed': False, 'detail': 'stuck'},
        {'event': 'summary', 't_ms': 7000, 'verdict': 'EXERCISED', 'mode': 'pda-combat-ops'},
    ], assertions={'require_all_order_checks_pass': True})
    assert pda_combat_fail['verdict'] == 'EXERCISED' and pda_combat_fail['behavior_verdict'] == 'FAIL'
    assert circular_spread_deg([0, 90, 225]) == 225.0
    assert circular_spread_deg([10, 15]) == 5.0

    # Defender initial outer-post tolerance + forward bound advance must not trigger blind pacing
    outer_def = [
        s(t, id=2, side='defender', see_enemy=False, enemy_id=None, distance_to_objective=85.0 - t / 1000)
        for t in range(0, 4000, 1000)
    ]
    fwd_atk = [
        s(t, id=1, side='attacker', see_enemy=False, enemy_id=1, ammo=30 if t < 3000 else 29,
          pos={'x': t * 0.02, 'y': 0, 'z': 0}, gw_anchor=t // 500)
        for t in range(0, 4000, 1000)
    ]
    def_ok = analyze(
        [start, *outer_def, *fwd_atk, {'event': 'hit', 't_ms': 3500, 'id': 2, 'attacker_id': 1, 'amount': 0.2}, end],
        assertions={'max_defender_objective_dist_m': 60, 'max_blind_pacing_npcs': 0},
    )
    assert def_ok['behavior_verdict'] == 'PASS'

    # follow -> attack bearing spread measures post-attack engaged flanking geometry
    flank_events = [
        start,
        s(0, id=100, side='defender', squad_id=50, pos={'x': 0, 'y': 0, 'z': 50}, see_enemy=False, enemy_id=None),
        {'event': 'order', 't_ms': 0, 'squad_id': 10, 'pda_action': 'attack', 'accepted': True},
        {'event': 'order', 't_ms': 0, 'squad_id': 20, 'pda_action': 'follow', 'accepted': True},
        s(1000, id=11, squad_id=10, pos={'x': 0, 'y': 0, 'z': 0}, ammo=30),
        s(1000, id=21, squad_id=20, pos={'x': 2, 'y': 0, 'z': 0}, ammo=30),
        {'event': 'order', 't_ms': 2000, 'squad_id': 20, 'pda_action': 'attack', 'accepted': True},
        s(3000, id=11, squad_id=10, pos={'x': 0, 'y': 0, 'z': 10}, ammo=29),
        s(3000, id=21, squad_id=20, pos={'x': 40, 'y': 0, 'z': 50}, ammo=29),
        {'event': 'hit', 't_ms': 3500, 'id': 100, 'attacker_id': 11, 'attacker_pos': {'x': 0, 'y': 0, 'z': 10}, 'amount': 0.2},
        {'event': 'hit', 't_ms': 3600, 'id': 100, 'attacker_id': 21, 'attacker_pos': {'x': 40, 'y': 0, 'z': 50}, 'amount': 0.2},
        {'event': 'summary', 't_ms': 4000, 'verdict': 'EXERCISED'},
    ]
    flank_res = analyze(flank_events, assertions={'min_attacking_squads_contact': 2, 'min_contact_bearing_spread_deg': 25})
    assert flank_res['behavior_verdict'] == 'PASS' and flank_res['squad_contact_stats']['contact_bearing_spread_deg'] >= 80.0
    colinear_events = [
        start,
        s(0, id=100, side='defender', squad_id=50, pos={'x': 0, 'y': 0, 'z': 50}, see_enemy=False, enemy_id=None),
        {'event': 'order', 't_ms': 0, 'squad_id': 10, 'pda_action': 'attack', 'accepted': True},
        {'event': 'order', 't_ms': 2000, 'squad_id': 20, 'pda_action': 'attack', 'accepted': True},
        s(3000, id=11, squad_id=10, pos={'x': 0, 'y': 0, 'z': 10}, ammo=30),
        s(3000, id=21, squad_id=20, pos={'x': 2, 'y': 0, 'z': 10}, ammo=30),
        s(4000, id=11, squad_id=10, pos={'x': 0, 'y': 0, 'z': 15}, ammo=29),
        s(4000, id=21, squad_id=20, pos={'x': 2, 'y': 0, 'z': 15}, ammo=29),
        {'event': 'hit', 't_ms': 4500, 'id': 100, 'attacker_id': 11, 'attacker_pos': {'x': 0, 'y': 0, 'z': 15}, 'amount': 0.2},
        {'event': 'hit', 't_ms': 4600, 'id': 100, 'attacker_id': 21, 'attacker_pos': {'x': 2, 'y': 0, 'z': 15}, 'amount': 0.2},
        {'event': 'summary', 't_ms': 5000, 'verdict': 'EXERCISED'},
    ]
    colinear_res = analyze(colinear_events, assertions={'min_attacking_squads_contact': 2, 'min_contact_bearing_spread_deg': 25})
    assert colinear_res['behavior_verdict'] == 'FAIL'
    # Test post-maneuver (+15s) spread after follow -> attack split: early colinear shots + sustained flank shots
    split_flank_events = [
        start,
        s(0, id=100, side='defender', squad_id=50, pos={'x': 0, 'y': 0, 'z': 50}, see_enemy=False, enemy_id=None),
        {'event': 'order', 't_ms': 0, 'squad_id': 10, 'pda_action': 'attack', 'accepted': True},
        {'event': 'order', 't_ms': 0, 'squad_id': 20, 'pda_action': 'follow', 'accepted': True},
        {'event': 'order', 't_ms': 2500, 'squad_id': 20, 'pda_action': 'attack', 'accepted': True},
        # Initial colinear fire from (0, -20) & (-1, -22) right after split
        s(3000, id=11, squad_id=10, pos={'x': 0, 'y': 0, 'z': -20}, ammo=30),
        s(3500, id=11, squad_id=10, pos={'x': 0, 'y': 0, 'z': -20}, ammo=29),
        s(3000, id=21, squad_id=20, pos={'x': -1, 'y': 0, 'z': -22}, ammo=30),
        s(3500, id=21, squad_id=20, pos={'x': -1, 'y': 0, 'z': -22}, ammo=29),
        # Sustained diverged flank fire after follow_split_ms + 15000 (t >= 17500ms) with >=3 points per squad
        s(18000, id=11, squad_id=10, pos={'x': -45, 'y': 0, 'z': 5}, ammo=29),
        s(18500, id=11, squad_id=10, pos={'x': -45, 'y': 0, 'z': 5}, ammo=28),
        s(19000, id=11, squad_id=10, pos={'x': -45, 'y': 0, 'z': 5}, ammo=27),
        s(19500, id=11, squad_id=10, pos={'x': -45, 'y': 0, 'z': 5}, ammo=26),
        s(18000, id=21, squad_id=20, pos={'x': 45, 'y': 0, 'z': 5}, ammo=29),
        s(18500, id=21, squad_id=20, pos={'x': 45, 'y': 0, 'z': 5}, ammo=28),
        s(19000, id=21, squad_id=20, pos={'x': 45, 'y': 0, 'z': 5}, ammo=27),
        s(19500, id=21, squad_id=20, pos={'x': 45, 'y': 0, 'z': 5}, ammo=26),
        {'event': 'hit', 't_ms': 19600, 'id': 100, 'attacker_id': 11, 'attacker_pos': {'x': -45, 'y': 0, 'z': 5}, 'amount': 0.2},
        {'event': 'hit', 't_ms': 19700, 'id': 100, 'attacker_id': 21, 'attacker_pos': {'x': 45, 'y': 0, 'z': 5}, 'amount': 0.2},
        {'event': 'summary', 't_ms': 20000, 'verdict': 'EXERCISED'},
    ]
    split_flank_res = analyze(split_flank_events, assertions={'min_attacking_squads_contact': 2, 'min_contact_bearing_spread_deg': 25})
    assert split_flank_res['behavior_verdict'] == 'PASS' and split_flank_res['squad_contact_stats']['contact_bearing_spread_deg'] >= 80.0
    split_colinear_events = [
        start,
        s(0, id=100, side='defender', squad_id=50, pos={'x': 0, 'y': 0, 'z': 50}, see_enemy=False, enemy_id=None),
        {'event': 'order', 't_ms': 0, 'squad_id': 10, 'pda_action': 'attack', 'accepted': True},
        {'event': 'order', 't_ms': 0, 'squad_id': 20, 'pda_action': 'follow', 'accepted': True},
        {'event': 'order', 't_ms': 2500, 'squad_id': 20, 'pda_action': 'attack', 'accepted': True},
        s(18000, id=11, squad_id=10, pos={'x': 0, 'y': 0, 'z': 5}, ammo=30),
        s(18500, id=11, squad_id=10, pos={'x': 0, 'y': 0, 'z': 5}, ammo=29),
        s(19000, id=11, squad_id=10, pos={'x': 0, 'y': 0, 'z': 5}, ammo=28),
        s(19500, id=11, squad_id=10, pos={'x': 0, 'y': 0, 'z': 5}, ammo=27),
        s(18000, id=21, squad_id=20, pos={'x': 2, 'y': 0, 'z': 5}, ammo=30),
        s(18500, id=21, squad_id=20, pos={'x': 2, 'y': 0, 'z': 5}, ammo=29),
        s(19000, id=21, squad_id=20, pos={'x': 2, 'y': 0, 'z': 5}, ammo=28),
        s(19500, id=21, squad_id=20, pos={'x': 2, 'y': 0, 'z': 5}, ammo=27),
        {'event': 'hit', 't_ms': 19600, 'id': 100, 'attacker_id': 11, 'attacker_pos': {'x': 0, 'y': 0, 'z': 5}, 'amount': 0.2},
        {'event': 'hit', 't_ms': 19700, 'id': 100, 'attacker_id': 21, 'attacker_pos': {'x': 2, 'y': 0, 'z': 5}, 'amount': 0.2},
        {'event': 'summary', 't_ms': 20000, 'verdict': 'EXERCISED'},
    ]
    split_col_res = analyze(split_colinear_events, assertions={'min_attacking_squads_contact': 2, 'min_contact_bearing_spread_deg': 25})
    assert split_col_res['behavior_verdict'] == 'FAIL' and split_col_res['squad_contact_stats']['contact_bearing_spread_deg'] < 10.0

    # Stationary authored xr_camper sentries are excluded from passive_alert; non-camper fighters are still flagged.
    camper_def = [
        s(t, id=20, side='defender', role=None, active_scheme='camper', see_enemy=False, enemy_id=1,
          movement_type=2, target_movement_type=2)
        for t in range(0, 40000, 1000)
    ]
    idle_non_camper = [
        s(t, id=21, side='defender', role='hold', active_scheme=None, see_enemy=False, enemy_id=1,
          movement_type=2, target_movement_type=2)
        for t in range(0, 40000, 1000)
    ]
    def_stub = s(0, id=2, side='defender', see_enemy=False, enemy_id=None)
    clean_atk = [s(t, pos={'x': float(t / 1000), 'y': 0, 'z': 0}, ammo=30 if t < 3000 else 29) for t in range(0, 7000, 1000)]
    camper_res = analyze([start, def_stub, *camper_def, *clean_atk, events[-2], end], assertions={'max_passive_alert_npcs': 0})
    assert camper_res['diagnostics']['passive_alert_npcs'] == 0 and camper_res['behavior_verdict'] == 'PASS'
    non_camper_res = analyze([start, def_stub, *idle_non_camper, *clean_atk, events[-2], end], assertions={'max_passive_alert_npcs': 0})
    assert non_camper_res['diagnostics']['passive_alert_npcs'] == 1 and non_camper_res['behavior_verdict'] == 'FAIL'

    # Normal attacker pre-combat march must not trigger blind_pacing, whereas long unseen anchor thrashing does.
    marching_atk = [
        s(t, id=30, side='attacker', role=None if t < 50000 else 'move',
          enemy_id=None if t < 50000 else 2, see_enemy=False, ammo=30,
          pos={'x': float(t / 1000), 'y': 0, 'z': 0}, gw_anchor=t // 4000)
        for t in range(0, 62000, 1000)
    ]
    march_res = analyze([start, def_stub, *marching_atk, *clean_atk, events[-2], end])
    assert march_res['diagnostics']['blind_pacing_npcs'] == 0
    thrashing_atk = [
        s(t, id=31, side='attacker', role='move', enemy_id=2, see_enemy=False, ammo=30,
          pos={'x': 15.0 if (t // 1000) % 2 else 0.0, 'y': 0, 'z': 0}, gw_anchor=t // 1000)
        for t in range(0, 30000, 1000)
    ]
    thrash_res = analyze([start, def_stub, *thrashing_atk, *clean_atk, events[-2], end])
    assert thrash_res['diagnostics']['blind_pacing_npcs'] == 1

    # Non-combat pda-ops mode must not downgrade on 5s advisory stalls, whereas combat mode warns.
    stall5_def = [
        s(t, id=40, side='defender', see_enemy=True, enemy_id=1, npc_action_id=9999,
          weapon_id=10, ammo=30, state='idle', sm_target_state='idle',
          movement_type=2, target_movement_type=2)
        for t in range(0, 6500, 1000)
    ]
    pda_5s_events = [
        {**ord_start, 'mode': 'pda-ops'},
        {'event': 'order_check', 't_ms': 1000, 'name': 'pda_defence_order', 'passed': True, 'detail': 'ok'},
        *stall5_def,
        s(0, id=1, side='attacker', see_enemy=False, enemy_id=None),
        {'event': 'summary', 't_ms': 7000, 'verdict': 'EXERCISED', 'mode': 'pda-ops'},
    ]
    pda_5s_res = analyze(pda_5s_events, assertions={'require_all_order_checks_pass': True})
    assert pda_5s_res['behavior_verdict'] == 'PASS'
    combat_5s_res = analyze([start, *stall5_def, *clean_atk, {'event': 'hit', 't_ms': 6200, 'id': 40, 'attacker_id': 1, 'amount': 0.2}, end])
    assert combat_5s_res['behavior_verdict'] == 'WARN'

    # Corrupted negative controls (FULL-BATTLE-QA.md anti-false-PASS verification):
    req_assert = {'require_all_order_checks_pass': True, 'required_order_checks': ['step_a', 'step_b']}
    good_checks = [
        {'event': 'order_check', 't_ms': 1000, 'name': 'step_a', 'passed': True, 'detail': 'ok'},
        {'event': 'order_check', 't_ms': 2000, 'name': 'step_b', 'passed': True, 'detail': 'ok'},
    ]
    for new_mode in ('pda-saveload-ops', 'alife-transition-ops', 'micro-episodes'):
        m_start = {**ord_start, 'mode': new_mode}
        m_sum = {'event': 'summary', 't_ms': 3000, 'verdict': 'EXERCISED', 'mode': new_mode,
                 'order_checks_total': 2, 'order_checks_passed': 2}
        assert analyze([m_start, s(0, id=1, side='attacker', see_enemy=False, enemy_id=None), *good_checks, m_sum],
                       assertions=req_assert)['behavior_verdict'] == 'PASS'
        # 1) Missing final required_order_checks step -> FAIL
        assert analyze([m_start, s(0, id=1, side='attacker', see_enemy=False, enemy_id=None), good_checks[0],
                        {**m_sum, 'order_checks_total': 1, 'order_checks_passed': 1}],
                       assertions=req_assert)['behavior_verdict'] == 'FAIL'
        # 2) Swapped / out-of-order required_order_checks -> FAIL
        assert analyze([m_start, s(0, id=1, side='attacker', see_enemy=False, enemy_id=None), good_checks[1], good_checks[0], m_sum],
                       assertions=req_assert)['behavior_verdict'] == 'FAIL'
        # 3) Duplicated check / order_checks_total mismatch -> FAIL
        assert analyze([m_start, s(0, id=1, side='attacker', see_enemy=False, enemy_id=None), *good_checks, good_checks[1], m_sum],
                       assertions=req_assert)['behavior_verdict'] == 'FAIL'
        # 4) Failed check -> FAIL
        assert analyze([m_start, s(0, id=1, side='attacker', see_enemy=False, enemy_id=None),
                        good_checks[0], {**good_checks[1], 'passed': False}, m_sum],
                       assertions=req_assert)['behavior_verdict'] == 'FAIL'
        # 5) Truncated telemetry missing summary -> ERROR / not PASS
        trunc = analyze([m_start, s(0, id=1, side='attacker', see_enemy=False, enemy_id=None), *good_checks],
                        assertions=req_assert)
        assert trunc['verdict'] != 'EXERCISED' and trunc['behavior_verdict'] != 'PASS'

    # 6) Wrong side / wrong elevation y outside region bounds -> min_region_attackers FAIL
    reg_start = {**start, 'scene_regions': {'upper': {'min': {'x': 0, 'y': 5, 'z': 0}, 'max': {'x': 10, 'y': 9, 'z': 10}}}}
    wrong_floor = analyze([reg_start, s(0, id=2, side='defender', pos={'x': 5, 'y': 6, 'z': 5}),
                           s(0, id=1, side='attacker', pos={'x': 5, 'y': 0, 'z': 5}, ammo=30),
                           s(1000, id=1, side='attacker', pos={'x': 5, 'y': 0, 'z': 5}, ammo=29),
                           {'event': 'hit', 't_ms': 1200, 'id': 2, 'attacker_id': 1, 'amount': 0.2}, end],
                          assertions={'min_region_attackers': {'upper': 1}})
    assert wrong_floor['behavior_verdict'] == 'FAIL'

    # Dead corpse inside smart cover must not accrue in_smart_cover_ms.
    corpse_sc = analyze([
        start,
        s(0, id=1, side='attacker', ammo=30, see_enemy=True, in_smart_cover=True, alive=True),
        s(500, id=1, side='attacker', ammo=29, see_enemy=True, in_smart_cover=True, alive=True),
        s(1000, id=1, side='attacker', ammo=29, see_enemy=False, in_smart_cover=True, alive=False),
        s(5000, id=1, side='attacker', ammo=29, see_enemy=False, in_smart_cover=True, alive=False),
        s(0, id=2, side='defender', ammo=30),
        {'event': 'hit', 't_ms': 600, 'id': 2, 'attacker_id': 1, 'amount': 0.2},
        end,
    ])
    sc_npc1 = [n for n in corpse_sc['npcs'] if str(n['id']) == '1'][0]
    assert sc_npc1['in_smart_cover_ms'] == 1000, sc_npc1['in_smart_cover_ms']
    assert corpse_sc['diagnostics']['in_smart_cover_alive_ms'] == 1000
    sc_pass = analyze([
        start,
        s(0, id=1, side='attacker', ammo=30, see_enemy=True, in_smart_cover=True, alive=True, gw_pos_kind='open', body_state=1),
        s(1200, id=1, side='attacker', ammo=29, see_enemy=True, in_smart_cover=True, alive=True, gw_pos_kind='open', body_state=1),
        s(0, id=2, side='defender', ammo=30),
        {'event': 'hit', 't_ms': 600, 'id': 2, 'attacker_id': 1, 'amount': 0.2},
        {**end, 'max_frame_dt_ms': 35},
    ], assertions={'min_smart_cover_ms': 1000, 'max_frame_dt_ms': 50})
    assert sc_pass['behavior_verdict'] == 'PASS'
    assert sc_pass['diagnostics']['crouch_in_open_ratio'] == 1.0
    sc_fail = analyze([
        start,
        s(0, id=1, side='attacker', ammo=30, see_enemy=True, in_smart_cover=False, alive=True),
        s(1200, id=1, side='attacker', ammo=29, see_enemy=True, in_smart_cover=False, alive=True),
        s(0, id=2, side='defender', ammo=30),
        {'event': 'hit', 't_ms': 600, 'id': 2, 'attacker_id': 1, 'amount': 0.2},
        {**end, 'max_frame_dt_ms': 250},
    ], assertions={'min_smart_cover_ms': 1000, 'max_frame_dt_ms': 50})
    assert sc_fail['behavior_verdict'] == 'FAIL'

    print('PASS: telemetry parser, v6 fire-stall classifier, assertions, orders-lifecycle, and self-tests')


def brief(report, launcher):
    scene, battle, observer = report['scenario'], report['battle_evidence'], report['observer']
    diag = report['diagnostics']
    label = scene['scene'] or 'battle'
    location = scene['level_name'] or 'unknown level'
    size = f"{scene['render_width']}x{scene['render_height']}" if scene['render_width'] and scene['render_height'] else 'unknown render size'
    targets = observer['actor_target_samples']
    hits = str(observer['actor_hit_events']) if observer['actor_hit_available'] else 'unavailable'
    reason = report['reason'] or 'missing producer summary'
    lines = [
        f"{report['verdict']} ({report['behavior_verdict']}) | {label} | {location} | {size} | {reason[:240]}",
        f"{report['completeness']['unique_npcs']} NPCs | {battle['rounds_observed']} sampled rounds | "
        f"{battle['selected_opponent_hits']} opponent hits | {battle['external_hits']} external | "
        f"{battle['same_side_hits']} same-side | {battle['death_events']} deaths",
        f"Shooters={diag['shooters_count']}/{diag['eligible_fighters_count']} ({diag['shooter_ratio']}) | "
        f"blind_pacing={diag['blind_pacing_npcs']} | stalls_8s_unocc={diag['unoccluded_fire_stalls_8s']} {diag['fire_stall_causes_8s']}",
        f"Camera confirmed={observer['free_camera_position_confirmed']} | actor targets={targets} | actor hits={hits} | "
        f"observer actions={observer['observer_interventions']}",
    ]
    if launcher:
        lines.append(f"Engine exit={launcher.get('exit_code')} | timed out={launcher.get('timed_out')} | sources unchanged={launcher.get('source_unchanged')}")
    if report.get('assertion_checks'):
        failed = [c['name'] for c in report['assertion_checks'] if not c['passed']]
        lines.append(f"Assertions: {len(report['assertion_checks']) - len(failed)}/{len(report['assertion_checks'])} passed" +
                     (f" (failed: {', '.join(failed)})" if failed else ''))
    if report.get('order_checks'):
        passed = sum(1 for c in report['order_checks'] if c['passed'])
        lines.append(f"Order checks: {passed}/{len(report['order_checks'])} passed")
    if scene['ff_pick_cut_behind'] is not None:
        lines.append(f"Friendly-fire pick beyond target: {scene['ff_pick_cut_behind']} m")
    wave = report.get('reinforcement')
    if wave:
        lines.append(
            f"Reinforcement {wave['squad_id']} | trigger={wave['trigger_ms']} ms | spawn={wave['spawn_ms']} ms | "
            f"order={wave['order_ms']} ms | contact={wave['first_contact_ms']} ms | "
            f"hits delivered={wave['hits_delivered']}, received={wave['hits_received']} | "
            f"trigger hit verified={wave['trigger_hit_verified']} | overlapped first wave={wave['overlapped_initial_battle']}"
        )
    for name, region in report['map_coverage'].get('regions', {}).items():
        counts = region['unique_npcs_by_side']
        lines.append(f"{name}: {counts['attacker']} attacker NPCs, {counts['defender']} defender NPCs, "
                     f"{region['selected_opponent_hits_either_inside']} opponent hits with a participant inside")
    walking = sum(len(npc['walking_in_place_suspects']) for npc in report['npcs'])
    quiet = sum(len(npc['visible_enemy_no_ammo_change']) for npc in report['npcs'])
    lines.append(f"Windows: {walking} stationary walking, {quiet} visible enemy without ammo change. See report.md for evidence.")
    if report['issues']:
        lines.append(f"{len(report['issues'])} data issues. First: {report['issues'][0][:240]}")
    return '\n'.join(lines)


def _load_assertions(raw: str | None) -> dict | None:
    if not raw:
        return None
    raw_s = raw.strip()
    if raw_s.startswith('{'):
        return json.loads(raw_s)
    return json.loads(Path(raw_s).read_text(encoding='utf-8'))


def analyze_doors(jsonl_path: Path, summary: dict | None = None,
                  console_log: dict | None = None, assertions: dict | None = None) -> dict:
    """Analyze native-door-qa.jsonl telemetry for open/close/oscillation/transit/firefight metrics."""
    events: list[dict] = []
    issues: list[str] = []
    with jsonl_path.open(encoding='utf-8') as f:
        for idx, line in enumerate(f, 1):
            s = line.strip()
            if not s:
                continue
            try:
                events.append(json.loads(s))
            except ValueError as exc:
                issues.append(f'line {idx}: {exc}')

    door_events = [e for e in events if e.get('event') in (
        'door_open', 'door_close', 'door_close_action', 'door_use_callback',
        'door_guard_block', 'door_hit', 'door_state_change',
        'door_fastcall_open_done', 'door_fastcall_close_done',
    )]
    transitions: list[dict] = []
    door_last_state: dict[int, bool | None] = {}
    door_last_toggle_t: dict[int, list[tuple[int, str]]] = {}
    oscillations: list[dict] = []
    guard_blocks = 0
    door_hits = 0
    actor_uses = 0
    closed_before_first_open: dict[int, bool] = {}

    for e in events:
        ev = e.get('event')
        did = e.get('door_id')
        t = e.get('t_ms') or 0
        if ev == 'door_guard_block':
            guard_blocks += 1
        elif ev == 'door_hit':
            door_hits += 1
        elif ev == 'door_use_callback' and e.get('is_actor'):
            actor_uses += 1
        elif ev == 'door_state_change' and isinstance(did, int):
            fr = e.get('from_closed')
            to = e.get('to_closed')
            if fr is not None and to is not None and fr != to:
                kind = 'open' if (fr is True and to is False) else 'close'
                transitions.append({
                    't_ms': t, 'door_id': did, 'name': e.get('name'),
                    'from_closed': fr, 'to_closed': to, 'kind': kind,
                    'angle_rad': e.get('angle_rad'),
                    'ignore_dynamics': e.get('ignore_dynamics'),
                })
                hist = door_last_toggle_t.setdefault(did, [])
                hist.append((t, kind))
                # Oscillation = open->close->open or close->open->close within 10s
                if len(hist) >= 3 and (hist[-1][0] - hist[-3][0]) <= 10000:
                    if hist[-3][1] == hist[-1][1] and hist[-2][1] != hist[-1][1]:
                        oscillations.append({
                            'door_id': did, 'name': e.get('name'),
                            't_start_ms': hist[-3][0], 't_end_ms': hist[-1][0],
                            'pattern': f'{hist[-3][1]}->{hist[-2][1]}->{hist[-1][1]}',
                        })
            door_last_state[did] = to
        elif ev == 'door_selected':
            for d in e.get('doors') or []:
                if isinstance(d.get('door_id'), int):
                    closed_before_first_open[d['door_id']] = d.get('st_closed')

    # Transit & dwell tracking per NPC
    samples = [e for e in events if e.get('event') == 'sample']
    npc_zones: dict[int, list[tuple[int, str, float | None, dict | None, bool]]] = {}
    npc_targets: dict[int, str | None] = {}
    npc_sides: dict[int, str | None] = {}
    last_all_clear_t: int | None = None
    final_door_closed: dict[int, bool | None] = {}
    max_ignore_dyn_stuck_ms = 0
    ig_dyn_since: dict[int, int] = {}

    for s in samples:
        t = s.get('t_ms') or 0
        any_near = False
        for d in s.get('doors') or []:
            did = d.get('door_id')
            if isinstance(did, int):
                final_door_closed[did] = d.get('st_closed')
                if d.get('ignore_dynamics') is True:
                    if did not in ig_dyn_since:
                        ig_dyn_since[did] = t
                    else:
                        max_ignore_dyn_stuck_ms = max(max_ignore_dyn_stuck_ms, t - ig_dyn_since[did])
                else:
                    ig_dyn_since.pop(did, None)
        for n in s.get('npcs') or []:
            nid = n.get('id')
            if not isinstance(nid, int):
                continue
            npc_targets[nid] = n.get('target_side')
            npc_sides[nid] = n.get('side')
            dd = n.get('dist_to_door')
            if n.get('alive') and isinstance(dd, (int, float)) and dd <= 4.5:
                any_near = True
            npc_zones.setdefault(nid, []).append((t, n.get('zone', 'unknown'), dd, n.get('pos'), bool(n.get('alive'))))
        if not any_near and last_all_clear_t is None and samples and t > (samples[0].get('t_ms') or 0) + 5000:
            last_all_clear_t = t
        elif any_near:
            last_all_clear_t = None

    completed = 0
    total_directed = 0
    max_dwell_ms = 0
    stuck_npcs: list[int] = []
    for nid, track in npc_zones.items():
        tgt = npc_targets.get(nid)
        if tgt in ('A', 'B'):
            total_directed += 1
            if any(z == tgt for _, z, _, _, _ in track):
                completed += 1
        # Compute continuous threshold dwell
        dw_start = None
        for t, z, dd, _, alive in track:
            if not alive:
                dw_start = None
                continue
            if z == 'threshold':
                if dw_start is None:
                    dw_start = t
                else:
                    max_dwell_ms = max(max_dwell_ms, t - dw_start)
            else:
                dw_start = None
        # Detect stuck near door: alive, not at target, moved < 0.8m over >= 4s while within 4.5m of door
        win_start = None
        for t, z, dd, pos, alive in track:
            if not alive or not pos or not isinstance(dd, (int, float)) or dd > 4.5 or (tgt and z == tgt):
                win_start = None
                continue
            if win_start is None:
                win_start = (t, pos)
            else:
                dt = t - win_start[0]
                disp = math.hypot(pos['x'] - win_start[1]['x'], pos['z'] - win_start[1]['z'])
                if disp >= 0.8:
                    win_start = (t, pos)
                elif dt >= 4000:
                    stuck_npcs.append(nid)
                    break

    stats = (summary or {}).get('stats') or {}
    shots_fired = stats.get('shots_fired', 0)
    shots_closed = stats.get('shots_into_closed_door', 0)
    opp_hits = stats.get('opponent_hits', 0)
    same_hits = stats.get('same_side_hits', 0)
    lua_errors = (console_log or {}).get('lua_errors', {}).get('count', stats.get('lua_errors', 0))
    completion_ratio = (completed / total_directed) if total_directed > 0 else None
    clean_close_after_clear = None
    if last_all_clear_t is not None and final_door_closed:
        clean_close_after_clear = all(v is True for v in final_door_closed.values() if v is not None)

    metrics = {
        'total_directed_npcs': total_directed,
        'completed_npcs': completed,
        'completion_ratio': round(completion_ratio, 3) if completion_ratio is not None else None,
        'max_threshold_dwell_ms': max_dwell_ms,
        'stuck_at_door_npcs': len(stuck_npcs),
        'stuck_npc_ids': stuck_npcs,
        'door_opens': stats.get('opens', 0),
        'door_closes': stats.get('closes', 0),
        'state_transitions': len(transitions),
        'oscillations': len(oscillations),
        'guard_blocks': guard_blocks,
        'door_hits': door_hits,
        'actor_uses': actor_uses,
        'max_ignore_dynamics_ms': max_ignore_dyn_stuck_ms,
        'clean_close_after_clear': clean_close_after_clear,
        'shots_fired': shots_fired,
        'shots_into_closed_door': shots_closed,
        'opponent_hits': opp_hits,
        'same_side_hits': same_hits,
        'lua_errors': lua_errors,
    }

    checks: list[dict] = []
    if assertions and summary is not None and summary.get('verdict') == 'EXERCISED':
        if 'min_completion_ratio' in assertions:
            exp = assertions['min_completion_ratio']
            ok_c = completion_ratio is not None and completion_ratio >= exp
            checks.append({'name': 'min_completion_ratio', 'actual': metrics['completion_ratio'], 'expected': f'>= {exp}', 'passed': ok_c})
        if 'max_stuck_at_door_npcs' in assertions:
            exp = assertions['max_stuck_at_door_npcs']
            checks.append({'name': 'max_stuck_at_door_npcs', 'actual': len(stuck_npcs), 'expected': f'<= {exp}', 'passed': len(stuck_npcs) <= exp})
        if 'max_oscillations' in assertions:
            exp = assertions['max_oscillations']
            checks.append({'name': 'max_oscillations', 'actual': len(oscillations), 'expected': f'<= {exp}', 'passed': len(oscillations) <= exp})
        if 'forbid_door_open' in assertions and assertions['forbid_door_open']:
            npc_opens = sum(1 for tr in transitions if tr['kind'] == 'open')
            checks.append({'name': 'forbid_door_open', 'actual': npc_opens, 'expected': '== 0', 'passed': npc_opens == 0})
        if 'min_opponent_hits' in assertions:
            exp = assertions['min_opponent_hits']
            checks.append({'name': 'min_opponent_hits', 'actual': opp_hits, 'expected': f'>= {exp}', 'passed': opp_hits >= exp})
        if 'max_same_side_hits' in assertions:
            exp = assertions['max_same_side_hits']
            checks.append({'name': 'max_same_side_hits', 'actual': same_hits, 'expected': f'<= {exp}', 'passed': same_hits <= exp})
        if 'max_lua_errors' in assertions:
            exp = assertions['max_lua_errors']
            checks.append({'name': 'max_lua_errors', 'actual': lua_errors, 'expected': f'<= {exp}', 'passed': (lua_errors or 0) <= exp})

    verdict = (summary or {}).get('verdict') or ('ERROR' if summary is None else ('EXERCISED' if samples else 'INCONCLUSIVE'))
    behavior = 'PASS' if (verdict == 'EXERCISED' and checks and all(c['passed'] for c in checks)) else ('FAIL' if (verdict == 'EXERCISED' and checks) else verdict)
    return {
        'run_id': (summary or {}).get('run_id'),
        'scene': (summary or {}).get('scene'),
        'level_name': (summary or {}).get('level_name'),
        'test_kind': (summary or {}).get('test_kind'),
        'verdict': verdict,
        'behavior_verdict': behavior,
        'metrics': metrics,
        'transitions': transitions,
        'oscillations': oscillations,
        'actor_use_checks': (summary or {}).get('actor_use_checks', []),
        'assertion_checks': checks,
        'issues': issues,
        'tracked_doors': (summary or {}).get('tracked_doors', []),
        'door_center': (summary or {}).get('door_center'),
        'side_a_vertex': (summary or {}).get('side_a_vertex'),
        'side_b_vertex': (summary or {}).get('side_b_vertex'),
    }


def markdown_doors(report: dict) -> str:
    m = report.get('metrics') or {}
    lines = [
        f"# Door QA Report: {report.get('scene') or report.get('run_id')}",
        '',
        f"- Level: `{report.get('level_name')}` | Kind: `{report.get('test_kind')}` | Verdict: `{report.get('verdict')}` / `{report.get('behavior_verdict')}`",
        f"- Tracked doors: `{report.get('tracked_doors')}` | Center: `{report.get('door_center')}`",
        f"- Vertices: side_a=`{report.get('side_a_vertex')}` side_b=`{report.get('side_b_vertex')}`",
        '',
        '## Metrics',
        '| Metric | Value |',
        '| --- | ---: |',
    ]
    for k, v in m.items():
        if k == 'stuck_npc_ids':
            continue
        lines.append(f'| {k} | {v} |')
    lines += ['', '## Assertions']
    for c in report.get('assertion_checks') or []:
        mark = 'PASS' if c['passed'] else 'FAIL'
        lines.append(f"- [{mark}] `{c['name']}`: actual={c['actual']} (expected {c['expected']})")
    if report.get('oscillations'):
        lines += ['', '## Oscillations']
        for o in report['oscillations'][:20]:
            lines.append(f"- door `{o['door_id']}` ({o.get('name')}): `{o['pattern']}` {o['t_start_ms']}->{o['t_end_ms']}ms")
    if report.get('transitions'):
        lines += ['', f"## Door State Transitions ({len(report['transitions'])})"]
        for tr in report['transitions'][:30]:
            lines.append(f"- t={tr['t_ms']}ms door `{tr['door_id']}` ({tr.get('name')}): `{tr['kind']}` angle={tr.get('angle_rad')} ig_dyn={tr.get('ignore_dynamics')}")
    return '\n'.join(lines) + '\n'


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument('input', nargs='?', type=Path, help='native-battle.jsonl')
    ap.add_argument('--output-dir', type=Path, help='directory for report.json and report.md (default: input directory)')
    ap.add_argument('--sentinel', type=Path, help='summary JSON (default: sibling native-battle-summary.json, if present)')
    ap.add_argument('--console-log', type=Path, help='engine console.log path (default: sibling console.log, if present)')
    ap.add_argument('--assertions-json', help='JSON object string or path to assertions JSON')
    ap.add_argument('--brief', action='store_true', help='print compact evidence and write the full reports')
    ap.add_argument('--self-test', action='store_true')
    args = ap.parse_args()
    if args.self_test:
        self_test(); return 0
    if not args.input:
        ap.error('input JSONL is required unless --self-test is used')
    try:
        with args.input.open(encoding='utf-8') as f:
            events, issues = parse_lines(f)
    except OSError as exc:
        events, issues = [], [f'cannot read input: {exc}']
    sentinel_path = args.sentinel or args.input.with_name('native-battle-summary.json')
    sentinel, sentinel_issue = None, None
    if sentinel_path.exists():
        try:
            sentinel = json.loads(sentinel_path.read_text(encoding='utf-8'))
        except (OSError, ValueError) as exc:
            sentinel_issue = f'invalid sentinel: {exc}'
    elif args.sentinel:
        sentinel_issue = 'requested sentinel is missing'
    console_path = args.console_log or args.input.with_name('console.log')
    console_log = parse_console_log(console_path if console_path.exists() else None)
    assertions = _load_assertions(args.assertions_json)
    report = analyze(events, issues, sentinel, sentinel_issue, console_log=console_log, assertions=assertions)
    if sentinel is None and sentinel_issue is None:
        report['limitations'].append('Final native-battle-summary.json sentinel is absent; the run is not confirmed complete.')
        if report['verdict'] == 'EXERCISED':
            report['verdict'] = 'INCONCLUSIVE'
            report['behavior_verdict'] = 'INCONCLUSIVE'
    out = args.output_dir or args.input.parent
    out.mkdir(parents=True, exist_ok=True)
    (out / 'report.json').write_text(json.dumps(report, indent=2, ensure_ascii=False, allow_nan=False) + '\n', encoding='utf-8')
    (out / 'report.md').write_text(markdown(report), encoding='utf-8')
    if args.brief:
        launcher = None
        try:
            candidate = json.loads(args.input.with_name('launcher-result.json').read_text(encoding='utf-8'))
            if isinstance(candidate, dict):
                launcher = candidate
        except (OSError, ValueError):
            pass
        print(brief(report, launcher))
        print(f"Reports: {out/'report.md'}")
    else:
        print(f"{report['verdict']} ({report['behavior_verdict']}): {out/'report.json'}; {out/'report.md'}")
    return 2 if report['verdict'] == 'ERROR' else 0


if __name__ == '__main__':
    sys.exit(main())
