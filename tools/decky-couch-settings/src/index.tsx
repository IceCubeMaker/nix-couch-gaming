// Couch Settings: emulator settings in Big Picture's Quick Access menu.
// One section per emulator; on/off settings are toggles, the rest drop-downs.
// Changes are written into the emulator's config right away (couch-settings).
import {
  DropdownItem,
  PanelSection,
  PanelSectionRow,
  ToggleField,
  ButtonItem,
  staticClasses,
} from "@decky/ui";
import { callable, definePlugin, toaster } from "@decky/api";
import { useEffect, useState } from "react";
import { FaGamepad } from "react-icons/fa";

type Value = string | number | boolean;
interface Setting {
  id: string;
  label: string;
  description: string;
  values: Value[];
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

const isToggle = (s: Setting) =>
  s.values.length === 2 && s.values.every((v) => typeof v === "boolean");

function SettingRow({ s, reload }: { s: Setting; reload: () => void }) {
  const change = async (v: Value) => {
    const err = await setSetting(s.id, JSON.stringify(v));
    if (err) toaster.toast({ title: "Couch Settings", body: err });
    reload();
  };
  const label = s.changed ? `${s.label} •` : s.label;
  return (
    <PanelSectionRow>
      {isToggle(s) ? (
        <ToggleField
          label={label}
          description={s.description}
          checked={s.value === true}
          onChange={(on) => change(on)}
        />
      ) : (
        <DropdownItem
          label={label}
          description={s.description}
          rgOptions={s.values.map((v) => ({ data: v, label: String(v) }))}
          selectedOption={s.value}
          onChange={(opt) => change(opt.data as Value)}
        />
      )}
    </PanelSectionRow>
  );
}

function Content() {
  const [settings, setSettings] = useState<Settings | null>(null);
  const reload = () => getSettings().then(setSettings);
  useEffect(() => {
    reload();
  }, []);

  if (!settings) return <PanelSection title="Loading…" />;
  if (settings.error) return <PanelSection title="Couch Settings">{settings.error}</PanelSection>;

  const emulators = Object.entries(settings).filter(([k]) => k !== "error") as [string, Emulator][];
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
                  for (const s of emu.settings.filter((x) => x.changed)) await resetSetting(s.id);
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

export default definePlugin(() => ({
  name: "Couch Settings",
  titleView: <div className={staticClasses.Title}>Couch Settings</div>,
  content: <Content />,
  icon: <FaGamepad />,
}));
