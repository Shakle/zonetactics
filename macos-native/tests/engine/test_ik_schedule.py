#!/usr/bin/env python3
"""Exercise the actual native IK interval selector and scheduler with the installed slow settings."""
from pathlib import Path
import subprocess
import sys
import tempfile

root = Path(__file__).resolve().parents[3]
default_engine = root / 'macos-native/engine-src/src/xrGame/CharacterPhysicsSupport.cpp'
if not default_engine.is_file():
    default_engine = Path('/Users/Shared/GlobalWarNative-502/3490178010/build-source/src/xrGame/CharacterPhysicsSupport.cpp')
source = Path(sys.argv[1]) if len(sys.argv) > 1 else (
    root / 'build-source/src/xrGame/CharacterPhysicsSupport.cpp'
    if (root / 'build-source/src/xrGame/CharacterPhysicsSupport.cpp').is_file()
    else default_engine
)


def function(text, signature):
    begin = text.index(signature)
    end = text.index('{', begin) + 1
    depth = 1
    while depth:
        depth += (text[end] == '{') - (text[end] == '}')
        end += 1
    return text[begin:end] + '\n'


text = source.read_text()
methods = ''.join(function(text, signature) for signature in [
    'IC u32 ik_update_offset(', 'IC u32 get_distance_ik_update_interval(',
    'IC u32 get_character_ik_update_interval(', 'IC bool should_run_character_ik_update('])
