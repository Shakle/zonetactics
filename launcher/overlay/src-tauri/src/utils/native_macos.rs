//! GWD Launcher Mac: the game does not run from its own folder. A prepared runtime folder holds the Mac engine, copies
//! of the configs, scripts, shaders and fonts with the Mac fixes, the settings and the saves; the large resources are
//! links to the game folder. See `macos-native/macos-common.sh` in the addon repository.
use std::path::{Path, PathBuf};
use std::process::Command;
use std::sync::OnceLock;

use tauri::Manager;

use crate::configs::AppConfig::{AppConfig, RenderType, Version, VersionOrigin};
use crate::utils::engine::{EngineDirState, read_engine_state};

/// The files a game folder needs in `macos-native` to bring its own engine and preparation.
const KIT_FILES: [&str; 5] = [
  "macos-common.sh",
  "prepare-resources.py",
  "fsgame-macos.ltx",
  "user-macos.seed.ltx",
  "prebuilt/bin/xr_3da",
];
const LOCAL_GAME_KEY: &str = "global-war-macos-local";
const LOCAL_GAME_NAME: &str = "Global War macOS";
/// The name earlier launchers gave to that game.
const OLD_LOCAL_GAME_NAME: &str = "Global War macOS (local)";
/// Path and name of the release in the index. It is the only one with patches, so the markers of patches tell it: then
/// the launcher offers the next patches and knows the official addons.
const PATCHED_RELEASE: (&str, &str) = ("Global-War-Dev", "Global War Dev");

/// POSIX `cksum`: the runtime folder is named by it (`gw_set_paths` of macos-common.sh).
fn cksum(data: &[u8]) -> u32 {
  let mut crc = 0u32;
  let mut feed = |byte: u8| {
    crc ^= u32::from(byte) << 24;
    for _ in 0..8 {
      crc = if crc & 0x8000_0000 != 0 { (crc << 1) ^ 0x04C1_1DB7 } else { crc << 1 };
    }
  };
  data.iter().copied().for_each(&mut feed);
  let mut len = data.len();
  while len > 0 {
    feed((len & 0xFF) as u8);
    len >>= 8;
  }
  !crc
}

fn runtime_base() -> Result<PathBuf, String> {
  static UID: OnceLock<Result<String, String>> = OnceLock::new();
  let uid = UID
    .get_or_init(|| {
      let output = Command::new("/usr/bin/id").arg("-u").output().map_err(|e| e.to_string())?;
      Ok(String::from_utf8_lossy(&output.stdout).trim().to_string())
    })
    .clone()?;
  Ok(PathBuf::from(format!("/Users/Shared/GlobalWarNative-{uid}")))
}

/// The runtime folder of a game (it may not exist before the first launch). Fails when the game folder is not reachable
/// (the disk is not connected).
pub fn runtime_root(installed: &Path) -> Result<PathBuf, String> {
  let installed = installed.canonicalize().map_err(|e| format!("{}: {e}", installed.display()))?;
  Ok(runtime_base()?.join(cksum(installed.to_string_lossy().as_bytes()).to_string()))
}

/// The engine the game of `installed` runs on.
pub fn engine_exe(runtime: &Path) -> PathBuf {
  runtime.join("bin/xr_3da")
}

/// A game folder without a Mac engine is playable too: the engine comes with the launcher or `macos-native`.
pub fn has_game_resources(dir: &Path) -> bool {
  dir.join("gamedata/configs").is_dir() && dir.join("fsgame.ltx").is_file()
}

/// `<runtime>/addons` leads to `<game>/addons`: the official addons of a patch are unpacked there, and the location
/// packs take gigabytes. The engine and the launcher read the addons of the runtime. Also before the first launch, so an
/// addon installed then is not left in a folder of its own.
pub fn link_addons(installed: &Path) -> Result<(), String> {
  let installed = installed.canonicalize().map_err(|e| format!("{}: {e}", installed.display()))?;
  let runtime = runtime_root(&installed)?;
  link_addons_at(&installed, &runtime)
}

