#include <cassert>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <fstream>
#include <string>
#include <vector>

#include "../../engine-src/src/xrMaterialSystem/GameMtlRayFilter.h"

namespace
{
struct Vec3
{
    float x{0.f};
    float y{0.f};
    float z{0.f};
};

Vec3 normalize(Vec3 v)
{
    const float len = std::sqrt(v.x * v.x + v.y * v.y + v.z * v.z);
    assert(len > 1e-6f);
    return {v.x / len, v.y / len, v.z / len};
}

void test_predicates()
{
    constexpr std::uint32_t kPass = game_mtl_ray::kFlagPassable;
    constexpr std::uint32_t kLiquid = game_mtl_ray::kFlagLiquid;

    // materials\bush: flPassable=1, fShoot=0.0, fVis=0.20
    assert(game_mtl_ray::is_bullet_passable(kPass, 0.0f));
    assert(game_mtl_ray::is_two_sided_foliage(kPass, 0.0f, 0.20f));

    // materials\bush_sux: flPassable=1, fShoot=0.0, fVis=0.10
    assert(game_mtl_ray::is_bullet_passable(kPass, 0.0f));
    assert(game_mtl_ray::is_two_sided_foliage(kPass, 0.0f, 0.10f));

    // materials\water: flPassable=1, flLiquid=1, fShoot=0.0, fVis=0.80 -> bullet-passable, NOT two-sided foliage
    assert(game_mtl_ray::is_bullet_passable(kPass | kLiquid, 0.0f));
    assert(!game_mtl_ray::is_two_sided_foliage(kPass | kLiquid, 0.0f, 0.80f));

    // materials\setka_rabica: flPassable=0, fShoot=0.0, fVis=0.95 -> bullet-passable, NOT two-sided foliage
    assert(game_mtl_ray::is_bullet_passable(0u, 0.0f));
    assert(!game_mtl_ray::is_two_sided_foliage(0u, 0.0f, 0.95f));

    // materials\fake: flPassable=1, fShoot=0.0, fVis=1.00 -> bullet-passable, NOT two-sided foliage
    assert(game_mtl_ray::is_bullet_passable(kPass, 0.0f));
    assert(!game_mtl_ray::is_two_sided_foliage(kPass, 0.0f, 1.00f));

    // Solid materials: NOT bullet-passable, NOT two-sided foliage
    assert(!game_mtl_ray::is_bullet_passable(0u, 1.00f)); // concrete / bricks / grass
    assert(!game_mtl_ray::is_bullet_passable(0u, 0.50f)); // tree_trunk
    assert(!game_mtl_ray::is_bullet_passable(0u, 0.30f)); // wood / wooden_board
    assert(!game_mtl_ray::is_bullet_passable(0u, 0.10f)); // tin / glass
    assert(!game_mtl_ray::is_bullet_passable(0u, 0.02f)); // objects\glass
    assert(!game_mtl_ray::is_two_sided_foliage(0u, 1.00f, 0.00f));
    assert(!game_mtl_ray::is_two_sided_foliage(0u, 0.02f, 1.00f));
}

void test_marsh_reed_wall_symmetry()
{
    // Exact single-sided reed curtain triangle tri=1944809 (materials\bush) from k00_marsh/level.cform
    // between Renegade 223016@421263 (419.3, 2.2, -65.1) and Clear Sky 024694 (429.1, 2.7, -78.4).
    const Vec3 p0{418.96f, 0.42f, -66.24f};
    const Vec3 p1{419.02f, 3.15f, -66.27f};
    const Vec3 p2{437.04f, 2.79f, -65.21f};

    const Vec3 ren{419.3f, 2.2f, -65.1f};
    const Vec3 cs{429.1f, 2.7f, -78.4f};
    const Vec3 dir_ren_to_cs = normalize({cs.x - ren.x, cs.y - ren.y, cs.z - ren.z});
    const Vec3 dir_cs_to_ren = normalize({ren.x - cs.x, ren.y - cs.y, ren.z - cs.z});

    // Confirm winding matches the exact OPT_CULL one-way mirror bug:
    // Ren -> CS hits BACK face, CS -> Ren hits FRONT face.
    assert(!game_mtl_ray::is_tri_front_facing(p0, p1, p2, dir_ren_to_cs));
    assert(game_mtl_ray::is_tri_front_facing(p0, p1, p2, dir_cs_to_ren));

    // With two-sided foliage vision, BOTH directions symmetrically attenuate to 0.20 (< 0.25 danger threshold).
    float vis_ren_to_cs = 1.0f;
    const auto r1 = game_mtl_ray::apply_static_vision_hit(
        p0, p1, p2, dir_ren_to_cs, game_mtl_ray::kFlagPassable, 0.0f, 0.20f, vis_ren_to_cs);
    assert(r1.applied);
    assert(!r1.hit_opaque);
    assert(!r1.stop_ray);
    assert(std::fabs(vis_ren_to_cs - 0.20f) < 1e-6f);

    float vis_cs_to_ren = 1.0f;
    const auto r2 = game_mtl_ray::apply_static_vision_hit(
        p0, p1, p2, dir_cs_to_ren, game_mtl_ray::kFlagPassable, 0.0f, 0.20f, vis_cs_to_ren);
    assert(r2.applied);
    assert(!r2.hit_opaque);
    assert(!r2.stop_ray);
    assert(std::fabs(vis_cs_to_ren - 0.20f) < 1e-6f);
    assert(std::fabs(vis_ren_to_cs - vis_cs_to_ren) < 1e-6f);

    // Non-foliage solid wall with the same triangle winding preserves exact OPT_CULL semantics:
    // back-face is skipped (no stray interior backface blocks), front-face is opaque and early-exits.
    float vis_solid_back = 1.0f;
    const auto sb = game_mtl_ray::apply_static_vision_hit(
        p0, p1, p2, dir_ren_to_cs, 0u, 1.0f, 0.0f, vis_solid_back);
    assert(!sb.applied);
    assert(!sb.hit_opaque);
    assert(!sb.stop_ray);
    assert(vis_solid_back == 1.0f);

    float vis_solid_front = 1.0f;
    const auto sf = game_mtl_ray::apply_static_vision_hit(
        p0, p1, p2, dir_cs_to_ren, 0u, 1.0f, 0.0f, vis_solid_front);
    assert(sf.applied);
    assert(sf.hit_opaque);
    assert(sf.stop_ray);
    assert(vis_solid_front == 0.0f);

    // Cumulative bush attenuation early-exits once vis <= kEps WITHOUT marking hit_opaque (never pollutes opaque tri cache).
    float vis_many = 1.0f;
    bool stopped = false;
    for (int i = 0; i < 12; ++i)
    {
        const auto rm = game_mtl_ray::apply_static_vision_hit(
            p0, p1, p2, dir_ren_to_cs, game_mtl_ray::kFlagPassable, 0.0f, 0.20f, vis_many);
        assert(rm.applied);
        assert(!rm.hit_opaque);
        if (rm.stop_ray)
        {
            stopped = true;
            break;
        }
    }
    assert(stopped);
    assert(vis_many == 0.0f);
}

void test_stalker_fire_ray_behavior()
{
    // Simulate CAI_Stalker::ray_query_callback ordered hits along a firing ray.
    struct Hit
    {
        enum Kind { StaticMtl, Enemy, Ally } kind;
        float range;
        std::uint32_t flags{0u};
        float shoot_factor{0.f};
        float vis_transp{0.f};
    };

    auto run_fire_ray = [](const std::vector<Hit>& hits, float threshold, float max_dist)
    {
        struct Result
        {
            bool can_kill_enemy{false};
            bool can_kill_member{false};
            float pick_distance{0.f};
        } out{false, false, max_dist};

        float power = 1.0f;
        for (const auto& h : hits)
        {
            if (h.kind == Hit::Enemy)
            {
                if (h.range < out.pick_distance)
                    out.pick_distance = h.range;
                out.can_kill_enemy = true;
                continue; // keeps scanning for allies behind enemy
            }
            if (h.kind == Hit::Ally)
            {
                if (h.range < out.pick_distance)
                    out.pick_distance = h.range;
                out.can_kill_member = true;
                break;
            }
            if (game_mtl_ray::is_bullet_passable(h.flags, h.shoot_factor))
                continue;
            power *= h.vis_transp;
            if (power > threshold)
                continue;
            if (h.range < out.pick_distance)
                out.pick_distance = h.range;
            break;
        }
        return out;
    };

    constexpr float kDangerThresh = 0.25f;
    constexpr std::uint32_t kPass = game_mtl_ray::kFlagPassable;

    // 1. Friendly behind reeds (materials\bush at 2m, ally at 6m): MUST detect friendly fire!
    const auto ff_behind_reed = run_fire_ray({
        {Hit::StaticMtl, 2.0f, kPass, 0.0f, 0.20f},
        {Hit::Ally, 6.0f},
    }, kDangerThresh, 150.f);
    assert(ff_behind_reed.can_kill_member);
    assert(!ff_behind_reed.can_kill_enemy);
    assert(std::fabs(ff_behind_reed.pick_distance - 6.0f) < 1e-5f);

    // 2. Enemy behind reeds (materials\bush at 2m, enemy at 25m): can_kill_enemy=true, pick_distance=25m!
    const auto enemy_behind_reed = run_fire_ray({
        {Hit::StaticMtl, 2.0f, kPass, 0.0f, 0.20f},
        {Hit::Enemy, 25.0f},
    }, kDangerThresh, 150.f);
    assert(enemy_behind_reed.can_kill_enemy);
    assert(!enemy_behind_reed.can_kill_member);
    assert(std::fabs(enemy_behind_reed.pick_distance - 25.0f) < 1e-5f);

    // 3. Enemy behind reed AND ally behind enemy behind another reed: detects BOTH (still holds fire for FF!).
    const auto ally_behind_enemy_and_reed = run_fire_ray({
        {Hit::StaticMtl, 2.0f, kPass, 0.0f, 0.20f},
        {Hit::Enemy, 20.0f},
        {Hit::StaticMtl, 23.0f, kPass, 0.0f, 0.10f},
        {Hit::Ally, 27.0f},
    }, kDangerThresh, 150.f);
    assert(ally_behind_enemy_and_reed.can_kill_enemy);
    assert(ally_behind_enemy_and_reed.can_kill_member);

    // 4. Solid concrete wall before enemy & ally: stops at wall (no shoot-through-wall!).
    const auto blocked_by_wall = run_fire_ray({
        {Hit::StaticMtl, 4.0f, 0u, 1.0f, 0.0f},
        {Hit::Enemy, 20.0f},
        {Hit::Ally, 25.0f},
    }, kDangerThresh, 150.f);
    assert(!blocked_by_wall.can_kill_enemy);
    assert(!blocked_by_wall.can_kill_member);
    assert(std::fabs(blocked_by_wall.pick_distance - 4.0f) < 1e-5f);

    // 5. Transparent objects\glass (fShoot=0.02, fVis=1.0) still passes via feel_vision_mtl_transp fallback.
    const auto through_glass = run_fire_ray({
        {Hit::StaticMtl, 3.0f, 0u, 0.02f, 1.0f},
        {Hit::Enemy, 15.0f},
    }, kDangerThresh, 150.f);
    assert(through_glass.can_kill_enemy);
    assert(!through_glass.can_kill_member);
    assert(std::fabs(through_glass.pick_distance - 15.0f) < 1e-5f);
}

void test_gamemtl_xr_if_present(const char* path)
{
    std::ifstream in(path, std::ios::binary);
    if (!in)
        return;
    std::vector<std::uint8_t> buf((std::istreambuf_iterator<char>(in)), std::istreambuf_iterator<char>());
    auto read_u32 = [&](std::size_t off) -> std::uint32_t
    {
        std::uint32_t v = 0;
        std::memcpy(&v, buf.data() + off, sizeof(v));
        return v;
    };
    auto read_f32 = [&](std::size_t off) -> float
    {
        float v = 0.f;
        std::memcpy(&v, buf.data() + off, sizeof(v));
        return v;
    };

    int total = 0;
    int two_sided_count = 0;
    int passable_count = 0;
    std::size_t pos = 0;
    while (pos + 8u <= buf.size())
    {
        const std::uint32_t cid = read_u32(pos) & 0x7fffffffu;
        const std::uint32_t sz = read_u32(pos + 4u);
        pos += 8u;
        if (cid == 0x1002u)
        {
            std::size_t mpos = pos;
            const std::size_t mend = pos + sz;
            while (mpos + 8u <= mend)
            {
                const std::uint32_t msz = read_u32(mpos + 4u);
                mpos += 8u;
                std::size_t fpos = mpos;
                const std::size_t fend = mpos + msz;
                std::string name;
                std::uint32_t flags = 0;
                float shoot = 0.f, vis = 0.f;
                while (fpos + 8u <= fend)
                {
                    const std::uint32_t fcid = read_u32(fpos) & 0x7fffffffu;
                    const std::uint32_t fsz = read_u32(fpos + 4u);
                    fpos += 8u;
                    if (fcid == 0x1000u && fsz > 4u)
                        name.assign(reinterpret_cast<const char*>(buf.data() + fpos + 4u));
                    else if (fcid == 0x1001u && fsz >= 4u)
                        flags = read_u32(fpos);
                    else if (fcid == 0x1003u && fsz >= 16u)
                    {
                        shoot = read_f32(fpos);
                        vis = read_f32(fpos + 8u);
                    }
                    fpos += fsz;
                }
                ++total;
                const bool bp = game_mtl_ray::is_bullet_passable(flags, shoot);
                const bool cover_solid = ((flags & game_mtl_ray::kFlagPassable) == 0u) && (shoot > game_mtl_ray::kEps);
                assert(bp == !cover_solid);
                if (bp)
                    ++passable_count;

                const bool tsf = game_mtl_ray::is_two_sided_foliage(flags, shoot, vis);
                if (tsf)
                {
                    ++two_sided_count;
                    assert(name == "materials\\bush" || name == "materials\\bush_sux");
                }
                else
                {
                    assert(name != "materials\\bush" && name != "materials\\bush_sux");
                }
                mpos = fend;
            }
        }
        pos += sz;
    }
    assert(total == 63);
    assert(two_sided_count == 2);
    assert(passable_count == 12);
    std::printf("  gamemtl.xr verified: %d materials, %d bullet-passable, %d two-sided foliage (bush + bush_sux)\n",
        total, passable_count, two_sided_count);
}
} // namespace

int main(int argc, char** argv)
{
    test_predicates();
    test_marsh_reed_wall_symmetry();
    test_stalker_fire_ray_behavior();
    if (argc > 1)
        test_gamemtl_xr_if_present(argv[1]);
    std::puts("[test_foliage_ray_filter] ALL PASSED");
    return 0;
}
