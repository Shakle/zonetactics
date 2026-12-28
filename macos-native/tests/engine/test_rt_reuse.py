#!/usr/bin/env python3
"""OpenGL: creating a live render target again keeps its picture. Compiles the real target and registry functions."""
from pathlib import Path
import subprocess
import sys
import tempfile

root = Path(__file__).resolve().parents[2]
layers = root / 'engine-src/src/Layers'
target = Path(sys.argv[1]) if len(sys.argv) > 1 else layers / 'xrRenderGL/glSH_RT.cpp'
registry = Path(sys.argv[2]) if len(sys.argv) > 2 else layers / 'xrRender/ResourceManager_Resources.cpp'


def function(text, signature):
    begin = text.index(signature)
    brace = text.index('{', text.index(')\n', begin))
    depth, end = 1, brace + 1
    while depth:
        depth += (text[end] == '{') - (text[end] == '}')
        end += 1
    return text[begin:end] + '\n'


functions = ''.join(function(target.read_text(), s) for s in (
    'CRT::~CRT()',
    'void CRT::create(',
    'void CRT::destroy()',
    'void resptrcode_crt::create(',
)) + ''.join(function(registry.read_text(), s) for s in (
    'CRT* CResourceManager::_CreateRT(',
    'void CResourceManager::_DeleteRT(',
))
fixture = r'''
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <map>
#include <set>
#include <string>
using u32 = uint32_t; using u64 = uint64_t; using LPCSTR = const char*; using pcstr = const char*; using pstr = char*;
using GLuint = unsigned; using GLenum = unsigned; using GLint = int; using D3DFORMAT = int;
#define XR_PLATFORM_APPLE
#define GW_FRAME_EVENT(x) do {} while (false)
#define R_ASSERT(x) do { if (!(x)) abort(); } while (false)
#define CHK_GL(x) x
#define Msg(...) (printf(__VA_ARGS__), puts(""), ++failed)
static int failed;

// OpenGL, reduced to the names of textures
enum { GL_MAX_TEXTURE_SIZE, GL_TEXTURE_2D, GL_TEXTURE_2D_MULTISAMPLE, GL_FALSE = 0 };
static std::set<GLuint> gl_textures; static GLuint gl_last;
static void glGetIntegerv(GLenum, GLint* v) { *v = 16384; }
static void glGenTextures(int, GLuint* t) { gl_textures.insert(*t = ++gl_last); }
static void glDeleteTextures(int, const GLuint* t) { gl_textures.erase(*t); }
static void glBindTexture(GLenum, GLuint) {}
static void glTexStorage2D(GLenum, int, int, u32, u32) {}
static void glTexImage2DMultisample(GLenum, u32, int, u32, u32, int) {}
namespace glTextureUtils { static int ConvertTextureFormat(D3DFORMAT f) { return f; } }
namespace CPU { static u64 QPC() { return 1; } }

struct Flags32 { u32 flags; };
struct xr_resource_flagged { enum { RF_REGISTERED = 1 }; u32 dwFlags = 0; int ref_count = 0; };
struct shared_str { std::string s; LPCSTR c_str() const { return s.c_str(); } };
struct xr_resource_named : xr_resource_flagged { shared_str cName; LPCSTR set_name(LPCSTR n) { cName.s = n; return cName.c_str(); } };
struct CTexture : xr_resource_flagged { GLuint pSurface = 0; void surface_set(GLenum, GLuint s) { pSurface = s; } };
template <class T> struct resptr_base
{
    T* p_ = nullptr;
    T* _get() const { return p_; }
    void _set(T* rhs) { if (rhs) ++rhs->ref_count; if (p_ && !--p_->ref_count) delete p_; p_ = rhs; } // the order of xr_resource.h
};
struct ref_texture : resptr_base<CTexture>
{
    ~ref_texture() { _set(nullptr); }
    ref_texture& operator=(CTexture* t) { _set(t); return *this; }
    CTexture* operator->() const { return p_; }
};
struct CRT : xr_resource_named
{
    ~CRT();
    void create(LPCSTR Name, u32 w, u32 h, D3DFORMAT f, u32 SampleCount = 1, u32 slices_num = 1, Flags32 flags = {});
    void destroy();
    GLuint pRT{}; GLuint pZRT{}; GLenum target{}; ref_texture pTexture;
    u32 dwWidth{}; u32 dwHeight{}; D3DFORMAT fmt{}; u32 sampleCount{}; u32 n_slices{}; u64 _order{};
};
struct resptrcode_crt : resptr_base<CRT>
{
    void create(LPCSTR Name, u32 w, u32 h, D3DFORMAT f, u32 SampleCount, u32 slices_num, Flags32 flags);
};
struct ref_rt : resptrcode_crt { ~ref_rt() { _set(nullptr); } CRT* operator->() const { return p_; } };
struct less { bool operator()(LPCSTR a, LPCSTR b) const { return strcmp(a, b) < 0; } };
struct CResourceManager
{
    using map_RT = std::map<LPCSTR, CRT*, less>;
    map_RT m_rtargets; std::map<std::string, ref_texture> textures;
    void Evict() {}
    CTexture* _CreateTexture(LPCSTR n) { auto& t = textures[n]; if (!t._get()) t = new CTexture; return t._get(); } // the UI keeps it
    CRT* _CreateRT(LPCSTR Name, u32 w, u32 h, D3DFORMAT f, u32 sampleCount = 1, u32 slices_num = 1, Flags32 flags = {});
    void _DeleteRT(const CRT* RT);
};
template <class T> T* xr_new() { return new T; }
static struct { CResourceManager* Resources; } RImplementation;
static struct { bool b_is_Ready = true; } Device;
'''
main = r'''
static void check(bool ok, pcstr what) { if (!ok) { ++failed; printf("FAIL %s\n", what); } }
int main()
{
    CResourceManager resources; RImplementation.Resources = &resources;
    constexpr pcstr icon = "$user$itm_inv_wpn_saiga12s_m1_25911_0";
    const auto drawn = [&](pcstr name, const ref_rt& rt) // the UI samples a live texture, the same that is rendered into
    {
        const GLuint t = resources._CreateTexture(name)->pSurface;
        return t && t == rt->pRT && gl_textures.count(t);
    };
    {
        ref_rt rt; rt.create(icon, 640, 256, 21, 1, 1, {});
        check(drawn(icon, rt), "the first render is drawn");
        const GLuint first = rt->pRT;
        rt.create(icon, 640, 256, 21, 1, 1, {});
        check(drawn(icon, rt), "the second render is drawn"); check(rt->pRT == first, "the live target is used again");
        for (int i = 0; i < 5; ++i) rt.create(icon, 640, 256, 21, 1, 1, {});
        check(drawn(icon, rt), "the seventh render is drawn");
        check(gl_textures.size() == 1 && resources.m_rtargets.size() == 1, "nothing is left over");

        ref_rt other; other.create("$user$other", 640, 256, 21, 1, 1, {});
        check(other->pRT != rt->pRT && drawn("$user$other", other) && drawn(icon, rt), "another name has its own target");
    }
    check(gl_textures.empty() && resources.m_rtargets.empty(), "released targets are deleted");
    check(!resources._CreateTexture(icon)->pSurface, "a released target leaves no texture");
    {
        ref_rt rt; rt.create(icon, 640, 256, 21, 1, 1, {});
        check(drawn(icon, rt), "a released icon is drawn again");
        const GLuint small = rt->pRT; const CRT* const before = rt._get();
        ref_rt bigger; bigger.create(icon, 1280, 512, 21, 1, 1, {});
        check(bigger._get() != before && bigger->pRT != small && bigger->dwWidth == 1280, "another size makes a new target");
        ref_rt format; format.create(icon, 1280, 512, 36, 1, 1, {});
        check(format._get() != bigger._get() && format->fmt == 36, "another format makes a new target");
        ref_rt samples; samples.create(icon, 1280, 512, 36, 4, 1, {});
        check(samples._get() != format._get() && samples->sampleCount == 4, "another sample count makes a new target");
    }
    check(gl_textures.empty() && resources.m_rtargets.empty(), "all targets are deleted");
    puts(failed ? "FAILED" : "render target reuse: 13 checks OK"); return failed != 0;
}
'''
with tempfile.TemporaryDirectory() as directory:
    cpp, binary = Path(directory, 'test.cpp'), Path(directory, 'test')
    cpp.write_text(fixture + functions + main)
    subprocess.run(['clang++', '-std=c++17', '-O1', '-Wall', '-Wno-unused-function', '-Wno-format-security', '-fsanitize=address,undefined', str(cpp), '-o', str(binary)], check=True)
    sys.exit(subprocess.run([str(binary)]).returncode)
