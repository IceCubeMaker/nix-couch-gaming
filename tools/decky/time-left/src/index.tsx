// Time Left: Big Picture's Recent Games row (the top of the home page) shows
// the games you have started but not finished, the ones closest to done first,
// with "About 3.5 h left" under the selected one; the library gets a Time Left
// tab in the same order. The Quick Access panel lists them and marks games
// finished.
//
// Time left = HowLongToBeat main-story hours x (1 - progress). Progress is the
// share of RetroAchievements story achievements earned (ROMs, when an RA web
// API key is set up) or hours played / HowLongToBeat hours, whichever is
// further. A game played longer than its estimate, or marked finished, drops
// out. Games without an
// estimate (no HowLongToBeat match) follow, most recent first.
import {
  ButtonItem,
  Menu,
  MenuItem,
  PanelSection,
  PanelSectionRow,
  ToggleField,
  showContextMenu,
  staticClasses,
} from "@decky/ui";
import { callable, definePlugin, routerHook } from "@decky/api";
import { useEffect, useLayoutEffect, useRef, useState } from "react";
import { FaHourglassHalf } from "react-icons/fa";

interface Estimate {
  hltb: number | null;
  playtime: number | null;
  ra: {
    earned: number;
    total: number;
    // the set's Progression achievements as story steps (backend _ra_story)
    story?: {
      done: number; total: number; next?: string; last?: string; steps_left: number; finish_rate?: number | null;
      chain?: number[]; missable_soon: number;
    } | null;
  } | null;
  momentum?: number; // minutes played in the last 14 days, recent ones weighing more
  review?: number | null; // HowLongToBeat user rating, 0-100
  endless_name?: boolean; // a non-Steam tile named like an endless game (Rocket League, …)
}
interface Estimates {
  games: Record<string, Estimate>;
  pending: number;
  labels_pending?: number; // achievement label fetches still to do
  ra_enabled: boolean;
  ra_started?: number[];
  played_shortcuts?: number[]; // non-Steam tiles localconfig.vdf shows as played
  endless?: Record<string, boolean>; // marked by hand: endless (true) or story (false)
  endless_tags?: number[]; // Steam tag ids that make a game endless
  finished: number[];
  finished_at?: Record<string, number>; // unix time marked finished (newer ones only)
  set_aside?: Record<string, number>; // not finished, not for now: unix time set aside
  extended?: Record<string, number>; // "Still playing" past the estimate: minutes then
  // github.com/IceCubeMaker/steam-achievement-labels, per Steam game
  labels?: Record<
    string,
    {
      has_story: boolean;
      finish: Record<string, number>;
      story: string[];
      percent: Record<string, number>;
      recaps?: Record<string, string>; // story step id -> "story so far" up to that step
      next_goals?: Record<string, string>; // story step id -> what to do next after it
    }
  >;
  label_auto?: number[]; // games already finished from a label once
  context?: { handheld: boolean; pads: number }; // Switch/3DS stream, physical controllers
}
interface Ranked {
  appid: number;
  name: string;
  hoursLeft?: number;
  progress?: number;
  weekHours?: number;
  multiplayer?: boolean;
  review?: number;
  last?: number;
  minutes?: number; // total playtime
  controller?: boolean;
  vr?: boolean;
  overdue?: boolean; // played past the (pace-adjusted) estimate: finished?
  // from the achievement labels (Steam games the dataset covers)
  storyDone?: number; // main-story achievements earned
  storyTotal?: number;
  nextStep?: string; // name of the next story achievement most players reach
  minutesToNext?: number; // hours left / story steps left
  finishRate?: number; // % of players with the "beat the game" achievement
  // storyOdds, from each story step's share of players:
  finishChance?: number; // % of players with your latest story step who finish
  aheadOf?: number; // % of players without your latest story step
  nextReach?: number; // % of players with your latest step who get the next one
  quitHours?: number; // by about this many hours half of the players who quit have stopped
  pastQuit?: boolean; // you're past that point
  endingEarned?: boolean; // a lower-confidence "beat the game" achievement earned: finished?
  missableSoon?: number; // RetroAchievements: missable achievements before the step after next
  lastStep?: string; // the latest story step reached, for "welcome back" after a break
  recap?: string; // "story so far" up to the latest story step (achievement labels dataset)
  nextGoal?: string; // what to do next to reach the next story step (same dataset)
  // milestones still ahead: after story step `after`, `ratio` of the players
  // who get there finish the story (see milestonesAhead)
  milestones?: { after: number; ratio: string }[];
}

const getEstimates = callable<
  [games: { appid: number; name: string; shortcut: boolean; minutes?: number; two_weeks?: number }[]],
  Estimates
>(
  "get_estimates",
);
const getConfig = callable<[], { default_menu_accounts?: string[] }>("get_config");
const setFinished = callable<[appid: number, finished: boolean], number[]>("set_finished");
const setAside = callable<[appid: number, aside: boolean], Record<string, number>>("set_aside_game");
const setExtended = callable<[appid: number, minutes: number | null], Record<string, number>>("set_extended");
const autoFinishLabel = callable<[appid: number], number[]>("auto_finish_label");
// Details of the games next to the focused one, loaded ahead so moving along
// a row doesn't make the panel's text and pictures pop in late.
function neighbours(appid: number): number[] {
  const rows = [mainRowIds, ...(extraRows?.rows.map((r) => r.games) ?? [])];
  const row = rows.find((ids) => ids.includes(appid)) ?? [];
  const i = row.indexOf(appid);
  return [row[i + 1], row[i - 1], row[i + 2]].filter((id): id is number => typeof id === "number" && id > 0);
}

const detailsLoads = new Map<number, Promise<StoreDetails>>();
// when a game's details last failed to load: the panel waits for no retry
const detailsFailed = new Map<number, number>();
function loadDetails(appid: number): Promise<StoreDetails> {
  const hit = detailsCache.get(appid);
  if (hit) return Promise.resolve(hit);
  let load = detailsLoads.get(appid);
  if (!load) {
    const name = appStore.GetAppOverviewByAppID(appid)?.display_name ?? "";
    // a failed fetch (offline at boot, store 429/5xx) is not kept: the
    // panel shows the game without it and asks again on the next visit
    load = getDetails(appid, name)
      .then((details) => {
        if (details && !(details as any).error) detailsCache.set(appid, details);
        else detailsFailed.set(appid, Date.now());
        return details && !(details as any).error ? details : {};
      })
      .catch(() => {
        detailsFailed.set(appid, Date.now());
        return {};
      })
      .finally(() => {
        detailsLoads.delete(appid);
        assetsChanged();
      });
    detailsLoads.set(appid, load);
  }
  return load;
}

// Everything the panel shows for a game (details, logo, character, accent)
// is loaded before the game appears, and for its neighbours ahead of time,
// so nothing pops in or shifts the layout afterwards. Each loader caches its
// result and calls assetsChanged; the panel re-renders on it.
const assetListeners = new Set<() => void>();
const assetsChanged = () => assetListeners.forEach((f) => f());
function useAssets() {
  const [, rerender] = useState(0);
  useEffect(() => {
    const f = () => rerender((n) => n + 1);
    assetListeners.add(f);
    return () => {
      assetListeners.delete(f);
    };
  }, []);
}
// A picture's natural size once loaded, null if it failed to load.
const imageSizes = new Map<string, { w: number; h: number } | null>();
const imageLoads = new Map<string, Promise<void>>();
// Logos often sit on a canvas with wide empty margins (Into the Breach's is
// a thin strip in the middle): their drawn part, [left, top, right, bottom]
// as fractions, so they are sized and placed by what is visible. The visible
// part is cut out into its own picture (object-view-box made the
// drop-shadow shade the whole cut-out box).
const imageTrims = new Map<string, string>();
function visibleBox(img: HTMLImageElement): number[] | undefined {
  try {
    const w = 128, h = Math.max(1, Math.round((128 * img.naturalHeight) / img.naturalWidth));
    const c = document.createElement("canvas");
    c.width = w;
    c.height = h;
    const g = c.getContext("2d")!;
    g.drawImage(img, 0, 0, w, h);
    const px = g.getImageData(0, 0, w, h).data;
    let l = w, t = h, r = -1, b = -1;
    for (let y = 0; y < h; y++)
      for (let x = 0; x < w; x++)
        if (px[(y * w + x) * 4 + 3] > 16) {
          if (x < l) l = x;
          if (x > r) r = x;
          if (y < t) t = y;
          if (y > b) b = y;
        }
    if (r < l || b < t) return undefined;
    // a pixel's worth of slack on each side (the downscale blurs the edge)
    return [Math.max(0, (l - 1) / w), Math.max(0, (t - 1) / h), Math.min(1, (r + 2) / w), Math.min(1, (b + 2) / h)];
  } catch {
    return undefined; // a picture from another origin can't be read
  }
}
function loadImage(src: string, trim = false): Promise<void> {
  let load = imageLoads.get(src);
  if (!load) {
    load = new Promise<void>((done) => {
      const img = new Image();
      img.onload = () => {
        const box = trim && img.naturalWidth > 0 ? visibleBox(img) : undefined;
        let [l, t, r, b] = box ?? [0, 0, 1, 1];
        if (box) {
          try {
            const c = document.createElement("canvas");
            c.width = Math.max(1, Math.round(img.naturalWidth * (r - l)));
            c.height = Math.max(1, Math.round(img.naturalHeight * (b - t)));
            const g = c.getContext("2d")!;
            g.drawImage(img, img.naturalWidth * l, img.naturalHeight * t, c.width, c.height, 0, 0, c.width, c.height);
            // Some logos carry a faint haze over their whole canvas
            // (Metaphor's: alpha up to ~17 of 255); the drop-shadow turned it
            // into a dark box. Clear what visibleBox counts as empty.
            const data = g.getImageData(0, 0, c.width, c.height);
            for (let i = 3; i < data.data.length; i += 4) if (data.data[i] <= 16) data.data[i] = 0;
            g.putImageData(data, 0, 0);
            imageTrims.set(src, c.toDataURL("image/png"));
          } catch {
            [l, t, r, b] = [0, 0, 1, 1]; // drawn whole, so sized whole
          }
        }
        imageSizes.set(src, img.naturalWidth > 0 ? { w: img.naturalWidth * (r - l), h: img.naturalHeight * (b - t) } : null);
        done();
      };
      img.onerror = () => {
        imageSizes.set(src, null);
        done();
      };
      img.src = src;
    }).then(assetsChanged);
    imageLoads.set(src, load);
  }
  return load;
}

function ago(when: number): string {
  const days = Math.floor((Date.now() / 1000 - when) / 86400);
  if (days < 1) return "today";
  if (days < 2) return "yesterday";
  if (days < 30) return `${days} days ago`;
  return new Date(when * 1000).toLocaleDateString(undefined, { day: "numeric", month: "short", year: "numeric" });
}

const getDetails = callable<[appid: number, name: string], StoreDetails>("get_details");
interface StoreDetails {
  description?: string;
  screenshots?: string[];
  genres?: string[];
  developer?: string;
  released?: string;
}
const setEndless = callable<[appid: number, endless: boolean | null], Record<string, boolean>>("set_endless");

declare const appStore: any;
declare const SP_REACT: any;

const PROGRESS_WEIGHT = 1; // sorted as hours left x share of the game left (0 = hours left only)
// Your pace: the median of playtime / HowLongToBeat (main story) over the
// story games you marked finished scales every estimate (1.4 = you take 40%
// longer). "Finished" was also used for games dropped after a look
// (Supraland at 0.1 h of 12.9) before "Set aside" existed, so only games played at least half their
// main-story time count, at most 4x (idled); needs PACE_MIN_GAMES of them,
// and the result is kept within 0.75-2.
const PACE_MIN_GAMES = 3;
// "Still playing" on a game past its estimate stretches it to this many
// times the playtime at that moment.
const EXTEND_FACTOR = 1.25;
// Context (labels): a short next story step on a handheld stream or between
// LATE_HOUR and EARLY_HOUR is preferred.
const SHORT_STEP_MINUTES = 45;
// A started story game untouched this long is paused: its card says
// "Welcome back" with the latest story step (a pause that never ends is the
// usual way games get dropped; skills and story fade over months), and on
// fresh-start days (Monday, the 1st) it ranks this much higher.
const PAUSED_DAYS = 21;
const COMEBACK_BOOST = 1.3;
// "Story so far": recap videos for a game, in Steam's own browser (a way back
// into a story after a break).
const storyRecap = (name: string) =>
  (SteamClient.URL as any).ExecuteSteamURL( // present in Steam, missing from Decky's types
    "steam://openurl/https://www.youtube.com/results?search_query=" +
      encodeURIComponent(`${prettyName(name)} story so far recap`),
  );
const paused = (r: Ranked) => !!r.last && Date.now() / 1000 - r.last >= PAUSED_DAYS * 86400;
const LATE_HOUR = 22;
const EARLY_HOUR = 6;
// Steam achievement counts per game, read from Steam's client and kept this long.
const ACHIEVEMENTS_TTL_MS = 30 * 60 * 1000;
// Momentum: hours played in the last 14 days, each counting less the older it
// is (half after 4 days; the backend weighs them), divide the sort value by
// 1 + hours / MOMENTUM_HOURS (2 h halves it), counting at most MOMENTUM_CAP h
// so one long binge can't put a huge game ahead of everything.
const MOMENTUM_HOURS = 2;
const MOMENTUM_CAP = 12;
// A little boost for games to play together: the sort value is divided by
// this. Multiplayer = any of Steam's store categories Multi-player (1),
// Co-op (9), Shared/Split Screen (24), Shared/Split Screen PvP (37) and Co-op
// (39), Online Co-op (38), Online PvP (36), PvP (49), LAN PvP/Co-op (47, 48)
// or Remote Play Together (44). Non-Steam tiles have no categories.
const MULTIPLAYER_BOOST = 1.25;
const MULTIPLAYER_CATEGORIES = new Set([1, 9, 24, 36, 37, 38, 39, 44, 47, 48, 49]);
const isMultiplayer = (a: any) =>
  Array.isArray(a.store_category) && a.store_category.some((c: number) => MULTIPLAYER_CATEGORIES.has(c));
// Review scores: Steam's own (without review bombs), else HowLongToBeat's
// rating. 75% is neutral; 95% sorts like 20% fewer hours left, 55% like 20%
// more (at most 1.25x either way).
const REVIEW_NEUTRAL = 75;
const reviewFactor = (review?: number) =>
  review ? Math.min(1.25, Math.max(0.8, 1 + (review - REVIEW_NEUTRAL) / 100)) : 1;
// Started = played at least 10 minutes, or 1% of the game's HowLongToBeat
// length if that is more (30 min for a 50 h game); earned achievements count
// as started too. A quick look at a game doesn't put it on the home page.
const MIN_STARTED_MINUTES = 10;
const MIN_STARTED_SHARE = 0.01;
// Played with a controller: Steam's Full or Partial Controller Support store
// category (28, 18), Xbox controller support, or Steam Deck Verified (3) or
// Playable (2; Roadwarden has no controller category but plays fine).
// Non-Steam tiles are emulators: always. The rest go in the keyboard & mouse row.
const isController = (a: any) =>
  isShortcut(a) ||
  (Array.isArray(a.store_category) && a.store_category.some((c: number) => c === 28 || c === 18)) ||
  a.xbox_controller_support > 0 ||
  a.steam_deck_compat_category >= 2;
// VR only: Steam's VR Only store category (54). Those get a row of their own.
const isVrOnly = (a: any) => Array.isArray(a.store_category) && a.store_category.includes(54);
const ROW_SIZE = 20; // Steam's own row stops at 20 too
const ENABLED_KEY = "time-left:enabled";
// The last ranking, so Steam's first render after a start already uses it
// (Steam fills its app list a while after plugins load).
const RANKED_KEY = "time-left:ranked";
const ENDLESS_KEY = "time-left:endless";

function savedRanking(key: string): Ranked[] {
  try {
    const saved = JSON.parse(localStorage.getItem(key) ?? "[]");
    return Array.isArray(saved) ? saved : [];
  } catch {
    return [];
  }
}

const state = {
  enabled: localStorage.getItem(ENABLED_KEY) !== "false",
  estimates: null as Estimates | null,
  ranked: savedRanking(RANKED_KEY),
  endless: savedRanking(ENDLESS_KEY), // endless games, most played lately first
  version: 0,
  listeners: new Set<() => void>(),
};
const changed = () => {
  state.version++;
  state.listeners.forEach((f) => f());
};

