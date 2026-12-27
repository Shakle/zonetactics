#include <algorithm>
#include <cassert>
#include <cctype>
#include <cerrno>
#include <climits>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <fstream>
#include <iostream>
#include <sstream>
#include <string>
#include <unistd.h>
#include <vector>

namespace
{
int g_passed = 0;
int g_failed = 0;

void check(bool cond, const char* name)
{
    if (cond)
    {
        ++g_passed;
    }
    else
    {
        ++g_failed;
        std::cerr << "FAIL: " << name << "\n";
    }
}

int stricmp_ascii(const char* a, const char* b)
{
    while (*a && *b)
    {
        const int ca = std::tolower(static_cast<unsigned char>(*a));
        const int cb = std::tolower(static_cast<unsigned char>(*b));
        if (ca != cb)
            return ca - cb;
        ++a;
        ++b;
    }
    return std::tolower(static_cast<unsigned char>(*a)) - std::tolower(static_cast<unsigned char>(*b));
}

// Mirrors xrEngine/xr_ioc_cmd.h IConsole_Command::ParseStrictInt / ParseStrictFloat
bool ParseStrictInt(const char* args, int& out)
{
    if (!args)
        return false;
    while (*args && std::isspace(static_cast<unsigned char>(*args)))
        ++args;
    if (!*args)
        return false;
    errno = 0;
    char* end = nullptr;
    const long v = std::strtol(args, &end, 10);
    if (end == args || errno == ERANGE || v < INT_MIN || v > INT_MAX)
        return false;
    while (*end && std::isspace(static_cast<unsigned char>(*end)))
        ++end;
    if (*end != '\0')
        return false;
    out = static_cast<int>(v);
    return true;
}

bool ParseStrictFloat(const char* args, float& out)
{
    if (!args)
        return false;
    while (*args && std::isspace(static_cast<unsigned char>(*args)))
        ++args;
    if (!*args)
        return false;
    errno = 0;
    char* end = nullptr;
    const float v = std::strtof(args, &end);
    if (end == args || errno == ERANGE || !std::isfinite(v))
        return false;
    while (*end && std::isspace(static_cast<unsigned char>(*end)))
        ++end;
    if (*end != '\0')
        return false;
    out = v;
    return true;
}

// Mirrors xrEngine/xr_ioc_cmd.cpp replace_ltx_extension
void replace_ltx_extension(char* path, size_t cap)
{
    const char* last_sep = nullptr;
    for (const char* p = path; *p; ++p)
    {
        if (*p == '/' || *p == '\\')
            last_sep = p;
    }
    char* ext = std::strrchr(path, '.');
    if (ext && (!last_sep || ext > last_sep))
        *ext = '\0';
    const size_t len = std::strlen(path);
    assert(len + 4 < cap);
    std::strcat(path, ".ltx");
}

bool is_abs_path(const char* path, bool windows_style)
{
    if (windows_style)
        return std::strlen(path) > 2 && path[1] == ':';
    return path[0] == '/';
}

// Mirrors xrUICore/ListBox/UIListBox.cpp GetIdxByTAG + ComboBox + SpinText
struct xr_token
{
    const char* name;
    int id;
};

struct MockListItem
{
    std::string text;
    unsigned int tag = 0;
    void* data = nullptr;
};

struct MockListBox
{
    std::vector<MockListItem> items;
    int selected = -1;

