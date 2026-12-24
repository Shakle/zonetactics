#!/usr/bin/env python3
"""Run multi-scenario native QA suites, offline Lua tests, and A/B suite comparisons."""
from __future__ import annotations

import argparse
from datetime import datetime, timezone
import json
from pathlib import Path
import re
import subprocess
import sys
import time

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))

import run as qa_run  # noqa: E402

OFFLINE_RUNNER = HERE.parent / 'validation/garrison-defense-assault-20261117/run_all.py'


def run_offline_tests() -> dict:
    if not OFFLINE_RUNNER.is_file():
        return {'available': False, 'passed': False, 'error': f'Missing {OFFLINE_RUNNER}'}
    t0 = time.monotonic()
    proc = subprocess.run(
        [sys.executable, str(OFFLINE_RUNNER), '/tmp/gw_native_qa_offline_lua'],
        capture_output=True, text=True, check=False,
    )
    elapsed = round(time.monotonic() - t0, 3)
    combined = (proc.stdout + '\n' + proc.stderr).strip().splitlines()
    return {
        'available': True,
        'passed': proc.returncode == 0,
        'exit_code': proc.returncode,
        'elapsed_s': elapsed,
        'tail': combined[-15:],
    }


def load_suite_report(target: Path) -> dict:
    path = target / 'suite-report.json' if target.is_dir() else target
    return json.loads(path.read_text(encoding='utf-8'))


def compare_suites(path_a: Path, path_b: Path) -> str:
    rep_a = load_suite_report(path_a)
    rep_b = load_suite_report(path_b)
    by_a: dict[str, list[dict]] = {}
    for row in rep_a.get('scenarios', []):
        by_a.setdefault(row['scene'], []).append(row)
    by_b: dict[str, list[dict]] = {}
    for row in rep_b.get('scenarios', []):
        by_b.setdefault(row['scene'], []).append(row)
    scenes = list(dict.fromkeys([*by_a.keys(), *by_b.keys()]))

    def agg(rows: list[dict], key: str, mode: str = 'avg') -> str:
        vals = [r.get(key) for r in rows if isinstance(r.get(key), (int, float))]
        if not vals:
            return '—'
        if mode == 'sum' or len(vals) == 1:
            total = sum(vals)
            return str(round(total, 3) if isinstance(total, float) else total)
        avg = sum(vals) / len(vals)
        return f'{avg:.1f}' if key != 'shooter_ratio' else f'{avg:.3f}'

    def verdict_str(rows: list[dict], field: str) -> str:
        if not rows:
            return '—'
        if len(rows) == 1:
            return str(rows[0].get(field, '—'))
        counts: dict[str, int] = {}
        for r in rows:
            val = str(r.get(field, '—'))
            counts[val] = counts.get(val, 0) + 1
        return '/'.join(f'{k}:{v}' for k, v in counts.items())

    def fail_str(rows: list[dict]) -> str:
        if not rows:
            return '—'
        n = sum(1 for r in rows if r.get('verdict') != 'EXERCISED' or r.get('behavior_verdict') != 'PASS')
        return f'{n}/{len(rows)}'

    lines = [
        f"# Comparison: {rep_a.get('label', path_a.name)} -> {rep_b.get('label', path_b.name)}", '',
        '| Scene | Repeats A/B | Verdict A -> B | Behavior A -> B | Inconcl/Fail A->B | Rounds A->B | Opp Hits A->B | FF A->B | Stalls8s A->B | ShooterRatio A->B | BlindPacing A->B |',
        '| --- | :---: | --- | --- | :---: | --- | --- | --- | --- | --- | --- |',
    ]
    for sc in scenes:
        a_rows = by_a.get(sc, [])
        b_rows = by_b.get(sc, [])
        lines.append(
            f"| {sc} | {len(a_rows)}/{len(b_rows)} | {verdict_str(a_rows, 'verdict')} -> {verdict_str(b_rows, 'verdict')} | "
            f"{verdict_str(a_rows, 'behavior_verdict')} -> {verdict_str(b_rows, 'behavior_verdict')} | "
            f"{fail_str(a_rows)}->{fail_str(b_rows)} | "
            f"{agg(a_rows, 'rounds_observed')}->{agg(b_rows, 'rounds_observed')} | "
            f"{agg(a_rows, 'selected_opponent_hits')}->{agg(b_rows, 'selected_opponent_hits')} | "
            f"{agg(a_rows, 'same_side_hits', 'sum')}->{agg(b_rows, 'same_side_hits', 'sum')} | "
            f"{agg(a_rows, 'unoccluded_fire_stalls_8s', 'sum')}->{agg(b_rows, 'unoccluded_fire_stalls_8s', 'sum')} | "
            f"{agg(a_rows, 'shooter_ratio')}->{agg(b_rows, 'shooter_ratio')} | "
            f"{agg(a_rows, 'blind_pacing_npcs', 'sum')}->{agg(b_rows, 'blind_pacing_npcs', 'sum')} |"
        )
    return '\n'.join(lines) + '\n'