const isShortcut = (a: any) => a.app_type === 1073741824;
// RetroArch is the launcher RetroAchievements runs in, not a game to show.
const HIDDEN_HOME_APPS = new Set([1118310]);
const lastPlayed = (a: any) => a.rt_last_time_locally_played || a.rt_last_time_played || 0;

// Games with any playtime: Steam's own minutes, or for non-Steam tiles (ROMs)
// the minutes the backend reads from localconfig.vdf.
function playedGames(): any[] {
  const est = state.estimates?.games ?? {};
  const raStarted = new Set(state.estimates?.ra_started ?? []);
  const playedTiles = new Set(state.estimates?.played_shortcuts ?? []);
  return appStore.allApps.filter((a: any) => {
    if (HIDDEN_HOME_APPS.has(a.appid)) return false;
    if (isShortcut(a))
      return (est[a.appid]?.playtime ?? 0) > 0 || lastPlayed(a) > 0 || raStarted.has(a.appid) || playedTiles.has(a.appid);
    return a.app_type === 1 && a.minutes_playtime_forever > 0;
  });
}

// Endless: no story to finish (Rocket League, Civilization). Marked by hand,
// else a Steam game whose five most voted tags include one of the backend's
// endless tags (4X, Sandbox, Sports, …), or a non-Steam tile named like one.
function isEndless(a: any, e?: Estimate): boolean {
  const marked = state.estimates?.endless?.[a.appid];
  if (marked !== undefined) return marked;
  if (isShortcut(a)) return !!e?.endless_name;
  const tags = state.estimates?.endless_tags ?? [];
  return Array.isArray(a.store_tag) && a.store_tag.slice(0, 5).some((t: number) => tags.includes(t));
}

// Steam games' achievements as earned / total, read from Steam's client a few
// at a time and kept ACHIEVEMENTS_TTL_MS: progress like RetroAchievements
// gives ROMs, so a game you rushed or idled through is placed by the further
// of playtime and achievements.
// `got` (earned ids) and `names` (in Steam's language) serve the labels:
// story progress, the next step's name, a "beat the game" achievement earned.
const steamAchievements = new Map<
  number,
  { earned: number; total: number; at: number; got: Set<string>; names: Record<string, string> }
>();
async function loadSteamAchievements(appids: number[]): Promise<void> {
  const apps = (window as any).SteamClient?.Apps;
  if (!apps?.GetMyAchievementsForApp) return;
  const now = Date.now();
  const stale = appids.filter((id) => now - (steamAchievements.get(id)?.at ?? 0) > ACHIEVEMENTS_TTL_MS);
  for (let i = 0; i < stale.length; i += 8) {
    await Promise.all(
      stale.slice(i, i + 8).map(async (id) => {
        const r = await apps.GetMyAchievementsForApp(String(id)).catch(() => null);
        const list = r?.data?.rgAchievements;
        if (Array.isArray(list))
          steamAchievements.set(id, {
            earned: list.filter((x: any) => x.bAchieved).length,
            total: list.length,
            at: now,
            got: new Set(list.filter((x: any) => x.bAchieved).map((x: any) => String(x.strID))),
            names: Object.fromEntries(list.map((x: any) => [String(x.strID), String(x.strName ?? x.strID)])),
          });
      }),
    );
  }
}

// Your pace (see PACE_MIN_GAMES): 1 until enough story games are finished.
let pace = 1;
// Off for now: before "Set aside" (2026-12-23), "Finished" was also how games
// got dropped ("don't want to play it"), so older markings say nothing
// about pace. It returns once
// games count as finished from their "beat the game" achievement
// (github.com/IceCubeMaker/steam-achievement-labels).
const PACE_FROM_FINISHED = false;
function yourPace(est: Estimates): number {
  if (!PACE_FROM_FINISHED) return 1;
  const ratios: number[] = [];
  for (const id of est.finished) {
    const a = appStore.GetAppOverviewByAppID(id);
    const e = est.games[id];
    if (!a || !e?.hltb || isEndless(a, e)) continue;
    const minutes = isShortcut(a) ? e.playtime ?? 0 : a.minutes_playtime_forever;
    const ratio = minutes / 60 / e.hltb;
    if (ratio >= 0.5 && ratio <= 4) ratios.push(ratio);
  }
  if (ratios.length < PACE_MIN_GAMES) return 1;
  ratios.sort((x, y) => x - y);
  const m = ratios.length >> 1;
  const median = ratios.length % 2 ? ratios[m] : (ratios[m - 1] + ratios[m]) / 2;
  return Math.min(2, Math.max(0.75, median));
}

// What you finished this year (story games, from the dates kept since
// 2026-12-23), looking back, never "how much is left": quantifying the whole
// backlog as remaining work makes play feel like a chore (Etkin 2016), so
// the "18 of 70 · ~410 h left" finish line is gone. Quick Access menu only.
function finishedThisYear(): number {
  const est = state.estimates;
  if (!est) return 0;
  const start = new Date(new Date().getFullYear(), 0, 1).getTime() / 1000;
  return Object.entries(est.finished_at ?? {}).filter(([id, at]) => {
    const a = appStore.GetAppOverviewByAppID(Number(id));
    return at >= start && est.finished.includes(Number(id)) && a && !isEndless(a, est.games[id]);
  }).length;
}

// The achievement labels for one Steam game against the achievements earned:
// story steps done / total, the next step (the unearned one most players
// have), the "beat the game" achievement's share of players, each story
// step's share (for storyOdds), and whether a "beat the game" achievement is
// earned. Games the dataset doesn't cover get undefined.
const LABEL_AUTO_FINISH = 0.8; // dataset readme: act alone only at >= 0.8
const QUIT_MIN_POINTS = 10; // below this drop from first step to the end, no quit point
// Players' odds from each story step's share of players (chain, in order),
// the share who finish, the game's length and your hours: of the players who
// got as far as you, how many finish; how far ahead of everyone you are;
// and by about how many hours half of the players who quit have stopped
// (steps assumed evenly spread over HowLongToBeat's length).
// Milestones for the home panel's bar: the first story steps after which
// 2 in 3, 4 in 5 and 9 in 10 of the players who got there finish the story.
// Two on one step merge (the higher ratio is quoted); passed ones are left
// out; at most 3. Only encouraging ratios, never "1 in 2".
const MILESTONES: [number, number][] = [[2, 3], [4, 5], [9, 10]];
function milestonesAhead(chain: number[], finish: number | undefined, done: number) {
  const out: { after: number; ratio: string }[] = [];
  if (!finish || chain.length < 3) return out;
  for (const [a, b] of MILESTONES) {
    const j = chain.findIndex((p) => p > 0 && finish / p >= a / b);
    const after = j + 1; // marker in the gap after this many steps
    if (j < 0 || after >= chain.length) continue;
    const same = out.find((m) => m.after === after);
    if (same) same.ratio = `${a} in ${b}`;
    else out.push({ after, ratio: `${a} in ${b}` });
  }
  return out.filter((m) => m.after > done).slice(0, 3);
}

function storyOdds(chain: number[], done: number, finish: number | undefined, hours: number, played: number) {
  if (!chain.length) return {};
  const here = done > 0 ? chain[done - 1] : undefined;
  const out: Pick<Ranked, "finishChance" | "aheadOf" | "nextReach" | "quitHours" | "pastQuit"> = {
    finishChance: here && finish ? Math.min(100, (100 * finish) / here) : undefined,
    aheadOf: here !== undefined ? 100 - here : undefined,
    // of the players with your latest step, the share with the next one
    nextReach: here && done < chain.length ? Math.min(100, (100 * chain[done]) / here) : undefined,
  };
  const points = finish !== undefined ? [...chain, finish] : chain;
  const drop = points[0] - points[points.length - 1];
  if (drop >= QUIT_MIN_POINTS && hours > 0) {
    // the first step by which half of the eventual quitters are gone
    const q = points.findIndex((p) => points[0] - p >= drop / 2);
    out.quitHours = (hours * (q + 1)) / (points.length + 1);
    out.pastQuit = done >= q + 1 || played >= out.quitHours;
  }
  return out;
}
const autoFinishQueue = new Set<number>();
function labelInfo(appid: number, est: Estimates) {
  const lab = est.labels?.[appid];
  const ach = steamAchievements.get(appid);
  if (!lab || !ach) return undefined;
  const pct = (id: string) => lab.percent[id] ?? 0;
  const finishIds = Object.keys(lab.finish);
  const earnedFinish = finishIds.filter((id) => ach.got.has(id));
  const sure = earnedFinish.some((id) => lab.finish[id] >= LABEL_AUTO_FINISH);
  if (sure && !(est.label_auto ?? []).includes(appid)) autoFinishQueue.add(appid);
  const ordered = [...lab.story].sort((x, y) => pct(y) - pct(x)); // roughly the order players reach them
  const done = ordered.filter((id) => ach.got.has(id)).length;
  const next = ordered.find((id) => !ach.got.has(id));
  const lastId = ordered.filter((id) => ach.got.has(id)).pop(); // latest story step earned
  const rates = finishIds.map(pct).filter((p) => p > 0);
  return {
    storyDone: done,
    storyTotal: ordered.length,
    storyProgress: ordered.length ? done / ordered.length : undefined,
    nextStep: next ? ach.names[next] ?? next : undefined,
    lastStep: lastId ? ach.names[lastId] ?? lastId : undefined,
    recap: lastId ? lab.recaps?.[lastId] : undefined,
    nextGoal: lastId ? lab.next_goals?.[lastId] : undefined,
    stepsLeft: ordered.length - done + (earnedFinish.length ? 0 : finishIds.length ? 1 : 0),
    finishRate: rates.length ? Math.max(...rates) : undefined,
    chain: lab.story.length && Object.keys(lab.percent).length ? ordered.map(pct) : [],
    // asked until answered: "Finished" removes the game, "Still playing" sets extended
    endingEarned: earnedFinish.length > 0 && !sure && est.extended?.[appid] === undefined,
  };
}

// The same story facts for a ROM tile from its RetroAchievements set, whose
// Progression / Win Condition / Missable types come from the set itself (the
// backend summarises them in _ra_story). Auto-finish on beating the set
// stays in the backend (_auto_finish).
function raInfo(e?: Estimate) {
  const s = e?.ra?.story;
  if (!s || !s.total) return undefined;
  return {
    storyDone: s.done,
    storyTotal: s.total,
    storyProgress: s.done / s.total,
    nextStep: s.next,
    lastStep: s.last,
    recap: undefined as string | undefined, // recaps cover Steam games only (for now)
    nextGoal: undefined as string | undefined,
    stepsLeft: s.steps_left,
    finishRate: s.finish_rate ?? undefined,
    chain: s.chain ?? [],
    endingEarned: false,
    missableSoon: s.missable_soon,
  };
}

function rank(): { story: Ranked[]; endless: Ranked[] } {
  const est = state.estimates;
  if (!est) return { story: [], endless: [] };
  const finished = new Set(est.finished);
  pace = yourPace(est);
  const endless: Ranked[] = [];
  const withEstimate: (Ranked & { installed: boolean })[] = [];
  const without: (Ranked & { installed: boolean; last: number })[] = [];
  for (const a of playedGames()) {
    if (finished.has(a.appid) || est.set_aside?.[a.appid] !== undefined) continue;
    const e = est.games[a.appid];
    const played = isShortcut(a) ? e?.playtime ?? 0 : a.minutes_playtime_forever;
    const earned = (e?.ra?.earned ?? 0) > 0;
    if (!earned && played < Math.max(MIN_STARTED_MINUTES, (e?.hltb ?? 0) * 60 * MIN_STARTED_SHARE)) continue;
    if (isEndless(a, e)) {
      endless.push({
        appid: a.appid,
        name: a.display_name,
        weekHours: (e?.momentum ?? 0) / 60,
        last: lastPlayed(a),
        minutes: played,
        vr: isVrOnly(a),
      });
      continue;
    }
    const minutes = isShortcut(a) ? e?.playtime ?? 0 : a.minutes_playtime_forever;
    // HowLongToBeat at your pace, stretched past the playtime at which you
    // picked "Still playing" (EXTEND_FACTOR) if you did.
    const extendedAt = est.extended?.[a.appid];
    const hltb = e?.hltb ? Math.max(e.hltb * pace, extendedAt ? (extendedAt / 60) * EXTEND_FACTOR : 0) : 0;
    // The further of the two: a ROM without achievements, or one that isn't
    // the version RetroAchievements knows (so none get awarded now), still
    // moves on with playtime. Steam games use Steam's own achievements.
    const steamAch = isShortcut(a) ? undefined : steamAchievements.get(a.appid);
    const achProgress =
      e?.ra && e.ra.total > 0 && e.ra.earned > 0
        ? e.ra.earned / e.ra.total
        : steamAch && steamAch.total > 0 && steamAch.earned > 0
          ? steamAch.earned / steamAch.total
          : undefined;
    const timeProgress = hltb > 0 && minutes > 0 ? minutes / 60 / hltb : undefined;
    // Main-story achievements earned (from the labels) count too: the
    // furthest of playtime, all achievements and story steps wins.
    const lab: (ReturnType<typeof labelInfo> & { missableSoon?: number }) | undefined =
      isShortcut(a) ? raInfo(e) : labelInfo(a.appid, est);
    const parts = [timeProgress, achProgress, lab?.storyProgress || undefined].filter((p): p is number => p !== undefined);
    const progress = parts.length ? Math.max(...parts) : undefined;
    if (achProgress !== undefined && achProgress >= 1) continue; // every achievement: done
    // Past the estimate: kept at the top asking "finished?" (Finished / Still
    // playing in the Quick Access menu). It used to vanish here, right before
    // the end for anyone slower than HowLongToBeat.
    const overdue = progress !== undefined && progress >= 1;
    const installed = isShortcut(a) || !!a.installed;
    if (hltb > 0 && progress !== undefined)
      withEstimate.push({
        appid: a.appid,
        name: a.display_name,
        hoursLeft: overdue ? 0 : hltb * (1 - progress),
        overdue,
        minutes,
        last: lastPlayed(a),
        progress: Math.min(progress, 0.99),
        weekHours: (e?.momentum ?? 0) / 60,
        multiplayer: isMultiplayer(a),
        review: (isShortcut(a) ? undefined : a.review_percentage_without_bombs) || e?.review || undefined,
        controller: isController(a),
        vr: isVrOnly(a),
        installed,
        storyDone: lab?.storyDone,
        storyTotal: lab?.storyTotal || undefined,
        nextStep: lab?.nextStep,
        minutesToNext:
          lab && lab.stepsLeft > 0 && !overdue ? (hltb * (1 - progress) * 60) / lab.stepsLeft : undefined,
        finishRate: lab?.finishRate,
        ...(lab ? storyOdds(lab.chain, lab.storyDone, lab.finishRate, hltb, minutes / 60) : {}),
        milestones: lab ? milestonesAhead(lab.chain, lab.finishRate, lab.storyDone) : [],
        endingEarned: lab?.endingEarned,
        missableSoon: lab?.missableSoon,
        lastStep: lab?.lastStep,
        recap: lab?.recap,
        nextGoal: lab?.nextGoal,
      });
    else
      without.push({
        appid: a.appid,
        name: a.display_name,
        progress,
        installed,
        last: lastPlayed(a),
        controller: isController(a),
        vr: isVrOnly(a),
      });
  }
  // installed first: a game that isn't downloaded can't be played right now
  // Fewest hours left first, weighed by how much of the game is left: 10 h
  // left with 80% done sorts like 2 h (the caption still says 10 h).
  // Played in the last two weeks divides it further (momentum), a
  // multiplayer game gets a little boost, and good reviews pull a game up.
  // Finish rate (labels): games most players finish pull up a little, ones
  // few ever finish drop a little. Context: on a Switch/3DS stream or late at
  // night, games whose next story step is short pull up; with two or more
  // physical controllers, multiplayer games do. On a Monday or the 1st,
  // games paused for weeks pull up (fresh start, a way back in). Gentle
  // factors, no filters.
  const ctx = est.context;
  const hour = new Date().getHours();
  const shortSession = !!ctx?.handheld || hour >= LATE_HOUR || hour < EARLY_HOUR;
  const together = (ctx?.pads ?? 0) >= 2;
  const today = new Date();
  const freshStart = today.getDay() === 1 || today.getDate() === 1;
  const fitFactor = (r: Ranked) =>
    (freshStart && paused(r) ? 1 / COMEBACK_BOOST : 1) *
    (r.finishRate === undefined ? 1 : r.finishRate >= 50 ? 1 / 1.15 : r.finishRate < 15 ? 1.15 : 1) *
    (shortSession && r.minutesToNext !== undefined && r.minutesToNext <= SHORT_STEP_MINUTES ? 1 / 1.2 : 1) *
    (together && r.multiplayer ? 1 / 1.3 : 1);
  const score = (r: Ranked) =>
    ((r.hoursLeft! * (1 - PROGRESS_WEIGHT * (r.progress ?? 0))) /
      (1 + Math.min(r.weekHours ?? 0, MOMENTUM_CAP) / MOMENTUM_HOURS) /
      (r.multiplayer ? MULTIPLAYER_BOOST : 1) /
      reviewFactor(r.review)) *
    fitFactor(r);
  withEstimate.sort((x, y) => +y.installed - +x.installed || score(x) - score(y));
  without.sort((x, y) => +y.installed - +x.installed || y.last - x.last);
  // endless: most played first
  endless.sort((x, y) => (y.minutes ?? 0) - (x.minutes ?? 0));
  const story: Ranked[] = [...withEstimate, ...without];
  // The first tile is always the most recently played game. It is taken out
  // of wherever it ranked (including the endless row); everything else keeps
  // the recommendation order above.
  const all: Ranked[] = [...story, ...endless];
  let recent: Ranked | undefined;
  for (const r of all) if ((r.last ?? 0) > (recent?.last ?? 0)) recent = r;
  if (recent && (recent.last ?? 0) > 0) {
    const inStory = story.indexOf(recent);
    if (inStory >= 0) story.splice(inStory, 1);
    const inEndless = endless.indexOf(recent as any);
    if (inEndless >= 0) endless.splice(inEndless, 1);
    story.unshift(recent);
  }
  return { story, endless };
}

