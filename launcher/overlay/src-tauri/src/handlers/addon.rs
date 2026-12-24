use std::collections::HashMap;
use std::fs;
use std::io::{self, Read};
use std::path::{Component, Path, PathBuf};
use std::sync::Arc;

use serde::{Deserialize, Serialize};
use tauri::Manager;
use tokio::sync::Mutex;
use zip::ZipArchive;

use crate::configs::AppConfig::AppConfig;
use crate::handlers::process::resolve_version_for_launch;
use crate::service::game_tracker::GameTracker;
use crate::utils::hash::sha256_file;

const ADDON_ID: &str = "gw-zt";
const ADDON_DIR_NAME: &str = "zonetactics";
const ADDON_PREFIX: &str = "addons/zonetactics/";

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct AddonManifest {
  pub id: String,
  #[serde(default)]
  pub name: String,
  pub version: String,
  #[serde(default)]
  pub compat_gw_version: Option<String>,
  #[serde(default)]
  pub compat_gw_patches: Vec<String>,
  #[serde(default)]
  pub breaks_saves: bool,
  #[serde(default)]
  pub platform: Option<String>,
  #[serde(default)]
  pub entry_overlay: Option<String>,
  #[serde(default)]
  pub license: Option<String>,
  #[serde(default)]
  pub files_sha256: HashMap<String, String>,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct AddonStatus {
  pub installed: bool,
  pub enabled: bool,
  pub builtin: bool,
  pub version: Option<String>,
  pub name: Option<String>,
  pub platform: Option<String>,
  pub compat_gw_version: Option<String>,
  pub has_engine_binary: bool,
  pub addon_path: Option<String>,
  pub original_cop_detected: bool,
  pub original_cop_path: Option<String>,
}

fn current_platform_tag() -> &'static str {
  if cfg!(target_os = "windows") {
    "windows-x64"
  } else if cfg!(all(target_os = "macos", target_arch = "aarch64")) {
    "macos-arm64"
  } else if cfg!(target_os = "macos") {
    "macos-x64"
  } else {
    "linux"
  }
}

fn is_platform_compatible(platform: Option<&str>) -> bool {
  match platform.map(|s| s.trim().to_ascii_lowercase()) {
    None => true,
    Some(p) if p.is_empty() || p == "any" || p == "gamedata-only" => true,
    Some(p) => p == current_platform_tag(),
  }
}

fn is_safe_relative_path(raw: &str) -> bool {
  if raw.is_empty() || raw.starts_with('/') || raw.starts_with('\\') || raw.contains(':') {
    return false;
  }
  for comp in Path::new(raw).components() {
    match comp {
      Component::Normal(_) | Component::CurDir => {}
      _ => return false,
    }
  }
  true
}

fn normalize_zip_entry_name(name: &str) -> String {
  name.replace('\\', "/").trim_start_matches("./").to_string()
}

fn ci_find_child(dir: &Path, target_lower: &str) -> Option<PathBuf> {
  let entries = fs::read_dir(dir).ok()?;
  for entry in entries.flatten() {
    if entry.file_name().to_string_lossy().to_ascii_lowercase() == target_lower {
      return Some(entry.path());
    }
  }
  None
}

fn ci_file_nonempty(base: &Path, parts: &[&str]) -> bool {
  let mut cur = base.to_path_buf();
  for part in parts {
    let Some(next) = ci_find_child(&cur, &part.to_ascii_lowercase()) else {
      return false;
    };
    cur = next;
  }
  fs::metadata(&cur).map(|m| m.is_file() && m.len() > 0).unwrap_or(false)
}

fn ci_dir_exists(base: &Path, parts: &[&str]) -> bool {
  let mut cur = base.to_path_buf();
  for part in parts {
    let Some(next) = ci_find_child(&cur, &part.to_ascii_lowercase()) else {
      return false;
    };
    cur = next;
  }
  cur.is_dir()
}

fn has_nonempty_archive(dir: &Path) -> bool {
  let Ok(entries) = fs::read_dir(dir) else {
    return false;
  };
  for entry in entries.flatten() {
    let path = entry.path();
    if let Ok(meta) = fs::metadata(&path) {
      if meta.is_file() && meta.len() > 0 {
        let low = entry.file_name().to_string_lossy().to_ascii_lowercase();
        if low.contains(".db") || low.ends_with(".pack") {
          return true;
        }
      }
    }
  }
  false
}

