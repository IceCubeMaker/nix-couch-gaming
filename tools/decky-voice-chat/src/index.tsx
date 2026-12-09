// Voice Chat: join Matrix voice calls from Big Picture's Quick Access menu.
// Element runs hidden in the background (gaming.voiceChat); couch-voice
// drives it. Rooms with a call going on come first, with who is in it.
import { ButtonItem, PanelSection, PanelSectionRow, ToggleField, staticClasses } from "@decky/ui";
import { callable, definePlugin, toaster } from "@decky/api";
import { useEffect, useState } from "react";
import { FaHeadset } from "react-icons/fa";

interface Room {
  id: string;
  name: string;
  people: string[];
}
interface Status {
  error?: string;
  loggedIn?: boolean;
  ready?: boolean;
  user?: string;
  rooms?: Room[];
  call?: { room: string; name: string; muted: boolean | null } | null;
}

const getStatus = callable<[], Status>("status");
const command = callable<string[], string>("command");

function Content() {
  const [status, setStatus] = useState<Status | null>(null);
  const reload = () => getStatus().then(setStatus);
  useEffect(() => {
    reload();
    const timer = setInterval(reload, 3000);
    return () => clearInterval(timer);
  }, []);

  const run = async (...args: string[]) => {
    const err = await command(...args);
    if (err) toaster.toast({ title: "Voice Chat", body: err });
    setTimeout(reload, 1500);
  };

  const windowButtons = (
    <PanelSection title="Element">
      <PanelSectionRow>
        <ButtonItem layout="below" onClick={() => run("show")}>
          Show Element
        </ButtonItem>
      </PanelSectionRow>
      <PanelSectionRow>
        <ButtonItem layout="below" onClick={() => run("hide")}>
          Hide Element
        </ButtonItem>
      </PanelSectionRow>
    </PanelSection>
  );

  if (!status) return <PanelSection title="Loading…" />;
  if (status.error)
    return (
      <>
        <PanelSection title="Voice Chat">{status.error}</PanelSection>
        {windowButtons}
      </>
    );
  if (!status.loggedIn)
    return (
      <>
        <PanelSection title="Voice Chat">
          Log in to Matrix once: Show Element, log in (and verify this device), then Hide Element.
        </PanelSection>
        {windowButtons}
      </>
    );
  if (!status.ready) return <PanelSection title="Connecting to Matrix…" />;

  const call = status.call;
  return (
    <>
      {call && (
        <PanelSection title={`In call: ${call.name}`}>
          <PanelSectionRow>
            <ToggleField
              label="Microphone"
              checked={call.muted === false}
              onChange={(on) => run(on ? "unmute" : "mute")}
            />
          </PanelSectionRow>
          <PanelSectionRow>
            <ButtonItem layout="below" onClick={() => run("leave")}>
              Leave call
            </ButtonItem>
          </PanelSectionRow>
        </PanelSection>
      )}
      <PanelSection title="Rooms">
        {(status.rooms ?? [])
          .filter((r) => r.id !== call?.room)
          .map((r) => (
            <PanelSectionRow key={r.id}>
              <ButtonItem
                layout="below"
                description={r.people.length ? `In call: ${r.people.join(", ")}` : undefined}
                onClick={() => run("join", r.id)}
              >
                {r.people.length ? `Join ${r.name}` : `Start call in ${r.name}`}
              </ButtonItem>
            </PanelSectionRow>
          ))}
      </PanelSection>
      {windowButtons}
    </>
  );
}

export default definePlugin(() => ({
  name: "Voice Chat",
  titleView: <div className={staticClasses.Title}>Voice Chat</div>,
  content: <Content />,
  icon: <FaHeadset />,
}));
