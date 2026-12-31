import { invoke } from "@tauri-apps/api/core";
import { join } from "@tauri-apps/api/path";

/** GWD Launcher Mac: built with VITE_GW_TARGET_OS=macos (the browser mock: `VITE_GW_TARGET_OS=macos npx vite --mode mock`). */
export const IS_MAC = import.meta.env.VITE_GW_TARGET_OS === "macos";

export const APP_NAME = IS_MAC ? "GWD Launcher Mac" : "GWD Launcher";

/** The settings, saves and logs of the player. On Mac they are in the prepared runtime, not in the folder of the game. */
export function appDataDir(installedPath: string): Promise<string> {
  return IS_MAC ? invoke<string>("mac_appdata_dir", { path: installedPath }) : join(installedPath, "appdata");
}
