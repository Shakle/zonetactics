#include <cassert>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <limits>

#include "../../engine-src/src/xrGame/npc_update_cl_delta.h"

namespace
{
// Mirrors CSheduler::ProcessStep() in xrSheduler.cpp:1176-1180 for a live CCustomMonster (t_min=100, t_max=250).
std::uint32_t scheduled_interval_ms(float dist_m, std::uint32_t t_min = 100u, std::uint32_t t_max = 250u)
{
    const std::uint32_t dw_min = t_min;
    const std::uint32_t dw_max = (1000u + t_max) / 2u; // 625 ms for t_max = 250
    const float scale = std::clamp(dist_m / 200.f, 0.f, 1.f);
    return dw_min + static_cast<std::uint32_t>(std::floor(scale * static_cast<float>(dw_max - dw_min)));
}

void test_distance_sweep()
{
    constexpr float kDistances[] = {10.f, 50.f, 100.f, 150.f, 200.f, 300.f};
    constexpr std::uint32_t kFrameMs = 16u; // ~60 FPS
    constexpr std::uint32_t kSimDurationMs = 10000u;
    constexpr std::uint32_t kTMax = 250u;
    constexpr int kLodCapMs = 250;

    for (const float dist : kDistances)
    {
        const bool always_crow = dist <= 30.f;
        const std::uint32_t sched_ms = scheduled_interval_ms(dist);

        std::uint32_t now_ms = 1000u;
        std::uint32_t now_frame = 60u;
        // Prime the first UpdateCL after spawn (last_frame = 0 -> clamped at 100 ms, establishes baseline).
        auto init = npc_update_cl::compute_client_update_delta(
            now_ms, now_ms - kFrameMs, now_frame, 0u, true, false, false, kLodCapMs, kTMax);
        assert(init.delta_ms == kFrameMs);
        assert(init.clamp_ms == npc_update_cl::kBaseClampMs);

        std::uint32_t last_time = now_ms;
        std::uint32_t last_frame = now_frame;
        std::uint32_t next_sched = now_ms + sched_ms;
        std::uint32_t preserved_ms = 0u;
        std::uint32_t ticks = 0u;
        std::uint32_t jitter_idx = 0u;
        constexpr std::uint32_t kJitterPattern[] = {0u, 16u, 32u, 48u, 16u};

        const std::uint32_t end_ms = now_ms + kSimDurationMs;
        while (now_ms < end_ms)
        {
            now_ms += kFrameMs;
            ++now_frame;

            const bool wake = always_crow || now_ms >= next_sched;
            if (!wake)
                continue;

            const auto res = npc_update_cl::compute_client_update_delta(
                now_ms, last_time, now_frame, last_frame, true, false, false, kLodCapMs, kTMax);
            assert(!res.lod_after_skip);
            assert(res.delta_ms == now_ms - last_time);
            preserved_ms += res.delta_ms;
            last_time = now_ms;
            last_frame = now_frame;
            ++ticks;

            if (!always_crow)
            {
                const std::uint32_t jitter = kJitterPattern[jitter_idx++ % 5u];
                next_sched = now_ms + sched_ms + jitter;
            }
        }

        const std::uint32_t real_elapsed = last_time - 1000u;
        const double ratio = real_elapsed > 0u ? static_cast<double>(preserved_ms) / static_cast<double>(real_elapsed) : 0.0;
        std::printf("  dist=%5.1f m  sched=%3u ms  ticks=%3u  preserved=%5u/%5u ms (%.1f%%)\n",
            dist, sched_ms, ticks, preserved_ms, real_elapsed, ratio * 100.0);
        assert(preserved_ms == real_elapsed);
        assert(ticks > 0u);
    }
}

void test_lod_skip_and_offscreen_lod_interaction()
{
    // 1. On-screen LOD skip: frame 100 full, frames 101-102 skipped, frame 103 full (lod_skipped_last_frame = true).
    auto on_screen_lod = npc_update_cl::compute_client_update_delta(
        1180u, 1000u, 103u, 100u, true, false, true, 250, 250u);
    assert(on_screen_lod.lod_after_skip);
    assert(on_screen_lod.clamp_ms == 250u);
    assert(on_screen_lod.delta_ms == 180u);

    // 2. Hitch immediately after on-screen LOD skip must still cap at lod_max_delta_ms (250), NOT 700.
    auto lod_hitch = npc_update_cl::compute_client_update_delta(
        2000u, 1000u, 103u, 100u, true, false, true, 250, 250u);
    assert(lod_hitch.lod_after_skip);
    assert(lod_hitch.clamp_ms == 250u);
    assert(lod_hitch.delta_ms == 250u);
    assert(lod_hitch.elapsed_ms == 1000u);

    // 3. Disabled/zero LOD cvar falls back safely to 100 ms.
    auto lod_zero = npc_update_cl::compute_client_update_delta(
        1180u, 1000u, 103u, 100u, true, false, true, 0, 250u);
    assert(lod_zero.lod_after_skip);
    assert(lod_zero.clamp_ms == 100u);
    assert(lod_zero.delta_ms == 100u);

    // 4. Off-screen 45 m stalker: wake 1 at +218 ms was LOD-skipped (m_ucl_lod_skip_frame = 113, did not re-crow);
    //    wake 2 arrives at +436 ms (frame 127): lod_skipped_last_frame is FALSE (113+1 != 127), multi_frame_gap is TRUE.
    auto offscreen_after_lod = npc_update_cl::compute_client_update_delta(
        1436u, 1000u, 127u, 100u, true, false, false, 250, 250u);
    assert(!offscreen_after_lod.lod_after_skip);
    assert(offscreen_after_lod.clamp_ms == 700u);
    assert(offscreen_after_lod.delta_ms == 436u);
}

void test_hitch_spawn_dead_precache_guards()
{
    // 1. Single-frame hitch on near/on-screen NPC (now_frame == last_frame + 1): vanilla 100 ms clamp!
    auto near_hitch = npc_update_cl::compute_client_update_delta(
        4000u, 1000u, 101u, 100u, true, false, false, 250, 250u);
    assert(near_hitch.clamp_ms == 100u);
    assert(near_hitch.delta_ms == 100u);

    // 2. Off-screen hitch (elapsed = 3000 ms, multi-frame gap): hard-capped at 700 ms!
    auto far_hitch = npc_update_cl::compute_client_update_delta(
        4000u, 1000u, 140u, 100u, true, false, false, 250, 250u);
    assert(far_hitch.clamp_ms == npc_update_cl::kScheduledHardCapMs);
    assert(far_hitch.delta_ms == 700u);

    // 3. Dead corpse with huge shedule.t_max (9000 ms) must stay at 100 ms.
    auto dead_corpse = npc_update_cl::compute_client_update_delta(
        6000u, 1000u, 400u, 100u, false, false, false, 250, 9000u);
    assert(dead_corpse.clamp_ms == 100u);
    assert(dead_corpse.delta_ms == 100u);

    // 4. Slow-scheduled live entity (e.g. trader with t_max = 2500 ms -> dwMax = 1750) is still hard-capped at 700 ms.
    auto trader = npc_update_cl::compute_client_update_delta(
        3000u, 1000u, 220u, 100u, true, false, false, 250, 2500u);
    assert(trader.clamp_ms == 700u);
    assert(trader.delta_ms == 700u);

    // 5. Fast-scheduled live entity (t_max = 100 ms -> dwMax = 550 ms + 75 ms jitter = 625 ms).
    auto fast_sched = npc_update_cl::compute_client_update_delta(
        2000u, 1000u, 150u, 100u, true, false, false, 250, 100u);
    assert(fast_sched.clamp_ms == 625u);
    assert(fast_sched.delta_ms == 625u);

    // 6. First frame after spawn/reinit (last_frame == 0): stays at 100 ms even if elapsed > 100 ms.
    auto first_spawn = npc_update_cl::compute_client_update_delta(
        2500u, 1000u, 200u, 0u, true, false, false, 250, 250u);
    assert(first_spawn.clamp_ms == 100u);
    assert(first_spawn.delta_ms == 100u);

    // 7. Precache frame: stays at 100 ms.
    auto precache = npc_update_cl::compute_client_update_delta(
        2500u, 1000u, 120u, 100u, true, true, false, 250, 250u);
    assert(precache.clamp_ms == 100u);
    assert(precache.delta_ms == 100u);

    // 8. Same frame / clock underflow safety.
    auto same_frame = npc_update_cl::compute_client_update_delta(
        1500u, 1000u, 100u, 100u, true, false, false, 250, 250u);
    assert(same_frame.clamp_ms == 100u);
    assert(same_frame.delta_ms == 100u);

    auto underflow = npc_update_cl::compute_client_update_delta(
        900u, 1000u, 140u, 100u, true, false, false, 250, 250u);
    assert(underflow.elapsed_ms == 0u);
    assert(underflow.delta_ms == 0u);
}

void test_physics_substeps()
{
    assert(npc_update_cl::compute_physics_substeps(0.0f) == 1u);
    assert(npc_update_cl::compute_physics_substeps(-0.5f) == 1u);
    assert(npc_update_cl::compute_physics_substeps(std::numeric_limits<float>::quiet_NaN()) == 1u);
    assert(npc_update_cl::compute_physics_substeps(std::numeric_limits<float>::infinity()) == 1u);
    assert(npc_update_cl::compute_physics_substeps(0.016f) == 1u);
    assert(npc_update_cl::compute_physics_substeps(0.10f) == 1u);
    assert(npc_update_cl::compute_physics_substeps(0.15f) == 2u);
    assert(npc_update_cl::compute_physics_substeps(0.25f) == 3u);
    assert(npc_update_cl::compute_physics_substeps(0.50f) == 5u);
    assert(npc_update_cl::compute_physics_substeps(0.625f) == 7u);
    assert(npc_update_cl::compute_physics_substeps(0.70f) == 7u);
    assert(npc_update_cl::compute_physics_substeps(5.0f) == npc_update_cl::kMaxPhysicsSubsteps);

    for (std::uint32_t ms = 1u; ms <= npc_update_cl::kScheduledHardCapMs; ++ms)
    {
        const float dt = static_cast<float>(ms) / 1000.f;
        const std::uint32_t steps = npc_update_cl::compute_physics_substeps(dt);
        const float step_dt = dt / static_cast<float>(steps);
        assert(step_dt <= npc_update_cl::kMaxPhysicsStepSec + 1e-6f);
    }
}
} // namespace

int main()
{
    std::puts("[test_update_cl_delta] Distance sweep (xrSheduler cadence + jitter):");
    test_distance_sweep();
    test_lod_skip_and_offscreen_lod_interaction();
    test_hitch_spawn_dead_precache_guards();
    test_physics_substeps();
    std::puts("[test_update_cl_delta] ALL PASSED");
    return 0;
}
