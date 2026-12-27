// Standalone C++17 regression test for CLevelGraph direction-walker cycle & step-cap fixes
// (src/xrAICore/Navigation/level_graph_vertex.cpp and level_graph_inline.h).
//
// Build & run:
//   clang++ -std=c++17 -O2 -Wall -Wextra -Werror \
//     macos-native/tests/engine/test_level_graph_cycle.cpp -o /tmp/test_level_graph_cycle && \
//     /tmp/test_level_graph_cycle
//
// Verifies against real gamedata/levels/l08_yantar/level.ai and synthetic graphs:
//   1. Real l08_yantar yan_ecolog_bunker twin-sheet 4-cycle traps (72768@135deg/1m,
//      73108@135deg/2m, 74227@135deg/6m) hang without DirectionWalkGuard, and with the fix
//      terminate cleanly in < 64 steps and recover onto forward vertex 72417.
//   2. Open flat 45-degree diagonal (73106@45deg/10m) still reaches 74734 in 12 steps
//      (proving choose_point's +EPS_L is preserved with zero diagonal regression).
//   3. All 7 walkers (check_position_in_direction, mark_nodes_in_direction,
//      farthest_vertex_in_direction, check_position_in_direction_slow,
//      check_vertex_in_direction_slow, non-template & template create_straight_path)
//      handle NaN, +/-Inf, negative/zero distance, invalid/empty vertex_count, and
//      synthetic >32-vertex cycles (exceeding the 32-entry ring buffer) cleanly.
//   4. Source-level check confirms all 7 walkers in level_graph_vertex.cpp / level_graph_inline.h
//      construct and use DirectionWalkGuard and keep choose_point's + EPS_L intact.

#include <algorithm>
#include <cassert>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <fstream>
#include <limits>
#include <string>
#include <vector>

namespace
{
using u8 = std::uint8_t;
using u16 = std::uint16_t;
using u32 = std::uint32_t;

constexpr float EPS = 0.00001f;
constexpr float EPS_L = 0.001f;
constexpr u32 kInvalidVertex = 0x7fffffu; // 23-bit link sentinel in level.ai

inline bool is_valid_f(float v) noexcept { return std::isfinite(v); }
inline bool fis_zero(float v, float cmp = EPS) noexcept { return std::fabs(v) < cmp; }

struct Fvector
{
    float x{0.f}, y{0.f}, z{0.f};

    float distance_to_xz(const Fvector& o) const noexcept
    {
        const float dx = x - o.x;
        const float dz = z - o.z;
        return std::sqrt(dx * dx + dz * dz);
    }
};

struct Fvector2
{
    float x{0.f}, y{0.f};

    float distance_to(const Fvector2& o) const noexcept
    {
        const float dx = x - o.x;
        const float dy = y - o.y;
        return std::sqrt(dx * dx + dy * dy);
    }
};

struct Fbox2
{
    Fvector2 min{};
    Fvector2 max{};

    void grow(const Fvector2& d) noexcept
    {
        min.x -= d.x;
        min.y -= d.y;
        max.x += d.x;
        max.y += d.y;
    }

    // Segment [start, start + dir] intersects AABB [min, max]
    bool pick_exact(const Fvector2& start, const Fvector2& dir) const noexcept
    {
        float tmin = 0.f;
        float tmax = 1.f;
        const float s[2] = {start.x, start.y};
        const float d[2] = {dir.x, dir.y};
        const float mn[2] = {min.x, min.y};
        const float mx[2] = {max.x, max.y};
        for (int i = 0; i < 2; ++i)
        {
            if (std::fabs(d[i]) < 1e-12f)
            {
                if (s[i] < mn[i] || s[i] > mx[i])
                    return false;
            }
            else
            {
                float t1 = (mn[i] - s[i]) / d[i];
                float t2 = (mx[i] - s[i]) / d[i];
                if (t1 > t2)
                    std::swap(t1, t2);
                tmin = std::max(tmin, t1);
                tmax = std::min(tmax, t2);
                if (tmin > tmax)
                    return false;
            }
        }
        return true;
    }
};

struct SContour
{
    Fvector v1, v2, v3, v4;
};

struct SSegment
{
    Fvector v1, v2;
};

enum ELineIntersections : u32
{
    eLineIntersectionNone = 0u,
    eLineIntersectionCollinear = 0u,
    eLineIntersectionIntersect = 1u,
    eLineIntersectionEqual = 2u
};

// Exact replica of LevelGraph::detail::DirectionWalkGuard in level_graph_inline.h
struct DirectionWalkGuard
{
    static constexpr u32 kRecentCapacity = 32u;

    u32 recent[kRecentCapacity]{};
    u32 recent_count{0u};
    u32 recent_pos{0u};
    u32 steps{0u};
    u32 max_steps{0u};

    DirectionWalkGuard(u32 start_vertex_id, float distance_xz, float cell_size, u32 vertex_count) noexcept
    {
        recent[0] = start_vertex_id;
        recent_count = 1u;
        recent_pos = 1u;
        max_steps = compute_max_steps(distance_xz, cell_size, vertex_count);
    }

