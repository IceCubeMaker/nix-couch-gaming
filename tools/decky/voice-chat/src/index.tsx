// Voice Chat: join Matrix voice calls from Big Picture's Quick Access menu.
// Element runs hidden in the background (gaming.voiceChat); couch-voice
// drives it. Rooms with a call going on come first, with who is in it.
import {
  ButtonItem,
  PanelSection,
  PanelSectionRow,
  TextField,
  ToggleField,
  staticClasses,
} from "@decky/ui";
import { callable, definePlugin, toaster } from "@decky/api";
import { useEffect, useRef, useState } from "react";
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
const login = callable<[user: string, password: string], string>("login");

// Log in once: a new session ("Couch voice chat") of the account.
function Login({ done }: { done: () => void }) {
  const [user, setUser] = useState("");
  const [password, setPassword] = useState("");
  const [busy, setBusy] = useState(false);
  return (
    <PanelSection title="Log in to Matrix">
      <PanelSectionRow>
        <TextField
          label="Matrix ID"
          description="Like @name:example.org"
          value={user}
          onChange={(e) => setUser(e.target.value)}
        />
      </PanelSectionRow>
      <PanelSectionRow>
        <TextField
          label="Password"
          bIsPassword
          value={password}
          onChange={(e) => setPassword(e.target.value)}
        />
      </PanelSectionRow>
      <PanelSectionRow>
        <ButtonItem
          layout="below"
          disabled={busy || !user || !password}
          onClick={async () => {
            setBusy(true);
            let err: string;
            try {
              err = await login(user, password);
            } catch (e) {
              err = String(e);
            } finally {
              setBusy(false);
            }
            if (err) toaster.toast({ title: "Voice Chat", body: err });
            else setPassword("");
            done();
          }}
        >
          {busy ? "Logging in…" : "Log in"}
        </ButtonItem>
      </PanelSectionRow>
    </PanelSection>
  );
}

function Content() {
  const [status, setStatus] = useState<Status | null>(null);
  // One status call at a time: the next poll starts 3 s after the last
  // answer, so a slow Element never piles up calls.
  const inFlight = useRef(false);
  const reload = async () => {
    if (inFlight.current) return;
    inFlight.current = true;
    try {
      setStatus(await getStatus());
    } catch (e) {
      setStatus({ error: `Voice chat status failed: ${e}` });
    } finally {
      inFlight.current = false;
    }
  };
  useEffect(() => {
    let alive = true;
    let timer: ReturnType<typeof setTimeout> | undefined;
    const poll = async () => {
      await reload();
      if (alive) timer = setTimeout(poll, 3000);
    };
    poll();
    return () => {
      alive = false;
      clearTimeout(timer);
    };
  }, []);

  const run = async (...args: string[]) => {
    let err: string;
    try {
      err = await command(...args);
    } catch (e) {
      err = String(e);
    }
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
        <Login done={reload} />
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