// Steam shows no playtime for non-Steam tiles: it doesn't read their
// localconfig.vdf Playtime, and a ROM tile's minutes are counted for the
// Play Together donor anyway. Put the backend's minutes on Steam's own app
// overview, so the library and home page show them.
function showShortcutPlaytime() {
  for (const [id, e] of Object.entries(state.estimates?.games ?? {})) {
    const minutes = e.playtime ?? 0;
    if (minutes <= 0) continue;
    const a = appStore.GetAppOverviewByAppID(Number(id));
    if (a && isShortcut(a) && a.minutes_playtime_forever !== minutes) a.minutes_playtime_forever = minutes;
  }
}

// Steam fills its app list for a while after it starts, and a ranking built
// from a partial list can be empty even though games are left. Committing it
// would drop the home row, the added rows and the details panel until a
// later refresh brings them back — the next refresh can be five minutes
// away, and the one render that shows the change is whatever the user does
// (moving the selection), so right after Steam starts the menu seems to
// vanish for a moment and come back later. A new ranking is held back until
// the list looks filled in: every game of the last ranking is in it, or it
// stopped growing since the previous refresh.
let lastApps = -1;
let heldBack = false;
function listFilled(): boolean {
  const count = appStore.allApps.length;
  const grew = count !== lastApps;
  lastApps = count;
  return !grew || [...state.ranked, ...state.endless].every((r) => appStore.GetAppOverviewByAppID(r.appid));
}

// false while Steam hasn't filled its app list yet
async function refresh(): Promise<boolean> {
  if (appStore.allApps.length === 0) return false;
  const ask = (a: any) => ({
    appid: a.appid,
    name: a.display_name,
    shortcut: isShortcut(a),
    minutes: isShortcut(a) ? undefined : a.minutes_playtime_forever,
    two_weeks: isShortcut(a) ? undefined : a.minutes_playtime_last_two_weeks,
  });
  const games = playedGames().map(ask);
  // Non-Steam tiles count as played only once the backend has their playtime,
  // so ask about every non-Steam tile Steam saw launched at least once.
  state.estimates = await getEstimates(games);
  // The reply names the ROM tiles RetroAchievements shows as started; ask
  // again at once with them in, rather than at the next refresh.
  const asked = new Set(games.map((g) => g.appid));
  if ([...(state.estimates.ra_started ?? []), ...(state.estimates.played_shortcuts ?? [])].some((id) => !asked.has(id)))
    state.estimates = await getEstimates(playedGames().map(ask));
  showShortcutPlaytime();
  await loadSteamAchievements(playedGames().filter((a: any) => !isShortcut(a)).map((a: any) => a.appid));
  autoFinishQueue.clear();
  let { story, endless } = rank();
  // A sure "beat the game" achievement earned: finished (once; the backend
  // remembers, so "Not finished" sticks), then rank without it.
  if (autoFinishQueue.size > 0 && state.estimates) {
    for (const appid of autoFinishQueue) {
      state.estimates.finished = await autoFinishLabel(appid);
      state.estimates.label_auto = [...(state.estimates.label_auto ?? []), appid];
    }
    autoFinishQueue.clear();
    ({ story, endless } = rank());
  }
  heldBack = !listFilled();
  if (heldBack) return true; // keep the last ranking until the list settles
  state.ranked = story;
  state.endless = endless;
  if (story.length > 0) localStorage.setItem(RANKED_KEY, JSON.stringify(story));
  localStorage.setItem(ENDLESS_KEY, JSON.stringify(endless));
  changed();
  return true;
}

const hours = (h: number) => (h < 1 ? `${Math.max(1, Math.round(h * 60))} min` : `${h.toFixed(1)} h`);

// --- hooks into Steam's UI ------------------------------------------------
//
// Steam builds the parts changed here inside its own components, so they are
// changed where React elements get created: Steam's jsx() (window.SP_JSX).
//   - home page, Recent Games row: the `games` list it is created with, and
//     its heading ("Recommended Games")
//   - home page: a details panel above the rows, the background art swapped
//     for the focused game's colours, and more rows (keyboard, endless, VR)
//   - library: a Time Left tab, its grid kept in this order (Steam would sort it)

// Shared by every copy of this plugin loaded into the same Steam session (Decky
// reloads plugins without reloading Steam): one jsx() wrapper, marked so it is
// never stacked, calling the patch of whichever copy loaded last.
type Patch = (type: any, props: any, jsx: any) => any;
const WRAPPER = Symbol.for("time-left.jsx-wrapper");
const shared: { patch: Patch | null; ours: WeakSet<object> } = ((window as any)[
  Symbol.for("time-left.shared")
] ??= { patch: null, ours: new WeakSet<object>() });

const TAB_ID = "TimeLeft";
const COLLECTION_ID = "time-left";

const memo = new WeakMap<object, { version: number; value: any }>();
// One result per Steam input and ranking, so React sees stable props.
function memoized<T>(input: object, make: () => T): T {
  const hit = memo.get(input);
  if (hit && hit.version === state.version) return hit.value;
  const value = make();
  if (value && typeof value === "object") shared.ours.add(value as object);
  memo.set(input, { version: state.version, value });
  return value;
}

function rowGames(games: number[]): number[] {
  return memoized(games, () => {
    // Steam puts a running game first, followed by a copy of it with appid 0.
    const keep = games[1] === 0 ? games.slice(0, 2) : [];
    const ids = state.ranked
      .filter((r) => !HIDDEN_HOME_APPS.has(r.appid) && r.controller !== false && !r.vr)
      .map((r) => r.appid)
      .filter((id) => id !== keep[0]);
    // the details panel starts with the row's first game
    if (focus.appid === undefined) focus.appid = keep[0] || ids[0];
    mainRowIds = ids;
    mainDisplayed = [...keep, ...ids].slice(0, ROW_SIZE);
    return mainDisplayed;
  });
}


let tabCollection: { version: number; collection: any } | null = null;
function timeLeftTab(template: any, jsx: any) {
  const base = template.content.props.collection;
  if (tabCollection?.version !== state.version) {
    const collection = new base.constructor(COLLECTION_ID, "Time Left");
    collection.SetApps(state.ranked.map((r) => r.appid));
    tabCollection = { version: state.version, collection };
  }
  return {
    id: TAB_ID,
    title: "Time Left",
    renderTabAddon: () => String(state.ranked.length),
    content: jsx(template.content.type, { ...template.content.props, collection: tabCollection.collection }),
  };
}

// The home row's heading, in Steam's language ("Recent Games").
let recentTitle: string | undefined;
const RECOMMENDED_TITLE = "Recommended Games";
const KEYBOARD_TITLE = "Recommended for Keyboard & Mouse";
const VR_TITLE = "VR Games";
const ENDLESS_TITLE = "Endless Games";

// The rows added below the home row, each with its games for this ranking.
let extraRows: { version: number; rows: { title: string; games: number[] }[] } | null = null;
function extraRowGames() {
  if (extraRows?.version !== state.version) {
    const rows = [
      { title: KEYBOARD_TITLE, games: state.ranked.filter((r) => r.controller === false && !r.vr).map((r) => r.appid) },
      // VR: unfinished story games by the ranking, then endless ones by playtime
      { title: VR_TITLE, games: [...state.ranked, ...state.endless].filter((r) => r.vr).map((r) => r.appid) },
      // Endless games last, below the story games: an order, not a gate (it
      // was hidden until a story game was played that day, which made the
      // story game a toll to pay, the kind of reward that spoils the fun).
      { title: ENDLESS_TITLE, games: state.endless.filter((r) => !r.vr).map((r) => r.appid) },
    ]
      .map((row) => ({ ...row, games: row.games.slice(0, ROW_SIZE) }))
      .filter((row) => row.games.length > 0);
    rows.forEach((row) => shared.ours.add(row.games));
    extraRows = { version: state.version, rows };
  }
  return extraRows.rows;
}
const extraRowTitle = (games: any) => extraRows?.rows.find((row) => row.games === games)?.title;
// --- home page details panel -----------------------------------------------
//
// The top half of the home page shows the game selected in any row: name,
// stats, store description and screenshots, over Steam's own big artwork of
// it. The rows fill the bottom half and scroll under the panel.

// Shorter on a short screen (a 720p Switch stream): the focused row's title
// and playtime under the covers otherwise slid under the footer.
// The home row below is drawn at ROW_ZOOM and pulled up by ROW_PULL, so the
// panel (and its character art) gets the space the smaller covers free.
const DETAILS_HEIGHT = "min(56vh, calc(100vh - 290px))";
const ROW_ZOOM = 0.8;
// A fixed pull (into the row heading's own space, which is fixed in px):
// as -7vh it pulled the covers under the panel on taller screens (16:10, 4:3).
const ROW_PULL = "-52px";
// The focused game and who listens for it: shared on window, so a plugin
// copy Decky reloaded and Steam's still-mounted rows of the last one agree.
const focus: { appid?: number; listeners: Set<() => void> } = ((shared as any).focus ??= {
  appid: undefined,
  listeners: new Set(),
});
let mainRowIds: number[] = [];
let mainDisplayed: number[] = [];
const detailsCache = new Map<number, StoreDetails>();

// Steam marks the focused tile with `gpfocus`. Read the focused game from
// the DOM: onItemFocus callbacks fire for the wrong row when moving between
// rows (jumping back to the top and leaving the panel on an old game), and
// their argument is not a reliable app id. Every row we build carries its
// name and its games in display order, so the tile's position gives the id.
let followedTile: Element | null = null;
let focusTimer: ReturnType<typeof setTimeout> | undefined;
function setFocus(appid: number) {
  if (appid <= 0) return;
  // Commit only after focus has dwelt on one game: scrolling through a row,
  // even slowly, must not crossfade the top half for each tile passed. Any
  // further focus change restarts the wait, so the panel follows the game
  // the user actually settled on.
  if (focusTimer) clearTimeout(focusTimer);
  focusTimer = setTimeout(() => {
    if (appid === focus.appid) return;
    focus.appid = appid;
    focus.listeners.forEach((f) => f());
  }, 500);
}
// A tile's row and game. Steam's own tile callbacks get no reliable app id;
// every row we build carries its name and its games in display order.
function tileGame(tile: Element): { block: Element | null; appid: number } {
  const block = tile.closest("[data-time-left-row]");
  const name = block?.getAttribute("data-time-left-row");
  const games = name === "main" ? mainDisplayed : extraRows?.rows.find((r) => r.title === name)?.games;
  if (!block || !games) return { block: null, appid: 0 };
  return { block, appid: games[[...block.querySelectorAll('[role="link"]')].indexOf(tile)] ?? 0 };
}
function followFocus() {
  // The plugin runs in SharedJSContext; the gamepad UI and its panel live in
  // the Big Picture window's document, reachable here through SteamUIStore.
  const doc: Document | undefined = (window as any).SteamUIStore?.WindowStore?.GamepadUIMainWindowInstance?.BrowserWindow?.document ?? document;
  const tile = (doc?.activeElement ?? doc?.querySelector(".gpfocus")) as Element | null;
  if (!tile || tile === followedTile || tile === doc?.body) return;
  followedTile = tile;
  const { block, appid } = tileGame(tile);
  if (!block) return;
  // Tiles that are not games ("View more in your Library") still scroll
  // their row into view, they just leave the panel on the last game.
  if (appid > 0) setFocus(appid);
  // Keep the focused row just below the panel. Steam only scrolls once a
  // tile is entirely off screen, and not past the panel. Use this document:
  // SteamUIStore is not reachable from the Big Picture page's script world.
  // The scroll lock hides overflow, but the locked box still scrolls from code.
  requestAnimationFrame(() => {
    const view = doc!.defaultView ?? window;
    const panel = doc!.querySelector("[data-time-left-details]");
    let box: HTMLElement | null = block.parentElement;
    const style = (el: Element) => view.getComputedStyle(el);
    while (box && !box.classList.contains("tl-no-scroll-front") &&
      !(box.scrollHeight > box.clientHeight + 5 && /auto|scroll/.test(style(box).overflowY)))
      box = box.parentElement;
    if (!panel || !box) return;
    const offset = block.getBoundingClientRect().top - panel.getBoundingClientRect().bottom;
    if (Math.abs(offset) > 8) box.scrollTo({ top: box.scrollTop + offset, behavior: "smooth" });
  });
}

// No-Intro's "Legend of Zelda, The - The Minish Cap" -> "The Legend of
// Zelda: The Minish Cap" (ROM tiles keep their file names).
// A ROM file's extension(s) at the end of a tile name ("Skyward Sword
// .nkit", "… .nkit.iso"). Keep in step with _ROM_SUFFIX in main.py, which
// strips the same before the HowLongToBeat/Wikipedia/RetroAchievements
// lookups (the extensions of modules/emulation/platforms.nix, plus .nkit).
const ROM_SUFFIX =
  /(\s*\.(nkit|iso|rvz|gcz|ciso|gcm|wbfs|wad|rpx|wua|wud|wux|nsp|xci|nca|nes|unf|unif|sfc|smc|n64|z64|v64|gb|gbc|gba|nds|3ds|cia|cci|zip|7z))+$/i;
const prettyName = (name: string) => {
  const clean = name
    .replace(ROM_SUFFIX, "")
    .replace(/[™®©]/g, "")
    .replace(/\s*[([][^)\]]*[)\]]/g, "")
    .replace(/^(.*?), (The|A|An)\b/, "$2 $1")
    .trim();
  // the first " - " is the subtitle's colon; later ones stay dashes
  // ("Pokemon: Yellow Version – Special Pikachu Edition")
  return clean.replace(" - ", ": ").replace(/ - /g, " – ");
};

// A story game's headline moves with its progress: early on what's done
// ("4 h in"), in the middle only the next story step, near the end what's
// left ("About 3 h left"). Motivation dips mid-way and looking back helps at
// the start, looking ahead near the end (Bonezzi et al. 2011; goal gradient).
const EARLY_PROGRESS = 0.35;
const LATE_PROGRESS = 0.65;
function headline(r: Ranked): string | undefined {
  if (r.endingEarned) return "Ending reached · finished?";
  if (r.overdue) return "Longer than expected · finished?";
  if (r.hoursLeft === undefined) return undefined;
  const p = r.progress ?? 0;
  if (p < EARLY_PROGRESS) return `${hours((r.minutes ?? 0) / 60)} in`;
  if (p < LATE_PROGRESS)
    return r.minutesToNext !== undefined ? `Next story step in ~${hours(r.minutesToNext / 60)}` : `${Math.round(p * 100)}% through`;
  return `About ${hours(r.hoursLeft)} left`;
}