    static u32 compute_max_steps(float distance_xz, float cell_size, u32 vertex_count) noexcept
    {
        if (vertex_count == 0u || !std::isfinite(distance_xz) || distance_xz < 0.f)
            return 0u;
        const float safe_cell = (std::isfinite(cell_size) && cell_size > EPS_L) ? cell_size : EPS_L;
        const double scaled = static_cast<double>(distance_xz) / static_cast<double>(safe_cell) * 4.0 + 64.0;
        const double limit = static_cast<double>(vertex_count);
        if (!(scaled > 0.0))
            return 0u;
        if (scaled >= limit)
            return vertex_count;
        const u32 computed = static_cast<u32>(scaled);
        const u32 floored = computed < 64u ? 64u : computed;
        return floored < vertex_count ? floored : vertex_count;
    }

    bool visited(u32 vertex_id) const noexcept
    {
        for (u32 i = 0u; i < recent_count; ++i)
        {
            if (recent[i] == vertex_id)
                return true;
        }
        return false;
    }

    bool try_advance(u32 next_vertex_id) noexcept
    {
        if (steps >= max_steps)
            return false;
        ++steps;
        recent[recent_pos] = next_vertex_id;
        recent_pos = (recent_pos + 1u) & (kRecentCapacity - 1u);
        if (recent_count < kRecentCapacity)
            ++recent_count;
        return true;
    }
};

struct TestNode
{
    u32 links[4]{kInvalidVertex, kInvalidVertex, kInvalidVertex, kInvalidVertex};
    u32 xz{0u};
    Fvector pos{};
};

struct TestLevelGraph
{
    u32 version{10u};
    u32 vcount{0u};
    float cell_size{0.7f};
    float factor_y{1.f};
    float bx0{0.f}, by0{0.f}, bz0{0.f};
    float bx1{0.f}, by1{0.f}, bz1{0.f};
    u32 row_len{1u};
    std::vector<TestNode> nodes;

    bool load_level_ai(const std::string& path)
    {
        std::ifstream f(path, std::ios::binary);
        if (!f)
            return false;
        f.seekg(0, std::ios::end);
        const std::streamoff sz = f.tellg();
        f.seekg(0, std::ios::beg);
        if (sz < 56)
            return false;
        std::vector<u8> buf(static_cast<size_t>(sz));
        f.read(reinterpret_cast<char*>(buf.data()), sz);
        if (!f)
            return false;

        std::memcpy(&version, buf.data() + 0, 4);
        std::memcpy(&vcount, buf.data() + 4, 4);
        std::memcpy(&cell_size, buf.data() + 8, 4);
        std::memcpy(&factor_y, buf.data() + 12, 4);
        std::memcpy(&bx0, buf.data() + 16, 4);
        std::memcpy(&by0, buf.data() + 20, 4);
        std::memcpy(&bz0, buf.data() + 24, 4);
        std::memcpy(&bx1, buf.data() + 28, 4);
        std::memcpy(&by1, buf.data() + 32, 4);
        std::memcpy(&bz1, buf.data() + 36, 4);

        constexpr size_t kHdr = 56u;
        constexpr size_t kNode = 23u;
        if (kHdr + static_cast<size_t>(vcount) * kNode > buf.size())
            return false;

        row_len = static_cast<u32>(std::floor((bz1 - bz0) / cell_size + EPS_L + 1.5f));
        nodes.resize(vcount);
        for (u32 vid = 0; vid < vcount; ++vid)
        {
            const u8* r = buf.data() + kHdr + static_cast<size_t>(vid) * kNode;
            // 4 x 23-bit links in r[0..11]
            auto read_bits = [r](u32 bit_off) -> u32
            {
                const u32 byte_off = bit_off / 8u;
                const u32 shift = bit_off % 8u;
                u32 word = 0u;
                for (u32 b = 0; b < 4u && (byte_off + b) < 12u; ++b)
                    word |= static_cast<u32>(r[byte_off + b]) << (8u * b);
                return (word >> shift) & 0x7fffffu;
            };
            TestNode& n = nodes[vid];
            n.links[0] = read_bits(0u);
            n.links[1] = read_bits(23u);
            n.links[2] = read_bits(46u);
            n.links[3] = read_bits(69u);
            n.xz = static_cast<u32>(r[18]) | (static_cast<u32>(r[19]) << 8u) | (static_cast<u32>(r[20]) << 16u);
            const u16 yu = static_cast<u16>(r[21]) | static_cast<u16>(static_cast<u16>(r[22]) << 8u);
            n.pos.x = static_cast<float>(n.xz / row_len) * cell_size + bx0;
            n.pos.y = static_cast<float>(yu) * (factor_y / 65535.f) + by0;
            n.pos.z = static_cast<float>(n.xz % row_len) * cell_size + bz0;
        }
        return true;
    }

    bool valid_vertex_id(u32 id) const noexcept { return id < vcount; }

    bool valid_vertex_position(const Fvector& p) const noexcept
    {
        return is_valid_f(p.x) && is_valid_f(p.z) &&
            p.x >= bx0 - cell_size * 0.5f && p.x <= bx1 + cell_size * 0.5f &&
            p.z >= bz0 - cell_size * 0.5f && p.z <= bz1 + cell_size * 0.5f;
    }

    u32 pack_xz(float x, float z) const noexcept
    {
        const int ix = static_cast<int>(std::floor((x - bx0) / cell_size + 0.5f));
        const int iz = static_cast<int>(std::floor((z - bz0) / cell_size + 0.5f));
        return static_cast<u32>(ix) * row_len + static_cast<u32>(iz);
    }

    bool inside_vertex(u32 vid, const Fvector& p) const noexcept
    {
        if (!valid_vertex_id(vid) || !valid_vertex_position(p))
            return false;
        return nodes[vid].xz == pack_xz(p.x, p.z);
    }