fixture = r'''
#include <algorithm>
#include <cassert>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <vector>
using u32=unsigned;using u16=unsigned short;
#define IC inline
template<class T>T _max(T a,T b){return std::max(a,b);}
template<class T>T _min(T a,T b){return std::min(a,b);}
struct Fvector {float x=0,y=0,z=0;float distance_to_sqr(const Fvector&p)const{return (x-p.x)*(x-p.x)+(y-p.y)*(y-p.y)+(z-p.z)*(z-p.z);}};
class CAI_Stalker;
struct CEntityAlive {virtual ~CEntityAlive()=default;bool visible=true;Fvector pos;bool rendered_in_main_pass()const{return visible;}virtual const CAI_Stalker*cast_stalker()const{return nullptr;}const Fvector&Position()const{return pos;}};
struct Enemies {bool chosen=true;bool selected()const{return chosen;}};
struct Memory {Enemies e;const Enemies&enemy()const{return e;}};
struct CAI_Stalker:CEntityAlive {Memory m;const CAI_Stalker*cast_stalker()const override{return this;}const Memory&memory()const{return m;}};
struct CActor:CEntityAlive {};
template<class T>T smart_cast(CEntityAlive*p){return dynamic_cast<T>(p);}
struct CCharacterPhysicsSupport {enum EType {etActor,etStalker,etBitting};};
enum class EIkIntervalRule{Actor,Distance,EnemySelected};
struct {struct {bool active=false;bool IsSVPActive()const{return active;}}m_SecondViewport;}Device;
struct World {CEntityAlive*current=nullptr;CEntityAlive*CurrentEntity(){return current;}}world;
World&Level(){return world;}
constexpr float IK_LOD_NEAR_DIST_SQR=400,IK_LOD_MEDIUM_DIST_SQR=2500,IK_LOD_DISABLE_DIST_SQR=10000;
u32 npc_perf_ik_interval_near_idle_ms=200,npc_perf_ik_interval_medium_ms=800,npc_perf_ik_interval_far_ms=4000,
 npc_perf_ik_interval_disabled_ms=8108,npc_perf_ik_interval_enemy_selected_ms=50000,npc_perf_ik_enemy_near_dist=20,
 npc_perf_ik_offscreen_interval_ms=450;
u32 interval(CEntityAlive&e,CCharacterPhysicsSupport::EType type=CCharacterPhysicsSupport::etStalker){EIkIntervalRule rule;bool off;return get_character_ik_update_interval(e,type,rule,off);}
'''
# The helper above needs the selector declaration before its definition is appended.
fixture = fixture.replace('u32 interval(CEntityAlive&e,', 'u32 get_character_ik_update_interval(CEntityAlive&,CCharacterPhysicsSupport::EType,EIkIntervalRule&,bool&);\nu32 interval(CEntityAlive&e,')
checks = r'''
int main(){CActor actor;world.current=&actor;CAI_Stalker npc;npc.pos.x=10;
 auto test=[&](const char*name,auto check){const char*selected=std::getenv("IK_CASE");if(selected&&!std::strstr(name,selected))return;check();std::printf("PASS %s\n",name);};
 test("near visible combat feet update once per second",[&]{npc.visible=true;npc.pos.x=10;npc.m.e.chosen=true;assert(interval(npc)==1000);});
 test("near visible peaceful feet retain their original faster cadence",[&]{npc.visible=true;npc.pos.x=10;npc.m.e.chosen=false;assert(interval(npc)==200);});
 test("offscreen near combat preserves its existing budget",[&]{npc.visible=false;npc.pos.x=10;npc.m.e.chosen=true;assert(interval(npc)==50000);});
 test("medium far and disabled distances preserve their existing budgets",[&]{npc.visible=true;npc.m.e.chosen=true;npc.pos.x=30;assert(interval(npc)==800);npc.pos.x=75;assert(interval(npc)==4000);npc.pos.x=120;assert(interval(npc)==8108);});
 test("actor and mutant scheduling remain unchanged",[&]{npc.visible=true;npc.pos.x=10;npc.m.e.chosen=true;assert(interval(npc,CCharacterPhysicsSupport::etActor)==0);assert(interval(npc,CCharacterPhysicsSupport::etBitting)==50000);});
 test("an explicit faster cadence stays faster",[&]{npc.visible=true;npc.pos.x=10;npc.m.e.chosen=true;auto old=npc_perf_ik_interval_enemy_selected_ms;npc_perf_ik_interval_enemy_selected_ms=0;assert(interval(npc)==0);npc_perf_ik_interval_enemy_selected_ms=50;assert(interval(npc)==50);npc_perf_ik_interval_enemy_selected_ms=old;});
 test("distance boundary is precise",[&]{npc.visible=true;npc.pos.x=20;npc.m.e.chosen=true;assert(interval(npc)==1000);npc.pos.x=20.01f;assert(interval(npc)==800);});
 test("a newly visible fighter discards the old fifty-second timer",[&]{npc.visible=false;npc.pos.x=10;npc.m.e.chosen=true;u32 next=50000,current=50000;EIkIntervalRule rule;bool off;npc.visible=true;bool ran=should_run_character_ik_update(npc,17,CCharacterPhysicsSupport::etStalker,next,current,1000,rule,off);assert(current==1000&&next<=2000);if(!ran)assert(should_run_character_ik_update(npc,17,CCharacterPhysicsSupport::etStalker,next,current,2000,rule,off));});
 test("scoped visibility uses the same nearby cadence",[&]{npc.visible=false;npc.pos.x=10;npc.m.e.chosen=true;Device.m_SecondViewport.active=true;assert(interval(npc)==1000);Device.m_SecondViewport.active=false;});
 test("no actor does not invent a near-player override",[&]{world.current=nullptr;npc.visible=true;npc.pos.x=10;npc.m.e.chosen=true;assert(interval(npc)==50000);world.current=&actor;});
 test("twenty nearby fighters stay near one IK request per second each",[&]{
  world.current=&actor;npc.visible=true;npc.pos.x=10;npc.m.e.chosen=true;
  struct Timer{u32 next=0,current=0;};std::vector<Timer>timers(20);unsigned requests=0;
  for(u32 now=0;now<10000;now+=10)for(unsigned i=0;i<timers.size();++i){EIkIntervalRule rule;bool off;auto&t=timers[i];if(should_run_character_ik_update(npc,u16(10+i),CCharacterPhysicsSupport::etStalker,t.next,t.current,now,rule,off))++requests;}
  std::printf("IK requests in 10 s for 20 visible fighters: %u\n",requests);std::fflush(stdout);
  assert(requests>=180&&requests<=220);
 });
 puts("ALL NATIVE IK SCHEDULING CHECKS PASSED (11 cases)");
}
'''
with tempfile.TemporaryDirectory(prefix='gw-ik-schedule-') as folder:
    cpp, binary = Path(folder) / 'ik.cpp', Path(folder) / 'ik'
    policy = Path(sys.argv[2]) if len(sys.argv) > 2 else source.parent / 'npc_surface_alignment.h'
    cpp.write_text('#include "' + str(policy.resolve()) + '"\n' + fixture + methods + checks)
    subprocess.run(['clang++', '-std=c++17', '-O1', '-fsanitize=address,undefined', '-fno-omit-frame-pointer',
                    str(cpp), '-o', str(binary)], check=True)
    subprocess.run([str(binary)], check=True)
