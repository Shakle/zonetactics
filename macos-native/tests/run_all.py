#!/usr/bin/env python3
"""Runs the Lua tests of the addon, each with the start arguments it needs.

The tests read files of the whole game (configs, sim_tables, engine sources), and the addon repository holds only the
changed ones. From the repository the tests therefore run in a temporary tree: the game underneath, the addon on top.

  python3 macos-native/tests/run_all.py                 everything
  python3 macos-native/tests/run_all.py ladder r31      only tests with these words in the name
  python3 macos-native/tests/run_all.py --game DIR      another game folder (default: this one or ../Global-War-Mac)

Needs luajit (brew install luajit). Exit code 1 if a test failed.
"""
import argparse, concurrent.futures, os, pathlib, shutil, subprocess, sys, tempfile, time

ROOT = pathlib.Path(__file__).resolve().parents[2]
S, C = "gamedata/scripts", "gamedata/configs/ai_tweaks/gw_squad_combat.ltx"
COMBAT = "macos-native/tests/gw_squad_combat"

# sim_* take the combat script and its settings unless they are listed here; test_* take nothing.
ARGS = {
    "sim_aim_geometry": [S, C], "sim_integration": [S, C], "sim_march_lag": [S, C],
    "sim_exact_wounds": [S + "/gw_combat_wounds.script"], "sim_wounds": [S + "/gw_combat_wounds.script"],
    "sim_self_healing": [S + "/xr_eat_medkit.script"], "sim_surrender": [],
    "sim_targets_ranges": [S + "/gw_squad_tactics.script", C],
    "sim_sentry_jobs": [S + "/gw_squad_combat.script", "{root}/" + S],
    "sim_wounded_dialog": [S, "gamedata/configs/gameplay/dialogs.xml"],
    "sim_zombied_balance": [S + "/gw_squad_combat.script", C, S],
    "sim_tactical_arena_benchmark": [S + "/gw_squad_combat.script", C, S],
    "test_r16_contact_cover_split": [S + "/gw_squad_combat.script", C],
    "lifecycle": [S, S + "/sim_squad.script"],
    "reach": [S, S + "/sim_squad.script", S + "/sim_squad_scripted.script"],
    "smart_jobs": [S + "/smart_terrain.script", S + "/sim_squad.script"],
    "test_gw_ai_medkits": [S], "test_gw_offline_garrison": [S], "test_post_combat_idle": [S],
}


def complete(tree):
    return (tree / "gamedata/configs/alife.ltx").is_file() and (tree / S / "sim_tables.script").is_file()


def overlay(game, addon, target):
    """The game tree with the addon's files on top, made of links: nothing is copied and nothing is written there."""
    for part in ("gamedata/scripts", "gamedata/configs", "macos-native/engine-src/src/xrGame"):
        for folder, _, files in os.walk(game / part):
            out = target / os.path.relpath(folder, game)
            out.mkdir(parents=True, exist_ok=True)
            for name in files:
                os.symlink(os.path.join(folder, name), out / name)
    for part in ("gamedata", "macos-native/tests", "macos-native/native-qa", "tests"):
        for folder, _, files in os.walk(addon / part):
            out = target / os.path.relpath(folder, addon)
            out.mkdir(parents=True, exist_ok=True)
            for name in files:
                link = out / name
                if link.is_symlink():
                    link.unlink()
                os.symlink(os.path.join(folder, name), link)


def run(tree, path, luajit, limit):
    name = pathlib.Path(path).stem
    args = ARGS.get(name)
    if args is None:
        args = [S + "/gw_squad_combat.script", C] if name.startswith("sim_") else []
    args = [a.replace("{root}", str(tree)) for a in args]
    env = dict(os.environ, SIM_SMART_COVER="1")
    start = time.time()
    try:
        done = subprocess.run([luajit, path] + args, cwd=tree, env=env, stdin=subprocess.DEVNULL, timeout=limit,
                              stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        code, out = done.returncode, done.stdout.decode("utf-8", "replace")
    except subprocess.TimeoutExpired as e:
        code, out = "timeout", (e.stdout or b"").decode("utf-8", "replace")
    return path, code, out, time.time() - start


def main():
    parser = argparse.ArgumentParser(description="Runs the Lua tests of the addon.")
    parser.add_argument("words", nargs="*", help="run only tests with these words in the name")
    parser.add_argument("--game", type=pathlib.Path, help="the full game folder")
    parser.add_argument("--jobs", type=int, default=4)
    parser.add_argument("--limit", type=int, default=180, help="seconds for one test")
    opts = parser.parse_args()
    luajit = shutil.which("luajit") or next((p for p in ("/opt/homebrew/bin/luajit", "/usr/local/bin/luajit")
                                             if os.path.exists(p)), None)
    if not luajit:
        sys.exit("luajit is not installed: brew install luajit")

    temp, tree = None, ROOT
    if opts.game or not complete(ROOT):
        game = (opts.game or ROOT.parent / "Global-War-Mac").resolve()
        if not complete(game):
            sys.exit("The full game folder is needed, it is not at %s: pass --game" % game)
        temp = tempfile.TemporaryDirectory(prefix="gw-tests-")
        tree = pathlib.Path(temp.name).resolve()
        overlay(game, ROOT, tree)
        print("Tests of %s, the other files from %s" % (ROOT, game))

    paths = []
    for folder, masks in ((COMBAT, ("sim_*.lua", "test_*.lua")), ("macos-native/tests", ("*.lua",)), ("tests", ("*.lua",))):
        for mask in masks:
            paths += [str(p.relative_to(tree)) for p in sorted((tree / folder).glob(mask))]
    if opts.words:
        paths = [p for p in paths if any(w in pathlib.Path(p).stem for w in opts.words)]

    failed, start = [], time.time()
    with concurrent.futures.ThreadPoolExecutor(max(1, opts.jobs)) as pool:
        for path, code, out, took in pool.map(lambda p: run(tree, p, luajit, opts.limit), paths):
            if code != 0:
                failed.append(path)
                lines = [l for l in out.splitlines() if "luajit:" in l or l.startswith("FAIL")] or out.splitlines()[-3:]
                print("FAIL %s (%s)" % (path, code))
                for line in lines[:4]:
                    print("     " + line[:300])
    print("%d tests, %d failed, %.0f s" % (len(paths), len(failed), time.time() - start))
    if temp:
        temp.cleanup()
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