    void contour(SContour& c, u32 vid) const noexcept
    {
        const Fvector& p = nodes[vid].pos;
        const float st = cell_size * 0.5f;
        c.v1 = {p.x - st, p.y, p.z - st};
        c.v2 = {p.x + st, p.y, p.z - st};
        c.v3 = {p.x + st, p.y, p.z + st};
        c.v4 = {p.x - st, p.y, p.z + st};
    }

    static bool similar(const Fvector& a, const Fvector& b) noexcept
    {
        return std::fabs(a.x - b.x) < EPS_L && std::fabs(a.z - b.z) < EPS_L;
    }

    static bool inside_contour(const Fvector& p, const SContour& c) noexcept
    {
        return (c.v1.x - EPS_L <= p.x) && (c.v1.z - EPS_L <= p.z) &&
            (c.v3.x + EPS_L >= p.x) && (c.v3.z + EPS_L >= p.z);
    }

    static bool intersect_contours(SSegment& seg, const SContour& c0, const SContour& c1) noexcept
    {
        const Fvector pts0[4] = {c0.v1, c0.v2, c0.v3, c0.v4};
        const Fvector pts1[4] = {c1.v1, c1.v2, c1.v3, c1.v4};
        bool found = false;
        for (int i = 0; i < 4; ++i)
        {
            if (inside_contour(pts0[i], c1))
            {
                if (!found)
                {
                    seg.v1 = pts0[i];
                    found = true;
                }
                else
                {
                    seg.v2 = pts0[i];
                    return true;
                }
            }
        }
        if (found)
        {
            for (int i = 0; i < 4; ++i)
            {
                if (inside_contour(pts1[i], c0) && !similar(seg.v1, pts1[i]))
                {
                    seg.v2 = pts1[i];
                    return true;
                }
            }
            seg.v2 = seg.v1;
            return true;
        }
        for (int i = 0; i < 4; ++i)
        {
            if (inside_contour(pts1[i], c0))
            {
                if (!found)
                {
                    seg.v1 = pts1[i];
                    found = true;
                }
                else
                {
                    seg.v2 = pts1[i];
                    return true;
                }
            }
        }
        return false;
    }

    static ELineIntersections intersect_seg(
        float x1, float y1, float x2, float y2,
        float x3, float y3, float x4, float y4,
        float* x, float* y) noexcept
    {
        const float a1 = y2 - y1;
        const float b1 = x1 - x2;
        const float c1 = x2 * y1 - x1 * y2;
        const float r3 = a1 * x3 + b1 * y3 + c1;
        const float r4 = a1 * x4 + b1 * y4 + c1;
        if ((r3 * r4 > EPS) && !fis_zero(r3, EPS_L) && !fis_zero(r4, EPS_L))
            return eLineIntersectionNone;

        const float a2 = y4 - y3;
        const float b2 = x3 - x4;
        const float c2 = x4 * y3 - x3 * y4;
        const float r1 = a2 * x1 + b2 * y1 + c2;
        const float r2 = a2 * x2 + b2 * y2 + c2;
        if ((r1 * r2 > EPS) && !fis_zero(r1, EPS_L) && !fis_zero(r2, EPS_L))
            return eLineIntersectionNone;

        if (fis_zero(r1 * r2) && fis_zero(r3 * r4))
            return eLineIntersectionEqual;

        const float denom = a1 * b2 - a2 * b1;
        if (fis_zero(denom))
            return eLineIntersectionCollinear;

        *x = (b1 * c2 - b2 * c1) / denom;
        *y = (a2 * c1 - a1 * c2) / denom;
        return eLineIntersectionIntersect;
    }

    void choose_point(const Fvector& start_point, const Fvector& finish_point, const SContour& _contour,
        int node_id, Fvector& temp_point, int& saved_index) const noexcept
    {
        SContour tNextContour{};
        SSegment tNextSegment{};
        Fvector tCheckPoint1{}, tCheckPoint2{}, tIntersectPoint{};
        contour(tNextContour, static_cast<u32>(node_id));
        if (!intersect_contours(tNextSegment, tNextContour, _contour))
            return;
        u32 dwIntersect = intersect_seg(start_point.x, start_point.z, finish_point.x, finish_point.z,
            tNextSegment.v1.x, tNextSegment.v1.z, tNextSegment.v2.x, tNextSegment.v2.z,
            &tIntersectPoint.x, &tIntersectPoint.z);
        if (!dwIntersect)
            return;
        for (int i = 0; i < 4; ++i)
        {
            switch (i)
            {
            case 0: tCheckPoint1 = tNextContour.v1; tCheckPoint2 = tNextContour.v2; break;
            case 1: tCheckPoint1 = tNextContour.v2; tCheckPoint2 = tNextContour.v3; break;
            case 2: tCheckPoint1 = tNextContour.v3; tCheckPoint2 = tNextContour.v4; break;
            case 3: tCheckPoint1 = tNextContour.v4; tCheckPoint2 = tNextContour.v1; break;
            }
            dwIntersect = intersect_seg(start_point.x, start_point.z, finish_point.x, finish_point.z,
                tCheckPoint1.x, tCheckPoint1.z, tCheckPoint2.x, tCheckPoint2.z,
                &tIntersectPoint.x, &tIntersectPoint.z);
            if (dwIntersect == eLineIntersectionIntersect)
            {
                if (finish_point.distance_to_xz(tIntersectPoint) < finish_point.distance_to_xz(temp_point) + EPS_L)
                {
                    temp_point = tIntersectPoint;
                    saved_index = node_id;
                }
            }
            else if (dwIntersect == eLineIntersectionEqual)
            {
                if (start_point.distance_to_xz(tCheckPoint1) > start_point.distance_to_xz(temp_point))
                {
                    if (start_point.distance_to_xz(tCheckPoint1) > start_point.distance_to_xz(tCheckPoint2))
                    {
                        temp_point = tCheckPoint1;
                        saved_index = node_id;
                    }
                    else
                    {
                        temp_point = tCheckPoint2;
                        saved_index = node_id;
                    }
                }
                else if (start_point.distance_to_xz(tCheckPoint2) > start_point.distance_to_xz(temp_point))
                {
                    temp_point = tCheckPoint2;
                    saved_index = node_id;
                }
            }
        }
    }

