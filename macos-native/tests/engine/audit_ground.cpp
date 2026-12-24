#include <algorithm>
#include <array>
#include <cassert>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <fstream>
#include <limits>
#include <vector>
struct V { float x,y,z; };
std::vector<char> read(const char* path) { std::ifstream f(path,std::ios::binary); assert(f); return {std::istreambuf_iterator<char>(f),{}}; }
template<class T> T get(const char* p) { T v;std::memcpy(&v,p,sizeof(v));return v; }
struct Sample {float x,y,z,dy;unsigned id;};
int main(int argc,char**argv) {
 assert(argc==3);auto ai=read(argv[1]),cf=read(argv[2]);
 assert(get<unsigned>(ai.data())==10 && get<unsigned>(cf.data())==4);
 const unsigned n=get<unsigned>(ai.data()+4),nv=get<unsigned>(cf.data()+4),nf=get<unsigned>(cf.data()+8);
 const float cell=get<float>(ai.data()+8),fy=get<float>(ai.data()+12);
 const V mn=get<V>(ai.data()+16),mx=get<V>(ai.data()+28),cmin=get<V>(cf.data()+12),cmax=get<V>(cf.data()+24);
 assert(ai.size()==56+size_t(n)*23 && cf.size()>=36+size_t(nv)*12+size_t(nf)*16);
 const auto* verts=reinterpret_cast<const V*>(cf.data()+36);const char* faces=cf.data()+36+size_t(nv)*12;
 constexpr float bucket=8.f;const int nx=int((cmax.x-cmin.x)/bucket)+1,nz=int((cmax.z-cmin.z)/bucket)+1;
 std::vector<std::vector<unsigned>> grid(size_t(nx)*nz);
 unsigned upward=0;
 for(unsigned i=0;i<nf;++i) {
  const char*t=faces+size_t(i)*16;V a=verts[get<unsigned>(t)],b=verts[get<unsigned>(t+4)],c=verts[get<unsigned>(t+8)];
  V u{b.x-a.x,b.y-a.y,b.z-a.z},v{c.x-a.x,c.y-a.y,c.z-a.z};
  const float xx=u.y*v.z-u.z*v.y,yy=u.z*v.x-u.x*v.z,zz=u.x*v.y-u.y*v.x;
  if(yy<=0 || yy*yy<.25f*(xx*xx+yy*yy+zz*zz))continue;
  ++upward;int x0=std::max(0,int((std::min({a.x,b.x,c.x})-cmin.x)/bucket)),x1=std::min(nx-1,int((std::max({a.x,b.x,c.x})-cmin.x)/bucket));
  int z0=std::max(0,int((std::min({a.z,b.z,c.z})-cmin.z)/bucket)),z1=std::min(nz-1,int((std::max({a.z,b.z,c.z})-cmin.z)/bucket));
  for(int x=x0;x<=x1;++x)for(int z=z0;z<=z1;++z)grid[size_t(x)*nz+z].push_back(i);
 }
 auto floor=[&](float x,float y,float z,float&height) {
  int ix=int((x-cmin.x)/bucket),iz=int((z-cmin.z)/bucket);if(ix<0||iz<0||ix>=nx||iz>=nz)return false;
  float error=.751f;bool found=false;
  for(unsigned i:grid[size_t(ix)*nz+iz]) {
   const char*t=faces+size_t(i)*16;V a=verts[get<unsigned>(t)],b=verts[get<unsigned>(t+4)],c=verts[get<unsigned>(t+8)];
   float ux=b.x-a.x,uz=b.z-a.z,vx=c.x-a.x,vz=c.z-a.z,dx=x-a.x,dz=z-a.z,det=ux*vz-uz*vx;
   if(std::abs(det)<1e-10f)continue;
   float u=(dx*vz-dz*vx)/det,v=(ux*dz-uz*dx)/det;
   if(u<-.0001f||v<-.0001f||u+v>1.0001f)continue;
   float h=a.y+u*(b.y-a.y)+v*(c.y-a.y),d=std::abs(h-y);
   if(d<error){error=d;height=h;found=true;}
  }
  return found;
 };
 int row=int((mx.z-mn.z)/cell+.001f+1.5f);std::vector<float> errors;std::vector<Sample>worst;
 unsigned missing=0,above=0,below=0;
 for(unsigned i=0;i<n;i+=4) {
  const char*p=ai.data()+56+size_t(i)*23;unsigned xz=get<unsigned>(p+18)&0xffffff;
  float x=(xz/row)*cell+mn.x,z=(xz%row)*cell+mn.z,y=get<uint16_t>(p+21)/65535.f*fy+mn.y;
  auto normal=get<uint16_t>(p+16);float xx=(normal&0x1f80)>>7,yy=normal&0x7f;
  if(xx+yy>=127){xx=127-xx;yy=127-yy;}float zz=126-xx-yy;
  if(normal&0x8000)xx=-xx;if(normal&0x4000)yy=-yy;if(normal&0x2000)zz=-zz;
  if(std::abs(yy)<.1f)continue;
  for(auto offset:std::array<float,3>{0.f,-.28f,.28f}) {
   float px=x+offset,pz=z+offset,py=y-(xx*offset+zz*offset)/yy,h;
   if(!floor(px,py,pz,h)){++missing;continue;}
   const float dy=py-h;errors.push_back(std::abs(dy));if(dy>.1f)++above;if(dy<-.1f)++below;
   worst.push_back({px,py,pz,dy,i});
  }
 }
 std::sort(errors.begin(),errors.end());std::sort(worst.begin(),worst.end(),[](auto&a,auto&b){return std::abs(a.dy)>std::abs(b.dy);});
 std::printf("{\"ai_vertices\":%u,\"collision_triangles\":%u,\"upward_support_triangles\":%u,\"samples\":%zu,\"no_floor_within_075m\":%u,\"above_010m\":%u,\"below_010m\":%u,\"absolute_error_quantiles\":[",n,nf,upward,errors.size(),missing,above,below);
 for(float q:std::array<float,5>{.5f,.9f,.95f,.99f,1.f})std::printf("%s%.5f",q==.5f?"":",",errors[std::min(errors.size()-1,size_t(q*(errors.size()-1)))]);
 std::printf("],\"worst\":[");for(size_t i=0;i<std::min(size_t(20),worst.size());++i){auto&s=worst[i];std::printf("%s{\"vertex\":%u,\"position\":[%.3f,%.3f,%.3f],\"ai_minus_surface\":%.5f}",i?",":"",s.id,s.x,s.y,s.z,s.dy);}std::puts("]}");
}