// The page background: the focused game's art blurred into its colours, in
// place of Steam's own background art (crossfading between games).
function artFor(appid: number): string | undefined {
  const a = appStore.GetAppOverviewByAppID(appid);
  if (!a) return undefined;
  const pick = (f: string) => {
    try {
      const v = (appStore as any)[f]?.(a);
      return Array.isArray(v) ? v[0] : v;
    } catch {
      return undefined;
    }
  };
  // Steam asserts (and reports an error) when asked for custom images of a
  // Steam game, so only non-Steam tiles use them.
  if (isShortcut(a)) return pick("GetCustomHeroImageURLs") || pick("GetCustomVerticalCapsuleURLs");
  return pick("GetCachedVerticalCapsuleURL") || pick("GetVerticalCapsuleURLForApp");
}

// A wide picture of the game: its hero art (SteamGridDB's for non-Steam
// tiles), else the store's.
// The game's logo: SteamGridDB's (custom) for any tile, else the store's.
function logoFor(appid: number): string | undefined {
  const a = appStore.GetAppOverviewByAppID(appid);
  if (!a) return undefined;
  if (!isShortcut(a)) return `/assets/${appid}/logo.png`;
  try {
    return appStore.GetCustomLogoImageURLs(a)?.[0];
  } catch {
    return undefined;
  }
}

// The panel's title: the game's logo art (already loaded, see the panel), or
// its name in big type when it has no logo or the logo stands by the
// character art instead.
// Draw only a logo's visible part (see imageTrims); its size already is.
const trimmed = (src: string) => imageTrims.get(src) ?? src;
function TitleLogo({ name, lines, logo, size, shrink = 1, fit = 1 }: {
  name: string; lines: number; logo?: string; size?: { w: number; h: number } | null; shrink?: number; fit?: number;
}) {
  // Too small to read (a short page shrank it and the panel's font, or a
  // very wide logo): the name as text instead; shrink 0 asks for that
  // outright. In unscaled em (the panel's font times `fit`): under 3.5em,
  // about 56 px at 720p, logos (often with empty margins) got illegible.
  const tall = Math.min(8 * shrink, (24 * size?.h!) / (size?.w || 1)) * fit;
  if (!logo || !size || shrink < 0.5 || tall < 3.5)
    return (
      <FitText
        text={name}
        lines={lines}
        style={{ fontSize: "2.125em", lineHeight: 1.18, fontWeight: 700, letterSpacing: "-0.02em", color: "#F5F5F5", maxWidth: "26em" }}
      />
    );
  return (
    <img
      src={trimmed(logo)}
      alt={name}
      style={{
        // sized from the picture's known proportions, so its box is right
        // before it has decoded in this document (no jump, and the panel's
        // fit measures the real height)
        display: "block",
        width: `min(24em, 100%, ${(8 * shrink * size.w) / size.h}em)`,
        aspectRatio: `${size.w} / ${size.h}`,
        objectFit: "contain",
        objectPosition: "left bottom",
        filter: "drop-shadow(0 2px 10px rgba(0,0,0,0.55))",
      }}
    />
  );
}

function heroFor(appid: number): string | undefined {
  const a = appStore.GetAppOverviewByAppID(appid);
  if (!a) return undefined;
  if (!isShortcut(a)) return `/assets/${appid}/library_hero.jpg`;
  try {
    return appStore.GetCustomHeroImageURLs(a)?.[0] || appStore.GetCustomLandcapeImageURLs(a)?.[0];
  } catch {
    return undefined;
  }
}

// The focused game's art, blurred into its colours, one screen in size.
// Used twice with identical geometry: as the page background (pinned to the
// screen) and as the details panel's own background, so the rows scrolling
// up under the panel are hidden without a visible edge.
// A slow drift of the ambient picture. Both copies (page and panel) run the
// same animation from one shared start time, so they stay in step.
const DRIFT_SECONDS = 22;
const DRIFT_START = ((shared as any).driftStart ??= Date.now());
const DRIFT_CSS = `@keyframes timeLeftDrift {
  0% { transform: translate(-2%, -1%) scale(1.03) rotate(0deg); }
  50% { transform: translate(4%, -3%) scale(1.12) rotate(1deg); }
  100% { transform: translate(-3%, 4%) scale(1.06) rotate(-1deg); }
}
@keyframes timeLeftDriftAlt {
  0% { transform: translate(3%, 2%) scale(1.08) rotate(-1deg); }
  50% { transform: translate(-5%, -2%) scale(1.17) rotate(1deg); }
  100% { transform: translate(4%, -4%) scale(1.04) rotate(0deg); }
}
@keyframes timeLeftFade {
  from { opacity: 0; transform: translateY(8px) scale(0.985); }
  to { opacity: 1; transform: none; }
}
@keyframes timeLeftBar {
  from { transform: scaleX(0); }
  to { transform: scaleX(1); }
}
@keyframes timeLeftOut {
  from { opacity: 1; transform: none; }
  to { opacity: 0; transform: translateY(-6px) scale(0.99); }
}
@keyframes timeLeftPop {
  from { opacity: 0; transform: scale(0.94) translateY(6px); }
  60% { opacity: 1; transform: scale(1.02); }
  to { opacity: 1; transform: none; }
}
@keyframes timeLeftPopOut {
  from { opacity: 1; transform: none; }
  to { opacity: 0; transform: scale(0.96) translateY(-4px); }
}
@keyframes timeLeftCharacter {
  from { opacity: 0; transform: translateX(2em) scale(0.98); }
  to { opacity: 1; transform: none; }
}
@keyframes timeLeftRise {
  from { opacity: 0; transform: translateY(0.5em); }
  to { opacity: 1; transform: none; }
}
@keyframes timeLeftGrow {
  from { transform: scaleX(0); }
  to { transform: scaleX(1); }
}
@keyframes timeLeftDiamond {
  0% { opacity: 0; transform: translate(-50%, -50%) rotate(45deg) scale(0.2); }
  65% { opacity: 1; transform: translate(-50%, -50%) rotate(45deg) scale(1.3); }
  100% { opacity: 1; transform: translate(-50%, -50%) rotate(45deg) scale(1); }
}
@keyframes timeLeftTickIn {
  from { opacity: 0; transform: translateX(-50%) scaleY(0.3); }
  to { opacity: 1; transform: translateX(-50%) scaleY(1); }
}
@keyframes timeLeftCheer {
  0%, 100% { transform: scaleY(1); }
  40% { transform: scaleY(2.2); }
  70% { transform: scaleY(0.85); }
}
@media (prefers-reduced-motion: reduce) {
  [data-time-left-details] * { animation-duration: 0.01ms !important; animation-delay: 0ms !important; transition-duration: 0.01ms !important; }
}`;

// Text that doesn't fit scrolls instead of being cut off: one line glides
// sideways, a block of lines scrolls up; each rests at both ends, then
// glides back. Nothing moves when it fits or with reduced motion.
const SCROLL_PX_PER_SECOND = 40;
const SCROLL_REST_MS = 2500;
function reducedMotion(el?: Element | null) {
  return !!(el?.ownerDocument.defaultView ?? window).matchMedia?.("(prefers-reduced-motion: reduce)").matches;
}
function FitText({ text, lead, lines = 1, style }: { text: string; lead?: string; lines?: number; style?: any }) {
  const outer = useRef<HTMLDivElement>(null);
  const inner = useRef<HTMLDivElement>(null);
  const [overflow, setOverflow] = useState(0);
  useLayoutEffect(() => {
    const measure = () => {
      const o = outer.current, i = inner.current;
      if (!o || !i) return;
      setOverflow(Math.max(0, lines === 1 ? i.scrollWidth - o.clientWidth : i.scrollHeight - o.clientHeight));
    };
    measure();
    const view = outer.current?.ownerDocument.defaultView as any;
    const observer = view?.ResizeObserver ? new view.ResizeObserver(measure) : null;
    if (outer.current) observer?.observe(outer.current);
    return () => observer?.disconnect();
  }, [text, lines]);
  useEffect(() => {
    if (overflow <= 2 || !inner.current || reducedMotion(inner.current)) return;
    const axis = lines === 1 ? "X" : "Y";
    const scroll = (overflow / SCROLL_PX_PER_SECOND) * 1000;
    const back = Math.min(1200, scroll / 2);
    const total = SCROLL_REST_MS + scroll + SCROLL_REST_MS + back;
    const at = (ms: number) => ms / total;
    const shift = `translate${axis}(-${overflow}px)`;
    const animation = inner.current.animate(
      [
        { transform: `translate${axis}(0)`, offset: 0 },
        { transform: `translate${axis}(0)`, offset: at(SCROLL_REST_MS), easing: "ease-in-out" },
        { transform: shift, offset: at(SCROLL_REST_MS + scroll) },
        { transform: shift, offset: at(SCROLL_REST_MS + scroll + SCROLL_REST_MS), easing: "ease-in-out" },
        { transform: `translate${axis}(0)`, offset: 1 },
      ],
      { duration: total, iterations: Infinity },
    );
    // the fade moves with it: at the end, not the start, while at rest;
    // at the start (the text runs out there now), not the end, scrolled
    const rest = lines === 1 ? "-1.2em 0" : "0 -1.2em";
    const moved = "0 0";
    const fades = outer.current
      ? [
          outer.current.animate(
            [
              { maskPosition: rest, WebkitMaskPosition: rest, offset: 0 },
              { maskPosition: rest, WebkitMaskPosition: rest, offset: at(SCROLL_REST_MS), easing: "ease-in-out" },
              { maskPosition: moved, WebkitMaskPosition: moved, offset: at(SCROLL_REST_MS + scroll) },
              { maskPosition: moved, WebkitMaskPosition: moved, offset: at(SCROLL_REST_MS + scroll + SCROLL_REST_MS), easing: "ease-in-out" },
              { maskPosition: rest, WebkitMaskPosition: rest, offset: 1 },
            ] as any,
            { duration: total, iterations: Infinity },
          ),
        ]
      : [];
    return () => {
      animation.cancel();
      fades.forEach((f) => f.cancel());
    };
  }, [overflow, lines]);
  // A soft fade where text runs out of the box, only while it overflows:
  // one mask 1.2em longer than the box with a fade at each end, shifted so
  // only the end's fade shows at rest (and only the start's when scrolled).
  const edge = lines === 1 ? "to right" : "to bottom";
  const fade = `linear-gradient(${edge}, transparent 0, black 1.2em, black calc(100% - 1.2em), transparent 100%)`;
  const maskSize = lines === 1 ? "calc(100% + 1.2em) 100%" : "100% calc(100% + 1.2em)";
  const maskRest = lines === 1 ? "-1.2em 0" : "0 -1.2em";
  const lineHeight = style?.lineHeight ?? 1.3;
  return (
    <div
      ref={outer}
      style={{
        ...style,
        overflow: "hidden",
        ...(lines === 1 ? { whiteSpace: "nowrap" } : { maxHeight: `${lines * lineHeight}em` }),
        ...(overflow > 2
          ? {
              maskImage: fade, WebkitMaskImage: fade,
              maskSize, WebkitMaskSize: maskSize,
              maskPosition: maskRest, WebkitMaskPosition: maskRest,
              maskRepeat: "no-repeat", WebkitMaskRepeat: "no-repeat",
            }
          : {}),
      }}
    >
      <div ref={inner} style={{ display: lines === 1 ? "inline-block" : "block" }}>
        {lead && <span style={{ fontWeight: 600, color: "#F5F5F5" }}>{lead} </span>}
        {text}
      </div>
    </div>
  );
}

// One-time celebration: remember per game how many story steps were done
// when the panel last showed it, and how many milestones were still ahead.
// A step or milestone passed since then plays once; it is stored when shown.
const SEEN_KEY = "time-left:seen";
function useSeen(appid?: number, done?: number, ahead?: number) {
  const [before] = useState(() => {
    try {
      return JSON.parse(localStorage.getItem(SEEN_KEY) ?? "{}");
    } catch {
      return {};
    }
  });
  const prev = appid ? before[appid] : undefined;
  useEffect(() => {
    if (!appid || done === undefined) return;
    const t = setTimeout(() => {
      try {
        const all = JSON.parse(localStorage.getItem(SEEN_KEY) ?? "{}");
        all[appid] = { done, ahead: ahead ?? 0 };
        localStorage.setItem(SEEN_KEY, JSON.stringify(all));
      } catch {}
    }, 2500); // only once it has actually been seen
    return () => clearTimeout(t);
  }, [appid, done, ahead]);
  const stepDone = prev && done !== undefined && done > prev.done ? prev.done : undefined;
  const milestonePassed = prev && ahead !== undefined && ahead < prev.ahead && done !== undefined && done > prev.done;
  return { stepDone, milestonePassed: !!milestonePassed };
}

function AmbientLayers() {
  const [layers, setLayers] = useState<{ src: string; key: number }[]>([]);
  const [visibleKey, setVisibleKey] = useState<number | null>(null);
  // A new layer must start transparent: mounting it at opacity 1 makes the
  // background colours snap in while only the old layer fades out.
  useEffect(() => {
    const last = layers[layers.length - 1];
    if (!last || visibleKey === last.key) return;
    let done = false;
    const pre = new Image();
    const reveal = () => {
      if (done) return;
      done = true;
      // Two frames: the new layer must be painted at opacity 0 before the
      // change to 1, otherwise the browser skips the transition entirely.
      requestAnimationFrame(() => requestAnimationFrame(() => setVisibleKey(last.key)));
    };
    // Set src first: a fresh Image() reports complete=true with no src,
    // which would reveal the new layer before its art has loaded.
    pre.src = last.src;
    if (pre.complete) reveal();
    else {
      pre.onload = reveal;
      pre.onerror = reveal;
    }
    return () => { pre.onload = null; pre.onerror = null; };
  }, [layers, visibleKey]);
  useEffect(() => {
    let n = 0;
    const show = () => {
      const src = focus.appid ? artFor(focus.appid) : undefined;
      if (src) setLayers((old) => (old[old.length - 1]?.src === src ? old : [...old.slice(-1), { src, key: ++n }]));
    };
    show();
    focus.listeners.add(show);
    return () => {
      focus.listeners.delete(show);
    };
  }, []);
  return (
    <div
      style={{
        position: "absolute",
        top: 0,
        left: 0,
        width: "100vw",
        height: "100vh",
        overflow: "hidden",
        pointerEvents: "none",
        background: "#0e141b",
      }}
    >
      <style>{DRIFT_CSS}</style>
      <div
        style={{
          position: "absolute",
          inset: 0,
          animation: `timeLeftDrift ${DRIFT_SECONDS}s ease-in-out infinite alternate`,
          animationDelay: `-${((Date.now() - DRIFT_START) / 1000) % (2 * DRIFT_SECONDS)}s`,
        }}
      >
        {layers.map((layer) => (
          <img
            key={layer.key}
            src={layer.src}
            style={{
              position: "absolute",
              top: "-15%",
              left: "-15%",
              width: "130%",
              height: "130%",
              objectFit: "cover",
              filter: "blur(80px) saturate(1.6) brightness(0.55)",
              // Keep the old layer up until the new one has loaded, then
              // crossfade slowly: fading the old one out on arrival dips to
              // the base colour before the new art is ready to show.
              opacity: visibleKey === layer.key ? 1 : 0,
              transition: "opacity 1.1s ease-in-out",
            }}
          />
        ))}
      </div>
      {/* A second, offset layer drifts the other way so the colours move,
          rather than sitting as one static blurred picture. */}
      <div
        style={{
          position: "absolute",
          inset: "-8%",
          opacity: 0.45,
          animation: `timeLeftDriftAlt ${Math.round(DRIFT_SECONDS * 1.4)}s ease-in-out infinite alternate`,
          animationDelay: `-${((Date.now() - DRIFT_START) / 1000) % (2 * DRIFT_SECONDS * 1.4)}s`,
        }}
      >
        {layers.map((layer) => (
          <img
            key={layer.key}
            src={layer.src}
            style={{
              position: "absolute",
              top: "-12%",
              left: "-12%",
              width: "124%",
              height: "124%",
              objectFit: "cover",
              filter: "blur(110px) saturate(2) brightness(0.6)",
              opacity: visibleKey === layer.key ? 1 : 0,
              transition: "opacity 1.1s ease-in-out",
            }}
          />
        ))}
      </div>
      <div
        style={{
          position: "absolute",
          inset: 0,
          background: "radial-gradient(ellipse at 30% 20%, rgba(14,20,27,0) 0%, rgba(14,20,27,0.55) 70%)",
        }}
      />
    </div>
  );
}

