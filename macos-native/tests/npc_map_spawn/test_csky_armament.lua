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
local scopes={kobra=1,ekp8_02=1,ekp8_18=1,okp=1,['0kp2']=1,pso2=1,pso1m21=1,po4x34=1,rakurs=1,['1p29']=1,['1p78gs']=1,eot=1,acog=1}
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
local P={wpn_pm_bas=1,wpn_pmm_bas=1,wpn_pb_bas=1,wpn_aps_bas=1,wpn_gsh18=1,wpn_pl15=1,wpn_sr1m=1,
 wpn_fort=1,wpn_beretta=1,wpn_walther_p99=1,wpn_glock17=1,wpn_desert_eagle=1}
local SG={wpn_bm16=1,wpn_izh18=1,wpn_toz34=1,wpn_toz106=1,wpn_mp133_bas=1,wpn_mp153_bas=1,wpn_saiga12s_m1=1,wpn_spas12=1}
local SMG={wpn_ppsh_bas=1,wpn_kiparis_s=1,wpn_pp2000=1,wpn_bizon=1,wpn_vityaz=1,
 wpn_vz61_scorpion=1,wpn_mp5=1,wpn_mp5_ac10632=1,wpn_mp5sd=1,wpn_vector=1}
local AUTO={wpn_ak74u_n1=1,wpn_ak74u_tac=1,wpn_ak74_n=1,wpn_akm_bas=1,wpn_akms_bas=1,wpn_ak74m_n=1,wpn_ak74m_beard=1,wpn_ak105_bas=1,
 wpn_ak105_bas_swamp=1,wpn_ak105_sp=1,wpn_abakan_n=1,wpn_aek=1,wpn_ak12_bas=1,wpn_ak12_m1=1,wpn_a545=1,wpn_ak104_alfa=1,wpn_rpk74=1,wpn_rpk74_16=1,
 wpn_groza=1,wpn_val_tac=1,wpn_vintorez_n1=1,wpn_eft_9a91=1,wpn_ash_tactical=1,wpn_sks_b=1,wpn_svu=1,wpn_svd_m1=1,wpn_svds=1,
 wpn_pkm_siber=1,wpn_pk_siber=1,wpn_pkp_siber=1,wpn_lr300=1,wpn_sig550_siber=1,wpn_adar2_15=1,wpn_l85_m1=1,wpn_fn2000=1,
 wpn_m4_tac=1,wpn_fal_aus=1,wpn_scar_l_tac=1,wpn_vihr=1,wpn_m249_nimble=1}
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
  for _,s in ipairs(w) do assert(P[s] or SG[s] or SMG[s] or AUTO[s],rank..': unknown csky weapon: '..s) end
  out[#out+1]={primary=w[1],side=w[2],count=#w,sight=sight}
 end
 assert(#problems==0,rank..': '..tostring(problems[1]))
 return out
end
local function share(t,fn) local c=0;for _,r in ipairs(t) do if fn(r) then c=c+1 end end;return c/#t end
local cases=0
local function case(name,fn) math.randomseed(7);fn();cases=cases+1;print('PASS '..name) end
local R={}
case('every rank rolls a valid csky.ltx loadout without loader errors',function()
 for _,r in ipairs(ranks) do R[r]=roll(r,3000) end
end)
case('novices carry single pistols without sights',function()
 for _,r in ipairs(R.novice) do assert(r.count==1 and P[r.primary] and not r.sight,tostring(r.primary)) end
end)
case('trainees and experienced get SMG/shotgun primaries plus pistol sidearms',function()
 for _,rk in ipairs({'trainee','experienced'}) do
  for _,r in ipairs(R[rk]) do assert(r.count==2 and P[r.side] and (SMG[r.primary] or SG[r.primary]) and not r.sight,rk..' '..tostring(r.primary)) end
 end
 assert(share(R.experienced,function(r) return SMG[r.primary] end)>=0.8,'experienced mostly use SMGs')
end)
case('higher ranks progress to rifles and optical sights with pistol sidearms',function()
 for _,rk in ipairs({'professional','veteran','expert','master','legend'}) do
  for _,r in ipairs(R[rk]) do assert(r.count==2 and not P[r.primary] and P[r.side],rk..' '..tostring(r.primary)) end
 end
 assert(share(R.master,function(r) return AUTO[r.primary] end)>=0.8,'masters mostly carry rifles/LMGs')
 assert(share(R.legend,function(r) return AUTO[r.primary] end)==1.0,'legends always carry top-tier primaries')
 assert(share(R.legend,function(r) return r.sight end)>=0.25,'legends carry mounted optics')
end)
case('top-tier legend rifles appear only at top ranks',function()
 local top={wpn_groza=1,wpn_val_tac=1,wpn_fal_aus=1,wpn_pkm_siber=1,wpn_scar_l_tac=1,wpn_vihr=1}
 for _,rk in ipairs({'novice','trainee','experienced','professional','veteran','expert','master'}) do
  for _,r in ipairs(R[rk]) do assert(not top[r.primary],rk..' got '..r.primary) end
 end
 assert(share(R.legend,function(r) return top[r.primary] end)>=0.5)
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
-- ZT 1.0.0+ cleaned gm_armament.script: legacy check_csky_primary/csky_pending upgrade path
-- was intentionally removed; saved is_armament=true NPCs are untouched while fresh spawns equip once.
case('cleaned gm_armament removes check_csky_primary and does not register npc_on_update',function()
 local src=read(scripts..'/gm_armament.script')
 assert(not src:find('check_csky_primary',1,true),'check_csky_primary must stay removed')
 assert(not src:find('csky_primary_v2',1,true),'csky_primary_v2 must stay removed')
 assert(callbacks.npc_on_update==nil,'cleaned gm_armament must not register npc_on_update')
end)
case('saved is_armament=true NPCs keep their existing inventory without re-arming',function()
 for _,spec in ipairs({
  {'veteran',{'wpn_aps_bas'},{}},
  {'veteran',{'wpn_ak74_n','kobra','wpn_aps_bas'},{}},
  {'experienced',{'wpn_bm16'},{}},
  {'expert',{'wpn_aps_bas','wpn_abakan_n'},{}},
  {'master',{'wpn_aps_bas','wpn_vintorez_n1'},{}},
  {'novice',{'wpn_pm_bas'},{}},
  {'veteran',{'wpn_pm_bas'},{faction='stalker'}},
  {'veteran',{'wpn_pm_bas'},{unique=true}},
 }) do
  local n=saved_npc(spec[1],spec[2],spec[3]);tick(n,10000);tick(n,40000)
  assert(#spawned==0,'saved is_armament NPC must not spawn extra items')
 end
end)
case('fresh csky expert equips once on net_spawn and sets is_armament without duplicate spawns',function()
 local old_load=utils.se_obj_load_var
 utils.se_obj_load_var=function(id,name,k) return stored[key(id,name,k)] end
 local ok,err=pcall(function()
  local n=saved_npc('expert',{})
  assert(stored[key(n:id(),n:name(),'is_armament')]==true)
  assert(#spawned>=2,'fresh csky expert must receive full armament loadout')
  local before=#spawned
  callbacks.npc_on_net_spawn(n)
  tick(n,10000);tick(n,20000)
  assert(#spawned==before,'repeated net_spawn/update must not duplicate armament')
 end)
 utils.se_obj_load_var=old_load
 assert(ok,err)
end)
print('ALL CSKY ARMAMENT CHECKS PASSED ('..cases..' cases)')