    // 1) check_position_in_direction (float overload)
    float check_position_in_direction(u32 start_vid, const Fvector& start_position,
        const Fvector& finish_position, float max_distance, u32* out_steps = nullptr) const
    {
        if (out_steps) *out_steps = 0u;
        if (!valid_vertex_id(start_vid))
            return max_distance;
        SContour _contour{};
        Fvector start_point = start_position, temp_point = start_position, finish_point = finish_position;
        float fCurDistance = 0.f;
        const float fDistance = start_position.distance_to_xz(finish_position);
        if (!is_valid_f(fDistance) || fDistance < 0.f)
            return max_distance;
        u32 dwCurNode = start_vid;
        DirectionWalkGuard guard(start_vid, fDistance, cell_size, vcount);

        while (!inside_vertex(dwCurNode, finish_position) && (fCurDistance < (fDistance + EPS_L)))
        {
            int saved_index = -1;
            contour(_contour, dwCurNode);
            for (int I = 0; I < 4; ++I)
            {
                const u32 next_node = nodes[dwCurNode].links[I];
                if (valid_vertex_id(next_node) && !guard.visited(next_node))
                    choose_point(start_point, finish_point, _contour, static_cast<int>(next_node), temp_point, saved_index);
            }
            if (saved_index > -1)
            {
                const u32 next_vid = static_cast<u32>(saved_index);
                if (!guard.try_advance(next_vid))
                {
                    if (out_steps) *out_steps = guard.steps;
                    return max_distance;
                }
                fCurDistance = start_point.distance_to_xz(temp_point);
                dwCurNode = next_vid;
            }
            else
            {
                if (out_steps) *out_steps = guard.steps;
                return max_distance;
            }
        }
        if (out_steps) *out_steps = guard.steps;
        if (inside_vertex(dwCurNode, finish_position) &&
            std::fabs(nodes[dwCurNode].pos.y - finish_position.y) < 0.5f)
            return start_point.distance_to_xz(finish_position);
        return max_distance;
    }

    // 2) mark_nodes_in_direction
    float mark_nodes_in_direction(u32 start_vid, const Fvector& start_point, const Fvector& finish_point,
        std::vector<u32>& tpaStack, std::vector<bool>* tpaMarks, u32* out_steps = nullptr) const
    {
        if (out_steps) *out_steps = 0u;
        if (!valid_vertex_id(start_vid))
            return 0.f;
        SContour _contour{};
        Fvector temp_point = start_point;
        float fCurDistance = 0.f;
        const float fDistance = start_point.distance_to_xz(finish_point);
        if (!is_valid_f(fDistance) || fDistance < 0.f)
            return 0.f;
        u32 dwCurNode = start_vid;
        DirectionWalkGuard guard(start_vid, fDistance, cell_size, vcount);

        while (!inside_vertex(dwCurNode, finish_point) && (fCurDistance < (fDistance + EPS_L)))
        {
            int saved_index = -1;
            contour(_contour, dwCurNode);
            for (int I = 0; I < 4; ++I)
            {
                const u32 next_node = nodes[dwCurNode].links[I];
                if (valid_vertex_id(next_node) && !guard.visited(next_node))
                    choose_point(start_point, finish_point, _contour, static_cast<int>(next_node), temp_point, saved_index);
            }
            if (saved_index > -1)
            {
                const u32 next_vid = static_cast<u32>(saved_index);
                if (!guard.try_advance(next_vid))
                {
                    if (out_steps) *out_steps = guard.steps;
                    return fCurDistance;
                }
                fCurDistance = start_point.distance_to_xz(temp_point);
                dwCurNode = next_vid;
            }
            else
            {
                if (out_steps) *out_steps = guard.steps;
                return fCurDistance;
            }
            if (tpaMarks)
                (*tpaMarks)[dwCurNode] = true;
            tpaStack.push_back(dwCurNode);
        }
        if (out_steps) *out_steps = guard.steps;
        return fCurDistance;
    }