def summarize_attempt(scene: str, qa: Path, ok_exec: bool, repeat: int | None = None, seed: int | None = None) -> dict:
    launcher = {}
    report = {}
    lpath = qa / 'launcher-result.json'
    rpath = qa / 'report.json'
    if lpath.is_file():
        launcher = json.loads(lpath.read_text(encoding='utf-8'))
    if rpath.is_file():
        report = json.loads(rpath.read_text(encoding='utf-8'))
    battle = report.get('battle_evidence', {})
    diag = report.get('diagnostics', {})
    clog = report.get('console_log') or {}
    return {
        'scene': scene,
        'repeat': repeat,
        'seed': seed,
        'run_id': qa.name,
        'run_dir': str(qa),
        'execution_ok': ok_exec,
        'verdict': report.get('verdict') or (launcher.get('summary') or {}).get('verdict') or 'ERROR',
        'behavior_verdict': report.get('behavior_verdict') or launcher.get('behavior_verdict') or 'ERROR',
        'reason': report.get('reason') or (launcher.get('summary') or {}).get('reason') or launcher.get('summary_error'),
        'elapsed_s': launcher.get('engine_elapsed_s'),
        'rounds_observed': battle.get('rounds_observed'),
        'selected_opponent_hits': battle.get('selected_opponent_hits'),
        'external_hits': battle.get('external_hits'),
        'same_side_hits': battle.get('same_side_hits'),
        'death_events': battle.get('death_events'),
        'shooter_ratio': diag.get('shooter_ratio'),
        'blind_pacing_npcs': diag.get('blind_pacing_npcs'),
        'in_smart_cover_alive_ms': diag.get('in_smart_cover_alive_ms'),
        'crouch_in_open_ratio': diag.get('crouch_in_open_ratio'),
        'max_frame_dt_ms': diag.get('max_frame_dt_ms'),
        'unoccluded_fire_stalls_8s': diag.get('unoccluded_fire_stalls_8s'),
        'fire_stall_causes_8s': diag.get('fire_stall_causes_8s'),
        'fire_stall_causes_5s': diag.get('fire_stall_causes_5s'),
        'same_side_hit_details': report.get('same_side_hit_details', []),
        'order_checks': report.get('order_checks', []),
        'squad_contact_stats': report.get('squad_contact_stats', {}),
        'map_coverage': report.get('map_coverage', {}),
        'isolation': report.get('isolation', {}),
        'lua_errors': (clog.get('lua_errors') or {}).get('count'),
        'assertion_checks': report.get('assertion_checks', []),
    }


