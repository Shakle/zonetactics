<script lang="ts">
  import { _ } from "svelte-i18n";
  import { invoke } from "@tauri-apps/api/core";
  import { open } from "@tauri-apps/plugin-dialog";
  import { ChevronUp, FolderArchive, Trash2, Crosshair } from "lucide-svelte";
  import { gameStatus } from "../store/main";
  import { mainVersion, selectedVersion } from "../store/upload";

  let expanded = $state(false);
  let container: HTMLDivElement;
  let trigger: HTMLButtonElement;
  let checking = $state(false);
  let status = $state<AddonStatus | null>(null);
  let busy = $state(false);
  let message = $state("");
  let isError = $state(false);

  let missingEngine = $derived(status?.installed && !status.builtin && !status.hasEngineBinary);
  let isActive = $derived(!!status?.installed && (!!status.builtin || status.enabled));
  let statusBadge = $derived(
    status?.installed
      ? status.builtin || status.enabled
        ? $_("app.addon.activeBadge")
        : $_("app.addon.inactiveBadge")
      : $_("app.addon.notInstalledBadge")
  );

  function dismiss(event: Event) {
    if (expanded && !container.contains(event.target as Node)) expanded = false;
  }

  function onKeydown(event: KeyboardEvent) {
    if (expanded && event.key === "Escape") {
      expanded = false;
      trigger.focus();
    }
  }

  function launchTarget(): { versionName: string | null; useMain: boolean } | null {
    if (!$mainVersion && !$selectedVersion) return null;
    const useMain = !!$mainVersion && $selectedVersion === $mainVersion.name;
    const versionName = useMain ? null : ($selectedVersion ?? null);
    if (!useMain && !versionName) return null;
    return { versionName, useMain };
  }

  // The main version can load after the selected one. Only show the latest result.
  $effect(() => {
    const target = launchTarget();
    status = null;
    message = "";
    isError = false;
    checking = !!target;
    if (!target) return;

    let cancelled = false;
    invoke<AddonStatus>("get_addon_status", target)
      .then((result) => {
        if (!cancelled) status = result;
      })
      .catch((e) => {
        if (cancelled) return;
        message = String(e);
        isError = true;
      })
      .finally(() => {
        if (!cancelled) checking = false;
      });
    return () => { cancelled = true; };
  });

  async function toggleEnabled(event: Event) {
    const input = event.currentTarget as HTMLInputElement;
    const desired = input.checked;
    busy = true;
    message = "";
    isError = false;
    try {
      const saved = await invoke<boolean>("set_zt_enabled", { enabled: desired });
      if (status) {
        status = { ...status, enabled: saved };
      }
    } catch (e) {
      input.checked = !desired;
      message = String(e);
      isError = true;
    } finally {
      busy = false;
    }
  }

  async function installFromZip() {
    const target = launchTarget();
    if (!target) {
      message = $_("app.addon.noVersion");
      isError = true;
      return;
    }
    const picked = await open({
      multiple: false,
      directory: false,
      filters: [{ name: $_("app.addon.zipFilterName"), extensions: ["zip"] }],
    });
    if (!picked || typeof picked !== "string") return;

    busy = true;
    message = $_("app.addon.installing");
    isError = false;
    try {
      status = await invoke<AddonStatus>("install_addon_from_zip", {
        zipPath: picked,
        versionName: target.versionName,
        useMain: target.useMain,
      });
      message = $_("app.addon.installedOk");
      isError = false;
    } catch (e) {
      message = String(e);
      isError = true;
    } finally {
      busy = false;
    }
  }

  async function removeInstalled() {
    const target = launchTarget();
    if (!target) return;
    busy = true;
    message = "";
    isError = false;
    try {
      status = await invoke<AddonStatus>("remove_addon", target);
      message = $_("app.addon.removedOk");
      isError = false;
    } catch (e) {
      message = String(e);
      isError = true;
    } finally {
      busy = false;
    }
  }
</script>

<svelte:window onpointerdown={dismiss} onfocusin={dismiss} onkeydown={onKeydown} />