    void Clear()
    {
        items.clear();
        selected = -1;
    }
    MockListItem* AddTextItem(const std::string& t)
    {
        items.push_back({t, 0, nullptr});
        return &items.back();
    }
    int GetIdxByTAG(unsigned int tag_val) const
    {
        int result = -1;
        for (const auto& item : items)
        {
            if (result == -1)
                result = 0;
            else
                ++result;
            if (item.tag == tag_val)
                return result;
        }
        return -1;
    }
    MockListItem* GetItemByIDX(int idx)
    {
        if (idx < 0 || idx >= static_cast<int>(items.size()))
            return nullptr;
        return &items[idx];
    }
    void SetSelectedIDX(int idx)
    {
        selected = (idx >= 0 && idx < static_cast<int>(items.size())) ? idx : -1;
    }
    void SetSelectedText(const std::string& txt)
    {
        selected = -1;
        for (size_t i = 0; i < items.size(); ++i)
        {
            if (items[i].text == txt)
            {
                selected = static_cast<int>(i);
                return;
            }
        }
    }
    MockListItem* GetSelectedItem() { return GetItemByIDX(selected); }
};

struct MockComboBox
{
    MockListBox list_box;
    const xr_token* tokens = nullptr;
    std::string opt_val;
    bool translate_mismatch = false;
    int m_itoken_id = -999;
    std::string text;
    int on_changed_calls = 0;

    std::string translate(const std::string& s) const
    {
        return translate_mismatch ? ("tr_" + s) : s;
    }
    void AddItem_(const char* str, int data)
    {
        MockListItem* itm = list_box.AddTextItem(translate(str));
        itm->tag = static_cast<unsigned int>(data);
        itm->data = reinterpret_cast<void*>(static_cast<long long>(data));
    }
    void SetCurrentOptValue(bool mismatch_cur_only = false)
    {
        list_box.Clear();
        for (const xr_token* t = tokens; t && t->name; ++t)
            AddItem_(t->name, t->id);
        const char* ov = opt_val.empty() ? nullptr : opt_val.c_str();
        const std::string cur_val = ov ? (mismatch_cur_only ? "WRONG_TRANSLATION" : translate(ov)) : "";
        text = cur_val;
        list_box.SetSelectedText(cur_val);
        if (MockListItem* itm = list_box.GetSelectedItem())
            m_itoken_id = static_cast<int>(reinterpret_cast<long long>(itm->data));
        else
        {
            bool matched = false;
            if (ov && ov[0])
            {
                for (const xr_token* t = tokens; t && t->name; ++t)
                {
                    if (stricmp_ascii(t->name, ov) == 0)
                    {
                        m_itoken_id = t->id;
                        matched = true;
                        break;
                    }
                }
            }
            if (!matched)
            {
                if (MockListItem* first = list_box.GetItemByIDX(0))
                    m_itoken_id = static_cast<int>(reinterpret_cast<long long>(first->data));
                else
                    m_itoken_id = 0;
            }
        }
    }
    void SetItemIDX(int idx)
    {
        list_box.SetSelectedIDX(idx);
        MockListItem* itm = list_box.GetSelectedItem();
        if (!itm)
            return;
        m_itoken_id = static_cast<int>(reinterpret_cast<long long>(itm->data));
        text = itm->text;
        ++on_changed_calls;
    }
    void SetItemToken(int tok_id)
    {
        const int idx = list_box.GetIdxByTAG(static_cast<unsigned int>(tok_id));
        if (idx >= 0)
            SetItemIDX(idx);
    }
};

struct MockSpinText
{
    struct SInfo
    {
        std::string orig;
        int id;
    };
    std::vector<SInfo> m_list;
    int m_curItem = -1;
    std::string displayed;

    void SetCurrentOptValue(const xr_token* tok, const std::string& val)
    {
        m_list.clear();
        m_curItem = -1;
        while (tok && tok->name)
        {
            m_list.push_back({tok->name, tok->id});
            if (m_curItem == -1)
            {
                m_curItem = 0;
                displayed = m_list[0].orig;
            }
            ++tok;
        }
        if (m_list.empty())
            return;
        for (size_t i = 0; i < m_list.size(); ++i)
        {
            if (val == m_list[i].orig)
            {
                m_curItem = static_cast<int>(i);
                break;
            }
        }
        if (m_curItem < 0 || m_curItem >= static_cast<int>(m_list.size()))
            m_curItem = 0;
        displayed = m_list[m_curItem].orig;
    }
};

struct MockTokenCmd
{
    const xr_token* tokens = nullptr;
    bool has_auto = false;
    unsigned int value = 0;
    int side_effects = 0;

