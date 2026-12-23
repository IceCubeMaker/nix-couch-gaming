// Couch Settings: emulator settings in Big Picture's Quick Access menu.
// One section per emulator; on/off settings are toggles, the rest drop-downs.
// Changes are written into the emulator's config right away (couch-settings).
import {
  DropdownItem,
  PanelSection,
  PanelSectionRow,
  ToggleField,
  ButtonItem,
  Navigation,
  staticClasses,
} from "@decky/ui";
import { callable, definePlugin, toaster } from "@decky/api";
import { useEffect, useState } from "react";
import { FaGamepad } from "react-icons/fa";
import { keepPlatformCollections } from "./collections";

type Value = string | number | boolean;
interface Setting {
  id: string;
  label: string;
  description: string;
  values: Value[];
  labels?: string[]; // what the menu shows for each of `values` (from Nix)
  default: Value;
  value: Value;
  changed: boolean;
}
interface Emulator {
  title: string;
  settings: Setting[];
}
type Settings = Record<string, Emulator> & { error?: string };

const getSettings = callable<[], Settings>("get_settings");
const setSetting = callable<[id: string, valueJson: string], string>("set_setting");
const resetSetting = callable<[id: string], string>("reset_setting");

// Shown text for a value when the manifest has no labels (an older one).
const fallbackLabel = (v: Value) =>
  typeof v === "string" && v === v.toLowerCase() ? v.charAt(0).toUpperCase() + v.slice(1) : String(v);

// The raw reason goes to the log; the player gets a plain sentence.
function failed(what: string, detail: unknown) {
  console.error(`Couch Settings: ${what}:`, detail);
  toaster.toast({ title: "Couch Settings", body: `Couldn't change ${what}. Try again.` });
}

const isToggle = (s: Setting) =>
  s.values.length === 2 && s.values.every((v) => typeof v === "boolean");

function SettingRow({ s, reload }: { s: Setting; reload: () => void }) {
  const change = async (v: Value) => {
    try {
      const err = await setSetting(s.id, JSON.stringify(v));
      if (err) failed(s.label, err);
    } catch (e) {
      failed(s.label, e);
    }
    reload();
  };
  const description = s.changed ? `Changed from default. ${s.description}` : s.description;
  return (
    <PanelSectionRow>
      {isToggle(s) ? (
        <ToggleField
          label={s.label}
          description={description}
          checked={s.value === true}
          onChange={(on) => change(on)}
        />
      ) : (
        // the list below the label, full width, so long values are never cut off
        <DropdownItem
          layout="below"
          label={s.label}
          description={description}
          rgOptions={s.values.map((v, i) => ({ data: v, label: s.labels?.[i] ?? fallbackLabel(v) }))}
          selectedOption={s.value}
          onChange={(opt) => change(opt.data as Value)}
        />
      )}
    </PanelSectionRow>
  );
}

function Content() {
  const [settings, setSettings] = useState<Settings | null>(null);
  const reload = () =>
    getSettings()
      .then(setSettings)
      .catch((e) => setSettings({ error: `Could not read the settings: ${e}` } as Settings));
  useEffect(() => {
    reload();
  }, []);

  if (!settings)
    return (
      <PanelSection>
        <PanelSectionRow>Loading emulator settings…</PanelSectionRow>
      </PanelSection>
    );
  if (settings.error)
    return (
      <PanelSection>
        <PanelSectionRow>{settings.error}</PanelSectionRow>
      </PanelSection>
    );

  const emulators = Object.entries(settings).filter(([k]) => k !== "error") as [string, Emulator][];
  if (!emulators.length)
    return (
      <PanelSection title="Couch Settings">
        <PanelSectionRow>No emulator settings to change on this system.</PanelSectionRow>
      </PanelSection>
    );
  return (
    <>
      {emulators.map(([key, emu]) => (
        <PanelSection key={key} title={emu.title}>
          {emu.settings.map((s) => (
            <SettingRow key={s.id} s={s} reload={reload} />
          ))}
          {emu.settings.some((s) => s.changed) && (
            <PanelSectionRow>
              <ButtonItem
                layout="below"
                onClick={async () => {
                  for (const s of emu.settings.filter((x) => x.changed)) {
                    try {
                      const err = await resetSetting(s.id);
                      if (err) failed(s.label, err);
                    } catch (e) {
                      failed(s.label, e);
                    }
                  }
                  reload();
                }}
              >
                Back to defaults
              </ButtonItem>
            </PanelSectionRow>
          )}
        </PanelSection>
      ))}
    </>
  );
}

