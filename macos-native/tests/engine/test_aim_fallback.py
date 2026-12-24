#!/usr/bin/env python3
"""Compile the actual native prediction method against a small visibility fixture."""
from pathlib import Path
import subprocess
import sys
import tempfile

source = Path(sys.argv[1]).read_text()
start = source.index('void CSightAction::predict_object_position(')
end = source.index('\nvoid CSightAction::execute_fire_object()', start)
method = source[start:end]
fixture = r'''
#include <algorithm>
#include <cassert>
#include <cmath>
#include <cstdio>
#include <vector>
using u32=unsigned;
#define VERIFY(x) assert(x)
struct Fvector {
 float x=0,y=0,z=0;
 Fvector& sub(const Fvector&a,const Fvector&b) {x=a.x-b.x;y=a.y-b.y;z=a.z-b.z;return *this;}
 Fvector& div(float f) {x/=f;y/=f;z/=f;return *this;}
 Fvector& mad(const Fvector& v,float f) {x+=v.x*f;y+=v.y*f;z+=v.z*f;return *this;}
};
bool _valid(const Fvector&p) {return std::isfinite(p.x)&&std::isfinite(p.y)&&std::isfinite(p.z);}
struct GameObjectSavedPosition {Fvector vPosition;u32 dwTime;};
struct CGameObject {
 std::vector<GameObjectSavedPosition> history;
 u32 ps_Size() const {return history.size();}
 GameObjectSavedPosition ps_Element(u32 n) const {return history[n];}
};
struct Sight {Fvector head{0,1.65f,30};Fvector object_position()const{return head;}};
struct Stalker {
 Sight manager;std::vector<CGameObject*> visible;
 struct {Fvector c{0,1.6f,0};} eye_matrix;
 Fvector sample{0,1.55f,30};
 Sight& sight(){return manager;}
 void feel_vision_get(std::vector<CGameObject*>&v){v=visible;}
 Fvector feel_vision_get_vispoint(CGameObject*){return sample;}
};
struct {u32 dwTimeGlobal=1000;} Device;
float g_aim_predict_time=.2f;
struct CSightAction {
 Stalker* m_object;const CGameObject* m_object_to_look;
 std::vector<CGameObject*> objects;Fvector m_vector3d{0,20,30};
 bool applied=false;Fvector origin;
 void execute_position(const Fvector&p){origin=p;applied=true;}
 void predict_object_position(bool);
};
'''
checks = r'''
int main(){
 Stalker npc;CGameObject target;
 CSightAction action{&npc,&target};
 action.predict_object_position(false);
 assert(action.applied && "fallback computed a target but left the old weapon pitch");
 assert(action.m_vector3d.y==1.65f && action.origin.y==1.6f);
 npc.visible={&target};action.applied=false;
 action.predict_object_position(true);
 assert(action.applied && action.m_vector3d.y==1.55f);
 // Prediction may lead a moving target horizontally, never lift a head sample.
 target.history={{{0,0,30},800},{{2,5,30},900}};
 action.predict_object_position(true);
 assert(std::abs(action.m_vector3d.x-4.f)<1e-5f && action.m_vector3d.y==1.55f);
 puts("PASS native delayed-visibility fallback, exposed mesh sample and horizontal prediction");
}
'''
with tempfile.TemporaryDirectory(prefix='gw-aim-') as folder:
    cpp = Path(folder) / 'aim.cpp'
    binary = Path(folder) / 'aim'
    cpp.write_text(fixture + method + checks)
    subprocess.run(['clang++', '-std=c++17', str(cpp), '-o', str(binary)], check=True)
    subprocess.run([str(binary)], check=True)