    // 3) farthest_vertex_in_direction (with optional guard toggle to prove pre-fix infinite hang)
    float farthest_vertex_in_direction(u32 start_vid, const Fvector& start_point, const Fvector& finish_point,
        u32& finish_vid, std::vector<bool>* tpaMarks, u32* out_steps = nullptr, bool use_guard = true,
        u32 unguarded_bailout = 200u) const
    {
        if (out_steps) *out_steps = 0u;
        if (!valid_vertex_id(start_vid))
            return 0.f;
        SContour _contour{};
        Fvector temp_point = start_point;
        float fCurDistance = 0.f;
        const float fDistance = start_point.distance_to_xz(finish_point);
        if (!is_valid_f(fDistance) || fDistance < 0.f)
            return 0.f;
        u32 dwCurNode = start_vid;
        int iPrevIndex = -1;
        DirectionWalkGuard guard(start_vid, fDistance, cell_size, vcount);
        u32 raw_steps = 0u;

        while (!inside_vertex(dwCurNode, finish_point) && (fCurDistance < (fDistance + EPS_L)))
        {
            if (!use_guard && raw_steps >= unguarded_bailout)
            {
                if (out_steps) *out_steps = raw_steps;
                return -1.f; // sentinel: unguarded loop hung
            }
            int saved_index = -1;
            contour(_contour, dwCurNode);
            for (int I = 0; I < 4; ++I)
            {
                const u32 next_node = nodes[dwCurNode].links[I];
                const bool ok = use_guard
                    ? (valid_vertex_id(next_node) && !guard.visited(next_node))
                    : (valid_vertex_id(next_node) && (iPrevIndex != static_cast<int>(next_node)));
                if (ok)
                    choose_point(start_point, finish_point, _contour, static_cast<int>(next_node), temp_point, saved_index);
            }
            if (saved_index > -1)
            {
                const u32 next_vid = static_cast<u32>(saved_index);
                if (use_guard && !guard.try_advance(next_vid))
                {
                    if (out_steps) *out_steps = guard.steps;
                    return fCurDistance;
                }
                ++raw_steps;
                fCurDistance = start_point.distance_to_xz(temp_point);
                iPrevIndex = static_cast<int>(dwCurNode);
                dwCurNode = next_vid;
            }
            else
            {
                if (out_steps) *out_steps = use_guard ? guard.steps : raw_steps;
                return fCurDistance;
            }
            if (tpaMarks)
                (*tpaMarks)[dwCurNode] = true;
            finish_vid = dwCurNode;
        }
        if (out_steps) *out_steps = use_guard ? guard.steps : raw_steps;
        return fCurDistance;
    }

    // 4) check_position_in_direction_slow
    u32 check_position_in_direction_slow(u32 start_vid, const Fvector2& start_pos,
        const Fvector2& finish_pos, u32* out_steps = nullptr) const
    {
        if (out_steps) *out_steps = 0u;
        if (!valid_vertex_id(start_vid) || !valid_vertex_position({finish_pos.x, 0.f, finish_pos.y}))
            return u32(-1);
        const Fvector2 dir{finish_pos.x - start_pos.x, finish_pos.y - start_pos.y};
        const float fDistance = start_pos.distance_to(finish_pos);
        if (!is_valid_f(fDistance) || fDistance < 0.f)
            return u32(-1);
        const u32 dest_xz = pack_xz(finish_pos.x, finish_pos.y);
        const Fvector2 identity{cell_size * 0.5f, cell_size * 0.5f};
        u32 cur = start_vid;
        DirectionWalkGuard guard(start_vid, fDistance, cell_size, vcount);
        float cur_sqr = (nodes[cur].pos.x - finish_pos.x) * (nodes[cur].pos.x - finish_pos.x) +
            (nodes[cur].pos.z - finish_pos.y) * (nodes[cur].pos.z - finish_pos.y);

        for (;;)
        {
            bool found = false;
            for (int I = 0; I < 4; ++I)
            {
                const u32 next = nodes[cur].links[I];
                if (!valid_vertex_id(next) || guard.visited(next))
                    continue;
                const Fvector2 np{nodes[next].pos.x, nodes[next].pos.z};
                Fbox2 box{np, np};
                box.grow(identity);
                if (box.pick_exact(start_pos, dir))
                {
                    if (dest_xz == nodes[next].xz)
                    {
                        if (out_steps) *out_steps = guard.steps;
                        return next;
                    }
                    const float dist = (np.x - finish_pos.x) * (np.x - finish_pos.x) +
                        (np.y - finish_pos.y) * (np.y - finish_pos.y);
                    if (dist > cur_sqr)
                        continue;
                    if (!guard.try_advance(next))
                    {
                        if (out_steps) *out_steps = guard.steps;
                        return u32(-1);
                    }
                    cur_sqr = dist;
                    cur = next;
                    found = true;
                    break;
                }
            }
            if (!found)
            {
                if (out_steps) *out_steps = guard.steps;
                return u32(-1);
            }
        }
    }