// Games whose button layout follows Xbox positions (gaming.decky.positionalButtonApps):
// while one runs, Steam's "Use Nintendo Button Layout" is off on Nintendo
// controllers, so the right button does what the game shows on the right.
// The controllers switched off are remembered (also across a Decky reload)
// and switched back when the game closes. Steam's controller list can lag
// behind the change, so the remembered list is what counts, not a re-read.
const getConfig = callable<
  [],
  { positional_apps?: number[]; play_together_donor?: number | null; platform_collections?: boolean }
>("get_config");
const RESTORE_KEY = "couch-settings:nintendo-layout-restore";
function remembered(): number[] {
  try {
    const v = JSON.parse(localStorage.getItem(RESTORE_KEY) ?? "[]");
    return Array.isArray(v) ? v : [];
  } catch {
    return [];
  }
}
function remember(ids: number[]) {
  try {
    if (ids.length) localStorage.setItem(RESTORE_KEY, JSON.stringify(ids));
    else localStorage.removeItem(RESTORE_KEY);
  } catch {}
}
function positionalButtons(on: boolean) {
  if (on) {
    const ids: number[] = ((window as any).ControllerStore?.GetControllers?.() ?? [])
      .filter((c: any) => c.bNintendoLayout)
      .map((c: any) => c.nControllerIndex);
    ids.forEach((i) => SteamClient.Settings.SetUseNintendoButtonLayout(i, false));
    remember([...new Set([...remembered(), ...ids])]);
  } else {
    remembered().forEach((i) => SteamClient.Settings.SetUseNintendoButtonLayout(i, true));
    remember([]);
  }
}

// ROM tiles run as Steam's Remote Play Together stand-in game
// (gaming.playTogether.donorAppId): the tile starts, hands off to the
// stand-in and exits, and Steam opens the stand-in's page. When that session
// ends, go back to the page of the tile that was started instead.
function tileReturn(donor: number) {
  let last = { app: 0, at: 0 }; // the most recent other app to stop
  let tile = 0;
  return (n: any) => {
    if (n.unAppID !== donor) {
      if (!n.bRunning) last = { app: n.unAppID, at: Date.now() };
    } else if (n.bRunning) {
      tile = Date.now() - last.at < 60000 ? last.app : 0;
    } else if (tile) {
      const app = tile;
      tile = 0;
      setTimeout(() => Navigation.Navigate(`/library/app/${app}`), 1000);
    }
  };
}

export default definePlugin(() => {
  let lifetime: { unregister: () => void } | undefined;
  let stopCollections: (() => void) | undefined;
  let dismounted = false;
  getConfig()
    .then((cfg) => {
      // Decky may unload the plugin before the config arrives: then no listener.
      if (dismounted) return;
      if (cfg.platform_collections) stopCollections = keepPlatformCollections();
      const apps = new Set(cfg.positional_apps ?? []);
      // The positional games running now; the layout comes back only when
      // the last of them closes, not when any one of them does.
      const running = new Set<number>(
        ((window as any).SteamUIStore?.RunningApps ?? [])
          .map((a: any) => a.appid)
          .filter((id: number) => apps.has(id)),
      );
      positionalButtons(running.size > 0);
      const donor = cfg.play_together_donor;
      if (!apps.size && !donor) return;
      const onTile = donor ? tileReturn(donor) : null;
      lifetime = SteamClient.GameSessions.RegisterForAppLifetimeNotifications((n: any) => {
        if (apps.has(n.unAppID)) {
          if (n.bRunning) running.add(n.unAppID);
          else running.delete(n.unAppID);
          positionalButtons(running.size > 0);
        }
        onTile?.(n);
      });
    })
    .catch((e) => console.error("Couch Settings: no config", e));
  return {
    name: "Couch Settings",
    titleView: <div className={staticClasses.Title}>Couch Settings</div>,
    content: <Content />,
    icon: <FaGamepad />,
    onDismount() {
      dismounted = true;
      lifetime?.unregister();
      stopCollections?.();
    },
  };
});