// Steam starts the page's content below its top bar (54 px at 1080p-ish
// scale). The background and the panel are pulled up by that much so they
// reach the top edge instead of leaving Steam's dark page background there.
let topOffset: number | undefined;
function useTopOffset(ref: { current: HTMLElement | null }) {
  const [offset, setOffset] = useState(topOffset ?? 0);
  useLayoutEffect(() => {
    if (topOffset !== undefined || !ref.current) return;
    const el = ref.current;
    const view = el.ownerDocument.defaultView!;
    let box = el.parentElement;
    while (box && !(box.scrollHeight > box.clientHeight + 5 && /auto|scroll/.test(view.getComputedStyle(box).overflowY)))
      box = box.parentElement;
    if (!box) return;
    const natural = el.getBoundingClientRect().top - box.getBoundingClientRect().top + box.scrollTop;
    if (natural > 0 && natural < 200) {
      topOffset = natural;
      setOffset(natural);
    }
  }, []);
  return offset;
}

// Page background, in place of Steam's background art: pinned to the screen
// (sticky, taking no space) behind the rows.
function Ambient() {
  const ref = useRef<HTMLDivElement>(null);
  const offset = useTopOffset(ref);
  return (
    <div
      ref={ref}
      style={{
        position: "sticky",
        top: 0,
        height: "100vh",
        marginTop: -offset,
        marginBottom: `calc(-100vh + ${offset}px)`,
        zIndex: 0,
        pointerEvents: "none",
      }}
    >
      <AmbientLayers />
    </div>
  );
}

// The Time Left rows are the front menu: hide Steam's own tabs/news strip
// underneath them whenever our home panel is mounted.
const markedScrollBoxes = new WeakSet<Element>();
function hideSteamFrontContent() {
  const doc: Document | undefined =
    (window as any).SteamUIStore?.WindowStore?.GamepadUIMainWindowInstance?.BrowserWindow?.document ?? document;
  if (!doc?.querySelector("[data-time-left-details]")) return;
  if (!doc.querySelector("style[data-tl-hide-front]")) {
    const style = doc.createElement("style");
    style.setAttribute("data-tl-hide-front", "");
    style.textContent =
      ".tl-hide-front-content { display: none !important; }" +
      ".tl-no-scroll-front { overflow: hidden !important; }";
    doc.head.appendChild(style);
  }
  // Hide every container of Steam's lower home content: the tab bar and
  // the news strip are separate nodes, and React can split them further.
  // Also hide its top bar (search, notifications, profile), never our panel.
  const width = doc.documentElement.clientWidth;
  let box: HTMLElement | null = doc.querySelector("[data-time-left-details]")?.parentElement ?? null;
  const view = doc.defaultView ?? window;
  const styleOf = (el: Element) => view.getComputedStyle(el);
  while (box && !(box.scrollHeight > box.clientHeight + 5 && /auto|scroll/.test(styleOf(box).overflowY)))
    box = box.parentElement;
  if (box) {
    box.classList.add("tl-no-scroll-front");
    if (!markedScrollBoxes.has(box)) {
      markedScrollBoxes.add(box);
      box.scrollTop = 0;
    }
  }
  for (const el of doc.querySelectorAll("div")) {
    const text = el.textContent || "";
    if (text.includes("@keyframes") || el.querySelector("[data-time-left-details]")) continue;
    const lower = (text.includes("What's New") && text.includes("Friends")) ||
      (text.includes("Yesterday") && text.includes("News"));
    const rect = el.getBoundingClientRect();
    const top = rect.top <= 2 && rect.height >= 24 && rect.height <= 90 && rect.width >= width * 0.8;
    if (lower || top) el.classList.add("tl-hide-front-content");
  }
  // display:none does not take Steam's tabs out of gamepad navigation: Down
  // past our last row would focus them, invisibly. Turn off their nav nodes.
  // Steam can reset a node's properties on render, so check every tick.
  for (const hidden of doc.querySelectorAll(".tl-hide-front-content"))
    for (const el of [hidden, ...hidden.querySelectorAll(".Panel, .Focusable")]) {
      const node = navNode(el);
      if (!node?.m_Properties || node.m_Properties.focusable === false || !hidden.contains(node.m_element)) continue;
      node.m_Properties = { ...node.m_Properties, focusable: false, childFocusDisabled: true, fnCanTakeFocus: () => false };
    }
}
// Steam's gamepad navigation node of an element, from its React fiber.
function navNode(el: Element): any {
  const key = Object.keys(el).find((k) => k.startsWith("__reactFiber"));
  let fiber = key ? (el as any)[key] : null;
  for (let i = 0; i < 4 && fiber; i++, fiber = fiber.return) if (fiber.memoizedProps?.node) return fiber.memoizedProps.node;
  return null;
}

// Steam scrolls a focused row only until its bottom touches the screen, so
// the footer hid its title and the gap above stayed empty (2026-12-22):
// after Steam's scroll, put the focused row where the first row sits under
// the panel. The rows' offset from the first row doesn't change with the
// scroll, so that difference is the scroll position.
const GLIDE_MS = 250;
function usePinFocusedRow(ref: { current: HTMLElement | null }) {
  useEffect(() => {
    const doc = ref.current?.ownerDocument;
    if (!doc) return;
    let frame = 0;
    const onFocus = (e: Event) => {
      const block = (e.target as HTMLElement | null)?.closest?.("[data-time-left-row]");
      const main = doc.querySelector('[data-time-left-row="main"]');
      const cover = (el: Element) => el.children[1] ?? el;
      if (!block || !main) return;
      let box = main.parentElement;
      while (box && !(box.scrollHeight > box.clientHeight + 5 && box.contains(ref.current))) box = box.parentElement;
      if (!box) return;
      const scroller = box;
      const started = performance.now();
      const from = scroller.scrollTop;
      cancelAnimationFrame(frame);
      // Glide there (ease-out), then hold it while Steam's own scroll
      // animation runs out, since that would pull the row back down.
      const pin = () => {
        const target = block === main ? 0
          : cover(block).getBoundingClientRect().top - cover(main).getBoundingClientRect().top;
        const t = Math.min(1, (performance.now() - started) / GLIDE_MS);
        scroller.scrollTop = from + (target - from) * (1 - (1 - t) ** 3);
        if (performance.now() - started < 600) frame = requestAnimationFrame(pin);
      };
      frame = requestAnimationFrame(pin);
    };
    doc.addEventListener("focusin", onFocus, true);
    return () => {
      cancelAnimationFrame(frame);
      doc.removeEventListener("focusin", onFocus, true);
    };
  }, []);
}

// --- home panel pieces (design: review-final, 2026-12-23) -------------------

// "about 40 min", "1½ h", "6 h": estimates rounded so they don't look exact
function roughTime(minutes: number): string {
  if (minutes < 60) return `${Math.max(5, Math.round(minutes / 5) * 5)} min`;
  const h = minutes / 60;
  if (h < 4) {
    const half = Math.round(h * 2) / 2;
    return `${Math.floor(half)}${half % 1 ? "½" : ""} h`;
  }
  return `${Math.round(h)} h`;
}

// One progress statement. Story steps are "part n of N" (Steam names no
// unit); the last part points at the credits.
function panelHeadline(r: Ranked): string | undefined {
  if (r.endingEarned) return "Ending reached · finished?";
  const n = r.storyTotal ?? 0;
  const part = Math.min((r.storyDone ?? 0) + 1, n);
  if (r.overdue)
    return n ? `Part ${part} of ${n} · almost through · finished?` : "Longer than a typical playthrough · finished?";
  if (n && r.minutesToNext !== undefined)
    return part >= n
      ? `Last part · about ${roughTime(r.minutesToNext)} to the credits`
      : `Part ${part} of ${n} · about ${roughTime(r.minutesToNext)} left`;
  if (r.hoursLeft !== undefined) return `About ${roughTime(r.hoursLeft * 60)} left to beat`;
  return undefined;
}

// One soft colour per game from its art (the most colourful hue, at a fixed
// lightness so it never shouts), for the bar only. Art from another origin
// can't be read: then a warm sand.
const ACCENT_FALLBACK = "hsl(35, 45%, 74%)";
const accentCache = new Map<number, string>();
const accentLoads = new Set<number>();
function loadAccent(appid: number) {
  if (accentCache.has(appid) || accentLoads.has(appid)) return;
  const src = heroFor(appid) ?? logoFor(appid);
  if (!src) return void accentCache.set(appid, ACCENT_FALLBACK);
  accentLoads.add(appid);
  const done = (colour: string) => {
    accentCache.set(appid, colour);
    accentLoads.delete(appid);
    assetsChanged();
  };
  const img = new Image();
  img.crossOrigin = "anonymous";
  img.onload = () => {
    let colour = ACCENT_FALLBACK;
    try {
      const c = document.createElement("canvas");
      c.width = c.height = 48;
      const g = c.getContext("2d")!;
      g.drawImage(img, 0, 0, 48, 48);
      const px = g.getImageData(0, 0, 48, 48).data;
      const buckets = new Array(12).fill(0);
      for (let i = 0; i < px.length; i += 4) {
        const [r, gr, b] = [px[i] / 255, px[i + 1] / 255, px[i + 2] / 255];
        const max = Math.max(r, gr, b), min = Math.min(r, gr, b), l = (max + min) / 2, d = max - min;
        if (d < 0.08 || l < 0.15 || l > 0.92) continue;
        const h = max === r ? ((gr - b) / d) % 6 : max === gr ? (b - r) / d + 2 : (r - gr) / d + 4;
        buckets[Math.floor((((h * 60) + 360) % 360) / 30)] += d;
      }
      const best = buckets.indexOf(Math.max(...buckets));
      if (buckets[best] > 0) colour = `hsl(${best * 30 + 15}, 45%, 74%)`;
    } catch {}
    done(colour);
  };
  img.onerror = () => done(ACCENT_FALLBACK);
  img.src = src;
}

// The game's character art (a transparent cut-out) from the backend, cached.
// crop: the figure's box in the image, [left, top, right, bottom] as fractions;
// layout: placement hints (see _LAYOUT in main.py); w/h: the image's size.
type Layout = {
  scale?: number;
  x?: number;
  y?: number;
  logo?: "head" | "legs" | "title" | "none";
  logoScale?: number;
  logoX?: number;
  logoY?: number;
};
type Character = { url: string; flip: boolean; crop?: number[] | null; layout?: Layout };
const getCharacter = callable<[appid: number, key: string], Character>("get_character");
// a non-Steam game (ROM tile) is looked up by its name in the shared index
const characterKey = (appid: number) => {
  const a = appStore.GetAppOverviewByAppID(appid);
  if (!a || !isShortcut(a)) return "";
  const name = String(a.display_name ?? "").toLowerCase().replace(ROM_SUFFIX, "");
  return "title:" + name.replace(/[^a-z0-9]+/g, "-").replace(/^-|-$/g, "");
};
// "none yet" (url "") is asked again after a few minutes (art can be added any time)
const characterCache = new Map<number, Character & { at: number }>();
const characterLoads = new Set<number>();
const CHARACTER_RETRY_MS = 5 * 60 * 1000;
const CHARACTER_KEEP = 20;
function loadCharacter(appid: number) {
  const hit = characterCache.get(appid);
  if (hit) {
    // used again: newest in the cache's order, so the shown game and its
    // neighbours are never the ones dropped
    characterCache.delete(appid);
    characterCache.set(appid, hit);
  }
  if (characterLoads.has(appid) || (hit && (hit.url || Date.now() - hit.at < CHARACTER_RETRY_MS))) return;
  // asking again ("none" a while ago): not ready until it answers, so new
  // art doesn't arrive after the game is shown (the wait still bounds it)
  if (hit) characterCache.delete(appid);
  characterLoads.add(appid);
  getCharacter(appid, characterKey(appid))
    .then(async (c) => {
      const url = c?.url ?? "";
      // decoded before it is shown: its size places it (and the logo)
      if (url) await loadImage(url);
      characterCache.set(appid, {
        url: url && imageSizes.get(url) ? url : "",
        flip: !!c?.flip,
        crop: c?.crop,
        layout: c?.layout ?? {},
        at: Date.now(),
      });
      // a picture that didn't decode is not kept either
      if (url && !imageSizes.get(url)) forgetPicture(url);
      // At most CHARACTER_KEEP pictures (data URLs, can be MBs each). A Map
      // keeps insertion order, so the first entry is the oldest; the new
      // one is set first, so a picture it shares with an evicted game stays.
      while (characterCache.size > CHARACTER_KEEP) {
        const [oldest, old] = characterCache.entries().next().value!;
        characterCache.delete(oldest);
        forgetPicture(old.url);
      }
    })
    .catch(() => characterCache.set(appid, { url: "", flip: false, at: Date.now() }))
    .finally(() => {
      characterLoads.delete(appid);
      assetsChanged();
    });
}
// Drop a character picture's size and load, unless another game still uses
// the same picture (a Steam game and its ROM tile can share an index entry).
function forgetPicture(url: string) {
  if (!url || [...characterCache.values()].some((c) => c.url === url)) return;
  imageSizes.delete(url);
  imageLoads.delete(url);
}
// Start loading all of a game's panel assets.
function loadAssets(appid: number): Promise<unknown> {
  loadAccent(appid);
  loadCharacter(appid);
  const logo = logoFor(appid);
  return Promise.all([loadDetails(appid), logo ? loadImage(logo, true) : null]);
}
// games whose load is scheduled but not started (see Details): not ready
const assetsScheduled = new Set<number>();
const assetsReady = (appid: number) => {
  if (assetsScheduled.has(appid)) return false;
  const logo = logoFor(appid);
  // failed details count as here only while no retry is on its way
  const details = detailsCache.has(appid) || (detailsFailed.has(appid) && !detailsLoads.has(appid));
  return details && characterCache.has(appid) && accentCache.has(appid) && (!logo || imageSizes.has(logo));
};

// Your newest screenshot of this game, only if taken within 3 days of your
// last session (an old one says nothing about where you are).
function useOwnScreenshot(appid?: number, last?: number): string | undefined {
  // keyed by game: the last game's picture must not show for a frame
  const [shot, setShot] = useState<{ appid?: number; url?: string }>({});
  useEffect(() => {
    const api = (SteamClient as any).Screenshots;
    if (!appid || !api?.GetAllLocalScreenshots) return;
    let gone = false;
    Promise.resolve(api.GetAllLocalScreenshots())
      .then((list: any[]) => {
        const mine = (list ?? []).filter((s) => s?.nAppID === appid && s?.strUrl);
        mine.sort((x, y) => (y.nCreated ?? 0) - (x.nCreated ?? 0));
        const s = mine[0];
        if (!gone && s && (!last || Math.abs(last - (s.nCreated ?? 0)) <= 3 * 86400)) setShot({ appid, url: s.strUrl });
      })
      .catch(() => {});
    return () => {
      gone = true;
    };
  }, [appid, last]);
  return shot.appid === appid ? shot.url : undefined;
}

