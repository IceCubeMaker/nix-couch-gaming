// Bluetooth: connect/disconnect paired devices from Big Picture's Quick Access menu.
import {
  ButtonItem,
  PanelSection,
  PanelSectionRow,
  ToggleField,
  staticClasses,
} from "@decky/ui";
import { callable, definePlugin, toaster } from "@decky/api";
import { useEffect, useRef, useState } from "react";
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

  // One status call at a time: the next poll starts 4 s after the last
  // answer, so a slow bluetoothctl never piles up calls.
  const inFlight = useRef(false);
  const reload = async () => {
    if (inFlight.current) return;
    inFlight.current = true;
    try {
      setStatus(await getStatus());
    } catch (e) {
      setStatus({ error: `Bluetooth status failed: ${e}` });
    } finally {
      inFlight.current = false;
    }
  };
  useEffect(() => {
    let alive = true;
    let timer: ReturnType<typeof setTimeout> | undefined;
    const poll = async () => {
      await reload();
      if (alive) timer = setTimeout(poll, 4000);
    };
    poll();
    return () => {
      alive = false;
      clearTimeout(timer);
    };
  }, []);

  const run = async (fn: () => Promise<string>, mac?: string) => {
    setBusy(mac ?? "power");
    let err: string;
    try {
      err = await fn();
    } catch (e) {
      err = String(e);
    } finally {
      setBusy(null);
    }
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
