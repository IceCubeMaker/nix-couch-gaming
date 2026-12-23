// Platform collections (gaming.decky.couchSettings.platformCollections):
// one static Steam collection per label the shortcut sync gives its tiles
// ("SNES", "Game Boy Advance", "Apps", ...), holding exactly those tiles.
// Steam ignores the tags in shortcuts.vdf, so without this every ROM sits in
// one long Non-Steam list.
//
// Only collections this plugin made are changed. Their ids are remembered per
// Steam account; a collection with a system's name that holds anything else
// is the player's own and is left alone (that system then gets none).
// Nothing is saved when nothing changed.
import { callable } from "@decky/api";

type Labels = Record<string, number[]>;
const shortcutCollections = callable<
  [accountId: number, knownMtime: number],
  { mtime?: number; labels?: Labels; error?: string }
>("shortcut_collections");

interface Remembered {
  mtime: number; // shortcuts.vdf's mtime at the last complete sync, else 0
  ids: Record<string, string>; // label -> collection id
}

const key = (account: number) => `couch-settings:platform-collections:${account}`;
function load(account: number): Remembered {
  try {
    const v = JSON.parse(localStorage.getItem(key(account)) ?? "null");
    if (v && typeof v.mtime === "number" && v.ids && typeof v.ids === "object") return v;
  } catch {}
  return { mtime: 0, ids: {} };
}
function store(account: number, r: Remembered) {
  try {
    localStorage.setItem(key(account), JSON.stringify(r));
  } catch {}
}

// The logged-in account's id: the low 32 bits of its SteamID64, which is
// also its userdata folder name.
function accountId(): number | null {
  const sid = (window as any).App?.m_CurrentUser?.strSteamID;
  if (!sid) return null;
  try {
    return Number(BigInt.asUintN(32, BigInt(sid)));
  } catch {
    return null;
  }
}

export interface Step {
  label: string;
  action: "create" | "update" | "keep" | "skip" | "delete";
  apps: number; // apps the collection holds afterwards
  add?: number;
  remove?: number;
  why?: string;
}

// Brings the collections in line with `labels`. With dryRun nothing is
// created, changed or remembered; the steps say what would happen.
// complete is false while Steam has not loaded some of the tiles yet.
export async function applyLabels(
  labels: Labels,
  remembered: Remembered,
  dryRun: boolean,
): Promise<{ steps: Step[]; complete: boolean; ids: Record<string, string> }> {
  const cs = (window as any).collectionStore;
  const apps = (window as any).appStore;
  const ids: Record<string, string> = {};
  const steps: Step[] = [];
  let complete = true;

  for (const [label, appids] of Object.entries(labels).sort(([a], [b]) => a.localeCompare(b))) {
    const want = new Set(appids);
    const overviews = appids.map((id) => apps.GetAppOverviewByAppID(id)).filter(Boolean);
    if (overviews.length < want.size) complete = false;

    let coll = remembered.ids[label] ? cs.GetCollection(remembered.ids[label]) : null;
    if (!coll) {
      // Same name: ours only when it holds nothing but this label's tiles
      // (made by an earlier run whose remembered ids were lost).
      const same: any[] = cs.GetUserCollectionsByName(label) ?? [];
      if (same.length) {
        coll = same.find((c) => !c.bIsDynamic && c.allApps.every((a: any) => want.has(a.appid)));
        if (!coll) {
          steps.push({ label, action: "skip", apps: 0, why: "the player has a collection with this name" });
          continue;
        }
      }
    }

    if (!coll) {
      if (!overviews.length) {
        steps.push({ label, action: "skip", apps: 0, why: "tiles not loaded yet" });
        continue;
      }
      steps.push({ label, action: "create", apps: overviews.length });
      if (dryRun) continue;
      coll = cs.NewUnsavedCollection(label, undefined, overviews);
      await coll.Save();
      ids[label] = coll.id;
      continue;
    }

    ids[label] = coll.id;
    const have = new Set<number>(coll.allApps.map((a: any) => a.appid));
    const add = overviews.filter((o: any) => !have.has(o.appid));
    const remove = coll.allApps.filter((a: any) => !want.has(a.appid));
    const after = have.size + add.length - remove.length;
    if (!add.length && !remove.length) {
      steps.push({ label, action: "keep", apps: after });
      continue;
    }
    steps.push({ label, action: "update", apps: after, add: add.length, remove: remove.length });
    if (dryRun) continue;
    const dd = coll.AsDragDropCollection();
    if (add.length) dd.AddApps(add);
    if (remove.length) dd.RemoveApps(remove);
    await coll.Save();
  }

  // A label no tile has any more: its collection goes, if it is ours.
  for (const [label, id] of Object.entries(remembered.ids)) {
    if (label in labels) continue;
    const coll = cs.GetCollection(id);
    if (!coll) continue;
    steps.push({ label, action: "delete", apps: 0 });
    if (!dryRun) await coll.AsDeletableCollection()?.Delete();
  }
  return { steps, complete, ids };
}

// One sync for the logged-in account. Returns true when finished (also when
// nothing changed), false to try again later (tiles not loaded yet).
export async function syncPlatformCollections(dryRun = false): Promise<{ done: boolean; steps?: Step[] }> {
  const account = accountId();
  if (account === null || !(window as any).collectionStore || !(window as any).appStore) return { done: false };
  const remembered = load(account);
  const res = await shortcutCollections(account, remembered.mtime);
  if (res.error) {
    console.error("Couch Settings: platform collections:", res.error);
    return { done: true };
  }
  if (!res.labels) return { done: true }; // shortcuts.vdf unchanged since the last complete sync
  const { steps, complete, ids } = await applyLabels(res.labels, remembered, dryRun);
  if (!dryRun) store(account, { mtime: complete ? res.mtime ?? 0 : 0, ids });
  return { done: complete, steps };
}

// On load, again while tiles are still loading, then whenever shortcuts.vdf
// changes (checked every few minutes; an unchanged file costs one stat).
export function keepPlatformCollections(): () => void {
  let timer: ReturnType<typeof setTimeout> | undefined;
  let stopped = false;
  let tries = 0;
  const run = async () => {
    let done = true;
    try {
      done = (await syncPlatformCollections()).done;
    } catch (e) {
      console.error("Couch Settings: platform collections", e);
    }
    if (stopped) return;
    tries = done ? 0 : tries + 1;
    timer = setTimeout(run, !done && tries < 20 ? 15000 : 300000);
  };
  timer = setTimeout(run, 5000);
  return () => {
    stopped = true;
    clearTimeout(timer);
  };
}