fn link_addons_at(installed: &Path, runtime: &Path) -> Result<(), String> {
  // The pages of the launcher ask for it at the same time
  static LINKING: std::sync::Mutex<()> = std::sync::Mutex::new(());
  let _one = crate::utils::locks::lock(&LINKING);
  let io = |path: &Path, e: std::io::Error| format!("{}: {e}", path.display());
  let target = installed.join("addons");
  let link = runtime.join("addons");
  match std::fs::symlink_metadata(&link) {
    Ok(meta) if meta.file_type().is_symlink() => {
      if std::fs::read_link(&link).is_ok_and(|to| to == target) && target.is_dir() {
        return Ok(());
      }
    }
    // A folder with addons of its own keeps working, only an empty one is replaced
    Ok(meta) if meta.is_dir() && std::fs::read_dir(&link).is_ok_and(|mut d| d.next().is_none()) => {}
    Ok(_) => {
      log::warn!("macos: {} is not a link to the game folder, left as is", link.display());
      return Ok(());
    }
    Err(_) => {}
  }
  std::fs::create_dir_all(&target).map_err(|e| io(&target, e))?;
  if let Some(base) = runtime.parent() {
    std::fs::create_dir_all(base).map_err(|e| io(base, e))?;
    #[cfg(unix)]
    {
      use std::os::unix::fs::PermissionsExt;
      std::fs::set_permissions(base, std::fs::Permissions::from_mode(0o700)).map_err(|e| io(base, e))?;
    }
  }
  std::fs::create_dir_all(runtime).map_err(|e| io(runtime, e))?;
  if let Ok(meta) = std::fs::symlink_metadata(&link) {
    let removed = if meta.is_dir() { std::fs::remove_dir(&link) } else { std::fs::remove_file(&link) };
    removed.map_err(|e| io(&link, e))?;
  }
  #[cfg(unix)]
  std::os::unix::fs::symlink(&target, &link).map_err(|e| io(&link, e))?;
  Ok(())
}

/// The game folder was moved: its runtime (settings, saves, logs) is named by the path of the game, so it moves along.
/// The links to the old folder go away, the next launch makes them again. A runtime the new folder already has is left
/// alone, and the old one then stays where it was.
pub fn move_runtime(old: &Path, old_runtime: &Path, new: &Path) -> Result<(), String> {
  move_runtime_at(old, old_runtime, &runtime_root(new)?)
}

fn move_runtime_at(old: &Path, old_runtime: &Path, new_runtime: &Path) -> Result<(), String> {
  if !old_runtime.is_dir() || old_runtime == new_runtime {
    return Ok(());
  }
  if new_runtime.exists() {
    return Err(format!("{} already exists, {} is left as is", new_runtime.display(), old_runtime.display()));
  }
  std::fs::rename(old_runtime, new_runtime).map_err(|e| format!("{}: {e}", old_runtime.display()))?;
  for dir in [new_runtime.to_path_buf(), new_runtime.join("gamedata")] {
    let Ok(entries) = std::fs::read_dir(&dir) else { continue };
    for link in entries.flatten().map(|e| e.path()).filter(|p| p.is_symlink()) {
      if std::fs::read_link(&link).is_ok_and(|to| to.starts_with(old)) {
        std::fs::remove_file(&link).map_err(|e| format!("{}: {e}", link.display()))?;
      }
    }
  }
  Ok(())
}

/// The engine and the preparation of the game: its own `macos-native`, else the ones in the launcher. A game made for
/// another engine keeps running on it.
fn native_kit(installed: &Path, bundled: PathBuf) -> PathBuf {
  let own = installed.join("macos-native");
  if KIT_FILES.iter().all(|f| own.join(f).is_file()) { own } else { bundled }
}