    // 5) check_vertex_in_direction_slow
    bool check_vertex_in_direction_slow(u32 start_vid, const Fvector2& start_pos, u32 finish_vid,
        u32* out_steps = nullptr) const
    {
        if (out_steps) *out_steps = 0u;
        if (!valid_vertex_id(start_vid) || !valid_vertex_id(finish_vid))
            return false;
        const Fvector2 dest{nodes[finish_vid].pos.x, nodes[finish_vid].pos.z};
        const Fvector2 dir{dest.x - start_pos.x, dest.y - start_pos.y};
        const float fDistance = start_pos.distance_to(dest);
        if (!is_valid_f(fDistance) || fDistance < 0.f)
            return false;
        const Fvector2 identity{cell_size * 0.5f, cell_size * 0.5f};
        u32 cur = start_vid;
        DirectionWalkGuard guard(start_vid, fDistance, cell_size, vcount);
        float cur_sqr = (nodes[cur].pos.x - dest.x) * (nodes[cur].pos.x - dest.x) +
            (nodes[cur].pos.z - dest.y) * (nodes[cur].pos.z - dest.y);

        for (;;)
        {
            bool found = false;
            for (int I = 0; I < 4; ++I)
            {
                const u32 next = nodes[cur].links[I];
                if (!valid_vertex_id(next) || guard.visited(next))
                    continue;
                const Fvector2 np{nodes[next].pos.x, nodes[next].pos.z};
                Fbox2 box{np, np};
                box.grow(identity);
                if (box.pick_exact(start_pos, dir))
                {
                    if (next == finish_vid)
                    {
                        if (out_steps) *out_steps = guard.steps;
                        return true;
                    }
                    const float dist = (np.x - dest.x) * (np.x - dest.x) +
                        (np.y - dest.y) * (np.y - dest.y);
                    if (dist > cur_sqr)
                        continue;
                    if (!guard.try_advance(next))
                    {
                        if (out_steps) *out_steps = guard.steps;
                        return false;
                    }
                    cur_sqr = dist;
                    cur = next;
                    found = true;
                    break;
                }
            }
            if (!found)
            {
                if (out_steps) *out_steps = guard.steps;
                return false;
            }
        }
    }