pub(crate) fn is_valid_original_cop_dir(dir: &Path, gw_root: &Path) -> bool {
  if !dir.is_dir() {
    return false;
  }
  let Ok(cand_real) = fs::canonicalize(dir) else {
    return false;
  };
  if let Ok(gw_real) = fs::canonicalize(gw_root) {
    if cand_real == gw_real {
      return false;
    }
  }

  // Reject Global War / Call of Chernobyl folders
  if ci_file_nonempty(&cand_real, &["stalker-coc.exe"]) || ci_file_nonempty(&cand_real, &["openxray_plus.ltx"]) {
    return false;
  }
  if (ci_dir_exists(&cand_real, &["database", "maps"]) || ci_dir_exists(&cand_real, &["database", "config"]))
    && (ci_dir_exists(&cand_real, &["addons", "zonetactics"]) || ci_dir_exists(&cand_real, &["addons", "zt"]) || ci_dir_exists(&cand_real, &["addons", "alt_ai"]))
  {
    return false;
  }

  // Classic CoP
  if ci_file_nonempty(&cand_real, &["resources", "configs.db"]) && ci_file_nonempty(&cand_real, &["levels", "levels.db0"]) {
    return true;
  }
  if ci_file_nonempty(&cand_real, &["stalker-cop.exe"])
    && (ci_file_nonempty(&cand_real, &["resources", "configs.db"])
      || ci_file_nonempty(&cand_real, &["resources", "resources.db0"])
      || ci_file_nonempty(&cand_real, &["levels", "levels.db0"]))
  {
    return true;
  }

  // Enhanced Edition CoP
  let has_ee_exe = ci_file_nonempty(&cand_real, &["bin", "xrengine.exe"])
    || ci_file_nonempty(&cand_real, &["bin_x64", "xrengine.exe"])
    || ci_file_nonempty(&cand_real, &["stalker-cop.exe"]);
  if has_ee_exe && ci_file_nonempty(&cand_real, &["fsgame.ltx"]) {
    if let Some(res_dir) = ci_find_child(&cand_real, "resources") {
      if has_nonempty_archive(&res_dir) {
        return true;
      }
    }
    if has_nonempty_archive(&cand_real) {
      return true;
    }
  }

  false
}

#[cfg(target_os = "windows")]
fn check_windows_cop_registry() -> bool {
  use std::os::windows::process::CommandExt;
  const CREATE_NO_WINDOW: u32 = 0x0800_0000;

  let dword_checks: &[(&str, &str)] = &[
    (r"HKCU\Software\Valve\Steam\Apps\41700", "Installed"),
    (r"HKLM\SOFTWARE\WOW6432Node\Valve\Steam\Apps\41700", "Installed"),
    (r"HKLM\SOFTWARE\Valve\Steam\Apps\41700", "Installed"),
    (r"HKCU\Software\Valve\Steam\Apps\2427430", "Installed"),
    (r"HKLM\SOFTWARE\WOW6432Node\Valve\Steam\Apps\2427430", "Installed"),
    (r"HKLM\SOFTWARE\Valve\Steam\Apps\2427430", "Installed"),
  ];
  for (key, val) in dword_checks {
    if let Ok(out) = std::process::Command::new("reg")
      .args(["query", key, "/v", val])
      .creation_flags(CREATE_NO_WINDOW)
      .output()
    {
      if out.status.success() {
        let s = String::from_utf8_lossy(&out.stdout).to_ascii_lowercase();
        if s.contains("0x1") {
          return true;
        }
      }
    }
  }

  let present_checks: &[(&str, &str)] = &[
    (r"HKLM\SOFTWARE\WOW6432Node\Valve\Steam\Apps\41700", "directx"),
    (r"HKLM\SOFTWARE\Valve\Steam\Apps\41700", "directx"),
    (r"HKLM\SOFTWARE\WOW6432Node\Valve\Steam\Apps\2427430", "directx"),
    (r"HKLM\SOFTWARE\Valve\Steam\Apps\2427430", "directx"),
    (r"HKLM\SOFTWARE\WOW6432Node\GSC Game World\STALKER-COP", "installpath"),
    (r"HKLM\SOFTWARE\GSC Game World\STALKER-COP", "installpath"),
    (r"HKLM\SOFTWARE\WOW6432Node\GOG.com\Games\1207660583", "path"),
    (r"HKLM\SOFTWARE\GOG.com\Games\1207660583", "path"),
    (r"HKCU\SOFTWARE\GOG.com\Games\1207660583", "path"),
    (r"HKLM\SOFTWARE\WOW6432Node\GOG.com\Games\1207660583", "exe"),
    (r"HKLM\SOFTWARE\GOG.com\Games\1207660583", "exe"),
    (r"HKCU\SOFTWARE\GOG.com\Games\1207660583", "exe"),
    (r"HKLM\SOFTWARE\WOW6432Node\GOG.com\Games\1525093053", "path"),
    (r"HKLM\SOFTWARE\GOG.com\Games\1525093053", "path"),
    (r"HKCU\SOFTWARE\GOG.com\Games\1525093053", "path"),
    (r"HKLM\SOFTWARE\WOW6432Node\GOG.com\Games\1525093053", "exe"),
    (r"HKLM\SOFTWARE\GOG.com\Games\1525093053", "exe"),
    (r"HKCU\SOFTWARE\GOG.com\Games\1525093053", "exe"),
  ];
  for (key, val) in present_checks {
    if let Ok(out) = std::process::Command::new("reg")
      .args(["query", key, "/v", val])
      .creation_flags(CREATE_NO_WINDOW)
      .output()
    {
      if out.status.success() {
        return true;
      }
    }
  }
  false
}

#[cfg(not(target_os = "windows"))]
fn parse_vdf_values(content: &str, key_name: &str) -> Vec<String> {
  let needle = format!("\"{key_name}\"");
  let mut results = Vec::new();
  for line in content.lines() {
    let trimmed = line.trim();
    if let Some(rest) = trimmed.strip_prefix(&needle) {
      let rest = rest.trim_start();
      if let Some(after_open) = rest.strip_prefix('"') {
        if let Some(end) = after_open.find('"') {
          let val = after_open[..end].replace("\\\\", "\\");
          if !val.is_empty() {
            results.push(val);
          }
        }
      }
    }
  }
  results
}