def render_suite_markdown(suite_report: dict) -> str:
    lines = [
        f"# Native QA Suite Report: {suite_report['label']}", '',
        f"Started UTC: {suite_report['started_utc']} | Duration: {suite_report['elapsed_s']}s | Suite: `{suite_report['suite']}`", '',
    ]
    offline = suite_report.get('offline_tests')
    if offline:
        lines += [
            f"Offline Lua tests: **{'PASS' if offline.get('passed') else 'FAIL'}** ({offline.get('elapsed_s')}s)",
            '',
        ]
        for row in offline.get('tail', []):
            lines.append(f"    {row}")
        lines.append('')
    counts = suite_report['counts']
    lines += [
        f"Scenarios: total={counts['total']} | PASS={counts['PASS']} | WARN={counts['WARN']} | "
        f"FAIL={counts['FAIL']} | INCONCLUSIVE={counts['INCONCLUSIVE']} | ERROR={counts['ERROR']}", '',
        '| Scene | Verdict | Behavior | Rounds | Opp Hits | Ext | FF | ShooterRatio | BlindPacing | Stalls8s (Unocc) | Causes 8s | LuaErr | Run ID |',
        '| --- | --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | --- | ---: | --- |',
    ]
    for r in suite_report['scenarios']:
        causes = r.get('fire_stall_causes_8s') or {}
        causes_s = ', '.join(f'{k}:{v}' for k, v in causes.items()) if causes else '—'
        lines.append(
            f"| {r['scene']} | {r['verdict']} | {r['behavior_verdict']} | "
            f"{r.get('rounds_observed', '—')} | {r.get('selected_opponent_hits', '—')} | "
            f"{r.get('external_hits', '—')} | {r.get('same_side_hits', '—')} | "
            f"{r.get('shooter_ratio', '—')} | {r.get('blind_pacing_npcs', '—')} | "
            f"{r.get('unoccluded_fire_stalls_8s', '—')} | {causes_s} | "
            f"{r.get('lua_errors', '—')} | `{r.get('run_id', '—')}` |"
        )
    lines += ['', '## Failed Assertions & Root Causes', '']
    any_fail = False
    for r in suite_report['scenarios']:
        failed = [c for c in (r.get('assertion_checks') or []) if not c.get('passed')]
        if failed or r['verdict'] != 'EXERCISED' or r['behavior_verdict'] not in ('PASS',):
            any_fail = True
            lines.append(f"### {r['scene']} (`{r['verdict']}` / `{r['behavior_verdict']}`)")
            lines.append(f"- Reason: `{r.get('reason')}`")
            lines.append(f"- Report: `{Path(r['run_dir']) / 'report.md'}`")
            for c in failed:
                lines.append(f"- FAIL `{c['name']}`: actual={c['actual']} (expected {c['expected']})")
            for ff in r.get('same_side_hit_details', []):
                lines.append(
                    f"- FF t={ff['t_ms']}ms: attacker={ff['attacker_id']} ({ff['attacker_name']}, scheme={ff['attacker_scheme']}, "
                    f"role={ff['attacker_role']}, state={ff['attacker_state']}, safe_lane={ff['attacker_safe_lane']}) "
                    f"-> victim={ff['victim_id']} dist={ff['distance_m']} bone={ff['bone']}"
                )
            lines.append('')
    if not any_fail:
        lines.append('All scenarios passed every assertion.')
    return '\n'.join(lines) + '\n'


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--suite', choices=('smoke', 'full', 'pda-ops', 'stage2', 'stage3', 'tactical-mastery', 'all'), default='full')
    parser.add_argument('--scenes', help='comma-separated scene names overriding --suite')
    parser.add_argument('--label', default='suite', help='label suffix for suite report directory')
    parser.add_argument('--offline', action='store_true', help='run offline Lua validation suite first')
    parser.add_argument('--repeat', type=int, default=1)
    parser.add_argument('--seed', type=int, default=42)
    parser.add_argument('--source-gamedata', type=Path, default=qa_run.DEFAULT_SOURCE_GAMEDATA)
    parser.add_argument('--runtime', type=Path, default=qa_run.DEFAULT_RUNTIME)
    parser.add_argument('--runs-dir', type=Path, default=qa_run.DEFAULT_RUNS_DIR)
    parser.add_argument('--no-isolate-arena', action='store_true')
    parser.add_argument('--require-pass', action='store_true', help='exit 2 unless every scenario has behavior_verdict==PASS')
    parser.add_argument('--fail-fast', action='store_true', help='stop suite immediately on the first non-PASS scenario')
    parser.add_argument('--compare', nargs=2, type=Path, metavar=('SUITE_A', 'SUITE_B'),
                        help='compare two existing suite-report.json files/dirs and exit')
    args = parser.parse_args(argv)

    if args.compare:
        print(compare_suites(args.compare[0], args.compare[1]))
        return 0

    if not re.fullmatch(r'[A-Za-z0-9._-]+', args.label):
        print('Invalid --label (use A-Za-z0-9._-)', file=sys.stderr)
        return 2

    t_suite_start = time.monotonic()
    started_utc = datetime.now(timezone.utc)
    catalog = qa_run.load_scenarios_catalog()
    if args.scenes:
        scene_list = [s.strip() for s in args.scenes.split(',') if s.strip()]
    else:
        scene_list = list(catalog['suites'][args.suite])
    for sc in scene_list:
        if sc not in catalog['scenarios']:
            print(f'Unknown scene in suite: {sc}', file=sys.stderr)
            return 2

    offline_res = None
    if args.offline:
        print('Running offline Lua test suites...', flush=True)
        offline_res = run_offline_tests()
        print(f"Offline Lua tests: {'PASS' if offline_res['passed'] else 'FAIL'} ({offline_res['elapsed_s']}s)", flush=True)

    runs_dir = args.runs_dir.resolve()
    runtime = args.runtime.resolve()
    source_gamedata = args.source_gamedata.resolve()
    runs_dir.mkdir(parents=True, exist_ok=True)
    qa_run.require_no_running_game()

    results = []
    total_runs = len(scene_list) * args.repeat
    run_idx = 0
    stopped_early = False
    for sc in scene_list:
        sc_cfg = catalog['scenarios'][sc]
        for rep in range(1, args.repeat + 1):
            run_idx += 1
            seed = args.seed + rep - 1
            save_name = qa_run.validate_save_name(sc_cfg.get('save', 'last'))
            ckpt_spec = sc_cfg.get('checkpoint')
            ckpt = qa_run.resolve_checkpoint(ckpt_spec, runs_dir, catalog) if ckpt_spec else None
            isolate = False if args.no_isolate_arena else bool(sc_cfg.get('isolate_arena', True))
            iso_r = int(sc_cfg.get('isolate_radius_m', 220))
            duration = int(sc_cfg.get('duration', 90))
            observer = sc_cfg.get('observer', 'invisible-freecam')
            reinforce = sc_cfg.get('reinforce') is True
            fixture = sc_cfg.get('fixture')
            assertions = sc_cfg.get('assertions')
            print(f'=== [{run_idx}/{total_runs}] [{sc}] (rep {rep}/{args.repeat}, duration={duration}s, checkpoint={ckpt_spec or save_name}) ===', flush=True)
            try:
                qa, before = qa_run.prepare_attempt(
                    runtime, source_gamedata, qa_run.PROBE, runs_dir,
                    sc_cfg['mode'], save_name, duration, seed, rep, observer, '384x216',
                    sc, None, None, 2, 10, checkpoint=ckpt, reinforce=reinforce,
                    isolate_arena=isolate, isolate_radius_m=iso_r,
                    fixture=fixture, assertions=assertions,
                )
                ok_exec = qa_run.run_attempt(
                    runtime, source_gamedata, qa, before, sc_cfg['mode'], save_name, duration,
                    checkpoint=ckpt, assertions=assertions,
                )
                results.append(summarize_attempt(sc, qa, ok_exec, repeat=rep, seed=seed))
            except (qa_run.QAError, OSError, subprocess.SubprocessError) as exc:
                results.append({
                    'scene': sc, 'run_id': None, 'run_dir': '', 'execution_ok': False,
                    'verdict': 'ERROR', 'behavior_verdict': 'ERROR', 'reason': str(exc),
                })
            result = results[-1]
            passed = result['verdict'] == 'EXERCISED' and result['behavior_verdict'] == 'PASS'
            detail = result['run_id'] if passed else result['reason'] or result['run_id']
            status = f"[{run_idx}/{total_runs}] {sc} - {result['behavior_verdict']} ({result['verdict']})"
            print(f"{status} - {detail}" if detail else status, flush=True)
            if args.fail_fast and not passed:
                print(f"Fail-fast triggered on [{run_idx}/{total_runs}] {sc}", flush=True)
                stopped_early = True
                break
        if stopped_early:
            break

    counts = {k: 0 for k in ('PASS', 'WARN', 'FAIL', 'INCONCLUSIVE', 'ERROR')}
    for r in results:
        bv = r.get('behavior_verdict', 'ERROR')
        counts[bv] = counts.get(bv, 0) + 1
    counts['total'] = len(results)

    suite_dir = runs_dir / 'suites' / f'{started_utc:%Y%m%dT%H%M%SZ}-{args.label}'
    suite_dir.mkdir(parents=True, exist_ok=True)
    suite_report = {
        'label': args.label,
        'suite': args.suite if not args.scenes else 'custom',
        'started_utc': started_utc.isoformat(),
        'elapsed_s': round(time.monotonic() - t_suite_start, 3),
        'source_gamedata': str(source_gamedata),
        'offline_tests': offline_res,
        'counts': counts,
        'scenarios': results,
    }
    qa_run.write_json(suite_dir / 'suite-report.json', suite_report)
    (suite_dir / 'suite-report.md').write_text(render_suite_markdown(suite_report), encoding='utf-8')
    print(f'Suite report written: {suite_dir / "suite-report.md"}', flush=True)

    if args.require_pass:
        if offline_res and not offline_res['passed']:
            return 2
        if counts['FAIL'] > 0 or counts['INCONCLUSIVE'] > 0 or counts['ERROR'] > 0 or counts['WARN'] > 0:
            return 2
    return 0


if __name__ == '__main__':
    raise SystemExit(main())