<div class="addon" bind:this={container}>
  <button
    type="button"
    bind:this={trigger}
    class="summary"
    class:active={isActive}
    aria-expanded={expanded}
    aria-controls="addon-panel"
    onclick={() => expanded = !expanded}
  >
    <Crosshair size={25} strokeWidth={1.6} aria-hidden="true" />
    <span class="summary-text">
      <strong>
        {$_("app.addon.title")}
        {#if status?.installed && status.version}
          <span class="version">{status.version.replace(/-patch(\d+)$/i, " — " + $_("app.addon.patch") + " $1")}</span>
        {/if}
      </strong>
      <span class="status" class:warning={isError || missingEngine}>
        {#if checking}
          {$_("app.addon.checking")}
        {:else if isError}
          {$_("app.addon.failed")}
        {:else if missingEngine}
          {$_("app.addon.engineWarning")}
        {:else if busy}
          {message || statusBadge}
        {:else}
          <span class="dot"></span>
          {isActive && status?.builtin ? $_("app.addon.combatActive") : statusBadge}
        {/if}
      </span>
    </span>
    <span class="chevron"><ChevronUp size={16} aria-hidden="true" /></span>
  </button>

  <div id="addon-panel" class="panel" hidden={!expanded}>
    <strong>{$_("app.addon.title")}</strong>
    {#if checking}
      <p>{$_("app.addon.checking")}</p>
    {:else if status?.installed && status.builtin}
      <p>{$_("app.addon.builtinStatus")}</p>
    {:else if status?.installed}
      <label class="toggle">
        <input
          type="checkbox"
          checked={status.enabled}
          disabled={busy || $gameStatus.running}
          onchange={toggleEnabled}
        />
        {status.enabled ? $_("app.addon.enabled") : $_("app.addon.disabled")}
      </label>
      {#if !status.hasEngineBinary}
        <p class="warning">{$_("app.addon.missingEngine")}</p>
      {/if}
    {:else if !launchTarget()}
      <p>{$_("app.addon.noVersion")}</p>
    {:else if !isError}
      <p>{$_("app.addon.notInstalled")}</p>
    {/if}

    <div class="buttons">
      <button
        type="button"
        disabled={checking || busy || $gameStatus.running || !launchTarget()}
        onclick={installFromZip}
      >
        <FolderArchive size={15} />
        {$_(status?.installed ? "app.addon.update" : "app.addon.install")}
      </button>
      {#if status?.installed && !status.builtin}
        <button type="button" class="remove" disabled={busy || $gameStatus.running} onclick={removeInstalled}>
          <Trash2 size={14} />
          {$_("app.addon.remove")}
        </button>
      {/if}
    </div>

    {#if message}
      <p role="status" class="message" class:error={isError}>{message}</p>
    {/if}
  </div>
</div>

<style>
  .addon { position: relative; }

  .summary {
    display: flex;
    align-items: center;
    gap: 13px;
    min-height: 56px;
    padding: 6px 12px;
    color: var(--muted);
    cursor: pointer;
    background: transparent;
    border: 0;
    border-radius: 7px;
    text-align: left;
    transition: background-color 140ms ease;
  }

  .summary.active > :global(svg) { color: var(--amber); }

  .summary:hover, .summary[aria-expanded="true"] {
    background: rgba(255, 255, 255, 0.065);
  }

  .summary-text {
    display: grid;
    gap: 4px;
    min-width: 144px;
    line-height: 1.25;
  }

  strong {
    color: var(--zt-text);
    font-size: 14px;
    font-weight: 600;
  }

  .summary-text strong {
    display: flex;
    align-items: baseline;
    gap: 7px;
  }

  .version {
    font: 11px ui-monospace, Menlo, monospace;
    color: var(--muted);
    flex: none;
    white-space: nowrap;
  }

  .status {
    display: flex;
    gap: 7px;
    align-items: center;
    color: var(--muted);
    font-size: 12px;
  }

  .dot {
    width: 6px;
    height: 6px;
    border-radius: 50%;
    background: currentColor;
  }

  .active .dot { background: var(--zt-success); }
  .warning { color: var(--amber); }
  .warning .dot { background: var(--amber); }

  .chevron {
    display: flex;
    transition: transform 170ms ease;
  }

  .summary[aria-expanded="true"] .chevron { transform: rotate(180deg); }

  .panel {
    position: absolute;
    bottom: calc(100% + 15px);
    left: 0;
    width: 342px;
    max-height: 50vh;
    overflow: auto;
    overflow-wrap: anywhere;
    padding: 18px;
    border: 1px solid var(--divider);
    border-radius: 10px;
    background: #191a19;
    box-shadow: 0 14px 40px rgba(0, 0, 0, 0.46);
    font-size: 13px;
    color: var(--muted);
    animation: open-panel 160ms ease-out;
  }

  p { margin: 8px 0 0; }

  .buttons, .toggle {
    display: flex;
    align-items: center;
    gap: 10px;
    margin-top: 14px;
  }

  .toggle { cursor: pointer; color: var(--zt-text); }
  .toggle input { accent-color: var(--amber); }

  .buttons button {
    display: flex;
    align-items: center;
    justify-content: center;
    gap: 7px;
    flex: auto;
    font-weight: 550;
    padding: 10px;
    cursor: pointer;
    border-radius: 6px;
    color: var(--amber);
    border: 1px solid var(--zt-accent-border);
    background-color: var(--zt-accent-soft);
    transition: filter 140ms ease;
  }

  .buttons button:hover:enabled { filter: brightness(1.25); }
  .buttons button:disabled { opacity: 0.5; cursor: default; }
  .buttons .remove { background: transparent; color: #ff9a91; border-color: var(--divider); }
  .message { color: var(--zt-success); }
  .error { color: #ff9a91; }

  @keyframes open-panel {
    from { opacity: 0; transform: translateY(6px); }
  }

  @media (prefers-reduced-motion: reduce) {
    .panel { animation: none; }
    .chevron { transition: none; }
  }
</style>