#[cfg(not(target_os = "windows"))]
fn unix_cop_candidates() -> Vec<PathBuf> {
  let mut candidates = Vec::new();
  let Some(home) = std::env::var_os("HOME").map(PathBuf::from) else {
    return candidates;
  };

  let mut steam_libs = vec![home.join("Library/Application Support/Steam")];
  let vdf = steam_libs[0].join("steamapps/libraryfolders.vdf");
  if let Ok(content) = fs::read_to_string(&vdf) {
    for p in parse_vdf_values(&content, "path") {
      steam_libs.push(PathBuf::from(p));
    }
  }
  for lib in steam_libs {
    let sa = lib.join("steamapps");
    for appid in ["41700", "2427430"] {
      let acf = sa.join(format!("appmanifest_{appid}.acf"));
      if let Ok(content) = fs::read_to_string(&acf) {
        for installdir in parse_vdf_values(&content, "installdir") {
          candidates.push(sa.join("common").join(installdir));
        }
      }
    }
    candidates.push(sa.join("common/Stalker Call of Pripyat"));
    candidates.push(sa.join("common/S.T.A.L.K.E.R. Call of Prypiat - Enhanced Edition"));
  }

  for bottles_root in [
    home.join("Library/Application Support/CrossOver/Bottles"),
    home.join("Library/Containers/com.isaacmarovitz.Whisky/Bottles"),
  ] {
    let Ok(bottles) = fs::read_dir(&bottles_root) else {
      continue;
    };
    for bottle in bottles.flatten() {
      let dc = bottle.path().join("drive_c");
      for sub in [
        "Program Files (x86)/Steam/steamapps/common",
        "Program Files/Steam/steamapps/common",
        "GOG Games",
        "Program Files (x86)/GOG Galaxy/Games",
        "Program Files (x86)/GSC Game World",
        "Program Files/GSC Game World",
      ] {
        let base = dc.join(sub);
        let Ok(children) = fs::read_dir(&base) else {
          continue;
        };
        for child in children.flatten() {
          let p = child.path();
          if p.is_dir() {
            candidates.push(p);
          }
        }
      }
    }
  }

  if let Ok(children) = fs::read_dir(home.join("Games/Heroic")) {
    for child in children.flatten() {
      let p = child.path();
      if p.is_dir() {
        candidates.push(p);
      }
    }
  }

  candidates
}

pub(crate) fn detect_original_cop(saved_path: Option<&str>, gw_root: &Path) -> Option<String> {
  if let Some(p) = saved_path.map(str::trim).filter(|s| !s.is_empty()) {
    if is_valid_original_cop_dir(Path::new(p), gw_root) {
      return Some(p.to_string());
    }
  }

  if let Ok(env_dir) = std::env::var("GW_ORIGINAL_COP_DIR") {
    let trimmed = env_dir.trim();
    if !trimmed.is_empty() && is_valid_original_cop_dir(Path::new(trimmed), gw_root) {
      return Some(trimmed.to_string());
    }
  }

  #[cfg(target_os = "windows")]
  {
    if check_windows_cop_registry() {
      return Some("Windows Registry (S.T.A.L.K.E.R.: Call of Pripyat)".to_string());
    }
  }

  #[cfg(not(target_os = "windows"))]
  {
    for candidate in unix_cop_candidates() {
      if is_valid_original_cop_dir(&candidate, gw_root) {
        return Some(candidate.to_string_lossy().into_owned());
      }
    }
  }

  None
}

fn extract_lua_string_const(content: &str, name: &str) -> Option<String> {
  for line in content.lines() {
    let trimmed = line.trim();
    if let Some(rest) = trimmed.strip_prefix(name) {
      let rest = rest.trim_start();
      if let Some(rest) = rest.strip_prefix('=') {
        let rest = rest.trim_start();
        if let Some(after_quote) = rest.strip_prefix('"') {
          if let Some(end) = after_quote.find('"') {
            let val = after_quote[..end].trim();
            if !val.is_empty() {
              return Some(val.to_string());
            }
          }
        } else if let Some(after_quote) = rest.strip_prefix('\'') {
          if let Some(end) = after_quote.find('\'') {
            let val = after_quote[..end].trim();
            if !val.is_empty() {
              return Some(val.to_string());
            }
          }
        }
      }
    }
  }
  None
}

fn detect_builtin_zt(game_root: &Path) -> Option<(String, Option<String>)> {
  let script_path = game_root.join("gamedata/scripts/gw_zt_version.script");
  if !script_path.is_file() {
    return None;
  }
  let content = fs::read_to_string(&script_path).unwrap_or_default();
  let version = extract_lua_string_const(&content, "VERSION").unwrap_or_else(|| "1.0.0".to_string());
  let compat_gw_version = extract_lua_string_const(&content, "COMPAT_GW");
  Some((version, compat_gw_version))
}

