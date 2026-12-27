#!/usr/bin/env python3
"""Compile the real movement methods and real ray/triangle primitive against a small collision world."""
from pathlib import Path
import subprocess
import sys
import tempfile

root = Path(__file__).resolve().parents[3]
engine = Path('/Users/Shared/GlobalWarNative-502/3490178010/build-source')
sources = root / 'build-source/src/xrGame'
if not sources.is_dir():
    sources = engine / 'src/xrGame'
source = Path(sys.argv[1]) if len(sys.argv) > 1 else sources / 'movement_manager_physic.cpp'


def function(text, signature):
    begin = text.index(signature)
    brace = text.index('{', begin)
    depth = 1
    end = brace + 1
    while depth:
        depth += (text[end] == '{') - (text[end] == '}')
        end += 1
    return text[begin:end] + '\n'


text = source.read_text()
patched = (sources / 'movement_manager_physic.cpp').read_text()
surface_route = 'CMovementManager::take_surface_route_offset(' in text
methods = ''.join(function(text if signature in text else patched, signature) for signature in [
    'bool CMovementManager::ground_floor_y(', 'bool CMovementManager::ground_surface_y(',
    'bool CMovementManager::ground_snap_excluded(', 'bool CMovementManager::ground_snap(',
    'Fvector CMovementManager::path_position(const float& velocity'])
if surface_route:
    methods += function(text, 'float CMovementManager::take_surface_route_offset(')
route_height = 'bool CMovementManager::ground_route_y('
if route_height in text or route_height in patched:
    methods += function(text if route_height in text else patched, route_height)
ray = function((engine / 'src/xrCDB/Intersect.hpp').read_text(),
               'IC bool TestRayTri(const Fvector& C, const Fvector& D, Fvector* p,')
