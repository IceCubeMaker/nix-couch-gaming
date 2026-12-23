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
interface Unlock {
  icon: string;
  name: string;
  who: string;
  when: number;
}
const getRaUnlocks = callable<[appid: number], { mine: Unlock[]; friends: Unlock[] }>("get_ra_unlocks");

// Recent unlocks in a game: yours and your friends', newest first, three each.
// Steam games from Steam's client, non-Steam tiles from RetroAchievements.
async function recentUnlocks(appid: number): Promise<Unlock[]> {
  const a = appStore.GetAppOverviewByAppID(appid);
  if (isShortcut(a)) {
    const ra = await getRaUnlocks(appid).catch(() => ({ mine: [], friends: [] }));
    return [...ra.mine, ...ra.friends];
  }
  const apps = (window as any).SteamClient?.Apps;
  const achieved = (r: any, who: string): Unlock[] =>
    (r?.data?.rgAchievements ?? [])
      .filter((x: any) => x.bAchieved && x.rtUnlocked)
      .map((x: any) => ({ icon: x.strImage, name: x.strName, who, when: x.rtUnlocked }));
  const byTime = (x: Unlock, y: Unlock) => y.when - x.when;
  const [myResult, friendIds] = await Promise.all([
    apps?.GetMyAchievementsForApp(String(appid)).catch(() => null),
    apps?.GetFriendsWhoPlay(appid).catch(() => []) as Promise<string[]>,
  ]);
  const mine = achieved(myResult, "You").sort(byTime);
  const big = (globalThis as any).BigInt;
  // all friends at once: one after another took a second or more
  const perFriend = await Promise.all(
    (friendIds ?? []).slice(0, 10).map(async (sid) => {
      const account = Number(big(sid) - big("76561197960265728"));
      const f = (window as any).friendStore?.allFriends?.find((x: any) => x.m_unAccountID === account);
      const who = f?.m_strNickname || f?.m_persona?.m_strPlayerName || "A friend";
      return achieved(await apps.GetFriendAchievementsForApp(String(appid), sid).catch(() => null), who);
    }),
  );
  const friends = perFriend.flat();
  return [...mine.slice(0, 3), ...friends.sort(byTime).slice(0, 3)];
}

// Details of the games next to the focused one, loaded ahead so moving along
// a row doesn't make the panel's text and pictures pop in late.
function neighbours(appid: number): number[] {
  const rows = [mainRowIds, ...(extraRows?.rows.map((r) => r.games) ?? [])];
  const row = rows.find((ids) => ids.includes(appid)) ?? [];
  const i = row.indexOf(appid);
  return [row[i + 1], row[i - 1], row[i + 2]].filter((id): id is number => typeof id === "number" && id > 0);
}

async function loadUnlocks(appid: number): Promise<Unlock[]> {
  const hit = unlockCache.get(appid);
  if (hit) return hit;
  const list = await recentUnlocks(appid).catch(() => []);
  unlockCache.set(appid, list);
  return list;
}

async function loadDetails(appid: number): Promise<StoreDetails> {
  const hit = detailsCache.get(appid);
  if (hit) return hit;
  const name = appStore.GetAppOverviewByAppID(appid)?.display_name ?? "";
  const details = await getDetails(appid, name).catch(() => ({}));
  detailsCache.set(appid, details);
  return details;
}

// One line per achievement: friends who earned the same one join its "who"
// (the newest unlock's date), instead of repeating it per person.
function mergeUnlocks(list: Unlock[]): Unlock[] {
  const out: Unlock[] = [];
  for (const u of list) {
    const same = out.find((x) => x.name === u.name && x.icon === u.icon);
    if (!same) out.push({ ...u });
    else {
      if (!same.who.split(", ").includes(u.who)) same.who = `${same.who}, ${u.who}`;
      same.when = Math.max(same.when, u.when);
    }
  }
  return out;
}