pub fn prepare_runtime(app: &tauri::AppHandle, installed: &Path) -> Result<PathBuf, String> {
  let bundled = app.path().resolve("native", tauri::path::BaseDirectory::Resource).map_err(|e| e.to_string())?;
  let script = bundled.join("prepare-runtime.sh");
  let kit = native_kit(installed, bundled);
  log::info!("macos: runtime of {:?} from {:?}", installed, kit);
  // Before the script, which finds the link ready then: a page of the launcher cannot make it in the middle of the script
  if let Err(e) = link_addons(installed) {
    log::warn!("macos: the addons folder is not linked: {e}");
  }
  let output = Command::new("/bin/bash")
    .arg(script)
    .arg(installed)
    .arg(&kit)
    .output()
    .map_err(|e| format!("Cannot prepare native runtime: {e}"))?;
  let stdout = String::from_utf8_lossy(&output.stdout);
  let stderr = String::from_utf8_lossy(&output.stderr);
  log::info!("Native runtime setup:\n{stdout}");
  if !output.status.success() {
    return Err(format!("Native runtime setup failed ({}):\n{stdout}\n{stderr}", output.status));
  }
  let runtime = stdout
    .lines()
    .rev()
    .find_map(|line| line.strip_prefix("GW_NATIVE_RUNTIME="))
    .map(PathBuf::from)
    .ok_or_else(|| "Runtime setup returned no location".to_string())?;
  if !engine_exe(&runtime).is_file() || !runtime.join("fsgame.ltx").is_file() {
    return Err(format!("Incomplete native runtime: {}", runtime.display()));
  }
  Ok(runtime)
}

/// The engine inside `Global War.app` of the runtime: the game has its own name and icon in the Dock.
pub fn game_bundle(app: &tauri::AppHandle, engine: &Path) -> Result<PathBuf, String> {
  let resources = app.path().resource_dir().map_err(|e| e.to_string())?;
  let output = Command::new("/usr/bin/python3")
    .arg(resources.join("native/game-bundle.py"))
    .arg(engine)
    .arg(resources.join("icon.icns"))
    .output()
    .map_err(|e| e.to_string())?;
  if !output.status.success() {
    return Err(format!("Cannot prepare Global War.app: {}", String::from_utf8_lossy(&output.stderr)));
  }
  Ok(PathBuf::from(String::from_utf8_lossy(&output.stdout).trim()))
}

/// `None` — no such line in the script.
fn script_constant(text: &str, name: &str) -> Option<String> {
  text.lines().find_map(|line| {
    let value = line.trim().strip_prefix(name)?.trim_start().strip_prefix('=')?.trim();
    let quote = value.chars().next().filter(|c| matches!(c, '"' | '\''))?;
    let value = &value[1..];
    Some(value[..value.find(quote)?].trim().to_string()).filter(|v| !v.is_empty())
  })
}

/// The version of Zone Tactics built into the gamedata of the game (not an addon of the manager).
pub fn builtin_zone_tactics(installed: &Path) -> Option<String> {
  let text = std::fs::read(installed.join("gamedata/scripts/gw_zt_version.script")).ok()?;
  let text = String::from_utf8_lossy(&text);
  script_constant(&text, "VERSION")
}

/// The folder of the engine the next launch of the game runs on, with its `gw_merge` and its state (`.gw_engine.json`;
/// without that file the Addons API is unknown: such an engine takes no addons).
pub fn engine_dir(app: &tauri::AppHandle, installed: &Path) -> Option<PathBuf> {
  let bundled = app.path().resolve("native", tauri::path::BaseDirectory::Resource).ok()?;
  Some(kit_engine_dir(installed, bundled))
}

fn kit_engine_dir(installed: &Path, bundled: PathBuf) -> PathBuf {
  native_kit(installed, bundled).join("prebuilt/bin")
}

/// Global War publishes no engine for Mac: a patch is installed without its engine step and the game stays on our
/// build. `Some` is the version of that build when the patch was made for a newer one ("" — a build without a
/// version, older than the addon manager).
pub fn engine_older_than(app: &tauri::AppHandle, installed: &Path, wanted: &str) -> Option<String> {
  older_engine(engine_dir(app, installed).and_then(|dir| read_engine_state(&dir)).as_ref(), wanted)
}

fn older_engine(own: Option<&EngineDirState>, wanted: &str) -> Option<String> {
  let parse = |s: &str| semver::Version::parse(s.trim().trim_start_matches(['v', 'V'])).ok();
  let wanted = parse(wanted)?;
  let Some(own) = own else { return Some(String::new()) };
  // A build named by its commit cannot be compared
  (parse(&own.version)? < wanted).then(|| own.version.clone())
}

/// The version of Zone Tactics built into the game, for the Addons page.
#[tauri::command]
#[allow(non_snake_case)]
pub async fn mac_builtin_zone_tactics(
  app_config: tauri::State<'_, std::sync::Arc<tokio::sync::Mutex<AppConfig>>>,
  versionName: Option<String>,
) -> Result<Option<String>, String> {
  let (version, _, _) = crate::handlers::slots::resolve_version_layout(&app_config, versionName.as_deref()).await?;
  Ok(builtin_zone_tactics(Path::new(&version.installed_path)))
}