header = sources / 'npc_surface_alignment.h'
fixture = r'''
#include <algorithm>
#include <cassert>
#include <cmath>
#include <cstdlib>
#include <cstring>
#include <cstdio>
#include <limits>
#include <vector>
using u32=unsigned;using u16=unsigned short;using u8=unsigned char;
#define IC inline
#define EPS .00001f
#define VERIFY(x) assert(x)
#define PERF_INC(x) ((void)0)
constexpr float flt_max=std::numeric_limits<float>::max();
template<class T>T _sqr(T a){return a*a;}
template<class T>T _min(T a,T b){return std::min(a,b);}
template<class T>T _max(T a,T b){return std::max(a,b);}
template<class T>T _abs(T a){return std::abs(a);}
struct Fvector {
 float x=0,y=0,z=0;
 void set(const Fvector& p){*this=p;}
 float magnitude()const{return std::sqrt(dotproduct(*this));}
 float distance_to(const Fvector& p)const{Fvector d;return d.sub(*this,p).magnitude();}
 bool similar(const Fvector& p)const{return distance_to(p)<.0001f;}
 Fvector& sub(const Fvector&a,const Fvector&b){x=a.x-b.x;y=a.y-b.y;z=a.z-b.z;return *this;}
 Fvector& crossproduct(const Fvector&a,const Fvector&b){x=a.y*b.z-a.z*b.y;y=a.z*b.x-a.x*b.z;z=a.x*b.y-a.y*b.x;return *this;}
 float dotproduct(const Fvector&v)const{return x*v.x+y*v.y+z*v.z;}
 Fvector& mknormal(const Fvector&a,const Fvector&b,const Fvector&c){Fvector u,v;u.sub(b,a);v.sub(c,a);crossproduct(u,v);float s=std::sqrt(dotproduct(*this));x/=s;y/=s;z/=s;return *this;}
 float distance_to_xz_sqr(const Fvector&v)const{return (x-v.x)*(x-v.x)+(z-v.z)*(z-v.z);}
 float distance_to_sqr(const Fvector&v)const{return distance_to_xz_sqr(v)+(y-v.y)*(y-v.y);}
};
'''
world = r'''
namespace CDB {struct TRI{unsigned verts[3],material;};struct RESULT{unsigned id;float range;};constexpr unsigned OPT_CULL=1;}
struct Flags {unsigned value=0;bool test(unsigned flag)const{return (value&flag)!=0;}};
struct SGameMtl {enum{flPassable=128,flLiquid=512};Flags Flags;};
struct Materials {SGameMtl m[3]{};Materials(){m[1].Flags.value=SGameMtl::flPassable;m[2].Flags.value=SGameMtl::flLiquid|SGameMtl::flPassable;}const SGameMtl*GetMaterialByIdx(unsigned i)const{return &m[i];}}GMLib;
struct Geometry {std::vector<Fvector>vertices;std::vector<CDB::TRI>tris;unsigned queries=0;};
struct ObjectSpace {
 Geometry mesh;Geometry*GetStaticModel(){return &mesh;}Fvector*GetStaticVerts(){return mesh.vertices.data();}CDB::TRI*GetStaticTris(){return mesh.tris.data();}
} ;
struct IGameObject{virtual ~IGameObject()=default;};
struct World {struct ObjectSpace ObjectSpace;IGameObject*current=nullptr;IGameObject*CurrentEntity(){return current;}};
World world;World&Level(){return world;}
struct xrXRC {
 std::vector<CDB::RESULT>hits;xrXRC(const char*){}
 void ray_query(unsigned,Geometry*g,const Fvector&s,const Fvector&d,float range){
  ++g->queries;hits.clear();for(unsigned i=0;i<g->tris.size();++i){auto&t=g->tris[i];Fvector v[]={g->vertices[t.verts[0]],g->vertices[t.verts[1]],g->vertices[t.verts[2]]};float u,w,r;if(CDB::TestRayTri(s,d,v,u,w,r,true)&&r>=0&&r<=range)hits.push_back({i,r});}
 }
 size_t r_count()const{return hits.size();}CDB::RESULT*r_begin(){return hits.data();}
};
struct Node {float xmin=-20,xmax=20,zmin=-20,zmax=20,y=0,slope=0,slope_z=0;unsigned links[4]={~0u,~0u,~0u,~0u};unsigned link(unsigned i)const{return links[i];}};
struct CLevelGraph {
 std::vector<Node>nodes{{}};
 // cells: the engine's own rules (level_graph.cpp) for scenarios taken from a level.ai - a cell holds a position by
 // xz alone, storeys over one another are told apart by height, the cells are linked as in the file.
 bool cells=false;
 bool valid_vertex_id(unsigned i)const{return i<nodes.size();}
 bool valid_vertex_position(const Fvector&)const{return true;}
 const Node*vertex(unsigned i)const{return &nodes[i];}
 float vertex_plane_y(unsigned i,float x,float z)const{return nodes[i].y+nodes[i].slope*x+nodes[i].slope_z*z;}
 bool over(unsigned i,const Fvector&p)const {const auto&n=nodes[i];return cells?p.x>=n.xmin&&p.x<n.xmax&&p.z>=n.zmin&&p.z<n.zmax:p.x>=n.xmin&&p.x<=n.xmax&&p.z>=n.zmin&&p.z<=n.zmax;}
 bool inside(unsigned i,const Fvector&p)const {return over(i,p)&&(cells||std::abs(p.y-vertex_plane_y(i,p.x,p.z))<.75f);}
 // CLevelGraph::vertex_id: the nearest cell under the position, else the nearest above it
 unsigned vertex_id(const Fvector&p)const {unsigned best=~0u;float y=0;for(unsigned i=0;i<nodes.size();++i){if(!over(i,p))continue;const float h=vertex_plane_y(i,p.x,p.z);if(best==~0u||(y<=p.y?h<=p.y&&h>y:h<=p.y||h<y)){best=i;y=h;}}return best;}
 unsigned vertex(unsigned current,const Fvector&p)const {
  if(!cells){unsigned best=~0u;float dy=1000;for(unsigned i=0;i<nodes.size();++i)if(inside(i,p)){float d=std::abs(p.y-vertex_plane_y(i,p.x,p.z));if(d<dy){dy=d;best=i;}}return best;}
  // CLevelGraph::VertexInternal
  if(valid_vertex_id(current)&&over(current,p))return current;
  const unsigned id=vertex_id(p);
  if(!valid_vertex_id(id))return current;
  if(!valid_vertex_id(current))return id;
  for(int i=0;i<4;++i)if(nodes[current].links[i]==id||nodes[id].links[i]==current)return id;
  const float above_current=p.y-vertex_plane_y(current,p.x,p.z),above_found=p.y-vertex_plane_y(id,p.x,p.z);
  if(above_current>0&&(above_found>0?above_found-above_current>1.f:above_current-above_found>1.f))return current;
  return id;
 }
};
struct AI {CLevelGraph graph;bool loaded=true;CLevelGraph*get_level_graph(){return loaded?&graph:nullptr;}const CLevelGraph&level_graph()const{return graph;}};
AI ai_state;AI&ai(){return ai_state;}
struct CCustomMonster:IGameObject {
 unsigned vertex=0;bool alive=true,animation=false,parent=false;
 struct Location {unsigned id;unsigned level_vertex_id()const{return id;}};
 Location ai_location()const{return{vertex};}bool g_Alive()const{return alive;}bool animation_movement_controlled()const{return animation;}void*H_Parent()const{return parent?(void*)this:nullptr;}
};
enum Estate {clbNone,clbClimbingUp,clbClimbingDown,clbDepart};
struct IElevatorState {Estate value=clbNone;Estate State()const{return value;}};
struct CPHMovementControl {
 bool enabled=false,exists=true,jump=false,forced=false,bExernalImpulse=false,losing=false,capture=false;IElevatorState*ladder=nullptr;
 bool CharacterExist()const{return exists;}bool IsCharacterEnabled()const{return enabled;}bool JumpState()const{return jump;}bool ForcedPhysicsControl()const{return forced;}bool IsLosingControl()const{return losing;}bool PHCapture()const{return capture;}IElevatorState*ElevatorState(){return ladder;}
};
struct {unsigned dwTimeGlobal=1000;}Device;
float ai_npc_ground_snap_height=1,ai_npc_ground_snap_speed=10;constexpr float ground_snap_done=.05f;
struct Detail {
 struct Point {Fvector position;};
 std::vector<Point> points;
 unsigned m_current_travel_point=0,built=1;
 const std::vector<Point>& path()const{return points;}
 unsigned time_path_built()const{return built;}
 unsigned curr_travel_point_index()const{return m_current_travel_point;}
};
struct CMovementManager {
 mutable CCustomMonster npc;bool moving=true,allowed=true,m_ground_snapping=false;
 unsigned m_surface_query_at=0,m_surface_vertex=~0u;Fvector m_surface_query_position{};float m_surface_ai_y=0;bool m_surface_valid=false,m_surface_queried=false;Fvector m_surface_triangle[3]{};
 mutable Detail route;
 Detail& detail()const{return route;}
 bool m_ground_ladder_hold=false;Fvector m_ground_ladder_position{};
 bool ground_route_y(const Fvector&,float&,bool&)const;
 struct {Fvector applied_position{};float path_y=0;unsigned path_built_at=0,travel_point=0;bool valid=false;} m_surface_route;
 CCustomMonster&object()const{return npc;}bool move_along_path()const{return moving;}bool ground_snap_allowed()const{return allowed;}
 bool ground_floor_y(const Fvector&,float,float&)const;
 bool ground_surface_y(const Fvector&,float,float&);
 bool ground_snap_excluded(CPHMovementControl*)const;
 Fvector path_position(const float&,const Fvector&,const float&,u32&,float&,float&,Fvector&);
#if SURFACE_ROUTE
 bool ground_snap(CPHMovementControl*,Fvector&,float,float=0,bool* = nullptr);
 float take_surface_route_offset(CPHMovementControl*,Fvector&);
#else
 bool ground_snap(CPHMovementControl*,Fvector&,float);
#endif
};
void plane(float y,unsigned material=0,float slope=0,float cx=0,float radius=10){
 auto&g=world.ObjectSpace.mesh;unsigned k=g.vertices.size();
 for(auto p:std::vector<Fvector>{{cx-radius,y,-radius},{cx,y,2*radius},{cx+2*radius,y,-radius}}){p.y+=slope*p.x;g.vertices.push_back(p);}g.tris.push_back({{k,k+1,k+2},material});
}
bool strict_steps=true;float worst_step=0;
void reset(){world.ObjectSpace.mesh={};world.current=nullptr;ai_state={};Device.dwTimeGlobal+=1000;strict_steps=true;worst_step=0;}
bool close(float a,float b){return std::abs(a-b)<.0001f;}
template<class F>void test(const char*name,F f){const char*selected=std::getenv("GROUND_CASE");if(selected&&!std::strstr(name,selected))return;reset();f();std::printf("PASS %s\n",name);}
void tread(float x0,float x1,float z,float y,float slope=0){
 auto& g=world.ObjectSpace.mesh;
 const unsigned k=g.vertices.size();
 const float next_y=y+(x1-x0)*slope;
 g.vertices.insert(g.vertices.end(),{{x0,y,z-1},{x0,y,z+1},{x1,next_y,z-1},{x1,next_y,z+1}});
 g.tris.push_back({{k,k+1,k+2},0});
 g.tris.push_back({{k+2,k+1,k+3},0});
}
// Real path and ground methods. A successful TryPosition with an unchanged requested result is modelled
// by try_position=true (no SetPosition cache). Physical contacts and failed TryPosition are not simulated.
bool walk_step(CMovementManager& m,CPHMovementControl& c,Fvector& position,float speed,float dt,bool try_position=false){
 Fvector start=position;
#if SURFACE_ROUTE
 const float offset=m.take_surface_route_offset(&c,start);
#endif
 auto& index=m.detail().m_current_travel_point;
 float travel,budget_to_point;
 Fvector direction;
 Fvector dest=m.path_position(speed,start,dt,index,travel,budget_to_point,direction);
 if(budget_to_point>EPS){
  const float fraction=travel/budget_to_point;
  dest={dest.x+fraction*direction.x,dest.y+fraction*direction.y,dest.z+fraction*direction.z};
 }
#if SURFACE_ROUTE
 const float planned=dest.y;
 bool adjusted=false;
 m.ground_snap(&c,dest,dt,offset,&adjusted);
 if(adjusted && !try_position) m.m_surface_route={dest,planned,m.detail().time_path_built(),index,true};
#else
 m.ground_snap(&c,dest,dt);
#endif
 const float step_error=std::abs(dest.y-position.y)-((speed+3.f)*dt+.005f);
 worst_step=std::max(worst_step,step_error);
 assert((!strict_steps||step_error<=0) && "ground correction must not jump at a stair edge");
 position=dest;
 // CGameObject::new_level_vertex_id: the cell is looked up at the height of the body's centre
 const auto new_vertex=ai_state.graph.vertex(m.npc.vertex,ai_state.graph.cells?Fvector{position.x,position.y+.9f,position.z}:position);
 if(ai_state.graph.valid_vertex_id(new_vertex))m.npc.vertex=new_vertex;
 Device.dwTimeGlobal+=unsigned(dt*1000);
 return index+1==m.detail().path().size();
}
// Scenarios from predban level.ai (cell id, centre, plane slopes along x and z, links).
struct Cell {unsigned id;float x,y,z,sx,sz;unsigned links[4];};
std::vector<unsigned>cell_ids;
unsigned cell(unsigned id){for(unsigned i=0;i<cell_ids.size();++i)if(cell_ids[i]==id)return i;assert(!"unknown cell");return ~0u;}
template<size_t N>void load(const Cell(&cells)[N]){
 auto&g=ai_state.graph;g.cells=true;g.nodes.clear();cell_ids.clear();
 for(const Cell&c:cells)cell_ids.push_back(c.id);
 for(const Cell&c:cells){Node n{c.x-.35f,c.x+.35f,c.z-.35f,c.z+.35f,c.y-c.sx*c.x-c.sz*c.z,c.sx,c.sz};for(int i=0;i<4;++i)n.links[i]=c.links[i]?cell(c.links[i]):~0u;g.nodes.push_back(n);}
}
// CLevelGraph::create_straight_path + assign_y_values: a point at every cell border, at the height of the cell entered.
void straight_route(CMovementManager&m,unsigned start,float x0,float z0,float x1,float z1){
 auto&g=ai_state.graph;auto&points=m.route.points;points.clear();m.route.m_current_travel_point=0;++m.route.built;
 unsigned current=start;m.npc.vertex=start;
 points.push_back({{x0,g.vertex_plane_y(current,x0,z0),z0}});
 for(int i=1;i<=4000;++i){
  const float t=i/4000.f;Fvector p{x0+(x1-x0)*t,0,z0+(z1-z0)*t};
  if(g.over(current,p))continue;
  unsigned next=~0u;for(unsigned n:g.nodes[current].links)if(n!=~0u&&g.over(n,p))next=n;
  assert(next!=~0u&&"the route leaves the linked cells");
  current=next;p.y=g.vertex_plane_y(current,p.x,p.z);points.push_back({p});
 }
 points.push_back({{x1,g.vertex_plane_y(current,x1,z1),z1}});
}
// A support quad x0..x1, z0..z1 at y0 (along z0) .. y1 (along z1), facing up.
void quad(float x0,float x1,float z0,float z1,float y0,float y1){
 auto&g=world.ObjectSpace.mesh;const unsigned k=g.vertices.size();
 g.vertices.insert(g.vertices.end(),{{x0,y0,z0},{x0,y1,z1},{x1,y0,z0},{x1,y1,z1}});
 g.tris.push_back({{k,k+1,k+2},0});g.tris.push_back({{k+2,k+1,k+3},0});
}
template<class F>bool walk(CMovementManager&m,CPHMovementControl&c,Fvector&position,float speed,float hz,float seconds,F each){
 for(unsigned i=0;i<seconds*hz;++i){const bool done=walk_step(m,c,position,speed,1.f/hz);each(position);if(done)return true;}
 return false;
}
const Cell tower[]={
 {487828,-296.80f,30.724f,-173.60f,-0.1143f,0.0857f,{486808,0,0,0}},{486808,-297.50f,30.825f,-173.60f,-0.1143f,0.0857f,{485794,0,487828,0}},
 {485794,-298.20f,32.724f,-173.60f,-0.0000f,-0.0000f,{484781,0,486808,0}},{484781,-298.90f,36.190f,-173.60f,-0.0000f,-0.0000f,{483745,0,485794,0}},
 {483745,-299.60f,38.076f,-173.60f,-0.0000f,-0.0000f,{482712,0,484781,0}},{482712,-300.30f,38.076f,-173.60f,-0.0000f,-0.0000f,{481675,0,483745,0}},
 {481675,-301.00f,38.076f,-173.60f,-0.0000f,-0.0000f,{0,0,482712,0}},{483744,-299.60f,31.109f,-173.60f,-0.1143f,0.0857f,{482711,0,0,0}},
 {482711,-300.30f,31.129f,-173.60f,0.0536f,0.0714f,{481674,0,483744,0}},{481674,-301.00f,31.067f,-173.60f,0.0818f,0.0636f,{0,0,482711,0}}
};
const Cell ladder[]={
 {159851,-513.80f,-0.754f,-186.90f,0.0000f,-0.0328f,{0,0,160915,0}},{160915,-513.10f,-0.590f,-186.90f,0.0000f,-0.0328f,{159851,0,161981,0}},
 {161981,-512.40f,-0.558f,-186.90f,-0.0000f,-0.0000f,{160915,0,163052,0}},{163052,-511.70f,8.466f,-186.90f,-0.0000f,-0.0000f,{161981,0,164092,0}},
 {164092,-511.00f,12.896f,-186.90f,-0.0081f,-0.0081f,{163052,0,165130,0}},{165130,-510.30f,12.882f,-186.90f,0.0000f,-0.0080f,{164092,0,166180,0}},
 {166180,-509.60f,12.882f,-186.90f,-0.0000f,-0.0080f,{165130,0,0,0}}
};
const Cell storey[]={
 {258967,-448.70f,-0.727f,-156.10f,0.0000f,0.1150f,{0,258969,260060,0}},{258969,-448.70f,-0.652f,-155.40f,0.0000f,0.1150f,{0,258971,260062,258967}},
 {258971,-448.70f,-0.580f,-154.70f,0.0000f,0.1150f,{0,258973,260064,258969}},
 {258973,-448.70f,-0.513f,-154.00f,0.0000f,0.1053f,{0,258975,260066,258971}},
 {258975,-448.70f,-0.441f,-153.30f,0.0000f,0.1053f,{0,258977,260068,258973}},
 {258977,-448.70f,-0.376f,-152.60f,0.0000f,0.1053f,{0,258979,260070,258975}},{258979,-448.70f,-0.300f,-151.90f,0.0000f,0.1053f,{0,0,260072,258977}},
 {260060,-448.00f,-0.717f,-156.10f,0.0090f,0.1261f,{258967,260062,261160,0}},
 {260062,-448.00f,-0.649f,-155.40f,0.0090f,0.1261f,{258969,260064,261162,260060}},
 {260064,-448.00f,-0.575f,-154.70f,0.0090f,0.1261f,{258971,260066,261164,260062}},
 {260066,-448.00f,-0.503f,-154.00f,0.0090f,0.1261f,{258973,260068,261166,260064}},
 {260068,-448.00f,-0.435f,-153.30f,0.0090f,0.1261f,{258975,260070,261168,260066}},
 {260070,-448.00f,-0.364f,-152.60f,0.0090f,0.1261f,{258977,260072,261170,260068}},
 {260072,-448.00f,-0.295f,-151.90f,0.0090f,0.1261f,{258979,0,261172,260070}},{261160,-447.30f,-0.687f,-156.10f,0.0360f,0.0991f,{260060,261162,0,0}},
 {261162,-447.30f,-0.629f,-155.40f,0.0273f,0.1182f,{260062,261164,0,261160}},
 {261164,-447.30f,-0.560f,-154.70f,0.0090f,0.1261f,{260064,261166,0,261162}},
 {261166,-447.30f,-0.492f,-154.00f,0.0090f,0.1261f,{260066,261168,0,261164}},
 {261168,-447.30f,-0.422f,-153.30f,0.0090f,0.1261f,{260068,261170,0,261166}},
 {261170,-447.30f,-0.347f,-152.60f,0.0180f,0.1171f,{260070,261172,0,261168}},{261172,-447.30f,-0.274f,-151.90f,0.0273f,0.1182f,{260072,0,0,261170}},
 {258968,-448.70f,-5.759f,-156.10f,0.0000f,-0.0080f,{0,258970,260061,0}},{258970,-448.70f,-5.759f,-155.40f,0.0000f,-0.0080f,{0,258972,260063,258968}},
 {258972,-448.70f,-5.759f,-154.70f,0.0000f,-0.0080f,{0,258974,260065,258970}},
 {258974,-448.70f,-5.759f,-154.00f,0.0000f,-0.0080f,{0,258976,260067,258972}},
 {258976,-448.70f,-5.759f,-153.30f,0.0000f,-0.0080f,{0,258978,260069,258974}},
 {258978,-448.70f,-5.759f,-152.60f,0.0000f,-0.0080f,{0,258980,260071,258976}},{258980,-448.70f,-5.759f,-151.90f,0.0000f,-0.0080f,{0,0,260073,258978}},
 {260061,-448.00f,-5.759f,-156.10f,0.0000f,-0.0080f,{258968,260063,261161,0}},
 {260063,-448.00f,-5.759f,-155.40f,0.0000f,-0.0080f,{258970,260065,261163,260061}},
 {260065,-448.00f,-5.759f,-154.70f,0.0000f,-0.0080f,{258972,260067,261165,260063}},
 {260067,-448.00f,-5.759f,-154.00f,0.0000f,-0.0080f,{258974,260069,261167,260065}},
 {260069,-448.00f,-5.759f,-153.30f,0.0000f,-0.0080f,{258976,260071,261169,260067}},
 {260071,-448.00f,-5.759f,-152.60f,0.0000f,-0.0080f,{258978,260073,261171,260069}},
 {260073,-448.00f,-5.759f,-151.90f,0.0000f,-0.0080f,{258980,0,261173,260071}},{261161,-447.30f,-5.759f,-156.10f,0.0000f,-0.0080f,{260061,261163,0,0}},
 {261163,-447.30f,-5.759f,-155.40f,0.0000f,-0.0080f,{260063,261165,0,261161}},
 {261165,-447.30f,-5.759f,-154.70f,0.0000f,-0.0080f,{260065,261167,0,261163}},
 {261167,-447.30f,-5.759f,-154.00f,0.0000f,-0.0080f,{260067,261169,0,261165}},
 {261169,-447.30f,-5.759f,-153.30f,0.0000f,-0.0080f,{260069,261171,0,261167}},
 {261171,-447.30f,-5.759f,-152.60f,0.0000f,-0.0080f,{260071,261173,0,261169}},{261173,-447.30f,-5.759f,-151.90f,0.0000f,-0.0080f,{260073,0,0,261171}}
};
// predban pre_military_main, the tower at (-300, -172): a ship stair, treads 0.12 m deep every 0.67 m of height.
void tower_world(){
 load(tower);tread(-300.f,-296.f,-173.6f,31.116f,-.1143f);
 for(int i=0;i<10;++i)tread(-298.11f-.118f*i,-297.98f-.118f*i,-173.4f,31.57f+.672f*i);
 quad(-300.79f,-299.15f,-174.4f,-171.65f,38.11f,38.11f);
}
// predban pre_baza2, the ladder at (-512, -187): 9 m to a ledge, 4.4 m more to the roof.
void ladder_world(){load(ladder);quad(-515.f,-512.99f,-188.f,-186.f,-.72f,-.72f);quad(-512.99f,-511.7f,-188.f,-186.f,-.56f,-.56f);quad(-511.06f,-509.f,-188.f,-186.f,12.88f,12.88f);}
// predban pre_baza1: the yard level (-0.7 .. -0.3, rising along z) over the hall at -5.76.
void storey_world(){load(storey);quad(-449.2f,-446.8f,-156.6f,-151.4f,-.76f,-.24f);quad(-449.2f,-446.8f,-156.6f,-151.4f,-5.74f,-5.74f);}
float upper_plane(const Fvector&p){const auto&g=ai_state.graph;return g.vertex_plane_y(g.vertex_id({p.x,10.f,p.z}),p.x,p.z);}
// Both ways along a route with ladder links: the walker arrives, and nothing throws it back on the way.
void ladder_walk(void(*build)(),unsigned low,unsigned high,float x_low,float x_high,float z){
 for(float speed:{1.3f,3.5f,6.f})for(float hz:{10.f,30.f,60.f,90.f})for(bool descending:{false,true}){
  reset();build();strict_steps=false;
  CMovementManager m;CPHMovementControl c;
  if(descending)straight_route(m,cell(high),x_high,z,x_low,z);else straight_route(m,cell(low),x_low,z,x_high,z);
  Fvector position=m.route.points.front().position;
  float previous=position.y,back=0;
  const bool complete=walk(m,c,position,speed,hz,20.f,[&](const Fvector&p){back=std::max(back,descending?p.y-previous:previous-p.y);previous=p.y;});
  if(!complete||back>.06f||worst_step>0)std::printf("FAIL %s at %.1f m/s, %.0f Hz: complete %d, y %.2f of %.2f, thrown back by %.3f m, step over the limit by %.4f m\n",
   descending?"down":"up",speed,hz,int(complete),position.y,m.route.points.back().position.y,back,worst_step);
  assert(complete && "the walker must get to the other end of a ladder link");
  assert(back<=.06f && "a ground correction must not throw the walker back along a ladder link");
  assert(worst_step<=0 && "no jump in height");
  assert(std::abs(position.y-m.route.points.back().position.y)<.1f);
 }
}
'''
checks = r'''
int main(){
 test("small floating path descends to actual support in bounded steps",[]{plane(0);CMovementManager m;CPHMovementControl c;Fvector p{0,.25f,0};assert(m.ground_snap(&c,p,.1f)&&close(p.y,.05f));assert(m.ground_snap(&c,p,.1f)&&close(p.y,.01f));});
 test("small underground path rises to actual support",[]{plane(0);CMovementManager m;CPHMovementControl c;Fvector p{0,-.2f,0};assert(m.ground_snap(&c,p,.1f)&&p.y>=0&&p.y<=.011f);});
 test("a physical floor above AI is retained without old snap pulling it back down",[]{plane(.2f);CMovementManager m;m.m_ground_snapping=true;CPHMovementControl c;Fvector p{};for(int i=0;i<10;++i)m.ground_snap(&c,p,.1f);assert(p.y>=.2f&&p.y<=.22f&&!m.m_ground_snapping);});
 test("a nearby lower physical floor is followed",[]{plane(-.2f);CMovementManager m;CPHMovementControl c;Fvector p{};for(int i=0;i<4;++i)m.ground_snap(&c,p,.1f);assert(p.y>=-.2f&&p.y<=-.18f);});
 test("large air recovery keeps its old gradual descent",[]{plane(0);CMovementManager m;CPHMovementControl c;Fvector p{0,5,0};assert(m.ground_snap(&c,p,.1f)&&close(p.y,4));assert(world.ObjectSpace.mesh.queries==1);plane(5);Fvector roof_p{0,5.05f,0};m.m_ground_snapping=false;Device.dwTimeGlobal+=200;assert(!m.ground_snap(&c,roof_p,.1f)&&close(roof_p.y,5.05f));});
 test("active physics and standing controllers keep their own positions",[]{plane(0);CMovementManager m;CPHMovementControl c;c.enabled=true;Fvector p{0,.3f,0};assert(!m.ground_snap(&c,p,.1f)&&close(p.y,.3f));c.enabled=false;m.moving=false;assert(!m.ground_snap(&c,p,.1f));assert(world.ObjectSpace.mesh.queries==0);});
 test("jump impulse forced physics lost footing capture and missing body are excluded",[]{plane(0);for(int i=0;i<6;++i){CMovementManager m;CPHMovementControl c;if(i==0)c.jump=true;if(i==1)c.bExernalImpulse=true;if(i==2)c.forced=true;if(i==3)c.losing=true;if(i==4)c.capture=true;if(i==5)c.exists=false;Fvector p{0,.3f,0};assert(!m.ground_snap(&c,p,.1f)&&close(p.y,.3f));}assert(world.ObjectSpace.mesh.queries==0);});
 test("animation smartcover possession attachment death and ladders retain ownership",[]{plane(0);for(int i=0;i<7;++i){CMovementManager m;CPHMovementControl c;IElevatorState ladder{clbClimbingUp};if(i==0)m.npc.animation=true;if(i==1)m.allowed=false;if(i==2)world.current=&m.npc;if(i==3)m.npc.parent=true;if(i==4)m.npc.alive=false;if(i==5)c.ladder=&ladder;if(i==6){ladder.value=clbDepart;c.ladder=&ladder;}Fvector p{0,.3f,0};assert(!m.ground_snap(&c,p,.1f)&&close(p.y,.3f));world.current=nullptr;}assert(world.ObjectSpace.mesh.queries==0);});
 test("unknown support never manufactures a new height",[]{CMovementManager m;CPHMovementControl c;Fvector p{0,.3f,0};assert(!m.ground_snap(&c,p,.1f)&&close(p.y,.3f));});
 test("a floor outside the narrow storey window is ignored",[]{plane(.6f);CMovementManager m;CPHMovementControl c;Fvector p{0,.3f,0};assert(!m.ground_snap(&c,p,.1f)&&close(p.y,.3f));});
 test("an upper floor never snaps to the ground storey below it",[]{plane(0);plane(3);ai_state.graph.nodes[0].y=3;CMovementManager m;CPHMovementControl c;Fvector p{0,2.8f,0};for(int i=0;i<4;++i)m.ground_snap(&c,p,.1f);assert(p.y>=3&&p.y<=3.02f);});
 test("a dry bridge remains above water",[]{plane(-.2f);plane(0,2);plane(.2f);CMovementManager m;CPHMovementControl c;Fvector p{};for(int i=0;i<4;++i)m.ground_snap(&c,p,.1f);assert(p.y>=.2f&&p.y<=.22f);});
 test("water in front of the bottom blocks lowering through its surface",[]{plane(0);plane(.1f,2);CMovementManager m;CPHMovementControl c;Fvector p{0,.3f,0};assert(!m.ground_snap(&c,p,.1f)&&close(p.y,.3f));});
 test("passable foliage is not a floor",[]{plane(0);plane(.25f,1);CMovementManager m;CPHMovementControl c;Fvector p{0,.2f,0};m.ground_snap(&c,p,.1f);assert(close(p.y,.01f));});
 test("steep surfaces do not become support",[]{plane(0,0,3);CMovementManager m;CPHMovementControl c;Fvector p{0,.3f,0};assert(!m.ground_snap(&c,p,.1f)&&close(p.y,.3f));});
 test("cached triangle follows its slope instead of caching a scalar Y",[]{plane(0,0,.2f);CMovementManager m;float y;assert(m.ground_surface_y({0,0,0},0,y)&&close(y,0));unsigned q=world.ObjectSpace.mesh.queries;assert(m.ground_surface_y({.2f,0,0},0,y)&&close(y,.04f));assert(world.ObjectSpace.mesh.queries==q);});
 test("leaving a cached triangle queries the new support",[]{plane(0,0,0,0,.4f);plane(.15f,0,0,3,.4f);CMovementManager m;float y;assert(m.ground_surface_y({0,0,0},0,y));unsigned q=world.ObjectSpace.mesh.queries;assert(m.ground_surface_y({3,0,0},0,y)&&close(y,.15f)&&world.ObjectSpace.mesh.queries==q+1);});
 test("cache expires and no-hit results are throttled",[]{CMovementManager m;float y;assert(!m.ground_surface_y({},0,y));assert(!m.ground_surface_y({},0,y));assert(world.ObjectSpace.mesh.queries==1);Device.dwTimeGlobal+=151;plane(0);assert(m.ground_surface_y({},0,y)&&world.ObjectSpace.mesh.queries==2);});
 test("lagging AI cell refines even when its extrapolated plane is above the walker",[]{ai_state.graph.nodes={{-2,0,-2,2,.5f,0},{0,2,-2,2,0,0}};CMovementManager m;float y;assert(m.ground_floor_y({1,-.1f,0},1,y)&&close(y,0));});
 test("invalid AI locations and missing graphs fail without a query",[]{CMovementManager m;CPHMovementControl c;m.npc.vertex=999;Fvector p{0,.3f,0};assert(!m.ground_snap(&c,p,.1f));ai_state.loaded=false;assert(!m.ground_snap(&c,p,.1f));assert(world.ObjectSpace.mesh.queries==0);});
 test("a large legitimate step is not pulled down to a lower floor",[]{plane(0);CMovementManager m;CPHMovementControl c;Fvector p{0,.5f,0};assert(!m.ground_snap(&c,p,.1f)&&close(p.y,.5f));assert(world.ObjectSpace.mesh.queries==0);});
 test("alignment rejects nonfinite input and never overshoots its surface",[]{float y=.1f;assert(!npc_surface::align(0,0,0,y)&&close(y,.1f));assert(!npc_surface::align(0,std::numeric_limits<float>::quiet_NaN(),.1f,y));assert(!npc_surface::align(0,0,-1,y));y=-.35f;assert(npc_surface::align(0,.3f,100,y)&&close(y,-.15f));for(int i=0;i<100;++i)npc_surface::align(0,.3f,.016f,y);assert(y>=.3f&&y<=.3101f);});
 test("north checkpoint stair climbs and descends at walking and running speeds",[]{
  // Cordon level.ai: the three traversable links 342734..342736 -> 341851..341853.
  // CFORM: the first tread begins at x=30.43, 2 cm past the AI cell border.
  for(float z : {686.f,686.7f,687.4f})for(float speed : {1.2f,3.f})
   for(float hz : {30.f,50.f,60.f,90.f})for(bool descending : {false,true}){
    reset();
    const float low_y=16.11f,high_y=z>687.f?16.56f:16.54f;
    ai_state.graph.nodes={{30.45f,31.15f,z-.35f,z+.35f,low_y-.18f*30.8f,.18f},
                          {29.75f,30.45f,z-.35f,z+.35f,high_y,0.f},
                          {29.05f,29.75f,z-.35f,z+.35f,high_y,0.f}};
    tread(29.f,31.2f,z,15.73f,.2f);
    tread(29.76f,30.43f,z,16.26912f);
    if(z<687.f)tread(29.f,29.76f,z,16.519f);
    else tread(29.f,29.76f,z,16.26912f);
    CMovementManager m;CPHMovementControl c;
    m.route.points={{{30.8f,low_y,z}},{{30.45f,high_y,z}},{{29.75f,high_y,z}},{{29.4f,high_y,z}}};
    if(descending){
     std::reverse(m.route.points.begin(),m.route.points.end());
     m.route.points[2].position.y=ai_state.graph.vertex_plane_y(0,30.45f,z);
     m.npc.vertex=2;
    }
    Fvector position=m.route.points.front().position;
    bool complete=false;
    for(unsigned i=0;i<3*hz&&!complete;++i)complete=walk_step(m,c,position,speed,1.f/hz);
    assert(complete && "an opposing ground correction must not pin the walker at the stair waypoint");
    assert(close(position.x,m.route.points.back().position.x));
   }
 });
 test("flat grounded path completes when its AI heights are above the floor",[]{
  plane(0);
  ai_state.graph.nodes[0].y=.25f;
  CMovementManager m;CPHMovementControl c;
  m.route.points={{{0,.25f,0}},{{.7f,.25f,0}},{{1.4f,.25f,0}},{{2.1f,.25f,0}}};
  Fvector position{0,.01f,0};
  bool complete=false;
  for(int i=0;i<240&&!complete;++i)complete=walk_step(m,c,position,1.2f,1.f/60.f);
  assert(complete && position.y>=0 && position.y<.03f);
 });
#if SURFACE_ROUTE
 test("route height is discarded after physical control, external movement or a path rebuild",[]{
  for(int mode=0;mode<6;++mode){
   CMovementManager m;CPHMovementControl c;
   Fvector start{1,.01f,2};
   m.m_surface_route={start,.25f,1,0,true};
   if(mode==1)c.enabled=true;
   if(mode==2)c.jump=true;
   if(mode==3)start.x+=1.f;
   if(mode==4)++m.route.built;
   if(mode==5)++m.route.m_current_travel_point;
   const float offset=m.take_surface_route_offset(&c,start);
   assert(!m.m_surface_route.valid);
   if(mode==0)assert(close(offset,-.24f)&&close(start.y,.25f));
   else assert(offset==0.f&&close(start.y,.01f));
  }
 });
#endif
#if SURFACE_ROUTE
 test("grounded march keeps its speed after TryPosition and path rebuilds",[]{
  for(float height:{-.25f,.03f,.2f})for(float speed:{1.1f,3.5f})for(float hz:{30.f,60.f,90.f})
   for(int mode=0;mode<3;++mode){
    reset();plane(height);CMovementManager m;CPHMovementControl c;
    for(int i=0;i<=12;++i)m.route.points.push_back({{i*.7f,0,0}});
    Fvector position{0,height+.01f,0};float min_step=100;
    for(int frame=0;frame<int(4*hz);++frame){
     if(mode==2){ // Rebuild from the current XZ on the AI plane, as detail paths do.
      ++m.route.built;m.route.m_current_travel_point=0;
      m.route.points={{{position.x,0,0}}};
      for(int point=1;point<=12;++point)if(point*.7f>position.x+.0001f)
       m.route.points.push_back({{point*.7f,0,0}});
     }
     float before=position.x;
     bool done=walk_step(m,c,position,speed,1.f/hz,mode==0 || (mode==1 && frame%2==0));
     if(done)break;
     min_step=std::min(min_step,position.x-before);
    }
    if(min_step<speed/hz*.9f)std::printf("lost march speed: height %.2f speed %.1f hz %.0f mode %d min %.6f expected %.6f\n",height,speed,hz,mode,min_step,speed/hz);
    assert(min_step>=speed/hz*.9f && "waypoints must not consume walking distance vertically");
    assert(std::abs(position.y-(height+.01f))<.025f);
   }
 });
 test("route recovery after collision checks stays on the upper of two storeys",[]{
  storey_world();CMovementManager m;CPHMovementControl c;
  straight_route(m,cell(261160),-447.2f,-156.2f,-448.8f,-151.8f);
  Fvector position=m.route.points.front().position;bool done=false;
  for(int frame=0;frame<12*60&&!done;++frame){
   if(frame%5==0)++m.route.built;
   done=walk_step(m,c,position,1.3f,1.f/60.f,true);
   assert(std::abs(position.y-upper_plane(position))<.1f);
  }
  assert(done);
 });
 test("route recovery preserves height when the next step leaves the AI map",[]{
  for(float height:{-.25f,.2f}){
   reset();plane(height);ai_state.graph.nodes[0].xmax=.2f;
   CMovementManager m;CPHMovementControl c;
   m.route.points={{{0,0,0}},{{.7f,0,0}},{{1.4f,0,0}}};
   Fvector position{.1f,height+.01f,0};
   walk_step(m,c,position,1.f,.2f,true);
   assert(close(position.x,.3f)&&close(position.y,height+.01f));
  }
 });
 test("route recovery needs nearby static support and preserves other movement owners",[]{
  for(int mode=0;mode<14;++mode){
   reset();plane(.2f);CMovementManager m;CPHMovementControl c;IElevatorState ladder{clbClimbingUp};
   m.route.points={{{0,0,0}},{{.7f,0,0}},{{1.4f,0,0}}};Fvector start{.1f,.21f,0};
   if(mode==1)c.enabled=true;
   if(mode==2)c.jump=true;
   if(mode==3)c.bExernalImpulse=true;
   if(mode==4)c.forced=true;
   if(mode==5)c.losing=true;
   if(mode==6)c.capture=true;
   if(mode==7)c.ladder=&ladder;
   if(mode==8)m.npc.animation=true;
   if(mode==9)m.moving=false;
   if(mode==10)world.ObjectSpace.mesh={};
   if(mode==11){m.route.points[1].position.y=3;m.route.points[2].position.y=3;}
   if(mode==12)start.z=2; // a stale path on another side of the road
   if(mode==13){m.route.points[0].position.y=3;m.route.points[1].position.y=3;} // another storey
   Fvector before=start;const float offset=m.take_surface_route_offset(&c,start);
   if(mode==0)assert(close(offset,.21f)&&close(start.y,0));
   else assert(offset==0&&close(start.y,before.y));
  }
 });
#endif
 test("upper storey: a lagging vertex keeps the walker's own storey as its floor",[]{
  // The log of 2026-11-10: "4.6 m above the AI floor (vertex 260062, floor -5.76, pos -448.4 -1.1 -155.4)" - the
  // vertex is the yard, the floor taken was the hall's 5 m below, and the walker was lowered through the yard.
  storey_world();CMovementManager m;
  struct {unsigned vertex;float x,z;const char*what;} cases[]={{260062,-448.4f,-155.4f,"the logged case"},{258977,-448.5f,-152.2f,"logged"},
   {258979,-448.3f,-151.8f,"logged"},{260062,-448.4f,-154.8f,"a diagonal step"},{258967,-447.2f,-153.4f,"four cells away"},
   {258979,-448.0f,-156.1f,"six cells away, the own plane extrapolated under the cell"}};
  for(auto&s:cases){
   m.npc.vertex=cell(s.vertex);float y=0;
   const float own=ai_state.graph.vertex_plane_y(m.npc.vertex,s.x,s.z);
   assert(m.ground_floor_y({s.x,own,s.z},1,y));
   if(std::abs(y-own)>=.1f)std::printf("FAIL %s: vertex %u, floor %.2f, own storey %.2f\n",s.what,s.vertex,y,own);
   assert(std::abs(y-own)<.1f && "the floor is the walker's own storey, not the one below");
  }
 });
 test("upper storey: a walk across the cells over a lower hall never sinks toward it",[]{
  for(float speed:{1.3f,3.5f,6.f})for(float hz:{5.f,20.f,60.f})for(bool back:{false,true}){
   reset();storey_world();strict_steps=false;
   CMovementManager m;CPHMovementControl c;
   if(back)straight_route(m,cell(258979),-448.8f,-151.8f,-447.2f,-156.2f);else straight_route(m,cell(261160),-447.2f,-156.2f,-448.8f,-151.8f);
   Fvector position=m.route.points.front().position;float sunk=0;
   const bool complete=walk(m,c,position,speed,hz,12.f,[&](const Fvector&p){sunk=std::max(sunk,upper_plane(p)-p.y);});
   if(!complete||sunk>.1f)std::printf("FAIL at %.1f m/s, %.0f Hz: complete %d, sunk %.2f m under the yard\n",speed,hz,int(complete),sunk);
   assert(complete && sunk<=.1f && "a walker on an upper storey is not lowered toward the storey below");
  }
 });
 test("tower stair (predban, 1.9 + 3.5 + 1.9 m links): the walker climbs and descends",[]{ladder_walk(tower_world,487828,481675,-296.8f,-301.f,-173.6f);});
 test("ladder (predban pre_baza2, 9.0 + 4.4 m links): the walker climbs and descends",[]{ladder_walk(ladder_world,159851,166180,-513.8f,-509.6f,-186.9f);});
 test("a stop on a ladder link leaves the walker in place; moved off it, it is lowered again",[]{
  ladder_world();strict_steps=false;CMovementManager m;CPHMovementControl c;
  straight_route(m,cell(159851),-513.8f,-186.9f,-509.6f,-186.9f);
  Fvector position=m.route.points.front().position;
  for(int i=0;i<600&&position.y<4.f;++i)walk_step(m,c,position,1.3f,1.f/60.f);
  assert(position.y>=4.f&&position.y<5.f);
  m.moving=false;
  for(int i=0;i<120;++i){Fvector p=position;assert(!m.ground_snap(&c,p,1.f/60.f)&&close(p.y,position.y));}
  m.moving=true;bool complete=false;const float held=position.y;float low=held;
  for(int i=0;i<1200&&!complete;++i){complete=walk_step(m,c,position,1.3f,1.f/60.f);low=std::min(low,position.y);}
  assert(complete&&low>=held-.01f&&"it goes on from where it stood");
  // the same stop, but something has carried the walker 2 m up: that is hanging
  reset();ladder_world();strict_steps=false;CMovementManager n;
  straight_route(n,cell(159851),-513.8f,-186.9f,-509.6f,-186.9f);
  position=n.route.points.front().position;
  for(int i=0;i<600&&position.y<4.f;++i)walk_step(n,c,position,1.3f,1.f/60.f);
  n.moving=false;Fvector moved=position;moved.y+=2.f;
  assert(n.ground_snap(&c,moved,.1f)&&close(moved.y,position.y+1.f));
 });
 test("a walker hanging above its route is lowered to the route, on a ladder link to its upper end",[]{
  ladder_world();CMovementManager m;CPHMovementControl c;
  straight_route(m,cell(159851),-513.8f,-186.9f,-509.6f,-186.9f);
  Fvector p{-513.7f,-.75f+5.f,-186.9f};
  assert(m.ground_snap(&c,p,.1f)&&close(p.y,-.75f+4.f));
  // on the 9 m link (the segment inside cell 161981, from -0.56 up to 8.47): 3 m above its upper end
  m.route.m_current_travel_point=2;m.npc.vertex=cell(161981);m.m_ground_snapping=false;
  assert(close(m.route.points[3].position.y,8.466f));
  p={-512.4f,8.466f+3.f,-186.9f};
  assert(m.ground_snap(&c,p,.1f)&&close(p.y,8.466f+2.f));
  assert(m.ground_snap(&c,p,1.f)&&close(p.y,8.466f)&&"lowered to the route, not to the floor 9 m below");
  assert(!m.ground_snap(&c,p,1.f)&&close(p.y,8.466f));
 });
 puts("ALL NATIVE GROUNDING CHECKS PASSED");
}
'''
with tempfile.TemporaryDirectory(prefix='gw-grounding-') as folder:
    cpp, binary = Path(folder) / 'grounding.cpp', Path(folder) / 'grounding'
    cpp.write_text(fixture + '\nnamespace CDB {\n' + ray + '\n}\n' + world +
                   '\n#include "' + str(header) + '"\n' + methods + checks)
    subprocess.run(['clang++', '-std=c++17', '-O1', '-fsanitize=address,undefined', '-fno-omit-frame-pointer',
                    f'-DSURFACE_ROUTE={int(surface_route)}',
                    str(cpp), '-o', str(binary)], check=True)
    subprocess.run([str(binary)], check=True)