fn read_addon_status(game_root: &Path, enabled: bool, saved_cop_path: Option<&str>) -> AddonStatus {
  let detected_cop = detect_original_cop(saved_cop_path, game_root);
  let original_cop_detected = detected_cop.is_some();
  let addon_dir = game_root.join("addons").join(ADDON_DIR_NAME);
  let manifest_path = addon_dir.join("addon.json");
  if !manifest_path.is_file() {
    if let Some((version, compat_gw_version)) = detect_builtin_zt(game_root) {
      return AddonStatus {
        installed: true,
        enabled: true,
        builtin: true,
        version: Some(version),
        name: Some("Zone Tactics".to_string()),
        platform: Some(current_platform_tag().to_string()),
        compat_gw_version,
        has_engine_binary: true,
        addon_path: Some(game_root.join("gamedata").to_string_lossy().into_owned()),
        original_cop_detected,
        original_cop_path: detected_cop,
      };
    }
    return AddonStatus {
      installed: false,
      enabled: false,
      builtin: false,
      version: None,
      name: None,
      platform: None,
      compat_gw_version: None,
      has_engine_binary: false,
      addon_path: None,
      original_cop_detected,
      original_cop_path: detected_cop,
    };
  }
  let manifest = fs::read_to_string(&manifest_path)
    .ok()
    .and_then(|s| serde_json::from_str::<AddonManifest>(&s).ok());
  let has_engine_binary = if cfg!(target_os = "windows") {
    addon_dir.join("bin/xrEngine.exe").is_file()
  } else {
    addon_dir.join("bin/xr_3da").is_file()
  };
  match manifest {
    Some(m) => AddonStatus {
      installed: true,
      enabled,
      builtin: false,
      version: Some(m.version),
      name: if m.name.is_empty() { None } else { Some(m.name) },
      platform: m.platform,
      compat_gw_version: m.compat_gw_version,
      has_engine_binary,
      addon_path: Some(addon_dir.to_string_lossy().into_owned()),
      original_cop_detected,
      original_cop_path: detected_cop,
    },
    None => AddonStatus {
      installed: false,
      enabled: false,
      builtin: false,
      version: None,
      name: None,
      platform: None,
      compat_gw_version: None,
      has_engine_binary,
      addon_path: Some(addon_dir.to_string_lossy().into_owned()),
      original_cop_detected,
      original_cop_path: detected_cop,
    },
  }
}

fn copy_dir_recursive_clear_first(target: &Path, staging: &Path) -> Result<(), String> {
  let backup = target.parent().unwrap_or(target).join(".zonetactics_old");
  if backup.exists() {
    fs::remove_dir_all(&backup).map_err(|e| format!("Failed to clean old addon backup: {e}"))?;
  }
  let had_existing = target.exists();
  if had_existing {
    fs::rename(target, &backup).map_err(|e| format!("Failed to stage existing addon: {e}"))?;
  }
  if let Err(e) = fs::rename(staging, target) {
    if had_existing {
      let _ = fs::rename(&backup, target);
    }
    return Err(format!("Failed to activate new addon: {e}"));
  }
  if backup.exists() {
    let _ = fs::remove_dir_all(&backup);
  }
  Ok(())
}

