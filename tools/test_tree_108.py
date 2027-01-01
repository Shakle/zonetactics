#!/usr/bin/env python3
"""Test tree for 1.0.8: the tests of this repository were written for the standalone 1.0.6 on Global War 0.5.5.

This makes a folder with the scripts and configs of the new Global War, the files of 1.0.6 that the tests still load
(sim_* and others), the addon on top, and small stand-ins for the globals that the old tests don't know.

  base     the unpacked base_texts.tar.gz of a release of Global-War-Addons/game-snapshots (scripts/, configs/)
  old      the unpacked version 1.0.6: git archive --prefix=old/ release/1.0.6 | tar xf - -C <folder>
  engine   sources of ChugunovRoman/xray-16, branch globalwar

  python3 tools/test_tree_108.py --base DIR --old DIR --engine DIR --out NEW_DIR
  python3 NEW_DIR/macos-native/tests/run_all.py

12 of 130 tests fail there, all expected: they check the offline war, options and combat engine parts of 1.0.6 that
1.0.7 and later leave to the game (list: CHANGELOG.md, 1.0.7).
"""
import argparse, os, pathlib, re, shutil

p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
for n in ("base", "old", "engine", "out"):
    p.add_argument("--" + n, required=True, type=pathlib.Path)
A = p.parse_args()
if A.out.exists():
    p.error("%s exists, give a new folder" % A.out)
B, R, P, T = str(A.base.resolve()) + "/", str(A.old.resolve()) + "/", str(pathlib.Path(__file__).resolve().parents[1]) + "/", str(A.out.resolve()) + "/"
SH='gw_zombied gw_squad_hunt gw_squad_roster gw_squad_reports gw_squad_refill gw_garrison_balance gw_combat_wounds gw_ai_medkits gw_hit_fx'.split()


def flat(m):
    # the module of ztx/ as the root script that the tests load
    s=open(P+'gamedata/scripts/ztx/'+m+'.script','rb').read().decode('cp1251').replace('\r\n','\n')
    a=s.index('setfenv(1, M)')+len('setfenv(1, M)'); b=s.rindex('return M\nend')
    s=s[a:b]
    s=s.replace('utils.debug(','dbg_(').replace('sim_offline_control.get_squads_on_level(level)','(sim_offline_control and sim_offline_control.get_squads_on_level or function() return {} end)(level)')
    s='local dbg_=function(...) if utils and utils.debug then return utils.debug(...) end if printf then return printf(...) end end\n'+('local set_order=set_order or function(s,id) sim_squad.set_target(s,id) return s.assigned_target_id==id end\nlocal protected_order=protected_order or function() return false end\n' if 'set_order' in s or 'protected_order' in s else '')+s+('\non_game_start=start\n' if re.search(r'^function start\(',s,re.M) else '')
    return s.replace('\n','\r\n').encode('cp1251')
STUB={'zone_tactics_extra_own':'{keep=function(st,k) return st[k] end}','gw_command':'{active=function() return false end,manual=function() return false end,precondition=function() end,configure=function() end}',
 'gw_knockout':'{manages=function() return false end}','state_mgr_native':'{is_native=function() return false end,recreate=function() return false end}',
 'gw_mutant_cat_voice':'{bind=function() end,configure=function() end}','gw_mutant_controller_zombies':'{bind=function() end,configure=function() end}','gw_game_modes':'{combat_enemy_allowed=function() return true end}'}
def stubs(f,s):
    # the tests were written for the old base: give them its missing globals and methods
    enc='utf-8'
    try: s=s.decode(enc)
    except UnicodeDecodeError: enc='cp1251'; s=s.decode(enc)
    h=''
    for k,v in STUB.items():
        if k in s and f!=k+'.script' and f!='gw_squad_combat.script': h+='local %s=%s or %s\r\n'%(k,k,v)
    if ':has_best_enemy()' in s:
        s=re.sub(r'([\w.]+(?:\[[\w.:()]+\])?):has_best_enemy\(\)',r'hbe_(\1)',s)
        h+='local function hbe_(o) if type(o.has_best_enemy)=="function" then return o:has_best_enemy() end return o.best_enemy and o:best_enemy()~=nil end\r\n'
    for a in ('xrs_facer.update_combat_enemy','xrs_facer.update_facer','xr_meet.update_contact','xr_wounded.update_wound_state','xr_danger.update_danger','xr_combat_ignore.update_combat_enemy','post_combat_idle.update_combat_enemy','rx_ff.update_dont_shoot','xrs_kill_wounded.update_scan','xr_help_wounded.update_scan','axr_turn_on_campfire.update_scan','xr_corpse_detection.update_scan','xr_gather_items.update_scan'):
        m,k=a.split('.')
        if f=='xr_motivator.script': s=s.replace(a+'(','opt_(%s,"%s")('%(m,k))
    if f!='xr_danger.script': s=s.replace('ztx_danger_flag','danger_flag') # the tests set the flag of the base
    s=s.replace('not ini:line_exist(','not (ini.line_exist or function() end)(ini, ')
    for a,b in (('utils.get_console_cached()','console_()'),('self.st.animpoint:update_reach()','if self.st.animpoint.update_reach then self.st.animpoint:update_reach() end')): s=s.replace(a,b)
    if 'console_()' in s: h+='local function console_() if utils and utils.get_console_cached then return utils.get_console_cached() end return get_console and get_console() or {get_integer=function() end} end\r\n'
    if re.search(r'(?<![\w.])utils\.',s) and f in ('xrs_kill_wounded.script','state_mgr_movement.script'): h+='local utils=setmetatable({},{__index=function(_,k) local v=utils and utils[k] if v==nil and k=="load_var" then v=function(_,_,d) return d end end return v end})\r\n'
    if 'opt_(' in s: h+='local function opt_(m,k) return m and m[k] or function() end end\r\n'
    return (h+s).encode(enc)
def cp(src,dst):
    for d,_,fs in os.walk(src,followlinks=True):
        o=os.path.join(dst,os.path.relpath(d,src)); os.makedirs(o,exist_ok=True)
        for f in fs:
            t=open(os.path.join(d,f),'rb').read()
            if f.endswith(('.script','.ltx')): t=t.replace(b'\r\n',b'\n').replace(b'\n',b'\r\n')
            q=os.path.join(o,f)
            if os.path.lexists(q): os.remove(q)
            open(q,'wb').write(t)
for d in ('scripts','configs'): cp(B+d,T+'gamedata/'+d)
cp(R+'gamedata',T+'gamedata') # sim_* of 1.0.6 stay under the tests that need them
cp(P+'gamedata',T+'gamedata')
os.makedirs(T+'macos-native/engine-src/src'); os.symlink(A.engine.resolve()/'src/xrGame',T+'macos-native/engine-src/src/xrGame')
for d in ('macos-native/tests','macos-native/native-qa','tests'):
    if os.path.isdir(R+d): shutil.copytree(R+d,T+d)
for m in SH:
    open(T+'gamedata/scripts/'+m+'.script','wb').write(flat(m))
for f in os.listdir(P+'gamedata/scripts'):
    q=T+'gamedata/scripts/'+f
    if f.endswith('.script'):
        s=open(q,'rb').read(); r=stubs(f,s)
        if r!=s: open(q,'wb').write(r)
q=T+'gamedata/configs/ai_tweaks/gw_squad_combat.ltx'; s=open(q,'rb').read(); open(q,'wb').write(re.sub(rb'^debug( +)= false',rb'debug\1= true ',s,flags=re.M))
print('Test tree:',A.out)