// Release dates come as "1996-03-09" (ROM databases) or "26 Mar, 2020"
// (Steam's store): show both the way the rest of the panel writes dates.
function prettyDate(text?: string): string | undefined {
  if (!text) return text;
  const iso = /^\d{4}-\d{2}-\d{2}$/.test(text) ? `${text}T12:00:00` : text;
  const d = new Date(iso);
  return isNaN(d.getTime())
    ? text
    : d.toLocaleDateString(undefined, { day: "numeric", month: "short", year: "numeric" });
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
const DETAILS_HEIGHT = "min(46vh, calc(100vh - 350px))";
// The focused game and who listens for it: shared on window, so a plugin
// copy Decky reloaded and Steam's still-mounted rows of the last one agree.
const focus: { appid?: number; listeners: Set<() => void> } = ((shared as any).focus ??= {
  appid: undefined,
  listeners: new Set(),
});
let mainRowIds: number[] = [];
let mainDisplayed: number[] = [];
const detailsCache = new Map<number, StoreDetails>();
const unlockCache = new Map<number, Unlock[]>();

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
const prettyName = (name: string) =>
  name
    .replace(/\s*[([][^)\]]*[)\]]/g, "")
    .replace(/^(.*?), (The|A|An)\b/, "$2 $1")
    .replace(/ - /g, ": ")
    .trim();

// A story game's headline moves with its progress: early on what's done
// ("4 h in"), in the middle only the next story step, near the end what's
// left ("About 3 h left"). Motivation dips mid-way and looking back helps at
// the start, looking ahead near the end (Bonezzi et al. 2011; goal gradient).
const ENCOURAGING = 50; // players' odds shown only from this % up (see statsLine)
const EARLY_PROGRESS = 0.35;
const LATE_PROGRESS = 0.65;
function headline(r: Ranked): string | undefined {
  if (r.endingEarned) return "Ending reached · finished?";
  if (r.overdue) return "Past the estimate · finished?";
  if (r.hoursLeft === undefined) return undefined;
  const p = r.progress ?? 0;
  if (p < EARLY_PROGRESS) return `${hours((r.minutes ?? 0) / 60)} in`;
  if (p < LATE_PROGRESS)
    return r.minutesToNext !== undefined ? `Next story step in ~${hours(r.minutesToNext / 60)}` : `${Math.round(p * 100)}% through`;
  return `About ${hours(r.hoursLeft)} left`;
}

