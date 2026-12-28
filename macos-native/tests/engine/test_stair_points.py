#!/usr/bin/env python3
"""A walker that collisions hold right under or over a point of his path takes the next point after a moment.

Compiles the engine's own CMovementManager::held_at_travel_point(). The points of a path lie on the AI planes, up to
0.65 m from the tread of a stair, and with a neighbour the NPC is moved with collisions: he never got to the height of
the point and stood there for as long as the neighbour was near (predban, the stairs of pre_baza2, 2026-12-28).
"""
from pathlib import Path
import subprocess
import sys
import tempfile

# next to the game: <game>/macos-native/engine-src; another tree is given as an argument
sources = Path(sys.argv[1]) if len(sys.argv) > 1 else Path(__file__).resolve().parents[2] / 'engine-src/src/xrGame'
text = (sources / 'movement_manager_physic.cpp').read_text(encoding='utf-8', errors='replace').replace('\r\n', '\n')
signature = 'bool CMovementManager::held_at_travel_point('
if signature not in text:
    sys.exit('stair points: FAILED, the engine source has no held_at_travel_point()')
begin = text.index(signature)
end = text.index('\n}\n', begin) + 3
if 'if (held_at_travel_point(path_start, desirable_dist, time_delta))' not in text:
    sys.exit('stair points: FAILED, move_along_path_body() does not use held_at_travel_point()')

program = r'''
#include <cmath>
#include <cstdio>
#include <vector>
#include "npc_surface_alignment.h"
using u32 = unsigned;
template <class T> T _abs(T a) { return a < 0 ? -a : a; }
template <class T> T _sqr(T a) { return a * a; }
struct Fvector { float x, y, z; float distance_to_xz_sqr(const Fvector& v) const { return _sqr(x - v.x) + _sqr(z - v.z); } };
struct Point { Fvector position; };
struct Detail { std::vector<Point> points; u32 index = 0; const std::vector<Point>& path() const { return points; } u32 curr_travel_point_index() const { return index; } };
struct CMovementManager {
    Detail d; bool m_moved_with_collisions = true; float m_held_at_point_time = 0.f;
    Detail& detail() { return d; }
    bool held_at_travel_point(const Fvector& position, float step, float time_delta);
};
''' + text[begin:end] + r'''
int failed = 0;
// how long the NPC stands at `position` before he takes the next point, -1: he does not within 5 s
float held(Fvector from, Fvector to, Fvector position, bool collisions = true, float speed = 3.f)
{
    CMovementManager m; m.d.points = {{from}, {to}, {{to.x, to.y, to.z + .7f}}}; m.m_moved_with_collisions = collisions;
    const float dt = 1.f / 60.f;
    for (float t = 0.f; t < 5.f; t += dt)
        if (m.held_at_travel_point(position, speed * dt, dt)) return t + dt;
    return -1.f;
}
void check(const char* what, float time, bool passes)
{
    const bool ok = passes ? time > .2f && time < .35f : time < 0.f;
    std::printf("%s: %s (%s)\n", ok ? "PASS" : "FAIL", what, time < 0.f ? "waits" : "takes the next point"); failed += !ok;
}
int main()
{
    const Fvector a = {-504.f, 6.09f, -145.25f}, b = {-504.f, 6.56f, -144.55f};
    check("on the tread 0.16 m under the point (the recorded place)", held(a, b, {-504.01f, 6.40f, -144.5517f}), true);
    check("0.64 m under the point", held(a, b, {-504.f, 5.92f, -144.57f}), true);
    check("going down, 0.37 m over the point", held({-504.f, 10.4f, -146.6f}, {-504.f, 9.73f, -147.25f}, {-504.f, 10.1f, -147.26f}), true);
    check("moved without collisions", held(a, b, {-504.f, 6.40f, -144.5517f}, false), false);
    check("still 10 cm to go", held(a, b, {-504.f, 6.40f, -144.65f}), false);
    check("the height is within a step", held(a, b, {-504.f, 6.53f, -144.56f}), false);
    check("another storey", held(a, b, {-504.f, 5.6f, -144.55f}), false);
    check("a wall ladder", held({-500.85f, 1.55f, -135.85f}, {-500.85f, 6.12f, -135.85f}, {-500.85f, 5.6f, -135.85f}), false);
    // a walker who only passes by does not collect the time
    CMovementManager m; m.d.points = {{a}, {b}, {{b.x, b.y, b.z + .7f}}}; bool early = false;
    for (int i = 0; i < 60; ++i) early |= m.held_at_travel_point({b.x, b.y - .2f, b.z + (i % 10 < 8 ? 0.f : .2f)}, .05f, 1.f / 60.f);
    std::printf("%s: short stops do not add up\n", early ? "FAIL" : "PASS"); failed += early;
    std::printf("stair points: %s\n", failed ? "FAILED" : "OK");
    return failed != 0;
}
'''
with tempfile.TemporaryDirectory() as folder:
    source, binary = Path(folder) / 'test.cpp', Path(folder) / 'test'
    source.write_text(program)
    subprocess.run(['clang++', '-std=c++17', '-O1', '-Wall', '-Werror', '-I', str(sources), str(source), '-o', str(binary)], check=True)
    sys.exit(subprocess.run([str(binary)]).returncode)