pub(crate) fn install_addon_zip_to(game_root: &Path, zip_path: &Path) -> Result<AddonManifest, String> {
  if !game_root.is_dir() {
    return Err(format!("Game directory not found: {}", game_root.display()));
  }
  let file = fs::File::open(zip_path).map_err(|e| format!("Cannot open addon archive: {e}"))?;
  let mut archive = ZipArchive::new(file).map_err(|e| format!("Invalid zip archive: {e}"))?;

  // Locate addon.json (either addons/zonetactics/addon.json or root addon.json).
  let mut manifest_raw: Option<String> = None;
  let mut root_layout = false;
  for i in 0..archive.len() {
    let mut entry = archive.by_index(i).map_err(|e| e.to_string())?;
    let norm = normalize_zip_entry_name(entry.name());
    if !is_safe_relative_path(&norm) {
      return Err(format!("Unsafe path in archive: {}", entry.name()));
    }
    if norm == "addons/zonetactics/addon.json" || norm == "addon.json" {
      if norm == "addon.json" {
        root_layout = true;
      }
      let mut buf = String::new();
      entry.read_to_string(&mut buf).map_err(|e| format!("Cannot read addon.json: {e}"))?;
      manifest_raw = Some(buf);
      break;
    }
  }

  let manifest_text = manifest_raw.ok_or_else(|| "addon.json not found in archive".to_string())?;
  let manifest: AddonManifest = serde_json::from_str(&manifest_text)
    .map_err(|e| format!("Invalid addon.json: {e}"))?;

  if manifest.id != ADDON_ID {
    return Err(format!("Unsupported addon id '{}' (expected '{}')", manifest.id, ADDON_ID));
  }
  if !is_platform_compatible(manifest.platform.as_deref()) {
    return Err(format!(
      "Addon platform '{}' does not match this system ('{}')",
      manifest.platform.as_deref().unwrap_or("unknown"),
      current_platform_tag()
    ));
  }

  // Validate every entry BEFORE touching disk. Zero files are ever written outside addons/zonetactics/.
  let mut plan: Vec<(usize, String)> = Vec::new();
  for i in 0..archive.len() {
    let entry = archive.by_index(i).map_err(|e| e.to_string())?;
    let norm = normalize_zip_entry_name(entry.name());
    if norm.is_empty()
      || norm == "addons"
      || norm == "addons/"
      || norm == "addons/zonetactics"
      || norm == "addons/zonetactics/"
    {
      continue;
    }
    if !is_safe_relative_path(&norm) {
      return Err(format!("Unsafe path in archive: {}", entry.name()));
    }
    if entry.is_dir() {
      if !root_layout && !norm.starts_with(ADDON_PREFIX) {
        return Err(format!("Refusing unexpected directory in archive: {norm}"));
      }
      continue;
    }
    if !root_layout {
      if norm.eq_ignore_ascii_case("README-INSTALL.txt") {
        // Convenience copy next to addons/ in the archive; skip so game root stays spotless.
        continue;
      }
      if let Some(rel) = norm.strip_prefix(ADDON_PREFIX) {
        if !rel.is_empty() {
          plan.push((i, rel.to_string()));
        }
      } else {
        return Err(format!("Refusing to extract path outside addons/zonetactics/: {norm}"));
      }
    } else {
      plan.push((i, norm));
    }
  }

  let addons_parent = game_root.join("addons");
  fs::create_dir_all(&addons_parent).map_err(|e| format!("Cannot create addons directory: {e}"))?;
  let staging = addons_parent.join(".zonetactics_staging");
  let target = addons_parent.join(ADDON_DIR_NAME);
  if staging.exists() {
    fs::remove_dir_all(&staging).map_err(|e| format!("Cannot clean staging directory: {e}"))?;
  }
  fs::create_dir_all(&staging).map_err(|e| format!("Cannot create staging directory: {e}"))?;

  let extract_result: Result<(), String> = (|| {
    for (idx, rel) in plan {
      let mut entry = archive.by_index(idx).map_err(|e| e.to_string())?;
      let out_path = staging.join(rel);
      if let Some(parent) = out_path.parent() {
        fs::create_dir_all(parent).map_err(|e| format!("Cannot create directory {}: {e}", parent.display()))?;
      }
      let mut out_file = fs::File::create(&out_path).map_err(|e| format!("Cannot create {}: {e}", out_path.display()))?;
      io::copy(&mut entry, &mut out_file).map_err(|e| format!("Cannot write {}: {e}", out_path.display()))?;
      #[cfg(unix)]
      {
        use std::os::unix::fs::PermissionsExt;
        let name_str = out_path.to_string_lossy();
        if name_str.ends_with("/bin/xr_3da") || name_str.ends_with(".command") {
          let mut perms = fs::metadata(&out_path).map_err(|e| e.to_string())?.permissions();
          perms.set_mode(0o755);
          fs::set_permissions(&out_path, perms).map_err(|e| e.to_string())?;
        }
      }
    }

    // Verify SHA-256 of every file listed in addon.json.
    for (rel, expected) in &manifest.files_sha256 {
      let norm_rel = normalize_zip_entry_name(rel);
      if !is_safe_relative_path(&norm_rel) {
        return Err(format!("Unsafe SHA-256 entry path: {rel}"));
      }
      let candidate = staging.join(&norm_rel);
      if !candidate.is_file() {
        return Err(format!("Missing file listed in addon.json: {norm_rel}"));
      }
      let actual = sha256_file(&candidate, None, None)
        .map_err(|e| format!("SHA-256 read error for {norm_rel}: {e}"))?;
      if !actual.eq_ignore_ascii_case(expected.trim()) {
        return Err(format!(
          "SHA-256 mismatch for {norm_rel}: got {actual}, expected {}",
          expected.trim()
        ));
      }
    }
    Ok(())
  })();

  if let Err(err) = extract_result {
    let _ = fs::remove_dir_all(&staging);
    return Err(err);
  }

  copy_dir_recursive_clear_first(&target, &staging)?;

  Ok(manifest)
}

pub(crate) fn remove_addon_dir(game_root: &Path) -> Result<(), String> {
  let addons_dir = game_root.join("addons");
  for sub in [ADDON_DIR_NAME, "zt", "alt_ai"] {
    let target = addons_dir.join(sub);
    if target.exists() {
      fs::remove_dir_all(&target).map_err(|e| format!("Failed to remove addon folder: {e}"))?;
    }
  }
  if addons_dir.is_dir() {
    if let Ok(mut it) = fs::read_dir(&addons_dir) {
      if it.next().is_none() {
        let _ = fs::remove_dir(&addons_dir);
      }
    }
  }
  Ok(())
}

async fn ensure_game_not_running(app: &tauri::AppHandle) -> Result<(), String> {
  if let Some(tracker) = app.try_state::<Arc<GameTracker>>() {
    if tracker.status().await.running {
      return Err("Close the game before modifying the Zone Tactics (ZT) addon.".to_string());
    }
  }
  Ok(())
}

#[tauri::command]
pub async fn get_addon_status(
  app_config: tauri::State<'_, Arc<Mutex<AppConfig>>>,
  versionName: Option<String>,
  useMain: Option<bool>,
) -> Result<AddonStatus, String> {
  let (installed_path, enabled, saved_cop) = {
    let cfg = app_config.lock().await;
    let ver = resolve_version_for_launch(&cfg, versionName.as_deref(), useMain.unwrap_or(false)).await?;
    (
      PathBuf::from(ver.installed_path),
      cfg.run_params.zt_enabled,
      cfg.run_params.original_cop_path.clone(),
    )
  };
  Ok(read_addon_status(&installed_path, enabled, saved_cop.as_deref()))
}