// The story bar (review-final-2 §4): 824 px wide, one segment per story step
// (done in the accent, the current one filled by time up to 90%, a white
// "now" tick on its edge), milestone diamonds in 20 px gaps (next solid,
// later hollow). Under it, the odds line next to the next diamond and
// "Credits" at the end. 31-50 steps: thinner gaps; over 50: one continuous
// track split only at milestones. `total` 0: one continuous bar by hours.
const TRACK = "rgba(255,255,255,0.26)";
function StoryBar({ r, accent, notStarted, celebrate }: {
  r?: Ranked; accent: string; notStarted?: number; celebrate?: { stepDone?: number; milestonePassed: boolean };
}) {
  // entrance: done segments fill one after another, then the current one,
  // then the tick slides in and the diamonds pop; a step finished since the
  // game was last shown gives its segment one small bounce
  const FILL_START = 0.25, FILL_STEP = 0.05;
  const n = notStarted ?? r?.storyTotal ?? 0;
  const done = r ? Math.min(r.storyDone ?? 0, n) : 0;
  const frac = r ? Math.max(0, Math.min(0.9, n ? (r.progress ?? 0) * n - done : r.progress ?? 0)) : 0;
  const thin = n > 30;
  const gap = thin ? "0.19em" : "0.375em";
  const milestoneGap = thin ? "0.75em" : "1.25em";
  const size = thin ? "0.5em" : "0.75em";
  const marks = notStarted ? new Map<number, boolean>() : new Map((r?.milestones ?? []).map((m, i) => [m.after, i === 0]));
  const odds = r && !notStarted ? oddsLine(r) : undefined;
  const nextAt = r?.milestones?.[0]?.after;
  // where the next diamond sits along the bar, to put its label beside it
  const nextX = nextAt !== undefined && n ? nextAt / n : undefined;
  // the white "now" tick, kept just inside its segment
  const fillsEnd = FILL_START + (done + 1) * FILL_STEP + 0.35;
  const tickAt = (fraction: number) => (
    <div style={{ position: "absolute", top: "-0.375em", left: `${Math.min(Math.max(fraction * 100, 4), 96)}%`, width: "0.25em", height: "1.25em", borderRadius: "0.125em", background: "#F5F5F5", transform: "translateX(-50%)", animation: `timeLeftTickIn 0.35s cubic-bezier(0.22, 1, 0.36, 1) ${fillsEnd}s both` }} />
  );
  const diamond = (next: boolean) => (
    <div style={{ flex: `0 0 calc(${milestoneGap} - 2 * ${gap})`, position: "relative" }}>
      <div
        style={{
          position: "absolute", left: "50%", top: "50%", width: size, height: size, borderRadius: "0.125em",
          transform: "translate(-50%, -50%) rotate(45deg)",
          animation: `timeLeftDiamond 0.45s cubic-bezier(0.22, 1, 0.36, 1) ${fillsEnd + 0.1}s both`,
          ...(next ? { background: accent } : { boxShadow: "inset 0 0 0 0.125em rgba(255,255,255,0.75)" }),
        }}
      />
    </div>
  );
  const fill = (width: number, order = 0) => (
    <div style={{ position: "absolute", left: 0, top: 0, bottom: 0, width: `${width * 100}%`, borderRadius: "0.25em", background: accent, transformOrigin: "left", animation: `timeLeftGrow 0.45s cubic-bezier(0.22, 1, 0.36, 1) ${FILL_START + order * FILL_STEP}s both` }} />
  );
  const parts: any[] = [];
  if (!n || n > 50) {
    // continuous: by hours (no story data), or split only where milestones sit
    const cuts = n ? [0, ...[...marks.keys()].sort((x, y) => x - y), n] : [0, 1];
    const at = n ? done + frac : frac;
    for (let k = 0; k + 1 < cuts.length; k++) {
      const [s, e] = [cuts[k], cuts[k + 1]];
      const filled = Math.max(0, Math.min(e, at) - s) / (e - s);
      parts.push(
        <div key={`c${k}`} style={{ flex: e - s, position: "relative", borderRadius: "0.25em", background: TRACK }}>
          {fill(filled)}
          {r && at >= s && at < e && tickAt(filled)}
        </div>,
      );
      if (k + 2 < cuts.length) parts.push(<div key={`m${k}`} style={{ display: "contents" }}>{diamond(!!marks.get(e))}</div>);
    }
  } else {
    for (let i = 0; i < n; i++) {
      const current = r && i === done;
      const cheer = celebrate?.stepDone !== undefined && i >= celebrate.stepDone && i < done;
      parts.push(
        <div
          key={`s${i}`}
          style={{
            flex: 1, position: "relative", borderRadius: "0.25em",
            background: notStarted && i === 0 ? accent : TRACK, opacity: notStarted && i === 0 ? 0.35 : 1,
            ...(cheer ? { animation: `timeLeftCheer 0.5s ease-out ${FILL_START + (i + 1) * FILL_STEP + 0.4}s both` } : {}),
          }}
        >
          {i < done && fill(1, i)}
          {current && frac > 0 && fill(frac, i)}
          {current && tickAt(frac)}
        </div>,
      );
      if (marks.has(i + 1)) parts.push(<div key={`m${i}`} style={{ display: "contents" }}>{diamond(!!marks.get(i + 1))}</div>);
    }
  }
  // scrolls (FitText) when even the whole width under the bar is too narrow
  const label = odds && (
    <FitText
      lead={`${celebrate?.milestonePassed ? "Milestone passed · " : ""}${odds.ratio}`}
      text={odds.rest.trim()}
      style={{ animation: `timeLeftRise 0.45s cubic-bezier(0.22, 1, 0.36, 1) ${fillsEnd + 0.15}s both` }}
    />
  );
  // the label starts at its diamond on the left half of the bar, ends at it on the right half
  const anchorRight = nextX !== undefined && nextX > 0.5;
  const credits = n > 0 && !anchorRight;
  return (
    <div style={{ width: "51.5em", maxWidth: "100%", marginTop: "1em" }}>
      <div role="img" aria-label={n ? `Part ${Math.min(done + 1, n)} of ${n}` : "Progress"} style={{ display: "flex", gap, height: "0.5em" }}>
        {parts}
      </div>
      <div style={{ position: "relative", height: "1.5em", marginTop: "0.6em", fontSize: "1.125em", lineHeight: 1.33, fontWeight: 500, color: "#D6D6D6", fontVariantNumeric: "tabular-nums" }}>
        {notStarted ? <span style={{ position: "absolute", left: 0 }}>Start here</span> : null}
        {label && (
          // beside its diamond; a spacer that shrinks first moves the label
          // towards the middle when it doesn't fit there (a narrow screen),
          // so it never runs off the bar's start or end
          // (it stops short of "Credits" at the end, when that is shown)
          <div style={{ position: "absolute", inset: credits ? "0 5em 0 0" : 0, display: "flex", justifyContent: anchorRight ? "flex-end" : "flex-start" }}>
            {nextX !== undefined && !anchorRight && <span style={{ flex: `0 1 calc(${nextX * 100}% - 0.5em)` }} />}
            <div style={{ flex: "0 1 auto", minWidth: 0 }}>{label}</div>
            {nextX !== undefined && anchorRight && <span style={{ flex: `0 1 calc(${(1 - nextX) * 100}% - 0.5em)` }} />}
          </div>
        )}
        {credits && (
          <span style={{ position: "absolute", right: 0, ...(n - done <= 1 && r ? { color: "#F5F5F5", fontWeight: 600 } : {}) }}>Credits</span>
        )}
      </div>
    </div>
  );
}

// The line under the bar: the next milestone, or once all are behind you how
// many who get this far finish (only from 2 in 3 up).
function oddsLine(r: Ranked): { ratio: string; rest: string } | undefined {
  const next = r.milestones?.[0];
  if (next) return { ratio: next.ratio, rest: ` players who reach part ${next.after + 1} finish the story` };
  const c = r.finishChance;
  if (c === undefined || c < 66) return undefined;
  const ratio = c >= 90 ? "9 in 10" : c >= 80 ? "4 in 5" : c >= 75 ? "3 in 4" : "2 in 3";
  return { ratio, rest: " players who get this far finish the story" };
}

// --- character and logo placement -------------------------------------------
//
// The character is drawn as a real box the size of its figure (the crop of
// the image, scaled to fit), so the logo can be placed against it. Sizes in
// px, measured from the panel.
type Box = { left: number; top: number; width: number; height: number };
type PanelSize = { width: number; height: number; em: number; vw: number; vh: number };
// Waiting longer than this for a game's assets shows it anyway.
const ASSET_WAIT_MS = 700;
const ASSET_WAIT_FIRST_MS = 1500;
function figureBox(c: Character, size: { w: number; h: number }, p: PanelSize): Box {
  const l = c.layout ?? {};
  const [cl, ct, cr, cb] = c.crop ?? [0, 0, 1, 1];
  const aspect = (size.w * (cr - cl)) / Math.max(1, size.h * (cb - ct));
  // head near the top of the panel, feet running past its floor (faded),
  // far enough left that the bar's end, NEXT and the facts overlap it; on
  // screens wider than 16:9 it stays within the 16:9 area like the text
  // Narrower than 16:9 (4:3, 16:10) the text column is narrower and its
  // lines run into the figure: draw it smaller and nearer the edge there.
  const narrow = Math.max(0.75, Math.min(1, p.vw / p.vh / (16 / 9)));
  const scale = (l.scale ?? 1) * narrow;
  const tall = p.height * 1.18 * scale;
  const width = Math.min(aspect * tall, p.width * 0.42 * scale);
  const right = p.width - Math.max(10 * narrow * p.vw, 100 * p.vw - 177.78 * p.vh + 10 * p.vw) + (l.x ?? 0) * p.em;
  return { left: right - width, top: p.height * 0.04 + (l.y ?? 0) * p.em, width, height: width / aspect };
}
const overlaps = (a: Box, b: Box, margin: number) =>
  a.left < b.left + b.width + margin &&
  b.left < a.left + a.width + margin &&
  a.top < b.top + b.height + margin &&
  b.top < a.top + a.height + margin;
// The logo by the character: beside its head (its right edge 2em into the
// figure, like key art) or over its legs, at most 22 x 9 em. It shrinks
// until it clears the text and stays on the panel; null if even a small one
// collides (the panel then shows it as the title instead).
function logoBox(
  spot: "head" | "legs",
  logo: { w: number; h: number },
  fig: Box,
  l: Layout,
  p: PanelSize,
  padLeft: number,
  obstacles: Box[],
): Box | null {
  const em = p.em, k = l.logoScale ?? 1;
  for (let f = 1; f > 0.2; f *= 0.92) {
    const s = Math.min((22 * em * k * f) / logo.w, (9 * em * k * f) / logo.h);
    const width = logo.w * s, height = logo.h * s;
    // too small to read: give up rather than show a postage stamp
    if (height < 2.5 * em && width < 12 * em) break;
    // beside the head: one spot. Over the legs: from the panel's floor
    // upwards (at most to the figure's middle) until it clears the text.
    const tops =
      spot === "head"
        ? [em]
        : Array.from({ length: 40 }, (_, i) => p.height - 1.2 * em - height - i * 0.5 * em).filter(
            (top) => top + height / 2 >= fig.top + fig.height / 2,
          );
    const left = spot === "head" ? fig.left + 2 * em - width : fig.left + fig.width / 2 - width / 2;
    for (const top of tops) {
      const box = { left: left + (l.logoX ?? 0) * em, top: top + (l.logoY ?? 0) * em, width, height };
      const inside =
        box.left >= padLeft && box.top >= 0.25 * em && box.left + box.width <= p.width - 0.5 * em && box.top + box.height <= p.height;
      // the text's lines rise 0.5em into place: keep a full em clear of them
      if (inside && !obstacles.some((o) => overlaps(o, box, em))) return box;
    }
  }
  return null;
}

