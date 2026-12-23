// Bluetooth: connect/disconnect paired devices from Big Picture's Quick Access menu.
import {
  ButtonItem,
  PanelSection,
  PanelSectionRow,
  ToggleField,
  staticClasses,
} from "@decky/ui";
import { callable, definePlugin, toaster } from "@decky/api";
import { useEffect, useState } from "react";
import { FaBluetooth } from "react-icons/fa";

interface Device {
  mac: string;
  name: string;
  connected: boolean;
  trusted: boolean;
  icon: string;
  battery: number | null;
}
interface Status {
  error?: string;
  powered?: boolean;
  devices?: Device[];
}

const getStatus = callable<[], Status>("status");
const btConnect = callable<[mac: string], string>("connect");
const btDisconnect = callable<[mac: string], string>("disconnect");
const btPower = callable<[on: boolean], string>("power");

// BlueZ's device icon names, as words a player recognises.
const KINDS: Record<string, string> = {
  "input-gaming": "Controller",
  "input-keyboard": "Keyboard",
  "input-mouse": "Mouse",
  "input-tablet": "Tablet",
  "audio-headset": "Headset",
  "audio-headphones": "Headphones",
  "audio-card": "Speaker",
  "phone": "Phone",
  "computer": "Computer",
  "video-display": "Display",
  "camera-video": "Camera",
  "printer": "Printer",
};
const kindOf = (d: Device) => KINDS[d.icon] ?? "Device";

// A device without a name shows its address (AA-BB-..); call it by its kind instead.
const nameOf = (d: Device) =>
  /^[0-9A-Fa-f]{2}([-:][0-9A-Fa-f]{2}){5}$/.test(d.name) ? `Unnamed ${kindOf(d).toLowerCase()}` : d.name;

function describe(d: Device, powered: boolean): string {
  const parts = [kindOf(d)];
  if (d.connected) {
    parts.push("Connected");
    if (d.battery != null) parts.push(`Battery ${d.battery}%`);
  } else {
    parts.push(powered ? "Not connected" : "Turn Bluetooth on to connect");
  }
  return parts.join(" · ");
}

function Content() {
  const [status, setStatus] = useState<Status | null>(null);
  const [busy, setBusy] = useState<string | null>(null);

  const reload = () => getStatus().then(setStatus);
  useEffect(() => {
    reload();
    const timer = setInterval(reload, 4000);
    return () => clearInterval(timer);
  }, []);

  const run = async (fn: () => Promise<string>, mac?: string) => {
    setBusy(mac ?? "power");
    const err = await fn();
    setBusy(null);
    if (err) toaster.toast({ title: "Bluetooth", body: err });
    setTimeout(reload, 1500);
  };

  if (!status)
    return (
      <PanelSection>
        <PanelSectionRow>Loading…</PanelSectionRow>
      </PanelSection>
    );
  if (status.error)
    return (
      <PanelSection>
        <PanelSectionRow>{status.error}</PanelSectionRow>
      </PanelSection>
    );

  const devices = status.devices ?? [];
  const connected = devices.filter((d) => d.connected);
  const others = devices.filter((d) => !d.connected);

  return (
    <>
      <PanelSection>
        <PanelSectionRow>
          <ToggleField
            label="Enabled"
            description={
              status.powered
                ? connected.length === 1
                  ? "1 device connected"
                  : `${connected.length} devices connected`
                : "Turn on to use wireless controllers and headsets"
            }
            checked={!!status.powered}
            disabled={busy === "power"}
            onChange={(on) => run(() => btPower(on))}
          />
        </PanelSectionRow>
      </PanelSection>

      {connected.length > 0 && (
        <PanelSection title="Connected">
          {connected.map((d) => (
            <PanelSectionRow key={d.mac}>
              <ButtonItem
                layout="below"
                description={describe(d, true)}
                disabled={busy === d.mac}
                onClick={() => run(() => btDisconnect(d.mac), d.mac)}
              >
                {busy === d.mac ? "…" : `Disconnect ${nameOf(d)}`}
              </ButtonItem>
            </PanelSectionRow>
          ))}
        </PanelSection>
      )}

      {others.length > 0 && (
        <PanelSection title="Paired">
          {others.map((d) => (
            <PanelSectionRow key={d.mac}>
              <ButtonItem
                layout="below"
                description={describe(d, !!status.powered)}
                disabled={busy === d.mac || !status.powered}
                onClick={() => run(() => btConnect(d.mac), d.mac)}
              >
                {busy === d.mac ? "…" : `Connect ${nameOf(d)}`}
              </ButtonItem>
            </PanelSectionRow>
          ))}
        </PanelSection>
      )}

      {devices.length === 0 && status.powered && (
        <PanelSection title="Paired">
          <PanelSectionRow>No paired devices</PanelSectionRow>
        </PanelSection>
      )}
    </>
  );
}

export default definePlugin(() => ({
  name: "Couch Bluetooth",
  titleView: <div className={staticClasses.Title}>Bluetooth</div>,
  content: <Content />,
  icon: <FaBluetooth />,
}));