    bool IsValidArg(const char* args) const
    {
        if (has_auto && args && stricmp_ascii(args, "auto") == 0)
            return true;
        if (!tokens || !args)
            return false;
        for (const xr_token* t = tokens; t->name; ++t)
        {
            if (stricmp_ascii(t->name, args) == 0)
                return true;
        }
        return false;
    }
    void ExecuteGuarded(const char* args)
    {
        if (!IsValidArg(args))
            return;
        if (has_auto && stricmp_ascii(args, "auto") == 0)
        {
            value = 99;
            ++side_effects;
            return;
        }
        for (const xr_token* t = tokens; t->name; ++t)
        {
            if (stricmp_ascii(t->name, args) == 0)
            {
                value = static_cast<unsigned int>(t->id);
                ++side_effects;
                return;
            }
        }
    }
};

std::string read_file(const std::string& p)
{
    std::ifstream ifs(p, std::ios::binary);
    std::ostringstream oss;
    oss << ifs.rdbuf();
    return oss.str();
}

} // namespace

int main(int argc, char** argv)
{
    // 1. GetIdxByTAG
    {
        MockListBox lb;
        check(lb.GetIdxByTAG(1) == -1, "GetIdxByTAG empty list returns -1");
        lb.AddTextItem("novice")->tag = 0;
        lb.AddTextItem("stalker")->tag = 1;
        lb.AddTextItem("master")->tag = 3;
        check(lb.GetIdxByTAG(0) == 0, "GetIdxByTAG matches first");
        check(lb.GetIdxByTAG(1) == 1, "GetIdxByTAG matches middle");
        check(lb.GetIdxByTAG(3) == 2, "GetIdxByTAG matches last");
        check(lb.GetIdxByTAG(999) == -1, "GetIdxByTAG miss returns -1 (not last index)");
    }

    // 2. CUIComboBox TAG, SetCurrentOptValue fallback, null guards
    {
        static const xr_token diff_tok[] = {
            {"gd_novice", 0}, {"gd_stalker", 1}, {"gd_veteran", 2}, {"gd_master", 3}, {nullptr, 0}};
        MockComboBox cb;
        cb.tokens = diff_tok;
        cb.opt_val = "gd_master";
        cb.SetCurrentOptValue(false);
        check(cb.m_itoken_id == 3, "ComboBox exact match picks gd_master (3)");

        cb.opt_val = "GD_VETERAN";
        cb.SetCurrentOptValue(true);
        check(cb.m_itoken_id == 2, "ComboBox translation mismatch preserves real token id via stricmp");

        cb.opt_val = "gd_nonexistent";
        cb.SetCurrentOptValue(true);
        check(cb.m_itoken_id == 0, "ComboBox unknown token falls back to first item (0), not hardcoded 1");

        cb.SetItemToken(999);
        check(cb.m_itoken_id == 0 && cb.on_changed_calls == 0, "ComboBox SetItemToken miss is no-op");

        cb.SetItemToken(3);
        check(cb.m_itoken_id == 3 && cb.on_changed_calls == 1, "ComboBox SetItemToken hit finds TAG set by AddItem_");

        cb.list_box.Clear();
        cb.SetItemIDX(0); // must not crash
        check(cb.on_changed_calls == 1, "ComboBox SetItemIDX empty list is null-safe");

        static const xr_token empty_tok[] = {{nullptr, 0}};
        cb.tokens = empty_tok;
        cb.opt_val = "gd_stalker";
        cb.SetCurrentOptValue(true);
        check(cb.m_itoken_id == 0, "ComboBox empty token list falls back to 0");
    }

    // 3. CUISpinText
    {
        static const xr_token modes[] = {{"low", 0}, {"med", 1}, {"high", 2}, {nullptr, 0}};
        MockSpinText sp;
        sp.SetCurrentOptValue(modes, "high");
        check(sp.m_list.size() == 3 && sp.m_curItem == 2 && sp.displayed == "high", "SpinText selects matching item");
        sp.SetCurrentOptValue(modes, "med");
        check(sp.m_list.size() == 3 && sp.m_curItem == 1 && sp.displayed == "med", "SpinText clears m_list on reopen");
        sp.SetCurrentOptValue(modes, "missing");
        check(sp.m_curItem == 0 && sp.displayed == "low", "SpinText clamps unmatched token to 0");
        static const xr_token empty_tok[] = {{nullptr, 0}};
        sp.SetCurrentOptValue(empty_tok, "low");
        check(sp.m_list.empty() && sp.m_curItem == -1, "SpinText handles empty token list safely");
    }

    // 4. replace_ltx_extension & abs-path detection
    {
        auto test_ext = [](const char* in, const char* expected) {
            char buf[520];
            std::strncpy(buf, in, sizeof(buf) - 1);
            buf[sizeof(buf) - 1] = '\0';
            replace_ltx_extension(buf, sizeof(buf));
            check(std::strcmp(buf, expected) == 0, in);
        };
        test_ext("user.ltx", "user.ltx");
        test_ext("user", "user.ltx");
        test_ext("user.bak", "user.ltx");
        test_ext("/Users/dmytro.andrianov/appdata/user", "/Users/dmytro.andrianov/appdata/user.ltx");
        test_ext("/Users/dmytro.andrianov/appdata/user.ltx", "/Users/dmytro.andrianov/appdata/user.ltx");
        test_ext("/Users/dmytro.andrianov/dir.v1/custom.cfg", "/Users/dmytro.andrianov/dir.v1/custom.ltx");
        test_ext("C:\\users\\first.last\\cfg", "C:\\users\\first.last\\cfg.ltx");

        check(is_abs_path("/Users/test/user.ltx", false), "POSIX abs path detected");
        check(!is_abs_path("user.ltx", false), "POSIX rel path rejected");
        check(is_abs_path("C:\\user.ltx", true), "Windows abs path detected");
        check(!is_abs_path("/user.ltx", true), "Windows check ignores leading slash");
    }

    // 5. Atomic cfg_save on POSIX tmpdir
    {
        char tmpl[] = "/tmp/gw_cfg_atomic_XXXXXX";
        char* dir = ::mkdtemp(tmpl);
        check(dir != nullptr, "mkdtemp succeeded");
        if (dir)
        {
            const std::string target = std::string(dir) + "/user.ltx";
            const std::string tmp = target + ".tmp";
            {
                std::ofstream out(target);
                out << "g_game_difficulty gd_master\n";
            }
            {
                std::ofstream out(tmp);
                out << "g_game_difficulty gd_veteran\n";
            }
            check(::rename(tmp.c_str(), target.c_str()) == 0, "atomic rename replaces target");
            check(::access(tmp.c_str(), F_OK) != 0, "no leftover .tmp file after rename");
            check(read_file(target).find("gd_veteran") != std::string::npos, "target holds new content");
            ::unlink(target.c_str());
            ::rmdir(dir);
        }
    }

    // 6. Strict int / float parsing
    {
        int iv = -1;
        check(ParseStrictInt("0", iv) && iv == 0, "ParseStrictInt '0'");
        check(ParseStrictInt("42", iv) && iv == 42, "ParseStrictInt '42'");
        check(ParseStrictInt("-7", iv) && iv == -7, "ParseStrictInt '-7'");
        check(ParseStrictInt(" 123\t", iv) && iv == 123, "ParseStrictInt whitespace");
        check(!ParseStrictInt("", iv), "ParseStrictInt rejects empty");
        check(!ParseStrictInt("   ", iv), "ParseStrictInt rejects blanks");
        check(!ParseStrictInt("abc", iv), "ParseStrictInt rejects alpha");
        check(!ParseStrictInt("12abc", iv), "ParseStrictInt rejects trailing alpha");
        check(!ParseStrictInt("1.5", iv), "ParseStrictInt rejects float");
        check(!ParseStrictInt("on", iv), "ParseStrictInt rejects 'on'");
        check(!ParseStrictInt("99999999999999999999", iv), "ParseStrictInt rejects overflow");
        check(!ParseStrictInt(nullptr, iv), "ParseStrictInt rejects nullptr");

        float fv = -1.f;
        check(ParseStrictFloat("0", fv) && fv == 0.f, "ParseStrictFloat '0'");
        check(ParseStrictFloat("1.", fv) && fv == 1.f, "ParseStrictFloat '1.'");
        check(ParseStrictFloat(".5", fv) && fv == 0.5f, "ParseStrictFloat '.5'");
        check(ParseStrictFloat("-0.04", fv) && std::fabs(fv + 0.04f) < 1e-6f, "ParseStrictFloat '-0.04'");
        check(ParseStrictFloat(" 3.5e-2 ", fv) && std::fabs(fv - 0.035f) < 1e-6f, "ParseStrictFloat sci");
        check(!ParseStrictFloat("", fv), "ParseStrictFloat rejects empty");
        check(!ParseStrictFloat("   ", fv), "ParseStrictFloat rejects blanks");
        check(!ParseStrictFloat("abc", fv), "ParseStrictFloat rejects alpha");
        check(!ParseStrictFloat("1.5abc", fv), "ParseStrictFloat rejects trailing alpha");
        check(!ParseStrictFloat("nan", fv), "ParseStrictFloat rejects nan");
        check(!ParseStrictFloat("inf", fv), "ParseStrictFloat rejects inf");
        check(!ParseStrictFloat("-inf", fv), "ParseStrictFloat rejects -inf");
        check(!ParseStrictFloat("1e50", fv), "ParseStrictFloat rejects overflow");
        check(!ParseStrictFloat(nullptr, fv), "ParseStrictFloat rejects nullptr");
    }

    // 7. Token validation guard
    {
        static const xr_token preset_tok[] = {{"Minimum", 0}, {"Low", 1}, {"Default", 2}, {"Auto", 5}, {nullptr, 0}};
        MockTokenCmd cmd;
        cmd.tokens = preset_tok;
        cmd.value = 2;
        cmd.ExecuteGuarded("InvalidPreset");
        check(cmd.value == 2 && cmd.side_effects == 0, "Invalid preset arg skips side effect");
        cmd.ExecuteGuarded("low");
        check(cmd.value == 1 && cmd.side_effects == 1, "Valid case-insensitive preset triggers side effect");

        cmd.tokens = nullptr;
        cmd.ExecuteGuarded("low");
        check(cmd.side_effects == 1, "Null token list skips side effect safely");

        cmd.tokens = preset_tok;
        cmd.has_auto = true;
        cmd.ExecuteGuarded("AUTO");
        check(cmd.value == 99 && cmd.side_effects == 2, "auto accepted when autoResolver set");
    }

    // 8. Check seed file content if provided or default exists
    {
        const std::string seed_path = (argc > 1) ? argv[1] : "macos-native/user-macos.seed.ltx";
        const std::string seed = read_file(seed_path);
        check(!seed.empty(), "user-macos.seed.ltx readable");
        check(seed.find("\nfe_map_log ") == std::string::npos, "seed drops fe_map_log");
        check(seed.find("\nr__dbg_world_lights ") == std::string::npos, "seed drops r__dbg_world_lights");
        check(seed.find("\nr__dbg_world_lights_radius ") == std::string::npos, "seed drops r__dbg_world_lights_radius");
        check(seed.find("\ngw_test_cmd ") == std::string::npos, "seed drops gw_test_cmd");
        check(seed.find("\nrs_fps off\n") != std::string::npos, "seed sets rs_fps off");
        check(seed.find("\ng_game_difficulty gd_stalker\n") != std::string::npos, "seed keeps g_game_difficulty");
        check(seed.find("\nr_corpse_pose_freeze_ms ") != std::string::npos, "seed keeps r_corpse_*");
        check(seed.find("\nr2_light_shadow_budget ") != std::string::npos, "seed keeps r2_light_*");
        check(seed.find("\nssfx_shadow_cascades ") != std::string::npos, "seed keeps ssfx_*");
    }

    std::cout << "Summary: " << g_passed << " passed, " << g_failed << " failed\n";
    return g_failed == 0 ? 0 : 1;
}
