import importlib.util
import json
from pathlib import Path
import tempfile
import unittest

spec = importlib.util.spec_from_file_location("prepare_resources", Path(__file__).with_name("prepare-resources.py"))
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)


class ResourceUpdates(unittest.TestCase):
    def test_stale_addon_version_is_archived_and_replaced(self):
        with tempfile.TemporaryDirectory() as tmp:
            game, runtime = Path(tmp) / "game", Path(tmp) / "runtime"
            key = "scripts/gw_zt_version.script"
            for root in (game / "gamedata", runtime / "gamedata", runtime / ".native-updates"):
                (root / key).parent.mkdir(parents=True)
                (root / key).write_text("1.0.5-patch1")
            dest = runtime / "gamedata" / key
            dest.write_text("1.0.3")
            module.prepare(game, runtime)
            module.prepare(game, runtime)
            self.assertEqual(dest.read_text(), "1.0.5-patch1")
            self.assertFalse((runtime / ".native-updates" / key).exists())
            self.assertEqual(next((runtime / ".native-backups").rglob(dest.name)).read_text(), "1.0.3")

    def test_updates_preserve_local_settings_and_remove_only_unchanged_files(self):
        with tempfile.TemporaryDirectory(prefix="gw path.with spaces ") as tmp:
            game, runtime = Path(tmp) / "game", Path(tmp) / "runtime"
            for folder in ("configs", "shaders/gl", "scripts", "fonts"):
                (game / "gamedata" / folder).mkdir(parents=True)
            source = game / "gamedata/configs"
            (source / "alife.ltx").write_text("budget=8\n")
            (source / "delete.ltx").write_text("original\n")
            (source / "fonts.ltx").write_text("[font_default]\nname = Arial\n[hud_font_di]:font_default\n")
            (game / "gamedata/shaders/gl/common.h").write_text("// common\n")
            (game / "gamedata/scripts/_g.script").write_text("-- globals\n")
            (runtime / "gamedata").mkdir(parents=True)
            module.prepare(game, runtime)
            target = runtime / "gamedata/configs"
            (target / "alife.ltx").write_text("budget=12\n")
            (source / "alife.ltx").write_text("budget=10\n")
            (source / "delete.ltx").unlink()
            (source / "new.ltx").write_text("new resource\n")
            module.prepare(game, runtime)
            self.assertEqual((target / "alife.ltx").read_text(), "budget=12\n")
            self.assertFalse((target / "delete.ltx").exists())
            self.assertEqual((target / "new.ltx").read_text(), "new resource\n")
            self.assertEqual((runtime / ".native-updates/configs/alife.ltx").read_text(), "budget=10\n")
            module.prepare(game, runtime)
            self.assertIn("configs/alife.ltx", (runtime / "resource-update-conflicts.txt").read_text())
            self.assertEqual((runtime / "gamedata/scripts/_g.script").read_text().count("package.path ="), 1)
            self.assertEqual((target / "fonts.ltx").read_text().count("[hud_font_menu]"), 1)


class Fonts(unittest.TestCase):
    def test_only_a_base_without_a_menu_font_gets_arial(self):
        old = b"[font_default]\nname = RobotoCondensed\n[hud_font_di]:font_default\nname = Graffiti1CTT\n"
        new = old + b"[hud_font_menu]:hud_font_di\nname = RobotoCondensed\n"
        self.assertEqual(module.native_content("configs/fonts.ltx", new), new)
        fixed = module.native_content("configs/fonts.ltx", old)
        self.assertEqual(fixed.count(b"name = Arial\n"), 2)
        self.assertNotRegex(fixed, b"RobotoCondensed|Graffiti1CTT")
        self.assertEqual(fixed.count(b"[hud_font_menu]:hud_font_di\n"), 1)

    def test_font_copied_with_capitals_by_an_earlier_version_is_kept_in_lower_case(self):
        with tempfile.TemporaryDirectory() as tmp:
            game, runtime = Path(tmp) / "game", Path(tmp) / "runtime"
            for folder in ("configs", "shaders", "scripts", "fonts"):
                (game / "gamedata" / folder).mkdir(parents=True)
            fonts = runtime / "gamedata/fonts"
            fonts.mkdir(parents=True)
            key = "fonts/Graffiti1CTT.ttf"
            for root in (game, runtime):
                (root / "gamedata" / key).write_bytes(b"glyphs")
            state = {"source": module.digest(b"glyphs"), "output": module.digest(b"glyphs")}
            (runtime / ".native-resource-state.json").write_text(json.dumps({key: state}))
            for _ in range(2):
                module.prepare(game, runtime)
                self.assertEqual([f.name for f in fonts.iterdir()], ["graffiti1ctt.ttf"])
                self.assertEqual((fonts / "graffiti1ctt.ttf").read_bytes(), b"glyphs")
                self.assertEqual(json.loads((runtime / ".native-resource-state.json").read_text()), {key.lower(): state})
            self.assertEqual((runtime / "resource-update-conflicts.txt").read_text(), "")


class ShaderFixes(unittest.TestCase):
    def test_normal_of_models_without_skinning_is_fixed_once(self):
        for newline in (b"\r\n", b"\n"):
            with self.subTest(newline=newline):
                header = newline.join((b"struct v_model", b"{", b"#ifdef\tSKIN_0", b"\tin float3\tv_model_N;", b"#endif",
                                       b"#ifdef \tSKIN_0", b"\tin float2\tv_model_tc;", b"#endif", b"};", b""))
                fixed = module.native_content("shaders/gl/iostructs/v_model_skinned.h", header)
                self.assertEqual(fixed, header.replace(b"#ifdef\tSKIN_0", b"#if defined(SKIN_NONE) || defined(SKIN_0)"))
                self.assertEqual(module.native_content("shaders/gl/iostructs/v_model_skinned.h", fixed), fixed)


class FormerFolders(unittest.TestCase):
    def test_gw_eoc_settings_are_copied_to_the_former_folder(self):
        with tempfile.TemporaryDirectory() as tmp:
            game, runtime = Path(tmp) / "game", Path(tmp) / "runtime"
            for folder in ("configs", "shaders", "scripts", "fonts"):
                (game / "gamedata" / folder).mkdir(parents=True)
            current, former = "configs/plugins/gw_eoc/factions.ltx", "configs/misc/gw_eoc/factions.ltx"
            source, own = game / "gamedata" / current, game / "gamedata" / former
            result = lambda key: (runtime / "gamedata" / key).read_text()
            source.parent.mkdir(parents=True)
            for text in ("first\n", "patched\n"):
                source.write_text(text)
                module.prepare(game, runtime)
                self.assertEqual((result(current), result(former)), (text, text))
            # A file the game has there itself wins
            own.parent.mkdir(parents=True)
            own.write_text("own\n")
            module.prepare(game, runtime)
            self.assertEqual((result(current), result(former)), ("patched\n", "own\n"))
            source.unlink()
            own.unlink()
            module.prepare(game, runtime)
            self.assertFalse((runtime / "gamedata" / current).exists() or (runtime / "gamedata" / former).exists())
            self.assertEqual((runtime / "resource-update-conflicts.txt").read_text(), "")


if __name__ == "__main__":
    unittest.main()