/// The folder of the settings, saves and logs of the game installed at `path`.
#[tauri::command]
pub async fn mac_appdata_dir(path: String) -> Result<String, String> {
  let appdata = crate::service::addon_slots::app_data_dir(&runtime_root(Path::new(&path))?);
  Ok(appdata.to_string_lossy().into_owned())
}

fn release_of(dir: &Path) -> Option<(&'static str, &'static str)> {
  (!crate::utils::patch_markers::read_installed_patches(dir).is_empty()).then_some(PATCHED_RELEASE)
}

/// A build added from its folder with no marks of patches: Global War has no release of it, so there are no patches to
/// look for. `known_name`: the index of releases was read and does not have the name of the build.
pub fn without_release(version: &Version, known_name: bool) -> bool {
  let own = version.path.starts_with(LOCAL_GAME_KEY) || (known_name && version.origin == VersionOrigin::Manual);
  own && release_of(Path::new(&version.installed_path)).is_none()
}

#[derive(serde::Serialize)]
pub struct GameFolder {
  /// The resources of the game are there.
  playable: bool,
  /// The name of the release it is an install of.
  release: Option<&'static str>,
}

/// What the player picked in the "add a version" dialog.
#[tauri::command]
pub async fn mac_inspect_game(path: String) -> GameFolder {
  let dir = Path::new(&path);
  GameFolder { playable: has_game_resources(dir), release: release_of(dir).map(|(_, name)| name) }
}

/// The key (the path of the release in the index) and the name of a game added by [`import_game_from_environment`].
fn imported_as(dir: &Path, taken: impl Fn(&str) -> bool) -> (String, String) {
  if let Some((key, name)) = release_of(dir).filter(|(key, name)| !taken(key) && !taken(name)) {
    return (key.to_string(), name.to_string());
  }
  let folder = dir.file_name().map(|n| n.to_string_lossy().replace(['-', '_'], " ")).unwrap_or_default();
  let names = [LOCAL_GAME_NAME.to_string(), folder.trim().to_string()];
  let numbered = (2..).map(|n| format!("{LOCAL_GAME_NAME} {n}"));
  let name = names.into_iter().chain(numbered).find(|n| !n.is_empty() && !taken(n)).unwrap();
  let key = if taken(LOCAL_GAME_KEY) {
    format!("{LOCAL_GAME_KEY}-{}", cksum(dir.to_string_lossy().as_bytes()))
  } else {
    LOCAL_GAME_KEY.to_string()
  };
  (key, name)
}

/// The game imported by an earlier launcher loses "(local)" in its name.
fn rename_local_game(config: &mut AppConfig) -> bool {
  let taken = |name: &str| config.installed_versions.iter().any(|(k, v)| k == name || v.name == name);
  if !taken(OLD_LOCAL_GAME_NAME) || taken(LOCAL_GAME_NAME) {
    return false;
  }
  for version in config.installed_versions.values_mut().filter(|v| v.name == OLD_LOCAL_GAME_NAME) {
    version.name = LOCAL_GAME_NAME.to_string();
  }
  if config.selected_version.as_deref() == Some(OLD_LOCAL_GAME_NAME) {
    config.selected_version = Some(LOCAL_GAME_NAME.to_string());
  }
  if let Some(stats) = config.version_stats.remove(OLD_LOCAL_GAME_NAME) {
    config.version_stats.insert(LOCAL_GAME_NAME.to_string(), stats);
  }
  true
}

