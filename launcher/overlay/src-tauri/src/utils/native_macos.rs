//! Runtime bridge used by the local macOS app bundle.
use std::path::{Path, PathBuf};
use tauri::Manager;

pub fn runtime_root(installed: &Path) -> Result<PathBuf, String> {
  use std::io::Write;
  use std::process::{Command, Stdio};
  let installed = installed.canonicalize().map_err(|e| e.to_string())?;
  let mut child = Command::new("/usr/bin/cksum").stdin(Stdio::piped()).stdout(Stdio::piped())
    .spawn().map_err(|e| e.to_string())?;
  child.stdin.take().ok_or("Cannot open cksum input")?.write_all(installed.to_string_lossy().as_bytes()).map_err(|e| e.to_string())?;
  let output = child.wait_with_output().map_err(|e| e.to_string())?;
  if !output.status.success() { return Err("Cannot identify native runtime".into()); }
  let checksum = String::from_utf8_lossy(&output.stdout).split_whitespace().next().ok_or("Missing runtime checksum")?.to_string();
  let uid = Command::new("/usr/bin/id").arg("-u").output().map_err(|e| e.to_string())?;
  let uid = String::from_utf8_lossy(&uid.stdout).trim().to_string();
  Ok(PathBuf::from(format!("/Users/Shared/GlobalWarNative-{uid}")).join(checksum))
}

pub fn prepare_runtime(app: &tauri::AppHandle, installed: &Path) -> Result<PathBuf, String> {
  let kit = app.path().resolve("native", tauri::path::BaseDirectory::Resource).map_err(|e| e.to_string())?;
  let output = std::process::Command::new("/bin/bash")
    .arg(kit.join("prepare-runtime.sh"))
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
  let runtime = stdout.lines().rev().find_map(|line| line.strip_prefix("GW_NATIVE_RUNTIME="))
    .map(PathBuf::from).ok_or_else(|| "Runtime setup returned no location".to_string())?;
  if !runtime.join("bin/xr_3da").is_file() || !runtime.join("fsgame.ltx").is_file() {
    return Err(format!("Incomplete native runtime: {}", runtime.display()));
  }
  Ok(runtime)
}

pub fn ensure_addon_link(runtime: &Path, addon_dir: &Path) -> Result<(), String> {
  use std::os::unix::fs::symlink;
  let link_path = runtime.join("addon_zt");
  let target = addon_dir.canonicalize().map_err(|e| format!("Cannot resolve addon directory: {e}"))?;
  if let Ok(meta) = std::fs::symlink_metadata(&link_path) {
    if meta.file_type().is_symlink() {
      if let Ok(existing) = std::fs::read_link(&link_path) {
        if existing == target {
          return Ok(());
        }
      }
      std::fs::remove_file(&link_path).map_err(|e| format!("Cannot replace addon symlink: {e}"))?;
    } else {
      return Err(format!("Unexpected non-symlink at {}", link_path.display()));
    }
  }
  symlink(&target, &link_path).map_err(|e| format!("Cannot create addon symlink: {e}"))?;
  Ok(())
}

pub fn sync_addon_binary(src: &Path, dst: &Path) -> Result<(), String> {
  use std::os::unix::fs::PermissionsExt;
  let src_meta = std::fs::metadata(src).map_err(|e| format!("Cannot read addon binary: {e}"))?;
  let needs_copy = match std::fs::metadata(dst) {
    Ok(dst_meta) => {
      dst_meta.len() != src_meta.len()
        || dst_meta.modified().ok() != src_meta.modified().ok()
    }
    Err(_) => true,
  };
  if needs_copy {
    if let Some(parent) = dst.parent() {
      std::fs::create_dir_all(parent).map_err(|e| e.to_string())?;
    }
    std::fs::copy(src, dst).map_err(|e| format!("Cannot copy addon binary: {e}"))?;
    let mut perms = std::fs::metadata(dst).map_err(|e| e.to_string())?.permissions();
    perms.set_mode(0o755);
    std::fs::set_permissions(dst, perms).map_err(|e| e.to_string())?;
  }
  Ok(())
}

pub fn import_game_from_environment(config: &mut crate::configs::AppConfig::AppConfig) {
  use crate::configs::AppConfig::{RenderType, Version};
  config.run_params.render = RenderType::RendererRgl;
  let discovered = std::env::current_exe().ok().and_then(|exe|
    exe.ancestors().find(|dir| dir.join("gamedata/configs").is_dir()).map(Path::to_path_buf));
  let Some(path) = std::env::var_os("GW_MACOS_GAME_ROOT").map(PathBuf::from).or(discovered) else { return };
  if !path.join("gamedata/configs").is_dir() || !path.join("fsgame.ltx").is_file() { return; }
  let key = "global-war-macos-local".to_string();
  if config.installed_versions.contains_key(&key) { return; }
  let game = Version {
    id: 0, name: "Global War macOS (local)".to_string(), path: key.clone(),
    installed_path: path.to_string_lossy().into_owned(),
    engine_path: None, fsgame_path: None, userltx_path: None, exe_path: None,
    download_path: String::new(), installed_updates: vec![], is_local: true, manifest: None,
  };
  config.installed_versions.insert(key, game.clone());
  config.selected_version = Some(game.name.clone());
  // Preserve the player's current bindings and avoid an automatic quality preset.
  config.apply_key_profile = Some(false);
  config.run_params.apply_preset_on_launch = false;
  config.run_params.vid_mode = "1280x800 (60Hz)".to_string();
  config.run_params.windowed_mode = true;
  config.run_params.show_fps = false;
  config.run_params.check_spawner = false;
  let existing_ltx = runtime_root(&path)
    .ok()
    .map(|r| r.join("appdata/user.ltx"))
    .filter(|p| p.is_file())
    .or_else(|| {
      let local = path.join("appdata/user.ltx");
      local.is_file().then_some(local)
    });
  if let Some(ltx_path) = existing_ltx {
    if let Err(e) = crate::handlers::user_ltx::sync_run_params_from_ltx(&ltx_path, &mut config.run_params) {
      log::warn!("Cannot sync existing user.ltx {:?} during local import: {e}", ltx_path);
    }
  }
  if let Err(e) = config.save() { log::warn!("Cannot save local native game import: {e}"); }
}

pub fn game_bundle(app: &tauri::AppHandle, engine: &Path) -> Result<PathBuf, String> {
  let resources = app.path().resource_dir().map_err(|e| e.to_string())?;
  let output = std::process::Command::new("/usr/bin/python3")
    .arg(resources.join("native/game-bundle.py"))
    .arg(engine)
    .arg(resources.join("icon.icns"))
    .output().map_err(|e| e.to_string())?;
  if !output.status.success() {
    return Err(format!("Cannot prepare Global War.app: {}", String::from_utf8_lossy(&output.stderr)));
  }
  Ok(PathBuf::from(String::from_utf8_lossy(&output.stdout).trim()))
}