#[tauri::command]
pub async fn set_original_cop_path(
  app: tauri::AppHandle,
  app_config: tauri::State<'_, Arc<Mutex<AppConfig>>>,
  copPath: String,
  versionName: Option<String>,
  useMain: Option<bool>,
) -> Result<AddonStatus, String> {
  ensure_game_not_running(&app).await?;
  let trimmed = copPath.trim().to_string();
  let (game_root, enabled) = {
    let cfg = app_config.lock().await;
    let ver = resolve_version_for_launch(&cfg, versionName.as_deref(), useMain.unwrap_or(false)).await?;
    (PathBuf::from(ver.installed_path), cfg.run_params.zt_enabled)
  };
  if !is_valid_original_cop_dir(Path::new(&trimmed), &game_root) {
    return Err(
      "The selected folder does not look like an original S.T.A.L.K.E.R.: Call of Pripyat installation (expected resources/configs.db + levels/levels.db0 or Enhanced Edition files, and not the Global War folder)."
        .to_string(),
    );
  }
  let mut cfg = app_config.lock().await;
  cfg.run_params.original_cop_path = Some(trimmed.clone());
  cfg.save().map_err(|e| e.to_string())?;
  Ok(read_addon_status(&game_root, enabled, Some(&trimmed)))
}

#[tauri::command]
pub async fn set_zt_enabled(
  app: tauri::AppHandle,
  app_config: tauri::State<'_, Arc<Mutex<AppConfig>>>,
  enabled: bool,
) -> Result<bool, String> {
  ensure_game_not_running(&app).await?;
  let mut cfg = app_config.lock().await;
  cfg.run_params.zt_enabled = enabled;
  cfg.save().map_err(|e| e.to_string())?;
  Ok(enabled)
}

#[tauri::command]
pub async fn install_addon_from_zip(
  app: tauri::AppHandle,
  app_config: tauri::State<'_, Arc<Mutex<AppConfig>>>,
  zipPath: String,
  versionName: Option<String>,
  useMain: Option<bool>,
) -> Result<AddonStatus, String> {
  ensure_game_not_running(&app).await?;
  let game_root = {
    let cfg = app_config.lock().await;
    let ver = resolve_version_for_launch(&cfg, versionName.as_deref(), useMain.unwrap_or(false)).await?;
    PathBuf::from(ver.installed_path)
  };
  let zip_path = PathBuf::from(zipPath);
  let root_for_task = game_root.clone();
  tauri::async_runtime::spawn_blocking(move || install_addon_zip_to(&root_for_task, &zip_path))
    .await
    .map_err(|e| e.to_string())??;

  let mut cfg = app_config.lock().await;
  cfg.run_params.zt_enabled = true;
  let saved_cop = cfg.run_params.original_cop_path.clone();
  cfg.save().map_err(|e| e.to_string())?;
  Ok(read_addon_status(&game_root, true, saved_cop.as_deref()))
}

#[tauri::command]
pub async fn remove_addon(
  app: tauri::AppHandle,
  app_config: tauri::State<'_, Arc<Mutex<AppConfig>>>,
  versionName: Option<String>,
  useMain: Option<bool>,
) -> Result<AddonStatus, String> {
  ensure_game_not_running(&app).await?;
  let game_root = {
    let cfg = app_config.lock().await;
    let ver = resolve_version_for_launch(&cfg, versionName.as_deref(), useMain.unwrap_or(false)).await?;
    PathBuf::from(ver.installed_path)
  };
  let root_for_task = game_root.clone();
  tauri::async_runtime::spawn_blocking(move || remove_addon_dir(&root_for_task))
    .await
    .map_err(|e| e.to_string())??;

  let mut cfg = app_config.lock().await;
  cfg.run_params.zt_enabled = false;
  let saved_cop = cfg.run_params.original_cop_path.clone();
  cfg.save().map_err(|e| e.to_string())?;
  Ok(read_addon_status(&game_root, false, saved_cop.as_deref()))
}

#[cfg(test)]
mod tests {
  use super::*;
  use sha2::{Digest, Sha256};
  use std::io::Write;
  use zip::write::SimpleFileOptions;
  use zip::ZipWriter;

  fn temp_dir(label: &str) -> PathBuf {
    let p = std::env::temp_dir().join(format!("gw_addon_test_{}_{}", label, uuid::Uuid::new_v4()));
    fs::create_dir_all(&p).unwrap();
    p
  }

  fn sha_hex(data: &[u8]) -> String {
    let mut h = Sha256::new();
    h.update(data);
    crate::utils::hash::hex_lower(&h.finalize())
  }

  fn write_zip(path: &Path, entries: &[(&str, &[u8])]) {
    let f = fs::File::create(path).unwrap();
    let mut z = ZipWriter::new(f);
    let opts = SimpleFileOptions::default();
    for (name, data) in entries {
      z.start_file(*name, opts).unwrap();
      z.write_all(data).unwrap();
    }
    z.finish().unwrap();
  }

