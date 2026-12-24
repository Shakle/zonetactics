-- Clear Sky loadouts grow with rank and stay Russian: the real gm_armament loader rolls every rank many times.
local scripts=assert(arg[1], "scripts directory")
local armament_file=arg[2] or (scripts..'/../configs/misc/armament/csky.ltx')
local function read(path) local f=assert(io.open(path,'rb'));local s=f:read('*a'):gsub('\r\n','\n');f:close();return s end
local function ltx(text)
 local order,lines,cur={},{},nil
 for raw in text:gmatch('[^\n]+') do
  local l=raw:gsub(';.*',''):match('^%s*(.-)%s*$')
  local sec=l:match('^%[([^%]]+)%]')
  if sec then cur=sec;order[#order+1]=sec;lines[sec]={}
  elseif cur and l~='' then local k,v=l:match('^([^=]-)%s*=%s*(.*)$');lines[cur][#lines[cur]+1]={k or l,v or ''} end
 end
 return {section_exist=function(_,s) return lines[s]~=nil end,line_count=function(_,s) return #lines[s] end,
  line_exist=function(_,s,k) for _,p in ipairs(lines[s] or {}) do if p[1]==k then return true end end;return false end,
  r_line=function(_,s,i) local p=lines[s][i+1];return true,p[1],p[2] end,
  section_for_each=function(_,fn) for _,s in ipairs(order) do fn(s) end end}
end
local problems={}
strformat=string.format
config_file_exists=function() return false end
ini_file=function(name) if name:find('ignore',1,true) then return nil end;return ltx(read(armament_file)) end
local scopes={kobra=1,ekp8_02=1,ekp8_18=1,okp=1,['0kp2']=1,pso2=1,pso1m21=1,po4x34=1,rakurs=1,['1p29']=1,['1p78gs']=1}
system_ini=function() return {section_exist=function() return true end,
 r_string_ex=function() return nil end,line_exist=function(_,s,k) return k=='scope_texture' and scopes[s]~=nil end} end
local spawned
utils={error=function(...) problems[#problems+1]=string.format(...) end,warn=function(...) problems[#problems+1]=string.format(...) end,
 spawn_item=function(s) spawned[#spawned+1]=s end,find_ap_ammo=function() return nil end}
alun_utils={parse_list=function() return {'ammo'} end}
do -- the real list helpers of the mod
 local src=read(scripts..'/alun_utils.script')
 for _,name in ipairs({'split','parse_list_str'}) do
  local a=assert(src:find('\nfunction '..name..'(',1,true));local b=assert(src:find('\nend\n',a,true))
  local env=setmetatable({split=function(...) return alun_utils.split(...) end},{__index=_G})
  local chunk=assert(loadstring(src:sub(a,b+4)));setfenv(chunk,env);chunk();alun_utils[name]=env[name]
 end
end
local callbacks={}
RegisterScriptCallback=function(n,fn) callbacks[n]=fn end
sim_tables={factions={'csky'}};sim_brain={actor_faction='csky'}
assert(loadstring(read(scripts..'/gm_armament.script')))()
initializeSpawnProps()
assert(#problems==0,'loader: '..tostring(problems[1]))
local P={wpn_pm_bas=1,wpn_pmm_bas=1,wpn_pb_bas=1,wpn_aps_bas=1,wpn_gsh18=1,wpn_pl15=1,wpn_sr1m=1}
local SG={wpn_bm16=1,wpn_izh18=1,wpn_toz34=1,wpn_mp133_bas=1,wpn_mp153_bas=1,wpn_saiga12s_m1=1}
local SMG={wpn_ppsh_bas=1,wpn_kiparis_s=1,wpn_pp2000=1,wpn_bizon=1,wpn_vityaz=1}
local AUTO={wpn_ak74u_n1=1,wpn_ak74u_tac=1,wpn_ak74_n=1,wpn_akm_bas=1,wpn_akms_bas=1,wpn_ak74m_n=1,wpn_ak74m_beard=1,wpn_ak105_bas=1,
 wpn_ak105_sp=1,wpn_abakan_n=1,wpn_aek=1,wpn_ak12_bas=1,wpn_ak12_m1=1,wpn_a545=1,wpn_ak104_alfa=1,wpn_rpk74=1,wpn_rpk74_16=1,
 wpn_groza=1,wpn_val_tac=1,wpn_vintorez_n1=1,wpn_eft_9a91=1,wpn_ash_tactical=1,wpn_sks_b=1,wpn_svu=1,wpn_svd_m1=1,wpn_svds=1,
 wpn_pkm_siber=1,wpn_pkp_siber=1}
local ranks={'novice','trainee','experienced','professional','veteran','expert','master','legend'}
local function roll(rank,n)
 local out={}
 db={actor={rank_as_text=function() return rank end,section=function() return 'sim_default_csky_x' end}}
 for _=1,n do
  spawned={};armament_actor()
  local w,sight={},false
  for _,s in ipairs(spawned) do
   if s:find('^wpn_') then w[#w+1]=s elseif scopes[s] then sight=true end
   assert(s=='ammo' or s:find('^wpn_') or scopes[s] or s=='medkit' or s=='bandage' or s=='bread' or s=='kolbasa' or s=='vodka' or s=='baton' or s=='samogon',rank..': unexpected item '..s)
  end
  for _,s in ipairs(w) do assert(P[s] or SG[s] or SMG[s] or AUTO[s],rank..': not a Russian weapon of the list: '..s) end
  out[#out+1]={primary=w[1],side=w[2],count=#w,sight=sight}
 end
 assert(#problems==0,rank..': '..tostring(problems[1]))
 return out
end
local function share(t,fn) local c=0;for _,r in ipairs(t) do if fn(r) then c=c+1 end end;return c/#t end
local cases=0
local function case(name,fn) math.randomseed(7);fn();cases=cases+1;print('PASS '..name) end
local R={}
case('every rank rolls a Russian loadout without loader errors',function()
 for _,r in ipairs(ranks) do R[r]=roll(r,3000) end
end)
case('novices carry only pistols and old shotguns',function()
 for _,r in ipairs(R.novice) do assert(r.count==1 and (P[r.primary] or SG[r.primary]) and not r.sight,tostring(r.primary)) end
 local p=share(R.novice,function(r) return P[r.primary] end);assert(p>0.5 and p<0.7,'pistol share '..p)
end)
case('trainees and experienced get submachine guns, shotguns and simple automatics without sights',function()
 for _,rk in ipairs({'trainee','experienced'}) do
  for _,r in ipairs(R[rk]) do assert(r.count==2 and P[r.side] and not P[r.primary] and not r.sight,rk..' '..tostring(r.primary)) end
 end
 assert(share(R.trainee,function(r) return AUTO[r.primary] end)<=0.2,'trainees are mostly SMG/shotgun')
 assert(share(R.experienced,function(r) return SMG[r.primary] end)>=0.3,'experienced still use SMGs')
end)
case('professionals switch to plain rifles, veterans and above carry sights',function()
 assert(share(R.professional,function(r) return AUTO[r.primary] end)>=0.7)
 assert(share(R.professional,function(r) return r.sight end)<=0.25)
 for _,rk in ipairs({'veteran','expert','master','legend'}) do
  assert(share(R[rk],function(r) return r.sight end)>=0.9,rk..' sight share')
  for _,r in ipairs(R[rk]) do assert(not P[r.primary] and P[r.side],rk..' '..tostring(r.primary)) end
 end
end)
case('the best rifles appear only at the top ranks',function()
 local top={wpn_groza=1,wpn_a545=1,wpn_ash_tactical=1,wpn_pkp_siber=1,wpn_val_tac=1,wpn_vintorez_n1=1,wpn_ak12_m1=1}
 for _,rk in ipairs({'novice','trainee','experienced','professional','veteran'}) do
  for _,r in ipairs(R[rk]) do assert(not top[r.primary],rk..' got '..r.primary) end
 end
 assert(share(R.legend,function(r) return top[r.primary] end)>=0.6)
end)
case('no silenced pistol',function()
 -- the player asked for no silenced pistols (PB) in Clear Sky loadouts
 local banned={wpn_pb_bas=true}
 for _,rk in ipairs(ranks) do
  for _,r in ipairs(R[rk]) do assert(not banned[r.primary] and not banned[r.side or ''],rk..': '..tostring(r.primary)..' / '..tostring(r.side)) end
 end
end)
case('shotguns are limited to the first two ranks',function()
 for _,rk in ipairs({'experienced','professional','veteran','expert','master','legend'}) do
  for _,r in ipairs(R[rk]) do assert(not SG[r.primary],rk..': '..r.primary) end
 end
end)

-- The saved-NPC path uses the real callbacks and armament loader, not armament_actor.
local now,stored,enough=0,{},true
local function key(id,name,k) return id..':'..name..':'..k end
time_global=function() return now end
utils.se_obj_load_var=function(id,name,k) if k=='is_armament' then return true end;return stored[key(id,name,k)] end
utils.se_obj_save_var=function(id,name,k,v) stored[key(id,name,k)]=v end
IsSquad=function(s) return s and s.squad end
IsUniqSquad=function(s) return s.unique end
IsWounded=function(n) return n.wounded end
IsWeapon=function(i) return i:section():find('^wpn_')~=nil end
get_object_squad=function(n) return n.squad end
alife=function() return {has_enough_ids=function() return enough end} end
printf=function() end
local old_ini=system_ini
local function weapon_type(sec)
 if P[sec] then return 5
 elseif SMG[sec] then return 6
 elseif sec == 'wpn_abakan_n' or sec == 'wpn_vintorez_n1' then return 7
 elseif AUTO[sec] then return 8
 elseif SG[sec] then return 9
 end
end
system_ini=function()
 local ini=old_ini()
 local old_line_exist=ini.line_exist
 ini.section_exist=function(_,sec) return sec~='wpn_missing_section' end
 ini.line_exist=function(self,sec,k)
  if k=='ef_weapon_type' then return self:section_exist(sec) and weapon_type(sec)~=nil end
  return old_line_exist(self,sec,k)
 end
 -- Match the real CScriptIniFile binding: r_u32 exists; r_u32_ex does not.
 -- Like the native reader, reject missing sections/keys instead of hiding unsafe reads.
 ini.r_u32=function(self,sec,k)
  assert(self:section_exist(sec),'r_u32: missing section '..sec)
  assert(k=='ef_weapon_type' and self:line_exist(sec,k),'r_u32: missing key '..sec..'/'..k)
  return assert(weapon_type(sec))
 end
 assert(ini.r_u32_ex==nil,'the engine has no r_u32_ex method')
 return ini
end
utils.spawn_item=function(sec,n) spawned[#spawned+1]=sec;n.inv[#n.inv+1]=sec end
on_game_start()
local serial=0
local function saved_npc(rank,inv,opts)
 now=0;enough=true;spawned={};serial=serial+1;opts=opts or {}
 local n={inv=inv or {},wounded=opts.wounded,enemy=opts.enemy,
  squad={squad=true,unique=opts.unique,packed_inventory_state=opts.packed,section_name=function() return 'csky_sim_squad_veteran' end}}
 function n:id() return serial end
 function n:name() return 'saved_'..serial end
 -- Freeze the identity so pending entries cannot be mistaken for later mock NPCs.
 local id=serial;n.id=function() return id end;n.name=function() return 'saved_'..id end
 function n:rank_as_text() return rank end
 function n:section() return opts.section or 'sim_default_csky_x' end
 function n:character_community() return opts.faction or 'csky' end
 function n:alive() return true end
 function n:best_enemy() return self.enemy end
 n.inventory_visited=0
 function n:iterate_inventory(fn,ctx)
  for _,sec in ipairs(self.inv) do
   self.inventory_visited=self.inventory_visited+1
   local stop=fn(ctx,{section=function() return sec end})
   assert(type(stop)=='boolean','iterate_inventory callback must return a boolean')
   if stop then return end
  end
 end
 callbacks.npc_on_net_spawn(n)
 return n
end
local function tick(n,t) now=t;if callbacks.npc_on_update then callbacks.npc_on_update(n) end end
case('a saved veteran with only a pistol gets a primary without rerolling his inventory',function()
 local n=saved_npc('veteran',{'wpn_aps_bas'});tick(n,9999);assert(#spawned==0)
 tick(n,10000);assert(#spawned>=2 and not P[spawned[1]] and not SG[spawned[1]])
 assert(n.inv[1]=='wpn_aps_bas')
 for _,sec in ipairs(spawned) do assert(sec=='ammo' or scopes[sec] or AUTO[sec] or SMG[sec],sec) end
 local count=#spawned;tick(n,20000);tick(n,40000);assert(#spawned==count)
 assert(stored[key(n:id(),n:name(),'csky_primary_v2')])
end)
case('a saved rifle and its addons are preserved without duplicate equipment',function()
 local n=saved_npc('veteran',{'wpn_ak74_n','kobra','wpn_aps_bas'});tick(n,10000);assert(#spawned==0)
end)
case('novices, other factions and unique characters are not upgraded',function()
 for _,opts in ipairs({{rank='novice'},{faction='stalker'},{unique=true}}) do
  local n=saved_npc(opts.rank or 'veteran',{'wpn_pm_bas'},opts);tick(n,10000);assert(#spawned==0)
 end
end)
case('packed inventories finish restoring before any replacement',function()
 local n=saved_npc('veteran',{'wpn_aps_bas'},{packed=true});tick(n,10000);assert(#spawned==0)
 n.inv[#n.inv+1]='wpn_ak74_n';n.squad.packed_inventory_state=false;tick(n,20000);assert(#spawned==0)
end)
case('fighting or wounded NPCs wait; an ID shortage does not create a partial kit',function()
 local n=saved_npc('veteran',{'wpn_aps_bas'},{enemy={}});tick(n,10000);assert(#spawned==0)
 n.enemy=nil;n.wounded=true;tick(n,20000);assert(#spawned==0)
 n.wounded=false;enough=false;tick(n,30000);assert(#spawned==0)
 enough=true;tick(n,40000);assert(#spawned>=2)
end)
case('experienced NPCs with only an old shotgun receive a suitable primary',function()
 local n=saved_npc('experienced',{'wpn_bm16'});tick(n,10000);assert(#spawned>=2 and not SG[spawned[1]] and not P[spawned[1]])
end)
case('missing weapon sections and ef_weapon_type keys use a safe default',function()
 for _,sec in ipairs({'wpn_missing_section','wpn_missing_type'}) do
  local n=saved_npc('veteran',{sec,'wpn_aps_bas'});tick(n,10000)
  assert(#spawned>=2 and not P[spawned[1]] and not SG[spawned[1]])
  assert(n.inv[1]==sec and n.inv[2]=='wpn_aps_bas')
  tick(n,20000);assert(stored[key(n:id(),n:name(),'csky_primary_v2')])
 end
end)
case('inventory scan passes nonweapons and stops once a primary is found',function()
 local n=saved_npc('veteran',{'medkit','wpn_aps_bas','wpn_ak74_n','wpn_missing_section'})
 tick(n,10000);assert(#spawned==0 and n.inventory_visited==3)
 assert(stored[key(n:id(),n:name(),'csky_primary_v2')])
end)
case('saved trainees keep their shotgun without duplicate equipment',function()
 local n=saved_npc('trainee',{'wpn_bm16','wpn_aps_bas'});tick(n,10000)
 assert(#spawned==0 and n.inventory_visited==1)
 assert(stored[key(n:id(),n:name(),'csky_primary_v2')])
end)
case('saved expert/master with ef_weapon_type 7 rifles (abakan_n, vintorez_n1) keep them without duplicate primary',function()
 for _,spec in ipairs({{'expert','wpn_abakan_n'},{'master','wpn_vintorez_n1'}}) do
  local n=saved_npc(spec[1],{'wpn_aps_bas',spec[2]});tick(n,10000)
  assert(#spawned==0,spec[2]..' must count as primary for '..spec[1])
  assert(stored[key(n:id(),n:name(),'csky_primary_v2')])
 end
end)
case('fresh csky expert is not queued in csky_pending after armament and spawns no duplicate primary',function()
 local old_load=utils.se_obj_load_var
 utils.se_obj_load_var=function(id,name,k) return stored[key(id,name,k)] end
 local ok,err=pcall(function()
  local n=saved_npc('expert',{})
  assert(stored[key(n:id(),n:name(),'is_armament')]==true)
  assert(stored[key(n:id(),n:name(),'csky_primary_v2')]==true)
  local before=#spawned
  tick(n,10000);tick(n,20000)
  assert(#spawned==before,'fresh csky npc must not run check_csky_primary duplicate spawn')
 end)
 utils.se_obj_load_var=old_load
 assert(ok,err)
end)
print('ALL CSKY ARMAMENT CHECKS PASSED ('..cases..' cases)')