    // 6 & 7) create_straight_path (both .cpp and _inline.h template share the same loop + guard)
    bool create_straight_path(u32 start_vid, const Fvector2& start_pt, const Fvector2& finish_pt,
        std::vector<Fvector>& out_pts, std::vector<u32>& out_nodes, u32* out_steps = nullptr) const
    {
        if (out_steps) *out_steps = 0u;
        out_pts.clear();
        out_nodes.clear();
        if (!valid_vertex_id(start_vid) || !valid_vertex_position({finish_pt.x, 0.f, finish_pt.y}))
            return false;
        const Fvector2 dir{finish_pt.x - start_pt.x, finish_pt.y - start_pt.y};
        const float fDistance = start_pt.distance_to(finish_pt);
        if (!is_valid_f(fDistance) || fDistance < 0.f)
            return false;
        const u32 dest_xz = pack_xz(finish_pt.x, finish_pt.y);
        const Fvector2 identity{cell_size * 0.5f, cell_size * 0.5f};
        u32 cur = start_vid;
        DirectionWalkGuard guard(start_vid, fDistance, cell_size, vcount);
        float cur_sqr = (nodes[cur].pos.x - finish_pt.x) * (nodes[cur].pos.x - finish_pt.x) +
            (nodes[cur].pos.z - finish_pt.y) * (nodes[cur].pos.z - finish_pt.y);

        for (;;)
        {
            bool found = false;
            for (int I = 0; I < 4; ++I)
            {
                const u32 next = nodes[cur].links[I];
                if (!valid_vertex_id(next) || guard.visited(next))
                    continue;
                const Fvector2 np{nodes[next].pos.x, nodes[next].pos.z};
                Fbox2 box{np, np};
                box.grow(identity);
                if (box.pick_exact(start_pt, dir))
                {
                    const float dist = (np.x - finish_pt.x) * (np.x - finish_pt.x) +
                        (np.y - finish_pt.y) * (np.y - finish_pt.y);
                    if (dist > cur_sqr)
                        continue;
                    if (!guard.try_advance(next))
                    {
                        if (out_steps) *out_steps = guard.steps;
                        return false;
                    }
                    out_pts.push_back(nodes[next].pos);
                    out_nodes.push_back(cur);
                    if (dest_xz == nodes[next].xz)
                    {
                        if (out_steps) *out_steps = guard.steps;
                        return true;
                    }
                    cur_sqr = dist;
                    cur = next;
                    found = true;
                    break;
                }
            }
            if (!found)
            {
                if (out_steps) *out_steps = guard.steps;
                return false;
            }
        }
    }
};

u32 run_vertex_in_direction(const TestLevelGraph& g, u32 start_vid, float deg, float dist,
    u32* out_steps = nullptr, bool use_guard = true)
{
    const float rad = deg * 3.14159265358979323846f / 180.f;
    const Fvector start = g.nodes[start_vid].pos;
    const Fvector finish{start.x + std::cos(rad) * dist, start.y, start.z + std::sin(rad) * dist};
    u32 result = u32(-1);
    const float ret = g.farthest_vertex_in_direction(start_vid, start, finish, result, nullptr, out_steps, use_guard);
    if (!use_guard && ret < 0.f)
        return u32(-2); // hung
    return g.valid_vertex_id(result) ? result : start_vid;
}

void test_guard_unit()
{
    // Empty / invalid / NaN / Inf / negative distances
    assert(DirectionWalkGuard::compute_max_steps(10.f, 0.7f, 0u) == 0u);
    assert(DirectionWalkGuard::compute_max_steps(std::numeric_limits<float>::quiet_NaN(), 0.7f, 1000u) == 0u);
    assert(DirectionWalkGuard::compute_max_steps(std::numeric_limits<float>::infinity(), 0.7f, 1000u) == 0u);
    assert(DirectionWalkGuard::compute_max_steps(-1.f, 0.7f, 1000u) == 0u);
    assert(DirectionWalkGuard::compute_max_steps(0.f, 0.7f, 1000u) == 64u);
    assert(DirectionWalkGuard::compute_max_steps(0.f, 0.7f, 12u) == 12u);
    assert(DirectionWalkGuard::compute_max_steps(1e30f, 0.7f, 153832u) == 153832u);

    // 32-entry ring buffer catches immediate revisits and wraps cleanly
    DirectionWalkGuard g(100u, 20.f, 0.7f, 10000u);
    assert(g.visited(100u));
    assert(!g.visited(101u));
    for (u32 i = 1u; i <= 31u; ++i)
        assert(g.try_advance(100u + i));
    assert(g.visited(100u));
    assert(g.visited(131u));
    // 32nd advance overwrites slot 0 (100u), keeping 101..132
    assert(g.try_advance(132u));
    assert(!g.visited(100u));
    assert(g.visited(101u));
    assert(g.visited(132u));

    // >32-vertex synthetic cycle terminates strictly at max_steps
    DirectionWalkGuard long_cycle(0u, 5.f, 0.7f, 153832u);
    const u32 cap = long_cycle.max_steps;
    assert(cap >= 64u && cap < 200u);
    u32 iters = 0u;
    while (long_cycle.try_advance((iters + 1u) % 40u))
        ++iters;
    assert(iters == cap);
    std::printf("[PASS] test_guard_unit (ring=32, cap=%u, NaN/Inf/neg/zero/empty)\n", cap);
}

void test_synthetic_long_cycle()
{
    // Build a synthetic graph with a 40-vertex directed cycle (> 32 ring capacity) all sharing
    // the same XZ cell so every walker sees zero distance decrease and would loop forever without max_steps.
    TestLevelGraph g;
    g.vcount = 40u;
    g.cell_size = 0.7f;
    g.bx0 = -10.f; g.bz0 = -10.f;
    g.bx1 = 10.f;  g.bz1 = 10.f;
    g.row_len = 32u;
    g.nodes.resize(40u);
    const u32 shared_xz = g.pack_xz(0.f, 0.f);
    for (u32 i = 0; i < 40u; ++i)
    {
        g.nodes[i].xz = shared_xz;
        g.nodes[i].pos = {0.f, -0.01f * static_cast<float>(i), 0.f};
        g.nodes[i].links[0] = (i + 1u) % 40u;
    }

    const Fvector start{0.f, 0.f, 0.f};
    const Fvector finish{5.f, 0.f, 0.f};
    const Fvector2 s2{0.f, 0.f};
    const Fvector2 f2{5.f, 0.f};
    u32 steps = 0u;

    // 1. check_position_in_direction
    const float r1 = g.check_position_in_direction(0u, start, finish, 999.f, &steps);
    assert(r1 == 999.f && steps <= 40u);

    // 2. mark_nodes_in_direction
    std::vector<u32> stack;
    std::vector<bool> marks(40u, false);
    g.mark_nodes_in_direction(0u, start, finish, stack, &marks, &steps);
    assert(steps <= 40u && stack.size() <= 40u);

    // 3. farthest_vertex_in_direction
    u32 fvid = u32(-1);
    g.farthest_vertex_in_direction(0u, start, finish, fvid, nullptr, &steps, true);
    assert(steps <= 40u);

    // 4. check_position_in_direction_slow
    const u32 r4 = g.check_position_in_direction_slow(0u, s2, f2, &steps);
    assert(r4 == u32(-1) && steps <= 40u);

    // 5. check_vertex_in_direction_slow (add unreachable target at node 39 with distinct XZ)
    g.nodes[39].xz = g.pack_xz(5.f, 0.f);
    g.nodes[39].pos = {5.f, 0.f, 0.f};
    g.nodes[38].links[0] = 0u; // 39-node cycle > 32
    const bool r5 = g.check_vertex_in_direction_slow(0u, s2, 39u, &steps);
    assert(!r5 && steps <= 40u);

    // 6 & 7. create_straight_path
    std::vector<Fvector> pts;
    std::vector<u32> pnodes;
    const bool r6 = g.create_straight_path(0u, s2, f2, pts, pnodes, &steps);
    assert(!r6 && steps <= 40u && pts.size() <= 40u);

    // NaN / Inf / invalid-vertex safety across all walkers
    const float nan_f = std::numeric_limits<float>::quiet_NaN();
    const float inf_f = std::numeric_limits<float>::infinity();
    assert(g.check_position_in_direction(0u, start, {nan_f, 0.f, 0.f}, 99.f, &steps) == 99.f && steps == 0u);
    assert(g.check_position_in_direction(999u, start, finish, 99.f, &steps) == 99.f && steps == 0u);
    stack.clear();
    assert(g.mark_nodes_in_direction(0u, start, {inf_f, 0.f, 0.f}, stack, nullptr, &steps) == 0.f && steps == 0u);
    assert(g.farthest_vertex_in_direction(0u, start, {nan_f, 0.f, 0.f}, fvid, nullptr, &steps, true) == 0.f && steps == 0u);
    assert(g.check_position_in_direction_slow(0u, s2, {nan_f, 0.f}, &steps) == u32(-1) && steps == 0u);
    assert(!g.check_vertex_in_direction_slow(0u, {nan_f, 0.f}, 39u, &steps) && steps == 0u);
    assert(!g.create_straight_path(0u, s2, {inf_f, 0.f}, pts, pnodes, &steps) && steps == 0u);

    std::printf("[PASS] test_synthetic_long_cycle (40-node cycle >32 ring + NaN/Inf/OOB on all 7 walkers)\n");
}

void test_yantar_level_ai(const std::string& level_ai_path)
{
    TestLevelGraph g;
    const bool loaded = g.load_level_ai(level_ai_path);
    assert(loaded && "Failed to load l08_yantar/level.ai");
    assert(g.vcount == 153832u);

    // Confirm the exact pre-fix hang reproduces when guard is disabled
    u32 steps = 0u;
    assert(run_vertex_in_direction(g, 72768u, 135.f, 1.0f, &steps, false) == u32(-2));
    assert(run_vertex_in_direction(g, 73108u, 135.f, 2.0f, &steps, false) == u32(-2));
    assert(run_vertex_in_direction(g, 74227u, 135.f, 6.0f, &steps, false) == u32(-2));

    // With DirectionWalkGuard: all 3 twin-sheet traps terminate cleanly in < 64 steps and recover onto 72417
    u32 s1 = 0u, s2 = 0u, s3 = 0u;
    const u32 v1 = run_vertex_in_direction(g, 72768u, 135.f, 1.0f, &s1, true);
    const u32 v2 = run_vertex_in_direction(g, 73108u, 135.f, 2.0f, &s2, true);
    const u32 v3 = run_vertex_in_direction(g, 74227u, 135.f, 6.0f, &s3, true);
    assert(v1 == 72417u && s1 < 64u);
    assert(v2 == 72417u && s2 < 64u);
    assert(v3 == 72417u && s3 < 64u);

    // Open flat 45-degree diagonal from 73106 (10 m): must still reach 74734 in 12 steps (no +EPS_L regression)
    u32 s45 = 0u;
    const u32 v45 = run_vertex_in_direction(g, 73106u, 45.f, 10.0f, &s45, true);
    assert(v45 == 74734u && s45 == 12u);

    // Also run check_position_in_direction, mark_nodes_in_direction, *_slow, and create_straight_path on 73108/74227
    const float rad = 135.f * 3.14159265358979323846f / 180.f;
    const Fvector st = g.nodes[73108u].pos;
    const Fvector fn{st.x + std::cos(rad) * 2.0f, st.y, st.z + std::sin(rad) * 2.0f};
    std::vector<u32> stack;
    g.check_position_in_direction(73108u, st, fn, 999.f, &steps);
    assert(steps < 64u);
    g.mark_nodes_in_direction(73108u, st, fn, stack, nullptr, &steps);
    assert(steps < 64u && stack.size() < 64u);
    g.check_position_in_direction_slow(73108u, {st.x, st.z}, {fn.x, fn.z}, &steps);
    assert(steps < 64u);
    g.check_vertex_in_direction_slow(73108u, {st.x, st.z}, 72417u, &steps);
    assert(steps < 64u);
    std::vector<Fvector> pts;
    std::vector<u32> pnodes;
    g.create_straight_path(73108u, {st.x, st.z}, {fn.x, fn.z}, pts, pnodes, &steps);
    assert(steps < 64u);

    std::printf("[PASS] test_yantar_level_ai (72768->%u/%u, 73108->%u/%u, 74227->%u/%u; 45deg 73106->%u/%u)\n",
        v1, s1, v2, s2, v3, s3, v45, s45);
}

void test_source_wiring(const std::string& repo_root)
{
    auto read_all = [](const std::string& p) -> std::string
    {
        std::ifstream f(p, std::ios::binary);
        assert(f && "Failed to read source file");
        return std::string((std::istreambuf_iterator<char>(f)), std::istreambuf_iterator<char>());
    };
    const std::string vcpp = read_all(repo_root + "/macos-native/engine-src/src/xrAICore/Navigation/level_graph_vertex.cpp");
    const std::string inlh = read_all(repo_root + "/macos-native/engine-src/src/xrAICore/Navigation/level_graph_inline.h");

    // Verify choose_point still preserves + EPS_L
    assert(vcpp.find("finish_point.distance_to_xz(temp_point) + EPS_L") != std::string::npos);

    // Count DirectionWalkGuard instantiations: 6 in level_graph_vertex.cpp + 1 in level_graph_inline.h = 7 walkers
    auto count_occ = [](const std::string& s, const std::string& needle) -> size_t
    {
        size_t n = 0, pos = 0;
        while ((pos = s.find(needle, pos)) != std::string::npos)
        {
            ++n;
            pos += needle.size();
        }
        return n;
    };
    assert(count_occ(vcpp, "DirectionWalkGuard guard(") == 6u);
    assert(count_occ(inlh, "DirectionWalkGuard guard(") == 1u);
    assert(count_occ(vcpp, "guard.try_advance(") == 6u);
    assert(count_occ(inlh, "guard.try_advance(") == 1u);
    // Verify 2D XZ distance in mark_nodes_in_direction & farthest_vertex_in_direction (no 3D start_point.distance_to(finish_point))
    assert(vcpp.find("start_point.distance_to(finish_point)") == std::string::npos);
    std::printf("[PASS] test_source_wiring (7/7 walkers guarded, choose_point +EPS_L intact, 2D XZ distance)\n");
}
} // namespace

int main(int argc, char** argv)
{
    const std::string repo_root = (argc > 1) ? argv[1] : "/Volumes/WD 512GB/Global-War-Mac";
    test_guard_unit();
    test_synthetic_long_cycle();
    test_yantar_level_ai(repo_root + "/gamedata/levels/l08_yantar/level.ai");
    test_source_wiring(repo_root);
    std::printf("ALL LEVEL_GRAPH_CYCLE TESTS PASSED\n");
    return 0;
}