  #[test]
  fn valid_install_verifies_sha_and_remove_preserves_vanilla() {
    let game = temp_dir("valid");
    let vanilla_dir = game.join("gamedata/scripts");
    fs::create_dir_all(&vanilla_dir).unwrap();
    fs::write(vanilla_dir.join("vanilla.script"), b"-- untouched").unwrap();

    let script_bytes = b"VERSION = '1.0.0'";
    let license_bytes = b"MIT License";
    let third_party_bytes = b"Third-Party Licenses";
    let patch_notes_bytes = b"# Patch Notes";
    let dev_guide_bytes = b"# Developer Guide";
    let bat_bytes = b"@echo off\r\n";
    let readme_bytes = b"Install instructions";
    let manifest = serde_json::json!({
      "id": "gw-zt",
      "name": "Zone Tactics",
      "version": "1.0.0",
      "platform": "any",
      "files_sha256": {
        "gamedata/scripts/gw_zt_version.script": sha_hex(script_bytes),
        "LICENSE": sha_hex(license_bytes),
        "THIRD-PARTY-LICENSES.txt": sha_hex(third_party_bytes),
        "PATCH-NOTES.md": sha_hex(patch_notes_bytes),
        "DEVELOPER-GUIDE.md": sha_hex(dev_guide_bytes),
        "README-INSTALL.txt": sha_hex(readme_bytes),
        "Start-ZT.bat": sha_hex(bat_bytes)
      }
    });
    let zip_path = game.join("addon.zip");
    write_zip(
      &zip_path,
      &[
        ("README-INSTALL.txt", readme_bytes),
        ("addons/zonetactics/addon.json", manifest.to_string().as_bytes()),
        ("addons/zonetactics/gamedata/scripts/gw_zt_version.script", script_bytes),
        ("addons/zonetactics/LICENSE", license_bytes),
        ("addons/zonetactics/THIRD-PARTY-LICENSES.txt", third_party_bytes),
        ("addons/zonetactics/PATCH-NOTES.md", patch_notes_bytes),
        ("addons/zonetactics/DEVELOPER-GUIDE.md", dev_guide_bytes),
        ("addons/zonetactics/README-INSTALL.txt", readme_bytes),
        ("addons/zonetactics/Start-ZT.bat", bat_bytes),
      ],
    );

    let installed = install_addon_zip_to(&game, &zip_path).unwrap();
    assert_eq!(installed.version, "1.0.0");
    assert!(game.join("addons/zonetactics/gamedata/scripts/gw_zt_version.script").is_file());
    assert!(game.join("addons/zonetactics/LICENSE").is_file());
    assert!(game.join("addons/zonetactics/THIRD-PARTY-LICENSES.txt").is_file());
    assert!(game.join("addons/zonetactics/PATCH-NOTES.md").is_file());
    assert!(game.join("addons/zonetactics/DEVELOPER-GUIDE.md").is_file());
    assert!(game.join("addons/zonetactics/README-INSTALL.txt").is_file());
    assert!(game.join("addons/zonetactics/Start-ZT.bat").is_file());
    // Zero files written to the Global War root
    assert!(!game.join("README-INSTALL.txt").exists());
    assert!(!game.join("PATCH-NOTES.md").exists());
    assert!(!game.join("DEVELOPER-GUIDE.md").exists());
    assert!(!game.join("LICENSE").exists());
    assert!(!game.join("THIRD-PARTY-LICENSES.txt").exists());
    assert!(!game.join("Start-ZT.bat").exists());

    remove_addon_dir(&game).unwrap();
    assert!(!game.join("addons/zonetactics").exists());
    assert!(!game.join("addons").exists());
    assert_eq!(fs::read(vanilla_dir.join("vanilla.script")).unwrap(), b"-- untouched");
    let _ = fs::remove_dir_all(&game);
  }

  #[test]
  fn sha256_mismatch_is_rejected() {
    let game = temp_dir("bad_sha");
    let manifest = serde_json::json!({
      "id": "gw-zt",
      "version": "1.0.0",
      "platform": "any",
      "files_sha256": {
        "gamedata/scripts/a.script": "0000000000000000000000000000000000000000000000000000000000000000"
      }
    });
    let zip_path = game.join("addon.zip");
    write_zip(
      &zip_path,
      &[
        ("addons/zonetactics/addon.json", manifest.to_string().as_bytes()),
        ("addons/zonetactics/gamedata/scripts/a.script", b"tampered"),
      ],
    );
    let err = install_addon_zip_to(&game, &zip_path).unwrap_err();
    assert!(err.contains("SHA-256 mismatch"), "unexpected err: {err}");
    assert!(!game.join("addons/zonetactics").exists());
    let _ = fs::remove_dir_all(&game);
  }

  #[test]
  fn zip_slip_and_vanilla_overwrite_are_rejected() {
    let game = temp_dir("slip");
    let manifest = serde_json::json!({
      "id": "gw-zt",
      "version": "1.0.0",
      "platform": "any",
      "files_sha256": {}
    });

    let z1 = game.join("evil1.zip");
    write_zip(
      &z1,
      &[
        ("addons/zonetactics/addon.json", manifest.to_string().as_bytes()),
        ("gamedata/evil.script", b"bad"),
      ],
    );
    assert!(install_addon_zip_to(&game, &z1).is_err());

    let z2 = game.join("evil2.zip");
    write_zip(
      &z2,
      &[
        ("addons/zonetactics/addon.json", manifest.to_string().as_bytes()),
        ("../escape.txt", b"bad"),
      ],
    );
    assert!(install_addon_zip_to(&game, &z2).is_err());

    let z3 = game.join("evil3.zip");
    write_zip(
      &z3,
      &[
        ("addons/zonetactics/addon.json", manifest.to_string().as_bytes()),
        ("Start-ZT.bat", b"no root writes"),
      ],
    );
    assert!(install_addon_zip_to(&game, &z3).is_err());
    let _ = fs::remove_dir_all(&game);
  }

