import json
from pathlib import Path
import unittest

from analyze import analyze, parse_lines, render_timeline_svg
from run_suite import compare_suites
import tempfile


SCENARIOS = json.loads(Path(__file__).with_name('scenarios.json').read_text(encoding='utf-8'))
MATRIX_SCENE = 'pole-pda-commands-matrix'


class PhaseBOrderChecksTest(unittest.TestCase):
    def setUp(self):
        self.scenario = SCENARIOS['scenarios'][MATRIX_SCENE]
        self.assertions = self.scenario['assertions']
        self.order_checks = [(name, True) for name in self.assertions['required_order_checks']]

    def assess(self, order_checks, verdict, **summary_overrides):
        total = len(order_checks)
        events = [
            {'event': 'run_start', 't_ms': 0, 'scene': MATRIX_SCENE, 'mode': self.scenario['mode']},
            {'event': 'sample', 't_ms': 0, 'id': 1, 'side': 'attacker', 'online': True, 'alive': True},
            *({'event': 'order_check', 't_ms': 1000, 'name': name, 'passed': passed}
              for name, passed in order_checks),
            {'event': 'summary', 't_ms': 2000, 'verdict': 'EXERCISED',
             'order_checks_total': total, 'order_checks_passed': sum(passed for _, passed in order_checks),
             **summary_overrides},
        ]
        parsed, issues = parse_lines(json.dumps(event) for event in events)
        self.assertEqual(issues, [])
        report = analyze(parsed, issues, assertions=self.assertions)
        self.assertEqual(report['verdict'], 'EXERCISED')
        self.assertEqual(report['behavior_verdict'], verdict)
        return {check['name'] for check in report['assertion_checks'] if not check['passed']}

    def test_required_sequences_are_configured_for_the_pda_scenes(self):
        expected_counts = {
            MATRIX_SCENE: 12,
            'pole-pda-capture-neutral': 6,
            'pole-midcombat-redirect-retreat': 5,
            'pole-pda-reinforce-under-fire': 3,
            'warehouse-pda-2squad-regroup-assault': 2,
        }
        configured = {
            scene: assertions['required_order_checks']
            for scene in SCENARIOS['suites']['pda-ops']
            if 'required_order_checks' in (assertions := SCENARIOS['scenarios'][scene]['assertions'])
        }
        self.assertEqual({scene: len(names) for scene, names in configured.items()}, expected_counts)
        for scene, names in configured.items():
            with self.subTest(scene=scene):
                self.assertEqual(len(set(names)), len(names))

    def test_stage3_scenes_and_tampered_controls(self):
        stage3_scenes = SCENARIOS['suites']['stage3']
        self.assertEqual(len(stage3_scenes), 5)
        for scene_name in stage3_scenes:
            sc = SCENARIOS['scenarios'][scene_name]
            assertions = sc['assertions']
            checks = [(name, True) for name in assertions['required_order_checks']]
            regions = sc['fixture']['regions']
            min_reg = assertions.get('min_region_attackers', {})
            sample_events = []
            for idx, (rname, need) in enumerate(min_reg.items()):
                box = regions[rname]
                pt = {
                    'x': (box['min']['x'] + box['max']['x']) / 2.0,
                    'y': (box['min']['y'] + box['max']['y']) / 2.0,
                    'z': (box['min']['z'] + box['max']['z']) / 2.0,
                }
                for n in range(need):
                    sample_events.append({
                        'event': 'sample', 't_ms': 500 + n * 250, 'id': 100 + idx * 10 + n,
                        'squad_id': 200 + idx, 'side': 'attacker', 'online': True, 'alive': True,
                        'pos': pt, 'weapon_id': 1, 'ammo': 29, 'weapon_state': 1,
                    })
            if not sample_events:
                sample_events.append({
                    'event': 'sample', 't_ms': 500, 'id': 101, 'squad_id': 201,
                    'side': 'attacker', 'online': True, 'alive': True,
                    'pos': {'x': 0, 'y': 0, 'z': 0}, 'weapon_id': 1, 'ammo': 29, 'weapon_state': 1,
                })
            sample_events.append({
                'event': 'sample', 't_ms': 500, 'id': 901, 'squad_id': 301,
                'side': 'defender', 'online': True, 'alive': True,
                'pos': {'x': 5, 'y': 0, 'z': 5}, 'weapon_id': 2, 'ammo': 29, 'weapon_state': 1,
            })
            # Ensure rounds, hits, and min_attacking_squads_contact if required
            for idx in range(assertions.get('min_attacking_squads_contact', 1)):
                nid = 100 + idx * 10 if min_reg else 101
                sqid = 200 + idx if min_reg else 201
                sample_events.append({
                    'event': 'sample', 't_ms': 0, 'id': nid, 'squad_id': sqid,
                    'side': 'attacker', 'online': True, 'alive': True,
                    'pos': {'x': idx * 5, 'y': 0, 'z': 0}, 'weapon_id': 1, 'ammo': 30, 'weapon_state': 1,
                })
                sample_events.append({
                    'event': 'sample', 't_ms': 1000, 'id': nid, 'squad_id': sqid,
                    'side': 'attacker', 'online': True, 'alive': True,
                    'pos': {'x': idx * 5, 'y': 0, 'z': 0}, 'weapon_id': 1, 'ammo': 29, 'weapon_state': 1,
                })
                sample_events.append({
                    'event': 'hit', 't_ms': 1100, 'id': 901, 'attacker_id': nid, 'amount': 0.2,
                })
            base_events = [
                {'event': 'run_start', 't_ms': 0, 'scene': scene_name, 'mode': sc['mode'], 'scene_regions': regions},
                *sorted(sample_events, key=lambda e: e['t_ms']),
                *({'event': 'order_check', 't_ms': 1500, 'name': n, 'passed': p} for n, p in checks),
                {'event': 'summary', 't_ms': 2000, 'verdict': 'EXERCISED',
                 'order_checks_total': len(checks), 'order_checks_passed': len(checks)},
            ]
            parsed, issues = parse_lines(json.dumps(e) for e in base_events)
            self.assertEqual(issues, [], scene_name)
            rep = analyze(parsed, issues, assertions=assertions)
            self.assertEqual(rep['behavior_verdict'], 'PASS', (scene_name, rep['assertion_checks']))

            # Broken control 1: missing final order check -> FAIL
            broken_missing = base_events[:-2] + [
                {'event': 'summary', 't_ms': 2000, 'verdict': 'EXERCISED',
                 'order_checks_total': len(checks) - 1, 'order_checks_passed': len(checks) - 1}
            ]
            p_m, i_m = parse_lines(json.dumps(e) for e in broken_missing)
            self.assertEqual(analyze(p_m, i_m, assertions=assertions)['behavior_verdict'], 'FAIL', scene_name)

            # Broken control 2: missing required region entry -> FAIL
            if min_reg:
                no_reg = [e for e in base_events if not (e['event'] == 'sample' and e.get('side') == 'attacker' and e['t_ms'] in (500, 750))]
                p_r, i_r = parse_lines(json.dumps(e) for e in no_reg)
                self.assertEqual(analyze(p_r, i_r, assertions=assertions)['behavior_verdict'], 'FAIL', scene_name)

    def test_complete_sequence_with_equal_timestamps_passes(self):
        self.assertEqual(self.assess(self.order_checks, 'PASS'), set())

    def test_missing_stage_fails_even_when_all_reported_checks_pass(self):
        failed = self.assess(self.order_checks[:-1], 'FAIL')
        self.assertEqual(failed, {'required_order_checks'})

    def test_duplicate_in_place_of_missing_stage_fails_with_matching_counters(self):
        checks = self.order_checks[:-1] + [self.order_checks[-2]]
        self.assertEqual(self.assess(checks, 'FAIL'), {'required_order_checks'})

    def test_swapped_stages_fail_even_when_timestamps_match(self):
        checks = self.order_checks[:2][::-1] + self.order_checks[2:]
        self.assertEqual(self.assess(checks, 'FAIL'), {'required_order_checks'})

    def test_failed_stage_fails_with_matching_counters(self):
        last_name, _ = self.order_checks[-1]
        checks = self.order_checks[:-1] + [(last_name, False)]
        self.assertEqual(self.assess(checks, 'FAIL'), {'require_all_order_checks_pass'})

    def test_each_inconsistent_summary_counter_fails(self):
        for field in ('order_checks_total', 'order_checks_passed'):
            for value in (len(self.order_checks) - 1, None):
                with self.subTest(field=field, value=value):
                    self.assertEqual(self.assess(self.order_checks, 'FAIL', **{field: value}), {field})

    def test_compare_suites_aggregates_all_repeats(self):
        with tempfile.TemporaryDirectory() as tmp:
            a_path = Path(tmp) / 'a.json'
            b_path = Path(tmp) / 'b.json'
            a_rows = [
                {'scene': 's1', 'verdict': 'EXERCISED', 'behavior_verdict': 'PASS', 'rounds_observed': 100,
                 'selected_opponent_hits': 40, 'same_side_hits': 0, 'unoccluded_fire_stalls_8s': 0,
                 'shooter_ratio': 0.8, 'blind_pacing_npcs': 0},
                {'scene': 's1', 'verdict': 'EXERCISED', 'behavior_verdict': 'FAIL', 'rounds_observed': 200,
                 'selected_opponent_hits': 60, 'same_side_hits': 1, 'unoccluded_fire_stalls_8s': 1,
                 'shooter_ratio': 0.6, 'blind_pacing_npcs': 0},
            ]
            b_rows = [
                {'scene': 's1', 'verdict': 'EXERCISED', 'behavior_verdict': 'PASS', 'rounds_observed': 120,
                 'selected_opponent_hits': 50, 'same_side_hits': 0, 'unoccluded_fire_stalls_8s': 0,
                 'shooter_ratio': 0.9, 'blind_pacing_npcs': 0},
                {'scene': 's1', 'verdict': 'EXERCISED', 'behavior_verdict': 'PASS', 'rounds_observed': 140,
                 'selected_opponent_hits': 70, 'same_side_hits': 0, 'unoccluded_fire_stalls_8s': 0,
                 'shooter_ratio': 0.7, 'blind_pacing_npcs': 0},
            ]
            a_path.write_text(json.dumps({'label': 'a', 'scenarios': a_rows}), encoding='utf-8')
            b_path.write_text(json.dumps({'label': 'b', 'scenarios': b_rows}), encoding='utf-8')
            md = compare_suites(a_path, b_path)
            self.assertIn('2/2', md)
            self.assertIn('PASS:1/FAIL:1 -> PASS:2', md)
            self.assertIn('150.0->130.0', md)
            svg = render_timeline_svg([
                {'event': 'run_start', 't_ms': 0, 'scene': MATRIX_SCENE,
                 'scene_regions': {'yard': {'min': {'x': 0, 'y': 0, 'z': 0}, 'max': {'x': 20, 'y': 3, 'z': 20}}}},
                {'event': 'sample', 't_ms': 0, 'id': 1, 'squad_id': 10, 'side': 'attacker', 'online': True, 'pos': {'x': 2, 'y': 0, 'z': 2}},
                {'event': 'sample', 't_ms': 500, 'id': 1, 'squad_id': 10, 'side': 'attacker', 'online': True, 'pos': {'x': 12, 'y': 0, 'z': 10}},
                {'event': 'death', 't_ms': 600, 'id': 1},
            ], {'scenario': {'scene': MATRIX_SCENE}, 'verdict': 'EXERCISED', 'behavior_verdict': 'PASS',
                'battle_evidence': {'rounds_observed': 10, 'selected_opponent_hits': 3, 'same_side_hits': 0},
                'diagnostics': {'unoccluded_fire_stalls_8s': 0}})
            self.assertIn('<svg', svg)
            self.assertIn('<polyline', svg)
            self.assertIn('yard', svg)


if __name__ == '__main__':
    unittest.main()