/// The launcher in the folder of the game (or started with `GW_MACOS_GAME_ROOT`) adds this game by itself.
pub fn import_game_from_environment(config: &mut AppConfig) {
  config.run_params.render = RenderType::RendererRgl;
  if rename_local_game(config) {
    if let Err(e) = config.save() {
      log::warn!("Cannot save the new name of the local game: {e}");
    }
  }
  let discovered = std::env::current_exe()
    .ok()
    .and_then(|exe| exe.ancestors().find(|dir| dir.join("gamedata/configs").is_dir()).map(Path::to_path_buf));
  let Some(path) = std::env::var_os("GW_MACOS_GAME_ROOT").map(PathBuf::from).or(discovered) else { return };
  if !has_game_resources(&path) || config.installed_versions.values().any(|v| Path::new(&v.installed_path) == path) {
    return;
  }
  let (key, name) = imported_as(&path, |s| config.installed_versions.iter().any(|(k, v)| k == s || v.name == s));
  let first_game = config.installed_versions.is_empty();
  let game = Version {
    name: name.clone(),
    path: key.clone(),
    installed_path: path.to_string_lossy().into_owned(),
    is_local: true,
    origin: VersionOrigin::Manual,
    ..Default::default()
  };
  config.installed_versions.insert(key, game);
  config.selected_version = Some(name);
  if first_game {
    // Preserve the player's current bindings and avoid an automatic quality preset.
    config.apply_key_profile = Some(false);
    config.run_params.apply_preset_on_launch = false;
    config.run_params.vid_mode = "1280x800 (60Hz)".to_string();
    config.run_params.windowed_mode = true;
    config.run_params.show_fps = false;
    config.run_params.check_spawner = false;
  }
  if let Err(e) = config.save() {
    log::warn!("Cannot save local native game import: {e}");
  }
}

#[cfg(test)]
mod tests {
  use super::*;

  fn temp(tag: &str) -> PathBuf {
    let root = std::env::temp_dir().join(format!("gw-native-macos-{}-{}", std::process::id(), tag));
    let _ = std::fs::remove_dir_all(&root);
    std::fs::create_dir_all(&root).unwrap();
    root.canonicalize().unwrap()
  }

  fn write(path: &Path, text: &str) {
    std::fs::create_dir_all(path.parent().unwrap()).unwrap();
    std::fs::write(path, text).unwrap();
  }

  #[test]
  fn cksum_is_the_posix_one() {
    assert_eq!(cksum(b"123456789"), 930766865);
    assert_eq!(cksum(b""), 4294967295);
    // The runtime of the installed game: a changed name would lose its saves
    assert_eq!(cksum("/Volumes/WD 512GB/Global-War-Mac".as_bytes()), 3490178010);
  }

  #[test]
  fn addons_of_the_runtime_lead_to_the_game_folder() {
    let root = temp("addons");
    let (game, runtime) = (root.join("game"), root.join("base/1"));
    std::fs::create_dir_all(&game).unwrap();
    // Before the first launch, then again
    link_addons_at(&game, &runtime).unwrap();
    link_addons_at(&game, &runtime).unwrap();
    write(&runtime.join("addons/mod_a/addon.ltx"), "[addon]\n");
    assert!(game.join("addons/mod_a/addon.ltx").is_file());

    // A link to another place is put right, an empty folder is replaced
    std::fs::remove_file(runtime.join("addons")).unwrap();
    std::os::unix::fs::symlink(root.join("gone"), runtime.join("addons")).unwrap();
    link_addons_at(&game, &runtime).unwrap();
    assert!(runtime.join("addons/mod_a/addon.ltx").is_file());
    std::fs::remove_file(runtime.join("addons")).unwrap();
    std::fs::create_dir(runtime.join("addons")).unwrap();
    link_addons_at(&game, &runtime).unwrap();
    assert!(runtime.join("addons/mod_a/addon.ltx").is_file());

    // A folder with addons is never touched
    std::fs::remove_file(runtime.join("addons")).unwrap();
    write(&runtime.join("addons/mod_b/addon.ltx"), "[addon]\n");
    link_addons_at(&game, &runtime).unwrap();
    assert!(runtime.join("addons/mod_b/addon.ltx").is_file() && !runtime.join("addons").is_symlink());
    let _ = std::fs::remove_dir_all(&root);
  }