  #[test]
  fn wrong_platform_is_rejected() {
    let game = temp_dir("platform");
    let wrong = if cfg!(target_os = "windows") { "macos-arm64" } else { "windows-x64" };
    let manifest = serde_json::json!({
      "id": "gw-zt",
      "version": "1.0.0",
      "platform": wrong,
      "files_sha256": {}
    });
    let zip_path = game.join("addon.zip");
    write_zip(&zip_path, &[("addons/zonetactics/addon.json", manifest.to_string().as_bytes())]);
    let err = install_addon_zip_to(&game, &zip_path).unwrap_err();
    assert!(err.contains("does not match this system"), "unexpected err: {err}");
    let _ = fs::remove_dir_all(&game);
  }

  #[test]
  fn cop_validation_accepts_classic_and_enhanced_and_rejects_gw_and_empty() {
    let base = temp_dir("cop_check");
    let gw = base.join("gw");
    fs::create_dir_all(gw.join("database/maps")).unwrap();
    fs::create_dir_all(gw.join("addons/zonetactics")).unwrap();
    fs::write(gw.join("Stalker-CoC.exe"), b"stub").unwrap();

    // Global War itself must be rejected
    assert!(!is_valid_original_cop_dir(&gw, &gw));

    let gw_copy = base.join("gw_copy");
    fs::create_dir_all(gw_copy.join("database/maps")).unwrap();
    fs::create_dir_all(gw_copy.join("addons/zonetactics")).unwrap();
    fs::write(gw_copy.join("Stalker-CoC.exe"), b"stub").unwrap();
    assert!(!is_valid_original_cop_dir(&gw_copy, &gw));

    // Empty folder must be rejected
    let empty = base.join("empty");
    fs::create_dir_all(&empty).unwrap();
    assert!(!is_valid_original_cop_dir(&empty, &gw));

    // Classic CoP
    let classic = base.join("cop_classic");
    fs::create_dir_all(classic.join("resources")).unwrap();
    fs::create_dir_all(classic.join("levels")).unwrap();
    fs::write(classic.join("resources/configs.db"), b"db").unwrap();
    fs::write(classic.join("levels/levels.db0"), b"lvl").unwrap();
    assert!(is_valid_original_cop_dir(&classic, &gw));

    // Enhanced Edition CoP
    let ee = base.join("cop_ee");
    fs::create_dir_all(ee.join("bin_x64")).unwrap();
    fs::create_dir_all(ee.join("resources")).unwrap();
    fs::write(ee.join("bin_x64/xrEngine.exe"), b"exe").unwrap();
    fs::write(ee.join("fsgame.ltx"), b"fs").unwrap();
    fs::write(ee.join("resources/configs.db"), b"db").unwrap();
    assert!(is_valid_original_cop_dir(&ee, &gw));

    let _ = fs::remove_dir_all(&base);
  }

  #[test]
  fn builtin_zt_detected_when_version_script_present() {
    let game = temp_dir("builtin_zt");

    // (a) Absent script -> not installed, not builtin
    let s0 = read_addon_status(&game, false, None);
    assert!(!s0.installed);
    assert!(!s0.enabled);
    assert!(!s0.builtin);
    assert!(s0.version.is_none());

    // (b) gamedata/scripts/gw_zt_version.script present -> builtin detected
    let scripts_dir = game.join("gamedata/scripts");
    fs::create_dir_all(&scripts_dir).unwrap();
    fs::write(
      scripts_dir.join("gw_zt_version.script"),
      b"ADDON_ID = \"gw-zt\"\nVERSION = \"1.0.0\"\nCOMPAT_GW = \"0.5.5\"\n",
    )
    .unwrap();
    let s1 = read_addon_status(&game, false, None);
    assert!(s1.installed);
    assert!(s1.enabled);
    assert!(s1.builtin);
    assert_eq!(s1.version.as_deref(), Some("1.0.0"));
    assert_eq!(s1.compat_gw_version.as_deref(), Some("0.5.5"));
    assert!(s1.has_engine_binary);

    // (c) Zip-installed addon.json present alongside script -> takes precedence, builtin = false
    let addon_dir = game.join("addons/zonetactics");
    fs::create_dir_all(&addon_dir).unwrap();
    let manifest = serde_json::json!({
      "id": "gw-zt",
      "name": "Zone Tactics",
      "version": "1.2.3",
      "platform": "any",
      "files_sha256": {}
    });
    fs::write(addon_dir.join("addon.json"), manifest.to_string()).unwrap();
    let s2 = read_addon_status(&game, false, None);
    assert!(s2.installed);
    assert!(!s2.enabled);
    assert!(!s2.builtin);
    assert_eq!(s2.version.as_deref(), Some("1.2.3"));

    let _ = fs::remove_dir_all(&game);
  }
}