function Details() {
  useAssets();
  const [appid, setAppid] = useState(focus.appid);
  const [shown, setShown] = useState(focus.appid);
  const [leaving, setLeaving] = useState(false);
  useEffect(() => {
    if (appid === shown) return;
    setLeaving(true);
    // the panel's own window: the setting lives in Big Picture's document
    const ms = reducedMotion(ref.current) ? 0 : 150;
    const t = setTimeout(() => { setShown(appid); setLeaving(false); }, ms);
    return () => clearTimeout(t);
  }, [appid, shown]);
  useEffect(() => {
    const f = () => setAppid(focus.appid);
    focus.listeners.add(f);
    return () => {
      focus.listeners.delete(f);
    };
  }, []);
  // Start loading the game the moment focus settles on it (during the leave
  // animation), its neighbours after it; show it once all of it is here.
  const [waited, setWaited] = useState<number>();
  useEffect(() => {
    if (!appid) return;
    let gone = false;
    // A moment first, inside the leave animation: scrolling along a row
    // must not fetch every game passed (setFocus already waits for focus to
    // dwell 500 ms on a tile; this covers focus set any other way). With
    // reduced motion there is no leave animation to hide it: load at once.
    const quick = reducedMotion(ref.current);
    assetsScheduled.add(appid);
    const start = () => {
      assetsScheduled.delete(appid);
      loadAssets(appid).then(async () => {
        for (const id of neighbours(appid)) if (!gone) await loadAssets(id);
      });
    };
    const load = quick ? undefined : setTimeout(start, 120);
    if (quick) start();
    // never asked for its character yet (a first visit, the art may still
    // be downloading): wait longer for it before showing the game
    const wait = characterCache.has(appid) ? ASSET_WAIT_MS : ASSET_WAIT_FIRST_MS;
    const t = setTimeout(() => setWaited(appid), wait);
    return () => {
      gone = true;
      assetsScheduled.delete(appid);
      clearTimeout(load);
      clearTimeout(t);
    };
  }, [appid]);
  const a = shown ? appStore.GetAppOverviewByAppID(shown) : undefined;
  const ready = !!shown && (assetsReady(shown) || waited === shown);
  const info = shown ? detailsCache.get(shown) : undefined;
  const r = shown ? state.ranked.find((x) => x.appid === shown) : undefined;
  const endless = shown ? state.endless.find((x) => x.appid === shown) : undefined;
  const accent = (shown && accentCache.get(shown)) || ACCENT_FALLBACK;
  const last = a ? lastPlayed(a) : 0;
  // character art on the right when the game has it, else your screenshot
  const hit = shown ? characterCache.get(shown) : undefined;
  const character = hit?.url ? hit : undefined;
  const layout: Layout = hit?.layout ?? {};
  const ownShot = useOwnScreenshot(r || endless ? shown : undefined, last);
  const shot = character ? undefined : ownShot;
  const played = a ? (isShortcut(a) ? state.estimates?.games[shown!]?.playtime ?? 0 : a.minutes_playtime_forever ?? 0) : 0;
  // not in any ranking and never played: the store's view of it instead
  const notStarted = !r && !endless && played === 0;
  const genre = info?.genres?.[0];
  const head = r
    ? panelHeadline(r) ?? genre
    : endless?.weekHours
      ? `${roughTime(endless.weekHours * 60)} in the last 2 weeks`
      : notStarted
        ? [genre, "Not started"].filter(Boolean).join(" · ")
        : genre;
  const away = last > 0 && Date.now() / 1000 - last >= 7 * 86400;
  // a step or milestone passed since this game was last shown: celebrate once
  const celebrate = useSeen(r ? shown : undefined, r?.storyDone, r?.milestones?.length);
  // the panel's lines rise in one after another when a game is shown
  const rise = (i: number) => (leaving || !ready ? {} : { animation: `timeLeftRise 0.5s cubic-bezier(0.22, 1, 0.36, 1) ${i * 0.045}s both` });
  const year = info?.released?.match(/\d{4}/)?.[0];
  const facts = r || endless
    ? played > 0
      ? [`${hours(played / 60)} played`, last > 0 ? ago(last) : ""].filter(Boolean)
      : last > 0 ? [`last played ${ago(last)}`] : []
    : [info?.developer ?? "", year ?? ""].filter(Boolean);
  const ref = useRef<HTMLDivElement>(null);
  const columnRef = useRef<HTMLDivElement>(null);
  const factsRef = useRef<HTMLDivElement>(null);
  usePinFocusedRow(ref);
  // Fit: on a short page (the Switch stream, Big Picture at 125% of 720p)
  // the panel gets less height than its text column, which is centered and
  // clipped at both ends (the title lost its top). Everything in the panel
  // is sized in em, so step the panel's font down 5% at a time while its
  // tallest column overflows, to 70% at most. Text re-wraps at each size, so
  // a ratio would bounce; stepping only down settles. A new game or a new
  // panel size starts again from 100%.
  const [fit, setFit] = useState(1);
  // and then the title logo (0: the name as text instead)
  const [titleShrink, setTitleShrink] = useState(1);
  const [panel, setPanel] = useState<PanelSize>();
  const fitKey = useRef("");
  useLayoutEffect(() => {
    const el = ref.current;
    const view = el?.ownerDocument.defaultView as any;
    if (!el || !view?.ResizeObserver) return;
    const measure = () =>
      setPanel((old) => {
        const next = {
          width: el.clientWidth,
          height: el.clientHeight,
          em: parseFloat(view.getComputedStyle(el).fontSize) || 16,
          vw: view.innerWidth / 100,
          vh: view.innerHeight / 100,
        };
        return old && (Object.keys(next) as (keyof PanelSize)[]).every((k) => Math.abs(old[k] - next[k]) < 0.5) ? old : next;
      });
    measure();
    const observer = new view.ResizeObserver(measure);
    observer.observe(el);
    return () => observer.disconnect();
  }, []);
  // the em changes with `fit` (font size), which the observer doesn't see
  useLayoutEffect(() => {
    const el = ref.current;
    const em = el && parseFloat(el.ownerDocument.defaultView!.getComputedStyle(el).fontSize);
    if (em && panel && Math.abs(panel.em - em) >= 0.5) setPanel({ ...panel, em });
  }, [fit, panel]);
  const panelKey = panel ? `${panel.width}x${panel.height}` : "";
  // Where the logo goes. With character art, by the character (unless the
  // game's layout says otherwise) and the name as text on the left; never two
  // logos. Head or legs falls back to the title for this game and panel size
  // when it would collide with the text (a narrow screen), and stays there.
  const logoSrc = shown ? logoFor(shown) : undefined;
  const logoSize = logoSrc ? imageSizes.get(logoSrc) : undefined;
  // Art that arrives after the game was shown (a slow first download):
  // the character fades in, but the logo stays the title and the text
  // keeps its width for this visit; the next visit lays it out with art.
  const [shownBare, setShownBare] = useState<number>();
  useLayoutEffect(() => setShownBare(undefined), [shown]);
  useLayoutEffect(() => {
    if (ready && shown && !hit?.url && shownBare !== shown) setShownBare(shown);
  });
  const artLaidOut = !!character && shownBare !== shown;
  const wanted: "head" | "legs" | "title" | "none" =
    !logoSize || layout.logo === "none"
      ? "none"
      : artLaidOut && layout.logo !== "title"
        ? layout.logo === "legs" ? "legs" : "head"
        : "title";
  const placeKey = `${shown}|${panelKey}`;
  const [placed, setPlaced] = useState<{ key: string; spot: "head" | "legs" | "title"; box?: Box }>();
  const spot = (wanted === "head" || wanted === "legs") && placed?.key === placeKey && placed.spot === "title" ? "title" : wanted;
  const figureSize = character ? imageSizes.get(character.url) : undefined;
  const fig = character && figureSize && panel ? figureBox(character, figureSize, panel) : undefined;
  // The title and the description stop 1em short of the figure (the title
  // then scrolls, the description wraps): over a busy character they were
  // hard to read (4:3). NEXT, the bar and the facts may still overlap it.
  // Never narrower than 14em; the column starts at the 2.8vw padding.
  const textCap =
    artLaidOut && fig && panel ? { maxWidth: Math.max(14 * panel.em, fig.left - panel.em - 2.8 * panel.vw) } : {};
  useLayoutEffect(() => {
    const el = ref.current;
    const view = el?.ownerDocument.defaultView as any;
    if (!el || !view) return;
    const key = `${shown}|${!!info}|${!!shot}|${panelKey}`;
    if (key !== fitKey.current) {
      fitKey.current = key;
      if (fit !== 1 || titleShrink !== 1) {
        setTitleShrink(1);
        return setFit(1); // measure again from 100%
      }
    }
    const cs = view.getComputedStyle(el);
    const room = el.clientHeight - parseFloat(cs.paddingTop) - parseFloat(cs.paddingBottom);
    const columns = [...el.children].filter((c) => view.getComputedStyle(c).position !== "absolute");
    const need = Math.max(0, ...columns.map((c) => (c as HTMLElement).scrollHeight));
    // a title logo gives way first (to 80% of its height), then the font,
    // then the logo turns into the name as text: a tall logo must not
    // shrink every line of text, nor end up too small to read
    const logoTitle = spot === "title" && !!logoSrc;
    if (need <= room + 1) return;
    if (logoTitle && titleShrink > 0.8) setTitleShrink(Math.round((titleShrink - 0.1) * 10) / 10);
    else if (fit > 0.7) setFit(Math.max(0.7, Math.round((fit - 0.05) * 100) / 100));
    else if (logoTitle && titleShrink > 0) setTitleShrink(0); // the name as text instead
  }, [fit, titleShrink, shown, info, shot, panelKey, spot]);
  // Place the logo by the character, measured against the text as laid out
  // (before the first paint of the game, so it never jumps).
  useLayoutEffect(() => {
    const el = ref.current, column = columnRef.current;
    if (!ready || !el || !column || !panel || !fig || !logoSize || (spot !== "head" && spot !== "legs")) return;
    const origin = el.getBoundingClientRect();
    const local = (b: DOMRect): Box => ({ left: b.left - origin.left, top: b.top - origin.top, width: b.width, height: b.height });
    // the text's real extent: each line of text and each picture or bar,
    // clipped to its line's box (scrolling text runs past it, hidden); a
    // line's box spans the column, its text often doesn't
    const obstacles: Box[] = [];
    const doc = el.ownerDocument;
    const view = doc.defaultView!;
    let titleRects = 0;
    for (const child of column.children) {
      if (child === column.children[1]) titleRects = obstacles.length;
      // where the line will rest: without its rise-in shift (measured
      // mid-entrance, the result would change as it moves)
      const t = view.getComputedStyle(child).transform;
      const shift = t && t !== "none" ? new view.DOMMatrix(t).m42 : 0;
      const at = (b: DOMRect) => new DOMRect(b.left, b.top - shift, b.width, b.height);
      const clip = at(child.getBoundingClientRect());
      const add = (raw: DOMRect) => {
        const b = at(raw);
        const left = Math.max(b.left, clip.left), right = Math.min(b.right, clip.right);
        const top = Math.max(b.top, clip.top), bottom = Math.min(b.bottom, clip.bottom);
        if (right > left && bottom > top) obstacles.push(local(new DOMRect(left, top, right - left, bottom - top)));
      };
      const walk = doc.createTreeWalker(child, NodeFilter.SHOW_TEXT);
      for (let node = walk.nextNode(); node; node = walk.nextNode()) {
        if (!node.textContent?.trim()) continue;
        const range = doc.createRange();
        range.selectNodeContents(node);
        for (const b of range.getClientRects()) add(b);
      }
      child.querySelectorAll('img, [role="img"]').forEach((e) => add(e.getBoundingClientRect()));
    }
    if (column.children.length === 1) titleRects = obstacles.length;
    // The name as text is the first line: a logo level with it and just to
    // its right reads as the title twice (Ocarina of Time), so it keeps
    // 4em more distance sideways (it may sit above it as before).
    for (const o of obstacles.slice(0, titleRects))
      obstacles.push({ left: o.left, top: o.top - 0.5 * panel.em, width: o.width + 4 * panel.em, height: o.height + 0.5 * panel.em });
    if (factsRef.current) obstacles.push(local(factsRef.current.getBoundingClientRect()));
    const padLeft = parseFloat(el.ownerDocument.defaultView!.getComputedStyle(el).paddingLeft) || 0;
    // over the legs rarely clears the text on a 16:9 panel: then beside the head
    let where: "head" | "legs" = spot;
    let box = logoBox(spot, logoSize, fig, layout, panel, padLeft, obstacles);
    if (!box && spot === "legs") box = logoBox((where = "head"), logoSize, fig, layout, panel, padLeft, obstacles);
    const next = box
      ? { key: placeKey, spot: where, box: { left: Math.round(box.left), top: Math.round(box.top), width: Math.round(box.width), height: Math.round(box.height) } }
      : { key: placeKey, spot: "title" as const };
    if (JSON.stringify(next) !== JSON.stringify(placed)) setPlaced(next);
  });
  // Hide Steam's top bar and tabs before the first paint, not on the next
  // poll: coming back to the home page flashed them for a moment.
  useLayoutEffect(() => hideSteamFrontContent(), []);
  const logoBoxNow = placed?.key === placeKey && (spot === "head" || spot === "legs") ? placed.box : undefined;
  // until a game's assets are here it is laid out but not shown, and its
  // entrance starts once they are
  const hidden = !ready && !leaving ? { visibility: "hidden" as const } : {};
  const exit = leaving ? "timeLeftOut 0.15s ease-in forwards" : undefined;
  return (
    <div
      ref={ref}
      data-time-left-details=""
      style={{
        position: "sticky",
        top: 0,
        zIndex: 5,
        height: DETAILS_HEIGHT,
        // 1em = 16 px at 720p, 24 px at 1080p (review-final-2), stepped down by `fit`
        fontSize: `calc(2.2222vh * ${fit})`,
        boxSizing: "border-box",
        // on screens wider than 16:9 the content stays within a 16:9 area
        // (the right column would drift far from the text on an ultrawide)
        padding: "1.5em max(2.8vw, calc(100vw - 177.78vh + 2.8vw)) 1.2em 2.8vw",
        display: "flex",
        gap: "max(2.5vw, 2em)",
        alignItems: "center",
        color: "#fff",
        overflow: "hidden",
      }}
    >
      <AmbientLayers />
      {/* Steam's top bar lays a 50% black strip over the page once it
          scrolls; on this page a soft fade keeps its icons readable instead.
          (Steam's class name; only while the panel is shown.) */}
      <style>{`.fWRX0yh9hj0-::before { background: linear-gradient(to bottom, rgba(0,0,0,0.35), rgba(0,0,0,0)) !important; }`}</style>
      {/* Steam's top bar is hidden here, but its page keeps 54px reserved for
          it until the first scroll: start the panel at the top instead. */}
      <style>{`:has(> div > [data-time-left-details]) { padding-top: 0 !important; }`}</style>
      {a && (
        <>
          <div
            key={shown}
            ref={columnRef}
            style={{
              position: "relative",
              flex: 1,
              minWidth: 0,
              alignSelf: "flex-end",
              zIndex: 1, // above the character art, which it partly overlaps
              textShadow: "0 2px 12px rgba(0,0,0,0.6)",
              animation: exit,
              ...hidden,
            }}
          >
            {/* reading order (review-final-2): title, time line, last time, NEXT, bar, odds;
                each line rises in a moment after the one above it */}
            <div style={{ ...textCap, ...rise(0) }}>
              <TitleLogo name={prettyName(a.display_name)} lines={endless || notStarted ? 2 : 1} logo={spot === "title" ? logoSrc : undefined} size={logoSize} shrink={titleShrink} fit={fit} />
            </div>
            {head && (
              <div style={{ marginTop: "0.8em", ...textCap, ...rise(1) }}>
                <FitText
                  text={celebrate.stepDone !== undefined && r?.storyTotal
                    ? `Part ${celebrate.stepDone + 1}${(r.storyDone ?? 0) - celebrate.stepDone > 1 ? `–${r.storyDone}` : ""} done · now part ${Math.min((r.storyDone ?? 0) + 1, r.storyTotal)} of ${r.storyTotal}`
                    : head}
                  style={{ fontSize: "1.4375em", lineHeight: 1.3, fontWeight: 600, color: "#F5F5F5", fontVariantNumeric: "tabular-nums" }}
                />
              </div>
            )}
            {/* once started: where you left off; before that, the store blurb */}
            {(r?.recap || info?.description) && (
              <div style={{ marginTop: "0.7em", ...textCap, ...rise(2) }}>
                <FitText
                  lead={r?.recap ? (away ? "Previously:" : "Last time:") : undefined}
                  text={r?.recap || info!.description!}
                  lines={endless || notStarted || !r?.nextGoal ? 3 : 2}
                  style={{ fontSize: "1.3125em", lineHeight: 1.45, maxWidth: "34em", color: "#D6D6D6" }}
                />
              </div>
            )}
            {/* the one big line: what to do now */}
            {r?.nextGoal && (
              <div style={{ marginTop: "0.6em", display: "flex", alignItems: "baseline", gap: "0.75em", maxWidth: "50em", ...rise(3) }}>
                <span style={{ fontSize: "1em", fontWeight: 800, letterSpacing: "0.1em", color: accent, flexShrink: 0 }}>NEXT</span>
                <FitText
                  text={r.nextGoal}
                  style={{ fontSize: "1.875em", lineHeight: 1.27, fontWeight: 600, letterSpacing: "-0.01em", color: "#F5F5F5", minWidth: 0, flex: 1 }}
                />
              </div>
            )}
            {r && (r.storyTotal || r.hoursLeft !== undefined) ? (
              <div style={rise(4)}>
                <StoryBar r={r} accent={accent} celebrate={celebrate} />
              </div>
            ) : null}
          </div>
          {/* the character stands behind the panel on the right, a little
              taller than its text, fading out at the floor; the bar's end,
              NEXT and the facts overlap it */}
          {character && fig && (
            <div
              key={`c${shown}`}
              style={{
                position: "absolute",
                left: fig.left,
                top: fig.top,
                width: fig.width,
                height: fig.height,
                zIndex: 0,
                pointerEvents: "none",
                // fades out from 3/4 down the panel to its floor
                // (no drop-shadow: with the mask it shades the whole box)
                maskImage: `linear-gradient(to bottom, black ${panel!.height * 0.75 - fig.top}px, transparent ${panel!.height * 1.03 - fig.top}px)`,
                WebkitMaskImage: `linear-gradient(to bottom, black ${panel!.height * 0.75 - fig.top}px, transparent ${panel!.height * 1.03 - fig.top}px)`,
                animation: exit ?? (ready ? "timeLeftCharacter 0.7s cubic-bezier(0.22, 1, 0.36, 1) both" : undefined),
                ...hidden,
              }}
            >
              <img
                src={character.url}
                // decoded fine in the plugin's window but not here (a
                // truncated data URL): no art rather than a broken image
                onError={() => {
                  const c = shown && characterCache.get(shown);
                  if (c) {
                    characterCache.set(shown!, { ...c, url: "" });
                    forgetPicture(character.url);
                    assetsChanged();
                  }
                }}
                style={{
                  display: "block",
                  width: "100%",
                  height: "100%",
                  objectFit: "fill", // the box has the figure's own proportions
                  // characters face left; art facing right is mirrored
                  scale: character.flip ? "-1 1" : undefined,
                  // art on a big empty canvas: draw only the figure's box
                  // (object-view-box: in Chromium, not yet in React's style types)
                  ...(character.crop
                    ? ({ objectViewBox: `inset(${character.crop[1] * 100}% ${(1 - character.crop[2]) * 100}% ${(1 - character.crop[3]) * 100}% ${character.crop[0] * 100}%)` } as any)
                    : {}),
                }}
              />
            </div>
          )}
          {/* the logo by the character, like key art */}
          {logoBoxNow && logoSrc && (
            <img
              key={`l${shown}`}
              src={trimmed(logoSrc)}
              alt=""
              style={{
                position: "absolute",
                ...logoBoxNow,
                zIndex: 2,
                objectFit: "contain",
                pointerEvents: "none",
                filter: "drop-shadow(0 2px 10px rgba(0,0,0,0.6))",
                animation: exit ?? (ready ? "timeLeftFade 0.5s ease-out 0.15s both" : undefined),
                ...hidden,
              }}
            />
          )}
          {(shot || facts.length > 0) && (
            <div
              ref={factsRef}
              style={{
                position: "relative",
                zIndex: 1,
                alignSelf: "flex-end",
                flexShrink: 0,
                width: "20em",
                display: "flex",
                flexDirection: "column",
                gap: "0.5em",
                animation: exit ?? (ready ? "timeLeftFade 0.34s ease-out" : undefined),
                ...hidden,
              }}
            >
              {shot && (
                <img
                  src={shot}
                  style={{ width: "20em", height: "11.25em", objectFit: "cover", borderRadius: "0.75em", boxShadow: "inset 0 0 0 1px rgba(255,255,255,.10), 0 12px 32px rgba(0,0,0,.5)" }}
                />
              )}
              {facts.length > 0 && (
                <div style={{ fontSize: "1em", lineHeight: 1.6, fontWeight: 500, color: "#D6D6D6", textShadow: "0 1px 2px rgba(0,0,0,.5)", fontVariantNumeric: "tabular-nums" }}>
                  {facts.join("  ·  ")}
                </div>
              )}
            </div>
          )}
        </>
      )}
    </div>
  );
}

const isOurRow = (el: any) =>
  el?.props &&
  Array.isArray(el.props.games) &&
  "showFeaturedItem" in el.props &&
  (shared.ours.has(el.props.games) || (state.enabled && state.ranked.length > 0));

// The home row sits at the bottom of a screen-high block over the big
// background art (its heading + row container). The extra rows go after that
// block, where Steam's own lower rows are, so they scroll like them: copies of
// the block with the heading renamed, the row's games swapped and the block's
// fixed height dropped.
const isHomeRowBlock = (el: any) =>
  el?.type === "div" && Array.isArray(el.props?.children) && el.props.children.some(isOurRow);

