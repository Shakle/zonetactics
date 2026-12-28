#!/usr/bin/env python3
"""The invisible box of a ladder holds the player, not AI characters: compiles the real contact callback."""
from pathlib import Path
import subprocess
import sys
import tempfile

root = Path(__file__).resolve().parents[2]
source = Path(sys.argv[1]) if len(sys.argv) > 1 else root / 'engine-src/src/xrGame/ClimableObject.cpp'


def function(text, signature):
    begin = text.index(signature)
    brace = text.index('{', begin)
    depth, end = 1, brace + 1
    while depth:
        depth += (text[end] == '{') - (text[end] == '}')
        end += 1
    return text[begin:end] + '\n'


callback = function(source.read_text(), 'void CClimableObject::ObjectContactCallback(')
fixture = r'''
#include <cassert>
#include <cstdio>
#include <initializer_list>
#define VERIFY(x) assert(x)
struct SGameMtl; struct CPHAICharacter {};
struct CPHObject { enum ECastType { tpNotDefinite, tpCharacter }; ECastType type; ECastType CastType() { return type; } };
struct CPHCharacter : CPHObject { CPHAICharacter* ai; bool before; CPHAICharacter* CastAICharacter() { return ai; } };
struct dxGeomUserData { CPHObject* ph_object; void* ph_ref_object; };
struct dContactGeom { dxGeomUserData *g1, *g2; }; struct dContact { dContactGeom geom; };
static dxGeomUserData* PHRetrieveGeomUserData(dxGeomUserData* g) { return g; }
struct CClimableObject {
    bool BeforeLadder(CPHCharacter* ch, float) const { return ch->before; }
    static void ObjectContactCallback(bool&, bool, dContact&, SGameMtl*, SGameMtl*);
};
'''
main = r'''
static CClimableObject ladder; static dxGeomUserData box{nullptr, &ladder};
static bool held(dxGeomUserData* other, bool box_first)
{
    bool collide = true; dContact c{{box_first ? &box : other, box_first ? other : &box}};
    CClimableObject::ObjectContactCallback(collide, box_first, c, nullptr, nullptr);
    return collide;
}
int main()
{
    CPHAICharacter ai; int failed = 0;
    for (bool box_first : {false, true}) for (bool before : {false, true}) for (int who = 0; who < 3; ++who)
    {
        CPHCharacter ch; ch.type = who == 2 ? CPHObject::tpNotDefinite : CPHObject::tpCharacter;
        ch.ai = who == 1 ? &ai : nullptr; ch.before = before;
        dxGeomUserData data{&ch, nullptr};
        const bool expected = who == 0 && before; // the player in front of the ladder, nobody else
        if (held(&data, box_first) != expected)
        {
            ++failed;
            printf("FAIL %s, %s the ladder: %s\n", who == 0 ? "player" : who == 1 ? "AI character" : "thing",
                before ? "in front of" : "behind", expected ? "not held" : "held");
        }
    }
    dxGeomUserData* none = nullptr; failed += held(none, true) || held(none, false);
    puts(failed ? "FAILED" : "ladder box: OK");
    return failed != 0;
}
'''
with tempfile.TemporaryDirectory() as folder:
    code = Path(folder) / 'ladder_box.cpp'
    code.write_text(fixture + callback + main)
    subprocess.run(['xcrun', 'clang++', '-std=c++17', '-O1', '-w', str(code), '-o', str(code.with_suffix(''))], check=True)
    sys.exit(subprocess.run([str(code.with_suffix(''))]).returncode)
