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

  if (!status) return <PanelSection title="Loading…" />;
  if (status.error) return <PanelSection title="Bluetooth">{status.error}</PanelSection>;

  const devices = status.devices ?? [];
  const connected = devices.filter((d) => d.connected);
  const others = devices.filter((d) => !d.connected);

  return (
    <>
      <PanelSection title="Bluetooth">
        <PanelSectionRow>
          <ToggleField
            label="Bluetooth"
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
                description={d.mac}
                disabled={busy === d.mac}
                onClick={() => run(() => btDisconnect(d.mac), d.mac)}
              >
                {busy === d.mac ? "…" : `Disconnect ${d.name}`}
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
                description={d.mac}
                disabled={busy === d.mac || !status.powered}
                onClick={() => run(() => btConnect(d.mac), d.mac)}
              >
                {busy === d.mac ? "…" : `Connect ${d.name}`}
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
  name: "Bluetooth",
  titleView: <div className={staticClasses.Title}>Bluetooth</div>,
  content: <Content />,
  icon: <FaBluetooth />,
}));