// `panel` is Steam's focus panel the home page is built from: the home row's
// block and the added rows go in one with flow-children column, so up/down
// moves between the rows (as loose siblings, up from an added row jumped to
// the search bar).
function withExtraRows(children: any[], jsx: any, panel: any) {
  const rows = extraRowGames();
  const block = children.find(isHomeRowBlock);
  if (!block) return children;
  const row = block.props.children.find(isOurRow);
  const heading = block.props.children.find((c: any) => c && c !== row && c.props);
  if (!heading) return children;
  const { cloneElement } = SP_REACT;
  const [title, ...rest] = [].concat(heading.props.children ?? []) as any[];
  const added = rows.map(({ title: text, games }) =>
      jsx("div", {
        key: `time-left-${text}`,
        "data-time-left-row": text,
        className: block.props.className,
        style: { height: "auto", minHeight: 0, paddingBottom: "4em", zoom: ROW_ZOOM },
        children: [
          cloneElement(heading, { key: "heading" }, [
            title?.props ? cloneElement(title, { key: "title" }, text) : text,
            ...rest.filter((c) => c?.props && typeof c.type === "string").map((c, i) => cloneElement(c, { key: i })),
          ]),
          cloneElement(row, { key: "row", games, autoFocus: false, showFeaturedItem: false }),
        ],
      }),
  );
  return children.map((child) =>
    child?.props?.refOnItemFocus
      ? jsx(Ambient, { key: "time-left-ambient" })
      : child === block
      ? jsx(panel, {
          key: "time-left-rows",
          "flow-children": "column",
          children: [
            jsx(Details, { key: "time-left-details" }),
            SP_REACT.cloneElement(block, {
              "data-time-left-row": "main",
              style: { ...block.props.style, zoom: ROW_ZOOM, marginTop: ROW_PULL },
            }),
            ...added,
          ],
        })
      : child,
  );
}

// A menu action: the backend call, then a refresh even when it failed (a
// partly applied change must still show), errors logged, never unhandled.
async function settle(call: Promise<unknown>) {
  try {
    await call;
  } catch (e) {
    console.error("Time Left: action failed", e);
  } finally {
    await refresh().catch((e) => console.error("Time Left: refresh failed", e));
  }
}

// Steam's game menu (Options button on a tile): its items include elements
// carrying the selected apps (rgApps). Our items go at the end, made with
// Steam's own menu item and separator types taken from the same menu.
function withGameMenuItems(children: any[], jsx: any) {
  // Steam's menu hands the same items on to an inner element: add them once
  if (children.some((c: any) => String(c?.key ?? "").startsWith("tl-"))) return children;
  const apps = children.find((c: any) => Array.isArray(c?.props?.rgApps))?.props.rgApps;
  const item = children.find((c: any) => c?.props?.onSelected)?.type;
  if (!item || !Array.isArray(apps) || apps.length !== 1) return children;
  const app = apps[0];
  const id = app.appid;
  const est = state.estimates;
  if (!est || !(app.app_type === 1 || isShortcut(app))) return children;
  const after = (call: Promise<unknown>) => settle(call);
  const finished = est.finished.includes(id);
  const aside = est.set_aside?.[id] !== undefined;
  const endless = isEndless(app, est.games[id]);
  const items = finished
    ? [jsx(item, { key: "tl-unfinish", onSelected: () => after(setFinished(id, false)), children: "Mark as not finished" })]
    : aside
    ? [jsx(item, { key: "tl-unaside", onSelected: () => after(setAside(id, false)), children: "Back on the list" })]
    : [
        jsx(item, {
          key: "tl-finish",
          onSelected: () => after(setFinished(id, true)),
          children: endless ? "Not playing it anymore" : "Mark as finished",
        }),
        ...(endless
          ? []
          : [jsx(item, { key: "tl-aside", onSelected: () => after(setAside(id, true)), children: "Set aside (not for now)" })]),
        jsx(item, {
          key: "tl-endless",
          onSelected: () => after(setEndless(id, !endless)),
          children: endless ? "Mark as story game" : "Mark as endless",
        }),
      ];
  return [...children, ...items];
}

const patch: Patch = (type, props, jsx) => {
  // the game menu works with the sorting off too
  if (typeof props.label === "string" && Array.isArray(props.children) && props.children.some((c: any) => c?.props?.rgApps))
    return { ...props, children: withGameMenuItems(props.children, jsx) };
  if (!state.enabled || state.ranked.length === 0) return props;
  // home: the row's heading (Steam puts "Current Game" there while one runs)
  if (type === "div" && typeof props.children === "string") {
    recentTitle ??= (window as any).LocalizationManager?.LocalizeString?.("#Showcase_RecentGames");
    return props.children === recentTitle ? { ...props, children: RECOMMENDED_TITLE } : props;
  }
  // home: an extra row's own name (Steam names the row it renders), and
  // scrolled into view when a tile in it gets focus, like Steam's own lower
  // home rows (Play Next); the top row doesn't need it.
  const extraTitle = Array.isArray(props.games) && "name" in props ? extraRowTitle(props.games) : undefined;
  if (extraTitle)
    return { ...props, name: extraTitle, "aria-label": extraTitle };
  // home: add the extra rows after the home row's block
  // (not again inside the panel made for them: it holds the same block)
  if (
    props["flow-children"] === "column" &&
    Array.isArray(props.children) &&
    props.children.some(isHomeRowBlock) &&
    !props.children.some((c: any) => String(c?.key ?? "").startsWith("time-left-"))
  )
    return { ...props, children: withExtraRows(props.children, jsx, type) };
  // home: Recent Games row and its background
  if (
    Array.isArray(props.games) &&
    !shared.ours.has(props.games) &&
    ("showFeaturedItem" in props || "refOnItemFocus" in props)
  )
    return { ...props, games: rowGames(props.games) };
  // library: add the tab (once; the inner tab bar gets the same list)
  if (Array.isArray(props.tabs) && "eSortBy" in props && !props.tabs.some((t: any) => t.id === TAB_ID)) {
    const template = props.tabs.find((t: any) => t.content?.props?.collection);
    return template ? { ...props, tabs: [...props.tabs, timeLeftTab(template, jsx)] } : props;
  }
  // library: Time Left grid as one section in this order
  if (props.strCollectionId === COLLECTION_ID && Array.isArray(props.childSections) && props.childSections.length) {
    const sections = props.childSections;
    return {
      ...props,
      childSections: memoized(sections, () => [
        {
          ...sections[0],
          subSectionName: "",
          children: state.ranked.map((r) => appStore.GetAppOverviewByAppID(r.appid)).filter(Boolean),
        },
      ]),
    };
  }
  return props;
};

function wrapJsx(original: any) {
  const wrapper = function (this: any, type: any, props: any, key: any) {
    if (shared.patch && props) props = shared.patch(type, props, wrapper);
    return original.call(this, type, props, key);
  };
  (wrapper as any)[WRAPPER] = true;
  return wrapper;
}

// Decky can hand out a new SP_JSX object after the plugin loaded, so this
// runs every few seconds, not just once.
// jsxs() too: Steam creates elements with several children with it (the home
// row's heading + row container, where the Endless Games row goes).
function hookSteam() {
  try {
    const jsxRuntime = (window as any).SP_JSX;
    for (const name of ["jsx", "jsxs"])
      if (jsxRuntime?.[name] && !jsxRuntime[name][WRAPPER]) jsxRuntime[name] = wrapJsx(jsxRuntime[name]);
  } catch (e) {
    console.error("Time Left: could not hook Steam's jsx()", e);
  }
}
// Hook at module load too (idempotent): Decky may call the plugin's init
// after Steam has already begun rendering its home page.
hookSteam();

// --- Quick Access panel ---------------------------------------------------


function Content() {
  const [, rerender] = useState(0);
  useEffect(() => {
    const f = () => rerender((n) => n + 1);
    state.listeners.add(f);
    return () => {
      state.listeners.delete(f);
    };
  }, []);

  const est = state.estimates;
  const mark = (appid: number, finished: boolean) =>
    settle(
      (async () => {
        await setFinished(appid, finished);
        if (!finished) await setExtended(appid, null); // back on the list: drop an old stretch
      })(),
    );
  const markEndless = (appid: number, endless: boolean) => settle(setEndless(appid, endless));
  const aside = (appid: number, on: boolean) => settle(setAside(appid, on));
  const stillPlaying = (r: Ranked) => settle(setExtended(r.appid, r.minutes ?? 0));
  const options = (r: Ranked, endless: boolean) =>
    showContextMenu(
      <Menu label={r.name}>
        <MenuItem onSelected={() => mark(r.appid, true)}>{endless ? "Not playing it anymore" : "Finished"}</MenuItem>
        {(r.overdue || r.endingEarned) && (
          <MenuItem onSelected={() => stillPlaying(r)}>Still playing (not finished yet)</MenuItem>
        )}
        {!endless && <MenuItem onSelected={() => aside(r.appid, true)}>Set aside (not for now)</MenuItem>}
        {!endless && (r.storyDone || r.minutes) ? (
          <MenuItem onSelected={() => storyRecap(r.name)}>Story so far (recap videos)</MenuItem>
        ) : null}
        <MenuItem onSelected={() => markEndless(r.appid, !endless)}>
          {endless ? "Has a story to finish" : "Endless (no story to finish)"}
        </MenuItem>
      </Menu>,
    );
  const named = (id: number) => ({ appid: id, name: appStore.GetAppOverviewByAppID(id)?.display_name ?? String(id) });
  const finishedNames = (est?.finished ?? []).map(named);
  const asideNames = Object.keys(est?.set_aside ?? {}).map((id) => named(Number(id)));
  // a game marked finished: really finished, or only set aside after a look?
  const finishedOptions = (f: { appid: number; name: string }) =>
    showContextMenu(
      <Menu label={f.name}>
        <MenuItem onSelected={() => aside(f.appid, true)}>Set aside instead (not finished)</MenuItem>
        <MenuItem onSelected={() => mark(f.appid, false)}>Not finished (back on the list)</MenuItem>
      </Menu>,
    );
  const thisYear = finishedThisYear();

  return (
    <>
      <PanelSection>
        <PanelSectionRow>
          <ToggleField
            label="Sort Recent Games by time left"
            description={
              !est
                ? "Loading…"
                : est.pending > 0
                  ? `Looking up ${est.pending} game${est.pending === 1 ? "" : "s"} on HowLongToBeat…`
                  : est.ra_enabled
                    ? "Estimates from HowLongToBeat and RetroAchievements."
                    : "Estimates from HowLongToBeat."
            }
            checked={state.enabled}
            onChange={(on) => {
              state.enabled = on;
              localStorage.setItem(ENABLED_KEY, String(on));
              changed();
            }}
          />
        </PanelSectionRow>
      </PanelSection>
      {thisYear > 0 && (
        <PanelSection>
          <PanelSectionRow>
            <div style={{ fontSize: "0.9em" }}>
              {thisYear} finished this year
            </div>
          </PanelSectionRow>
        </PanelSection>
      )}
      <PanelSection title="Closest to done">
        {state.ranked.slice(0, ROW_SIZE).map((r) => (
          <PanelSectionRow key={r.appid}>
            {/* the whole row is the button (named for the game): beside a long
                name and description an inline "…" button was pushed off the
                panel's right edge */}
            <ButtonItem
              layout="below"
              description={
                headline(r)?.startsWith("Next") && r.nextStep
                  ? `Next: ${r.nextStep} · ~${hours(r.minutesToNext! / 60)}`
                  : (headline(r) ?? "No estimate") +
                    (r.nextStep && !r.overdue && !r.endingEarned ? ` · next: ${r.nextStep}` : "")
              }
              onClick={() => options(r, false)}
            >
              {r.name}
            </ButtonItem>
          </PanelSectionRow>
        ))}
      </PanelSection>
      {state.endless.length > 0 && (
        <PanelSection title="Endless">
          {state.endless.slice(0, ROW_SIZE).map((r) => (
            <PanelSectionRow key={r.appid}>
              <ButtonItem
                layout="below"
                description={r.weekHours ? `${hours(r.weekHours)} lately` : undefined}
                onClick={() => options(r, true)}
              >
                {r.name}
              </ButtonItem>
            </PanelSectionRow>
          ))}
        </PanelSection>
      )}
      {finishedNames.length > 0 && (
        <PanelSection title="Marked finished">
          {finishedNames.map((f) => (
            <PanelSectionRow key={f.appid}>
              <ButtonItem layout="below" onClick={() => finishedOptions(f)}>
                {f.name}
              </ButtonItem>
            </PanelSectionRow>
          ))}
        </PanelSection>
      )}
      {asideNames.length > 0 && (
        <PanelSection title="Set aside">
          {asideNames.map((f) => (
            <PanelSectionRow key={f.appid}>
              <ButtonItem layout="below" label={f.name} onClick={() => aside(f.appid, false)}>
                Back on the list
              </ButtonItem>
            </PanelSectionRow>
          ))}
        </PanelSection>
      )}
    </>
  );
}

// Steam accounts that keep Steam's own home page
// (gaming.decky.timeLeft.defaultMenuAccounts). The list from the last start
// applies at once; the backend's answer follows within moments.
const DEFAULT_MENU_KEY = "time-left:default-menu-accounts";
let defaultMenuAccounts: string[] = (() => {
  try {
    const saved = JSON.parse(localStorage.getItem(DEFAULT_MENU_KEY) ?? "[]");
    return Array.isArray(saved) ? saved : [];
  } catch {
    return [];
  }
})();
const usesDefaultMenu = () =>
  defaultMenuAccounts.includes(((window as any).App?.m_CurrentUser?.strAccountName ?? "").toLowerCase());

// Steam's start video plays over its UI for several seconds, and Decky loads
// this plugin well before it ends. Keep Steam's own UI layer transparent until
// the Time Left panel is in and Steam's leftovers are hidden, so the video
// gives way straight to this menu. Only while that video plays (a plugin
// reload later must not blank the screen), and never for longer than 20 s.
function coverUntilReady() {
  const doc: Document | undefined =
    (window as any).SteamUIStore?.WindowStore?.GamepadUIMainWindowInstance?.BrowserWindow?.document;
  if (!doc?.head || !state.enabled || doc.querySelector("[data-time-left-details]")) return;
  if (![...doc.querySelectorAll("video")].some((v) => !v.paused && !v.ended)) return;
  const style = doc.createElement("style");
  style.textContent = ".BasicUI.GamepadMode { opacity: 0 !important; }";
  doc.head.appendChild(style);
  const start = Date.now();
  const timer = setInterval(() => {
    const ready = doc.querySelector("[data-time-left-details]") && doc.querySelector(".tl-hide-front-content");
    if (!ready && shared.patch && Date.now() - start < 20_000) return;
    style.remove();
    clearInterval(timer);
  }, 30);
}

export default definePlugin(() => {
  shared.patch = usesDefaultMenu() ? null : patch;
  if (shared.patch) coverUntilReady();
  // Steam renders its home row once, before Decky loads this plugin, and
  // again only some 10 s into the start; until then the row stays Steam's.
  // A route patch (that changes nothing) makes Decky render the home again
  // right away, now through the hooked jsx().
  const homeRoute = "/library/home";
  const homePatch = shared.patch ? routerHook.addPatch(homeRoute, (props: any) => props) : null;
  getConfig()
    .then((config) => {
      defaultMenuAccounts = (config.default_menu_accounts ?? []).map((a) => a.toLowerCase());
      localStorage.setItem(DEFAULT_MENU_KEY, JSON.stringify(defaultMenuAccounts));
      if (usesDefaultMenu()) shared.patch = null;
    })
    .catch((e) => console.error("Time Left: no config", e));
  // Check often: Steam can render its home row before SP_JSX exists, and a
  // 2s poll left a visible window with the default menu on every start.
  const rehook = setInterval(hookSteam, 100);
  const focusPoll = setInterval(followFocus, 120);
  const frontPoll = setInterval(hideSteamFrontContent, 150);
  hookSteam();
  followFocus();
  hideSteamFrontContent();
  let timer: ReturnType<typeof setTimeout> | undefined;
  // set on unload: a refresh still awaiting must not re-arm the timer, or
  // the unloaded copy keeps polling forever next to the reloaded one
  let stopped = false;
  const loop = async () => {
    if (stopped) return;
    let ready = false;
    try {
      ready = await refresh();
    } catch (e) {
      console.error("Time Left: refresh failed", e);
    }
    // soon while Steam is starting or the app list is still filling, quick
    // while lookups run, then pick up new playtime now and then
    const lookups = (state.estimates?.pending ?? 1) + (state.estimates?.labels_pending ?? 0);
    if (stopped) return;
    timer = setTimeout(loop, !ready ? 3_000 : heldBack ? 5_000 : lookups > 0 ? 20_000 : 300_000);
  };
  loop();
  return {
    name: "Time Left",
    titleView: <div className={staticClasses.Title}>Time Left</div>,
    content: <Content />,
    icon: <FaHourglassHalf />,
    onDismount() {
      stopped = true;
      clearTimeout(timer);
      clearInterval(rehook);
      clearInterval(focusPoll);
      clearInterval(frontPoll);
      if (homePatch) routerHook.removePatch(homeRoute, homePatch);
      // the wrapper stays and passes everything through
      if (shared.patch === patch) shared.patch = null;
    },
  };
});
