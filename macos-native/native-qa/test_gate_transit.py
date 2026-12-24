import unittest

from analyze import gate_transit, map_coverage


def point(x, z=0):
    return {'x': x, 'y': 0, 'z': z}


def sample(t, ident, x, z=0, **extra):
    return {
        'event': 'sample', 't_ms': t, 'id': ident, 'squad_id': ident // 10,
        'side': 'attacker', 'online': True, 'alive': True, 'pos': point(x, z), **extra,
    }


class GateTransitTest(unittest.TestCase):
    config = {'approach': 'outside', 'threshold': 'gate', 'interior': 'yard',
              'lanes': ['left', 'center', 'right']}
    regions = {
        'outside': {'min': point(-6, -6), 'max': point(-3, 6)},
        'gate': {'min': point(-2, -2), 'max': point(2, 2)},
        'yard': {'min': point(3, -6), 'max': point(8, 6)},
        'left': {'min': point(3, -6), 'max': point(8, -3)},
        'center': {'min': point(3, -2), 'max': point(8, 2)},
        'right': {'min': point(3, 3), 'max': point(8, 6)},
    }

    def measure(self, trajectories, hits=()):
        events = [event for track in trajectories for event in track]
        regions = map_coverage({'scene_regions': self.regions}, events, hits)['regions']
        return gate_transit({str(track[0]['id']): track for track in trajectories}, hits, regions, self.config)

    def test_counts_only_the_same_attacker_in_order(self):
        tracks = [
            [sample(0, 11, -4), sample(400, 11, 0), sample(800, 11, 4, -4)],
            [sample(0, 21, -4), sample(500, 21, 0), sample(800, 21, 4, 4)],
            [sample(0, 31, -4), sample(400, 31, 4), sample(800, 31, 0)],
            [sample(0, 41, -4), sample(800, 41, 4)],
            [sample(0, 51, 0), sample(800, 51, 4)],
        ]
        hits = [
            {'t_ms': 100, 'attacker_id': 11, 'attacker_pos': point(4, -4)},
            {'t_ms': 900, 'attacker_id': 11, 'attacker_pos': point(4, -4)},
            {'t_ms': 900, 'attacker_id': 31, 'attacker_pos': point(4)},
            {'t_ms': 900, 'attacker_id': 21, 'attacker_pos': point(0)},
        ]
        gate = self.measure(tracks, hits)
        self.assertEqual(set(gate['crossings']), {'11', '21'})
        self.assertEqual(gate['crossing_squads'], 2)
        self.assertEqual(gate['simultaneous_lanes'], 2)
        self.assertEqual(gate['opponent_hits_from_inside'], 1)

    def test_one_roaming_attacker_cannot_fill_three_lanes_at_once(self):
        gate = self.measure([[sample(0, 11, -4), sample(400, 11, 0), sample(800, 11, 4, -4),
                              sample(1200, 11, 5), sample(1600, 11, 5, 4)]])
        self.assertEqual(gate['simultaneous_lanes'], 1)
        self.assertTrue(all(gate['lane_visitors'].values()))

    def test_dwell_resets_after_a_gap_or_leaving_the_gate(self):
        gate = self.measure([[sample(0, 11, -4), sample(400, 11, 0), sample(1800, 11, 0),
                              sample(9000, 11, 0), sample(10000, 11, 0),
                              sample(11000, 11, -4), sample(11100, 11, 0), sample(11200, 11, 4)]])
        self.assertEqual(gate['max_threshold_dwell_ms'], 1400)
        self.assertEqual(gate['crossings']['11']['transit_ms'], 100)

    def test_retreat_and_missing_samples_do_not_imply_a_crossing(self):
        tracks = [
            [sample(0, 11, -4), sample(400, 11, 0), sample(800, 11, -4), sample(1200, 11, 4)],
            [sample(0, 21, -4), sample(400, 21, 0), sample(8000, 21, 4)],
        ]
        self.assertEqual(self.measure(tracks)['crossings'], {})