  #[test]
  fn an_own_build_has_no_patches_to_look_for() {
    let game = temp("own-build");
    std::fs::create_dir_all(&game).unwrap();
    let version = |path: &str, origin| Version { path: path.into(), installed_path: game.to_string_lossy().into_owned(), origin, ..Default::default() };
    // The entry of an earlier launcher has no origin
    let earlier = version(LOCAL_GAME_KEY, VersionOrigin::Unknown);
    let by_hand = version("My build", VersionOrigin::Manual);
    let downloaded = version("Global-War-0.5.2", VersionOrigin::Catalog);
    assert!(without_release(&earlier, false) && without_release(&earlier, true));
    assert!(!without_release(&by_hand, false) && without_release(&by_hand, true));
    assert!(!without_release(&downloaded, true));
    write(&game.join("appdata/patches/2026.12.31-Dev.1.json"), r#"{"name":"2026.12.31-Dev.1"}"#);
    assert!(!without_release(&earlier, true) && !without_release(&by_hand, true));
    let _ = std::fs::remove_dir_all(&game);
  }

  #[test]
  fn pages_link_the_addons_at_the_same_time() {
    let root = temp("race");
    let (game, runtime) = (root.join("game"), root.join("base/runtime"));
    std::fs::create_dir_all(&game).unwrap();
    let done: Vec<_> = std::thread::scope(|s| {
      let all: Vec<_> = (0..16).map(|_| s.spawn(|| link_addons_at(&game, &runtime))).collect();
      all.into_iter().map(|t| t.join().unwrap()).collect()
    });
    assert!(done.iter().all(|r| r.is_ok()), "{done:?}");
    assert_eq!(std::fs::read_link(runtime.join("addons")).unwrap(), game.join("addons"));
    let _ = std::fs::remove_dir_all(&root);
  }

  #[test]
  fn the_runtime_moves_with_the_game() {
    let root = temp("move");
    let (old, from, to) = (root.join("old"), root.join("base/1"), root.join("base/2"));
    write(&old.join("gamedata/sounds/a.ogg"), "x");
    write(&from.join("appdata/savedgames/mine.scop"), "save");
    write(&from.join("gamedata/configs/system.ltx"), "x");
    link_addons_at(&old, &from).unwrap();
    std::os::unix::fs::symlink(old.join("gamedata/sounds"), from.join("gamedata/sounds")).unwrap();
    std::os::unix::fs::symlink(root.join("elsewhere"), from.join("gamedata/own")).unwrap();
    move_runtime_at(&old, &from, &to).unwrap();
    assert!(!from.exists() && to.join("appdata/savedgames/mine.scop").is_file() && to.join("gamedata/configs/system.ltx").is_file());
    assert!(!to.join("addons").is_symlink() && !to.join("gamedata/sounds").is_symlink());
    assert!(to.join("gamedata/own").is_symlink(), "a link of the player stays");
    assert!(old.join("gamedata/sounds/a.ogg").is_file());

    // Never over another runtime; nothing to move is no error
    write(&from.join("appdata/user.ltx"), "x");
    assert!(move_runtime_at(&old, &from, &to).is_err());
    assert!(from.join("appdata/user.ltx").is_file());
    move_runtime_at(&old, &root.join("base/3"), &root.join("base/4")).unwrap();
    let _ = std::fs::remove_dir_all(&root);
  }

  #[test]
  fn a_game_with_its_own_kit_keeps_its_engine() {
    let root = temp("kit");
    let (game, bundled) = (root.join("game"), root.join("launcher"));
    let state = |api: &str| format!(r#"{{"version":"b4f30e6","edition":"release","os":"macos","arch":"arm64","api_version":"{api}"}}"#);
    let api = || read_engine_state(&kit_engine_dir(&game, bundled.clone())).and_then(|s| s.api_version);
    write(&bundled.join("prebuilt/bin/.gw_engine.json"), &state("0.1.0"));
    for f in &KIT_FILES[..4] {
      write(&game.join("macos-native").join(f), "x");
    }
    // Without an engine it is no kit
    assert_eq!(api().as_deref(), Some("0.1.0"));
    // The engine of the game says nothing of the addons: it takes none, whatever the launcher brings
    write(&game.join("macos-native/prebuilt/bin/xr_3da"), "engine");
    assert_eq!(native_kit(&game, bundled.clone()), game.join("macos-native"));
    assert_eq!(api(), None);
    write(&game.join("macos-native/prebuilt/bin/.gw_engine.json"), &state("0.2.0"));
    assert_eq!(api().as_deref(), Some("0.2.0"));

    assert_eq!(builtin_zone_tactics(&game), None);
    write(&game.join("gamedata/scripts/gw_zt_version.script"), "ADDON_ID = \"gw-zt\"\nVERSION = \"1.0.6-patch1\"\nBASE_VERSION = \"1.0.6\"\n");
    assert_eq!(builtin_zone_tactics(&game).as_deref(), Some("1.0.6-patch1"));
    let _ = std::fs::remove_dir_all(&root);
  }

  #[test]
  fn an_imported_game_is_the_release_its_patches_tell() {
    let dir = temp("import").join("Global-War-Mac-New");
    let taken = |used: &'static [&'static str]| move |s: &str| used.contains(&s);
    std::fs::create_dir_all(dir.join("appdata/patches")).unwrap();
    // A fragment of a patch is no marker: such a game would be offered patches over its own scripts
    write(&dir.join("appdata/patches/0.5.5-patch2.faction_editor_patch.ltx"), "x");
    assert_eq!(imported_as(&dir, taken(&[])), (LOCAL_GAME_KEY.to_string(), "Global War macOS".to_string()));
    write(&dir.join("appdata/patches/2026.12.31-Dev.111241519.json"), r#"{"name":"2026.12.31-Dev.111241519","provider_id":"github","installed_at":"2026-12-31T15:00:00Z"}"#);
    assert_eq!(imported_as(&dir, taken(&[LOCAL_GAME_KEY])), ("Global-War-Dev".to_string(), "Global War Dev".to_string()));
    let (key, name) = imported_as(&dir, taken(&["Global-War-Dev", LOCAL_GAME_KEY]));
    assert!(key.starts_with("global-war-macos-local-") && name == "Global War macOS");
    let used = taken(&["Global-War-Dev", LOCAL_GAME_KEY, LOCAL_GAME_NAME]);
    assert_eq!(imported_as(&dir, used).1, "Global War Mac New");
    let used = taken(&["Global-War-Dev", LOCAL_GAME_KEY, LOCAL_GAME_NAME, "Global War Mac New"]);
    assert_eq!(imported_as(&dir, used).1, "Global War macOS 2");
    let _ = std::fs::remove_dir_all(dir.parent().unwrap());
  }

  #[test]
  fn the_local_game_loses_its_brackets_once() {
    let mut config: AppConfig = serde_json::from_str("{}").unwrap();
    config.installed_versions.insert(LOCAL_GAME_KEY.into(), Version { name: OLD_LOCAL_GAME_NAME.into(), ..Default::default() });
    config.selected_version = Some(OLD_LOCAL_GAME_NAME.into());
    config.stats_mut(OLD_LOCAL_GAME_NAME).installed_at = Some("2026-12-31".into());
    assert!(rename_local_game(&mut config));
    assert_eq!(config.installed_versions[LOCAL_GAME_KEY].name, "Global War macOS");
    assert_eq!(config.selected_version.as_deref(), Some("Global War macOS"));
    assert_eq!(config.version_stats["Global War macOS"].installed_at.as_deref(), Some("2026-12-31"));
    assert!(!config.version_stats.contains_key(OLD_LOCAL_GAME_NAME));
    assert!(!rename_local_game(&mut config));
  }

  #[test]
  fn a_patch_for_a_newer_engine_is_told() {
    let own = |version: &str| EngineDirState { version: version.into(), ..Default::default() };
    assert_eq!(older_engine(Some(&own("0.2.0")), "0.2.0"), None);
    assert_eq!(older_engine(Some(&own("0.2.0")), "0.1.9"), None);
    assert_eq!(older_engine(Some(&own("0.2.0")), "v0.3.0").as_deref(), Some("0.2.0"));
    assert_eq!(older_engine(None, "0.2.0").as_deref(), Some(""));
    assert_eq!(older_engine(Some(&own("b4f30e6")), "0.3.0"), None);
    assert_eq!(older_engine(Some(&own("0.2.0")), "gw-2025.11.1"), None);
  }

  #[test]
  fn script_constants() {
    let text = "NAME = \"Zone Tactics\"\nVERSION='1.0.6'\nLABEL = NAME .. VERSION\nEMPTY = \"\"\n";
    assert_eq!(script_constant(text, "VERSION").as_deref(), Some("1.0.6"));
    assert_eq!(script_constant(text, "LABEL"), None);
    assert_eq!(script_constant(text, "EMPTY"), None);
  }
}