function statsLine(appid: number): string[] {
  const a = appStore.GetAppOverviewByAppID(appid);
  const e = state.estimates?.games[appid];
  const r = state.ranked.find((x) => x.appid === appid);
  const parts: string[] = [];
  const head = r && headline(r);
  if (head) parts.push(head);
  else if (state.endless.some((x) => x.appid === appid)) parts.push("Endless");
  // Back after a long break: where you left off, as a welcome, not a reproach.
  if (r && paused(r) && !r.overdue && !r.endingEarned)
    parts.push(
      (r.lastStep ? `Welcome back · last time: ${r.lastStep}` : `Welcome back · last played ${ago(r.last!)}`) +
        (r.recap ? "" : " · story recap in Time Left's menu"),
    );
  // From the story achievements (labels / RetroAchievements): the story so
  // far (starting it counts as the first step, so nothing reads 0/6), the
  // next step, and the odds. Only encouraging odds are shown: of players who
  // got as far as you, how many go on (the share of all owners is low because
  // it counts people who barely played, and a low "most people quit" number
  // pulls toward quitting, Cialdini 2006). The raw numbers stay out.
  if (r?.storyTotal) parts.push(`Story ${(r.storyDone ?? 0) + 1}/${r.storyTotal + 1}`);
  if (r?.nextStep)
    parts.push(
      `Next: ${r.nextStep}` +
        (r.minutesToNext !== undefined && !head?.startsWith("Next") ? ` · ~${hours(r.minutesToNext / 60)}` : "") +
        (r.nextReach !== undefined && r.nextReach >= ENCOURAGING ? ` · ${Math.round(r.nextReach)}% at your step reach it` : ""),
    );
  if (r?.finishChance !== undefined && r.finishChance >= ENCOURAGING)
    parts.push(`${Math.round(r.finishChance)}% who got this far finish`);
  if (r?.aheadOf !== undefined && r.aheadOf >= ENCOURAGING) parts.push(`Further than ${Math.round(r.aheadOf)}% of players`);
  if (r?.quitHours !== undefined)
    parts.push(
      r.pastQuit
        ? `Most who quit stop by ~${hours(r.quitHours)} · you're past it`
        : `Most who quit stop before ~${hours(r.quitHours)}`,
    );
  // RetroAchievements sets flag missable achievements: warn only when one
  // comes up before the step after next (not a standing checklist)
  if (r?.missableSoon) parts.push(`${r.missableSoon} missable${r.missableSoon === 1 ? "" : "s"} coming up`);
  const played = isShortcut(a) ? e?.playtime ?? 0 : a?.minutes_playtime_forever ?? 0;
  if (played > 0) parts.push(`${hours(played / 60)} played`);
  const last = a?.rt_last_time_played ?? 0;
  if (last > 0) parts.push(`Last played ${ago(last)}`);
  const lately = isShortcut(a) ? 0 : a?.minutes_playtime_last_two_weeks ?? 0;
  if (lately > 0) parts.push(`${hours(lately / 60)} in the last 2 weeks`);
  if (e?.hltb) parts.push(`${hours(e.hltb)} to beat`);
  const review = (isShortcut(a) ? undefined : a?.review_percentage_without_bombs) || e?.review;
  if (review) parts.push(`${review}% reviews`);
  const ach = isShortcut(a)
    ? e?.ra && e.ra.total > 0 && { nAchieved: e.ra.earned, nTotal: e.ra.total }
    : (window as any).appDetailsStore?.GetAppDetails?.(appid)?.achievements;
  if (ach?.nTotal) parts.push(`${ach.nAchieved}/${ach.nTotal} achievements`);
  return parts;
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

// Logos come in every shape, often with transparent margins. Each is cropped
// to its visible pixels and sized to the same area (wide ones lower, compact
// ones taller) within a box, so they look equally big.
const LOGO_AREA = 0.018; // share of the screen's area
const LOGO_MAX_W = 0.32; // of the screen's width
const LOGO_MAX_H = 0.16; // of its height
const logoBoxes = new Map<string, { w: number; h: number; crop?: string }>();

function measureLogo(img: HTMLImageElement) {
  let w = img.naturalWidth;
  let h = img.naturalHeight;
  let crop: string | undefined;
  try {
    const canvas = document.createElement("canvas");
    canvas.width = w;
    canvas.height = h;
    const ctx = canvas.getContext("2d")!;
    ctx.drawImage(img, 0, 0);
    const data = ctx.getImageData(0, 0, w, h).data;
    let top = h, left = w, right = -1, bottom = -1;
    for (let y = 0; y < h; y++)
      for (let x = 0; x < w; x++)
        if (data[(y * w + x) * 4 + 3] > 24) {
          if (y < top) top = y;
          if (y > bottom) bottom = y;
          if (x < left) left = x;
          if (x > right) right = x;
        }
    if (right >= 0 && (top > 0 || left > 0 || right < w - 1 || bottom < h - 1)) {
      crop = `inset(${top}px ${w - 1 - right}px ${h - 1 - bottom}px ${left}px)`;
      w = right - left + 1;
      h = bottom - top + 1;
    }
  } catch {
    // a cross-origin picture can't be read: keep it whole
  }
  return { w, h, crop };
}

function Logo({ src, alt, onFail }: { src: string; alt: string; onFail: () => void }) {
  const [shape, setShape] = useState(logoBoxes.get(src));
  const view = (globalThis as any).SteamUIStore?.WindowStore?.GamepadUIMainWindowInstance?.BrowserWindow;
  const screenW = view?.innerWidth ?? 1920;
  const screenH = view?.innerHeight ?? 1080;
  let size: { width: number; height: number } | undefined;
  if (shape) {
    const ratio = shape.w / shape.h;
    let height = Math.sqrt((LOGO_AREA * screenW * screenH) / ratio);
    let width = height * ratio;
    const scale = Math.min(1, (LOGO_MAX_W * screenW) / width, (LOGO_MAX_H * screenH) / height);
    size = { width: width * scale, height: height * scale };
  }
  return (
    <img
      src={src}
      alt={alt}
      crossOrigin="anonymous"
      onError={onFail}
      onLoad={(e) => {
        if (logoBoxes.has(src)) return;
        const measured = measureLogo(e.currentTarget);
        logoBoxes.set(src, measured);
        setShape(measured);
      }}
      style={{
        display: "block",
        width: size?.width ?? 1,
        height: size?.height ?? 1,
        opacity: size ? 1 : 0,
        objectFit: "contain",
        objectPosition: "left bottom",
        ...(shape?.crop ? ({ objectViewBox: shape.crop } as any) : {}),
        filter: "drop-shadow(0 4px 14px rgba(0,0,0,0.6))",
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
@media (prefers-reduced-motion: reduce) {
  [data-time-left-details] * { animation-duration: 0.01ms !important; transition-duration: 0.01ms !important; }
}`;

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

// The panel's picture: the game's screenshots one after another, crossfading.
const SLIDE_SECONDS = 6;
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

// The description shows three lines. A longer one scrolls through slowly on
// its own (nothing in the panel takes controller focus): it rests at the top,
// scrolls down, rests at the end, then glides back.
const DESCRIPTION_LINES = 3;
const SCROLL_PX_PER_SECOND = 22;
function ScrollingText({ text }: { text: string }) {
  const outer = useRef<HTMLDivElement>(null);
  const inner = useRef<HTMLDivElement>(null);
  const [overflow, setOverflow] = useState(0);
  useLayoutEffect(() => {
    const measure = () => {
      if (outer.current && inner.current)
        setOverflow(Math.max(0, inner.current.scrollHeight - outer.current.clientHeight));
    };
    measure();
    const view = outer.current?.ownerDocument.defaultView as any;
    const observer = view?.ResizeObserver ? new view.ResizeObserver(measure) : null;
    if (outer.current) observer?.observe(outer.current);
    return () => observer?.disconnect();
  }, [text]);
  useEffect(() => {
    if (overflow <= 2 || !inner.current) return;
    const rest = 4000, back = 1200;
    const scroll = (overflow / SCROLL_PX_PER_SECOND) * 1000;
    const total = rest + scroll + rest + back;
    const at = (ms: number) => ms / total;
    const animation = inner.current.animate(
      [
        { transform: "translateY(0)", offset: 0 },
        { transform: "translateY(0)", offset: at(rest), easing: "ease-in-out" },
        { transform: `translateY(-${overflow}px)`, offset: at(rest + scroll) },
        { transform: `translateY(-${overflow}px)`, offset: at(rest + scroll + rest), easing: "ease-in-out" },
        { transform: "translateY(0)", offset: 1 },
      ],
      { duration: total, iterations: Infinity },
    );
    return () => animation.cancel();
  }, [overflow]);
  const fade = "linear-gradient(to bottom, transparent 0, black 0.4em, black calc(100% - 0.4em), transparent 100%)";
  return (
    <div
      ref={outer}
      style={{
        maxHeight: `${DESCRIPTION_LINES * 1.45}em`,
        overflow: "hidden",
        ...(overflow > 2 ? { maskImage: fade, WebkitMaskImage: fade } : {}),
      }}
    >
      <div ref={inner}>{text}</div>
    </div>
  );
}

function Slideshow({ pictures, compact, leaving }: { pictures: string[]; compact: boolean; leaving?: boolean }) {
  const [index, setIndex] = useState(0);
  useEffect(() => {
    setIndex(0);
    if (pictures.length < 2) return;
    const timer = setInterval(() => setIndex((i) => (i + 1) % pictures.length), SLIDE_SECONDS * 1000);
    return () => clearInterval(timer);
  }, [pictures.join("|")]);
  return (
    <div
      style={{
        position: "relative",
        width: compact ? "30vw" : "38vw",
        maxHeight: "100%",
        aspectRatio: "16 / 9",
        flexShrink: 0,
        borderRadius: 10,
        overflow: "hidden",
        boxShadow: "0 12px 40px rgba(0,0,0,0.55)",
        background: "rgba(0,0,0,0.3)",
      }}
    >
      {pictures.map((src, i) => (
        <img
          key={src}
          src={src}
          style={{
            position: "absolute",
            inset: 0,
            width: "100%",
            height: "100%",
            objectFit: "cover",
            opacity: i === index ? 1 : 0,
            transition: "opacity 0.8s",
            animation: i === index
              ? (leaving ? "timeLeftPopOut 0.15s ease-in forwards" : "timeLeftPop 0.45s cubic-bezier(0.22, 1, 0.36, 1)")
              : undefined,
          }}
        />
      ))}
    </div>
  );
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

function Details() {
  const [appid, setAppid] = useState(focus.appid);
  const [shown, setShown] = useState(focus.appid);
  const [leaving, setLeaving] = useState(false);
  useEffect(() => {
    if (appid === shown) return;
    setLeaving(true);
    const ms = window.matchMedia?.("(prefers-reduced-motion: reduce)").matches ? 0 : 150;
    const t = setTimeout(() => { setShown(appid); setLeaving(false); }, ms);
    return () => clearTimeout(t);
  }, [appid, shown]);
  const [info, setInfo] = useState<StoreDetails | undefined>(undefined);
  const [noLogo, setNoLogo] = useState<Record<number, boolean>>({});
  const [unlocks, setUnlocks] = useState<Unlock[]>([]);
  useEffect(() => {
    setUnlocks(shown ? unlockCache.get(shown) ?? [] : []);
    if (!shown || unlockCache.has(shown)) return;
    let gone = false;
    const timer = setTimeout(async () => {
      const list = await loadUnlocks(shown);
      if (!gone) setUnlocks(list);
      for (const id of neighbours(shown)) await loadUnlocks(id);
    }, 120);
    return () => {
      gone = true;
      clearTimeout(timer);
    };
  }, [shown]);
  useEffect(() => {
    const f = () => setAppid(focus.appid);
    focus.listeners.add(f);
    return () => {
      focus.listeners.delete(f);
    };
  }, []);
  useEffect(() => {
    setInfo(shown ? detailsCache.get(shown) : undefined);
    if (!shown || detailsCache.has(shown)) return;
    let gone = false;
    // wait a moment: scrolling through a row shouldn't fetch every game
    const timer = setTimeout(async () => {
      const details = await loadDetails(shown);
      if (!gone) setInfo(details);
      for (const id of neighbours(shown)) await loadDetails(id);
    }, 250);
    return () => {
      gone = true;
      clearTimeout(timer);
    };
  }, [shown]);
  const a = shown ? appStore.GetAppOverviewByAppID(shown) : undefined;
  const r = shown ? state.ranked.find((x) => x.appid === shown) : undefined;
  const extra = [info?.genres?.join(", "), info?.developer, prettyDate(info?.released)].filter(Boolean).join("  ·  ");
  const pictures = info?.screenshots?.length ? info.screenshots : shown && heroFor(shown) ? [heroFor(shown)!] : [];
  // the headline sits under the progress bar already
  const underBar = r?.hoursLeft !== undefined ? headline(r) : undefined;
  const stats = shown ? statsLine(shown).filter((p) => p !== underBar) : [];
  // With the achievements column shown, its heading carries the count.
  const achCount = stats.find((p) => p.endsWith(" achievements"))?.replace(" achievements", "");
  const pills = unlocks.length ? stats.filter((p) => !p.endsWith(" achievements")) : stats;
  const ref = useRef<HTMLDivElement>(null);
  usePinFocusedRow(ref);
  // Fit: on a short page (the Switch stream, Big Picture at 125% of 720p)
  // the panel gets less height than its text column, which is centered and
  // clipped at both ends (the title lost its top). Everything in the panel
  // is sized in em, so step the panel's font down 5% at a time while its
  // tallest column overflows, to 70% at most. Text re-wraps at each size, so
  // a ratio would bounce; stepping only down settles. A new game or a new
  // panel height starts again from 100%.
  const [fit, setFit] = useState(1);
  const [panelHeight, setPanelHeight] = useState(0);
  const fitKey = useRef("");
  useLayoutEffect(() => {
    // the same height again is no state change, so this cannot loop
    const panel = ref.current;
    const view = panel?.ownerDocument.defaultView as any;
    if (!panel || !view?.ResizeObserver) return;
    const observer = new view.ResizeObserver(() => setPanelHeight(panel.clientHeight));
    observer.observe(panel);
    return () => observer.disconnect();
  }, []);
  useLayoutEffect(() => {
    const panel = ref.current;
    const view = panel?.ownerDocument.defaultView as any;
    if (!panel || !view) return;
    const key = `${shown}|${!!info}|${unlocks.length}|${panelHeight}`;
    if (key !== fitKey.current) {
      fitKey.current = key;
      if (fit !== 1) return setFit(1); // measure again from 100%
    }
    const cs = view.getComputedStyle(panel);
    const room = panel.clientHeight - parseFloat(cs.paddingTop) - parseFloat(cs.paddingBottom);
    const columns = [...panel.children].filter((c) => view.getComputedStyle(c).position !== "absolute");
    const need = Math.max(0, ...columns.map((c) => (c as HTMLElement).scrollHeight));
    if (need > room + 1 && fit > 0.7) setFit(Math.max(0.7, Math.round((fit - 0.05) * 100) / 100));
  }, [fit, shown, info, unlocks.length, panelHeight]);
  // Hide Steam's top bar and tabs before the first paint, not on the next
  // poll: coming back to the home page flashed them for a moment.
  useLayoutEffect(() => hideSteamFrontContent(), []);
  return (
    <div
      ref={ref}
      data-time-left-details=""
      style={{
        position: "sticky",
        top: 0,
        zIndex: 5,
        height: DETAILS_HEIGHT,
        fontSize: `${Math.round(fit * 100)}%`,
        boxSizing: "border-box",
        padding: "1.5em 2.8vw 1.2em",
        display: "flex",
        gap: "2.5vw",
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
            style={{
              position: "relative",
              flex: 1,
              minWidth: 0,
              textShadow: "0 2px 12px rgba(0,0,0,0.6)",
              animation: leaving
                ? "timeLeftOut 0.15s ease-in forwards"
                : "timeLeftFade 0.38s cubic-bezier(0.22, 1, 0.36, 1)",
            }}
          >
            {logoFor(shown!) && !noLogo[shown!] ? (
              <Logo
                key={logoFor(shown!)}
                src={logoFor(shown!)!}
                alt={prettyName(a.display_name)}
                onFail={() => setNoLogo((old) => ({ ...old, [shown!]: true }))}
              />
            ) : (
              <div style={{ fontSize: "2.3em", fontWeight: 800, lineHeight: 1.05, letterSpacing: "-0.01em" }}>
                {prettyName(a.display_name)}
              </div>
            )}
            {r?.hoursLeft !== undefined && (
              <div style={{ display: "flex", alignItems: "center", gap: "0.8em", marginTop: "0.7em" }}>
                <div style={{ width: "14em", height: 6, borderRadius: 3, background: "rgba(255,255,255,0.18)", overflow: "hidden" }}>
                  <div
                    style={{
                      width: `${Math.round((r.progress ?? 0) * 100)}%`,
                      height: "100%",
                      borderRadius: 3,
                      background: "linear-gradient(90deg, #1a9fff, #6ee7ff)",
                      transformOrigin: "left",
                      animation: "timeLeftBar 0.5s cubic-bezier(0.22, 1, 0.36, 1)",
                    }}
                  />
                </div>
                <div style={{ fontSize: "0.95em", fontWeight: 600 }}>
                  {r.overdue
                    ? "Past the estimate · finished? (Quick Access → Time Left)"
                    : headline(r)}
                </div>
              </div>
            )}
            {!!pills.length && (
              <div
                style={{
                  display: "flex",
                  flexWrap: "nowrap",
                  gap: "0.4em",
                  marginTop: "0.7em",
                  overflow: "hidden",
                  maskImage: "linear-gradient(to right, black calc(100% - 2em), transparent)",
                  WebkitMaskImage: "linear-gradient(to right, black calc(100% - 2em), transparent)",
                }}
              >
                {pills.map((text, i) => (
                  <div
                    key={text}
                    style={{
                      fontSize: "0.78em",
                      padding: "0.25em 0.7em",
                      borderRadius: 999,
                      background: "rgba(255,255,255,0.12)",
                      textShadow: "none",
                      color: "#dfe3e6",
                      whiteSpace: "nowrap",
                      flexShrink: 0,
                      animation: "timeLeftFade 0.34s ease-out",
                      animationDelay: `${i * 35}ms`,
                      animationFillMode: "backwards",
                    }}
                  >
                    {text}
                  </div>
                ))}
              </div>
            )}
            {(r?.recap || info?.description) && (
              <div
                style={{
                  marginTop: "0.8em",
                  fontSize: "0.95em",
                  lineHeight: 1.45,
                  color: "#d5dade",
                  maxWidth: "46em",
                }}
              >
                {/* where you are in the story beats the store blurb, once you've started */}
                {r?.recap && (
                  <div style={{ fontSize: "0.75em", fontWeight: 600, color: "#7fd1ff", marginBottom: "0.2em" }}>Story so far</div>
                )}
                <ScrollingText key={shown} text={r?.recap || info!.description!} />
              </div>
            )}
            {/* back after a break: what to do now to reach the next story step */}
            {r?.nextGoal && (
              <div style={{ marginTop: "0.6em", fontSize: "0.95em", lineHeight: 1.45, color: "#d5dade", maxWidth: "46em" }}>
                <div style={{ fontSize: "0.75em", fontWeight: 600, color: "#7fd1ff", marginBottom: "0.2em" }}>Next goal</div>
                {r.nextGoal}
              </div>
            )}
            {extra && <div style={{ marginTop: "0.6em", fontSize: "0.75em", color: "#9aa4ad" }}>{extra}</div>}
          </div>
          {!!unlocks.length && (
            <div
              style={{
                position: "relative",
                display: "flex",
                flexDirection: "column",
                justifyContent: "center",
                gap: "0.7em",
                width: "15em",
                flexShrink: 0,
                height: "100%",
                animation: leaving ? "timeLeftOut 0.15s ease-in forwards" : "timeLeftFade 0.34s ease-out",
              }}
            >
              <div style={{ fontSize: "0.7em", letterSpacing: "0.08em", textTransform: "uppercase", color: "#9aa4ad" }}>
                Recent achievements{achCount ? ` · ${achCount}` : ""}
              </div>
              {mergeUnlocks(unlocks).slice(0, 5).map((u) => (
                <div key={u.who + u.name + u.when} style={{ display: "flex", alignItems: "center", gap: "0.6em", minWidth: 0 }}>
                  <img
                    src={u.icon}
                    style={{ width: "2.4em", height: "2.4em", borderRadius: 4, flexShrink: 0, boxShadow: "0 2px 8px rgba(0,0,0,0.5)" }}
                  />
                  <div style={{ minWidth: 0 }}>
                    <div style={{ fontSize: "0.78em", fontWeight: 600, whiteSpace: "nowrap", overflow: "hidden", textOverflow: "ellipsis" }}>
                      {u.name}
                    </div>
                    <div style={{ fontSize: "0.68em", color: "#9aa4ad", whiteSpace: "nowrap", overflow: "hidden", textOverflow: "ellipsis" }}>
                      {u.who} · {ago(u.when)}
                    </div>
                  </div>
                </div>
              ))}
            </div>
          )}
          {!!pictures.length && <Slideshow pictures={pictures} compact={!!unlocks.length} leaving={leaving} />}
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
        style: { height: "auto", minHeight: 0, paddingBottom: "4em" },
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
            SP_REACT.cloneElement(block, { "data-time-left-row": "main" }),
            ...added,
          ],
        })
      : child,
  );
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
  const after = async (call: Promise<unknown>) => {
    await call;
    await refresh();
  };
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
  const mark = async (appid: number, finished: boolean) => {
    await setFinished(appid, finished);
    if (!finished) await setExtended(appid, null); // back on the list: drop an old stretch
    await refresh();
  };
  const markEndless = async (appid: number, endless: boolean) => {
    await setEndless(appid, endless);
    await refresh();
  };
  const aside = async (appid: number, on: boolean) => {
    await setAside(appid, on);
    await refresh();
  };
  const stillPlaying = async (r: Ranked) => {
    await setExtended(r.appid, r.minutes ?? 0);
    await refresh();
  };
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
            <ButtonItem
              layout="inline"
              label={r.name}
              description={
                headline(r)?.startsWith("Next") && r.nextStep
                  ? `Next: ${r.nextStep} · ~${hours(r.minutesToNext! / 60)}`
                  : (headline(r) ?? "No estimate") +
                    (r.nextStep && !r.overdue && !r.endingEarned ? ` · next: ${r.nextStep}` : "")
              }
              onClick={() => options(r, false)}
            >
              …
            </ButtonItem>
          </PanelSectionRow>
        ))}
      </PanelSection>
      {state.endless.length > 0 && (
        <PanelSection title="Endless">
          {state.endless.slice(0, ROW_SIZE).map((r) => (
            <PanelSectionRow key={r.appid}>
              <ButtonItem
                layout="inline"
                label={r.name}
                description={r.weekHours ? `${hours(r.weekHours)} lately` : undefined}
                onClick={() => options(r, true)}
              >
                …
              </ButtonItem>
            </PanelSectionRow>
          ))}
        </PanelSection>
      )}
      {finishedNames.length > 0 && (
        <PanelSection title="Marked finished">
          {finishedNames.map((f) => (
            <PanelSectionRow key={f.appid}>
              <ButtonItem layout="inline" label={f.name} onClick={() => finishedOptions(f)}>
                …
              </ButtonItem>
            </PanelSectionRow>
          ))}
        </PanelSection>
      )}
      {asideNames.length > 0 && (
        <PanelSection title="Set aside">
          {asideNames.map((f) => (
            <PanelSectionRow key={f.appid}>
              <ButtonItem layout="inline" label={f.name} onClick={() => aside(f.appid, false)}>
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
  const loop = async () => {
    let ready = false;
    try {
      ready = await refresh();
    } catch (e) {
      console.error("Time Left: refresh failed", e);
    }
    // soon while Steam is starting or the app list is still filling, quick
    // while lookups run, then pick up new playtime now and then
    const lookups = (state.estimates?.pending ?? 1) + (state.estimates?.labels_pending ?? 0);
    timer = setTimeout(loop, !ready ? 3_000 : heldBack ? 5_000 : lookups > 0 ? 20_000 : 300_000);
  };
  loop();
  return {
    name: "Time Left",
    titleView: <div className={staticClasses.Title}>Time Left</div>,
    content: <Content />,
    icon: <FaHourglassHalf />,
    onDismount() {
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
