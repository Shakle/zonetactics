#!/usr/bin/env python3
"""The UI texture lookup works in release and survives names that are null or unknown: compiles the real functions."""
from pathlib import Path
import subprocess
import sys
import tempfile

root = Path(__file__).resolve().parents[2]
source = Path(sys.argv[1]) if len(sys.argv) > 1 else root / 'engine-src/src/xrUICore/XML/UITextureMaster.cpp'
text = source.read_text()


def function(signature):
    begin = text.index(signature)
    brace = text.index('{', begin)
    depth, end = 1, brace + 1
    while depth:
        depth += (text[end] == '{') - (text[end] == '}')
        end += 1
    return text[begin:end] + '\n'


functions = ''.join(function(s) for s in (
    'Frect CUITextureMaster::GetTextureRect(',
    'pcstr CUITextureMaster::GetTextureFileName(',
    'float CUITextureMaster::GetTextureHeight(const shared_str& texture_name)',
    'bool CUITextureMaster::GetTextureHeight(const shared_str& texture_name, float&',
    'TEX_INFO CUITextureMaster::FindItem(const shared_str& texture_name, pcstr default_texture',
    'bool CUITextureMaster::FindItem(const shared_str& texture_name, TEX_INFO&',
    'bool CUITextureMaster::FindItem(const shared_str& texture_name, pcstr default_texture, TEX_INFO&',
))
fixture = r'''
#include <cstdio>
#include <cstring>
#include <map>
#include <new>
#include <string>
using pcstr = const char*;
using xr_string = std::string;
template <class K, class V> using xr_map = std::map<K, V>;
#define VERIFY4(expr, desc, arg1, arg2) do {} while (false) // as in release
struct shared_str { pcstr p = nullptr; shared_str() = default; shared_str(pcstr s) : p(s) {} pcstr c_str() const { return p; } };
struct Frect { float x1, y1, x2, y2; Frect& set_zero() { x1 = y1 = x2 = y2 = 0; return *this; } float height() const { return y2 - y1; } };
struct TEX_INFO { shared_str file; Frect rect; };
struct CUITextureMaster
{
    static float GetTextureHeight(const shared_str&); static bool GetTextureHeight(const shared_str&, float&);
    static Frect GetTextureRect(const shared_str&); static pcstr GetTextureFileName(pcstr);
    static TEX_INFO FindItem(const shared_str&, pcstr = nullptr); static bool FindItem(const shared_str&, TEX_INFO&);
    static bool FindItem(const shared_str&, pcstr, TEX_INFO&);
    static xr_map<xr_string, TEX_INFO> m_textures;
};
xr_map<xr_string, TEX_INFO> CUITextureMaster::m_textures;
'''
main = r'''
static int failed;
static void check(bool ok, pcstr what) { if (!ok) { ++failed; printf("FAIL %s\n", what); } }
static bool is(const Frect& r, float a, float b, float c, float d) { return r.x1 == a && r.y1 == b && r.x2 == c && r.y2 == d; }
__attribute__((noinline)) static void dirty_stack() { volatile char junk[4096]; for (auto& c : junk) c = 0x5a; }
int main()
{
    using M = CUITextureMaster;
    M::m_textures["icon"] = {"ui\\atlas", {10, 20, 30, 60}}; M::m_textures["spare"] = {"ui\\spare", {1, 2, 3, 4}};
    dirty_stack(); check(is(M::GetTextureRect("icon"), 10, 20, 30, 60), "rect of a known texture");
    check(M::GetTextureFileName("icon") && !strcmp(M::GetTextureFileName("icon"), "ui\\atlas"), "file of a known texture");
    dirty_stack(); check(M::GetTextureHeight("icon") == 40, "height of a known texture");
    dirty_stack(); check(is(M::GetTextureRect("nothing"), 0, 0, 0, 0), "rect of an unknown texture is empty");
    check(!M::GetTextureFileName("nothing"), "an unknown texture has no file");
    dirty_stack(); check(is(M::GetTextureRect(shared_str()), 0, 0, 0, 0), "rect of a null name is empty");
    check(!M::GetTextureFileName(nullptr), "a null name has no file");
    dirty_stack(); check(is(M::FindItem("nothing", "spare").rect, 1, 2, 3, 4), "the default texture is used");
    dirty_stack(); check(is(M::FindItem(shared_str(), "spare").rect, 1, 2, 3, 4), "the default texture is used for a null name");
    dirty_stack(); check(is(M::FindItem("icon", "spare").rect, 10, 20, 30, 60), "the texture itself goes first");
    dirty_stack(); check(is(M::FindItem("nothing", "nothing too").rect, 0, 0, 0, 0), "an unknown default is empty");
    float h = 7; check(!M::GetTextureHeight("nothing", h) && h == 7, "an unknown texture keeps the value");
    TEX_INFO i; check(!M::FindItem(shared_str(), i) && M::FindItem("icon", i) && i.rect.x2 == 30, "found or not");
    puts(failed ? "FAILED" : "texture lookup: 13 checks OK"); return failed != 0;
}
'''
with tempfile.TemporaryDirectory() as directory:
    cpp, binary = Path(directory, 'test.cpp'), Path(directory, 'test')
    cpp.write_text(fixture + functions + main)
    subprocess.run(['clang++', '-std=c++17', '-O2', '-Wall', '-Wno-unused-function', '-fsanitize=address,undefined', str(cpp), '-o', str(binary)], check=True)
    sys.exit(subprocess.run([str(binary)]).returncode)
