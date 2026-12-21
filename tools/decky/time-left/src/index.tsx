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
import { callable, definePlugin } from "@decky/api";
import { useEffect, useState } from "react";
import { FaHourglassHalf } from "react-icons/fa";

interface Estimate {
  hltb: number | null;
  playtime: number | null;
  ra: { earned: number; total: number } | null;
  momentum?: number; // minutes played in the last 14 days, recent ones weighing more
  review?: number | null; // HowLongToBeat user rating, 0-100
  endless_name?: boolean; // a non-Steam tile named like an endless game (Rocket League, …)
}
interface Estimates {
  games: Record<string, Estimate>;
  pending: number;
  ra_enabled: boolean;
  ra_started?: number[];
  endless?: Record<string, boolean>; // marked by hand: endless (true) or story (false)
  endless_tags?: number[]; // Steam tag ids that make a game endless
  finished: number[];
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
}

const getEstimates = callable<
  [games: { appid: number; name: string; shortcut: boolean; minutes?: number; two_weeks?: number }[]],
  Estimates
>(
  "get_estimates",
);
const setFinished = callable<[appid: number, finished: boolean], number[]>("set_finished");
const setEndless = callable<[appid: number, endless: boolean | null], Record<string, boolean>>("set_endless");

declare const appStore: any;
declare const SP_REACT: any;

const PROGRESS_WEIGHT = 1; // sorted as hours left x share of the game left (0 = hours left only)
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
const lastPlayed = (a: any) => a.rt_last_time_locally_played || a.rt_last_time_played || 0;

// Games with any playtime: Steam's own minutes, or for non-Steam tiles (ROMs)
// the minutes the backend reads from localconfig.vdf.
function playedGames(): any[] {
  const est = state.estimates?.games ?? {};
  const raStarted = new Set(state.estimates?.ra_started ?? []);
  return appStore.allApps.filter((a: any) => {
    if (isShortcut(a)) return (est[a.appid]?.playtime ?? 0) > 0 || lastPlayed(a) > 0 || raStarted.has(a.appid);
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

function rank(): { story: Ranked[]; endless: Ranked[] } {
  const est = state.estimates;
  if (!est) return { story: [], endless: [] };
  const finished = new Set(est.finished);
  const endless: Ranked[] = [];
  const withEstimate: (Ranked & { installed: boolean })[] = [];
  const without: (Ranked & { installed: boolean; last: number })[] = [];
  for (const a of playedGames()) {
    if (finished.has(a.appid)) continue;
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
    const hltb = e?.hltb ?? 0;
    // The further of the two: a ROM without achievements, or one that isn't
    // the version RetroAchievements knows (so none get awarded now), still
    // moves on with playtime.
    const raProgress = e?.ra && e.ra.total > 0 && e.ra.earned > 0 ? e.ra.earned / e.ra.total : undefined;
    const timeProgress = hltb > 0 && minutes > 0 ? minutes / 60 / hltb : undefined;
    const progress =
      raProgress === undefined ? timeProgress : timeProgress === undefined ? raProgress : Math.max(raProgress, timeProgress);
    if (progress !== undefined && progress >= 1) continue; // done (or played past the estimate)
    const installed = isShortcut(a) || !!a.installed;
    if (hltb > 0 && progress !== undefined)
      withEstimate.push({
        appid: a.appid,
        name: a.display_name,
        hoursLeft: hltb * (1 - progress),
        progress,
        weekHours: (e?.momentum ?? 0) / 60,
        multiplayer: isMultiplayer(a),
        review: (isShortcut(a) ? undefined : a.review_percentage_without_bombs) || e?.review || undefined,
        controller: isController(a),
        vr: isVrOnly(a),
        installed,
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
  const score = (r: Ranked) =>
    (r.hoursLeft! * (1 - PROGRESS_WEIGHT * (r.progress ?? 0))) /
    (1 + Math.min(r.weekHours ?? 0, MOMENTUM_CAP) / MOMENTUM_HOURS) /
    (r.multiplayer ? MULTIPLAYER_BOOST : 1) /
    reviewFactor(r.review);
  withEstimate.sort((x, y) => +y.installed - +x.installed || score(x) - score(y));
  without.sort((x, y) => +y.installed - +x.installed || y.last - x.last);
  // endless: most played first
  endless.sort((x, y) => (y.minutes ?? 0) - (x.minutes ?? 0));
  return { story: [...withEstimate, ...without], endless };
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
  if ((state.estimates.ra_started ?? []).some((id) => !asked.has(id)))
    state.estimates = await getEstimates(playedGames().map(ask));
  showShortcutPlaytime();
  const { story, endless } = rank();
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
//   - home page, caption under the selected game: a "… left" line added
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
      .filter((r) => r.controller !== false && !r.vr)
      .map((r) => r.appid)
      .filter((id) => id !== keep[0]);
    return [...keep, ...ids].slice(0, ROW_SIZE);
  });
}

const timeLeftText = (appid: number) => {
  const r = state.ranked.find((x) => x.appid === appid);
  return r?.hoursLeft !== undefined ? `About ${hours(r.hoursLeft)} left` : null;
};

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
      { title: ENDLESS_TITLE, games: state.endless.filter((r) => !r.vr).map((r) => r.appid) },
      // VR: unfinished story games by the ranking, then endless ones by playtime
      { title: VR_TITLE, games: [...state.ranked, ...state.endless].filter((r) => r.vr).map((r) => r.appid) },
    ]
      .map((row) => ({ ...row, games: row.games.slice(0, ROW_SIZE) }))
      .filter((row) => row.games.length > 0);
    rows.forEach((row) => shared.ours.add(row.games));
    extraRows = { version: state.version, rows };
  }
  return extraRows.rows;
}
const extraRowTitle = (games: any) => extraRows?.rows.find((row) => row.games === games)?.title;
// Steam scrolls the home page only once a focused tile is entirely off
// screen, so a lower row sat cut off at the bottom with its caption hidden.
// Scroll so the focused row's heading is near the top instead.
function scrollRowIntoView(title: string) {
  requestAnimationFrame(() => {
    const doc = (window as any).SteamUIStore?.WindowStore?.GamepadUIMainWindowInstance?.BrowserWindow?.document;
    const heading = doc && [...doc.querySelectorAll("div")].find((d: any) => d.children.length === 0 && d.textContent === title);
    let box = heading?.parentElement;
    const style = (el: any) => el.ownerDocument.defaultView.getComputedStyle(el);
    while (box && !(box.scrollHeight > box.clientHeight + 5 && /auto|scroll/.test(style(box).overflowY)))
      box = box.parentElement;
    if (!heading || !box) return;
    const offset = heading.getBoundingClientRect().top - box.getBoundingClientRect().top - 40;
    if (Math.abs(offset) > 8) box.scrollTo({ top: box.scrollTop + offset, behavior: "smooth" });
  });
}

const isOurRow = (el: any) =>
  el?.props && Array.isArray(el.props.games) && shared.ours.has(el.props.games) && "showFeaturedItem" in el.props;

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
  if (!rows.length || !block) return children;
  const row = block.props.children.find(isOurRow);
  const heading = block.props.children.find((c: any) => c && c !== row && c.props);
  if (!heading) return children;
  const { cloneElement } = SP_REACT;
  const [title, ...rest] = [].concat(heading.props.children ?? []) as any[];
  const added = rows.map(({ title: text, games }) =>
      jsx("div", {
        key: `time-left-${text}`,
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
    child === block
      ? jsx(panel, { key: "time-left-rows", "flow-children": "column", children: [block, ...added] })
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
  const endless = isEndless(app, est.games[id]);
  const items = finished
    ? [jsx(item, { key: "tl-unfinish", onSelected: () => after(setFinished(id, false)), children: "Mark as not finished" })]
    : [
        jsx(item, {
          key: "tl-finish",
          onSelected: () => after(setFinished(id, true)),
          children: endless ? "Not playing it anymore" : "Mark as finished",
        }),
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
  if (extraTitle) {
    const onItemFocus = props.onItemFocus;
    return {
      ...props,
      name: extraTitle,
      "aria-label": extraTitle,
      onItemFocus: (...args: any[]) => {
        onItemFocus?.(...args);
        scrollRowIntoView(extraTitle);
      },
    };
  }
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
  // home: caption under the selected game ("Playtime: …")
  const app = props.subMessage?.props?.app;
  if (props.message !== undefined && app?.appid) {
    const text = timeLeftText(app.appid);
    return text
      ? { ...props, subMessage: jsx(SP_REACT.Fragment, { children: [props.subMessage, jsx("div", { children: text })] }) }
      : props;
  }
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
    await refresh();
  };
  const markEndless = async (appid: number, endless: boolean) => {
    await setEndless(appid, endless);
    await refresh();
  };
  const options = (r: Ranked, endless: boolean) =>
    showContextMenu(
      <Menu label={r.name}>
        <MenuItem onSelected={() => mark(r.appid, true)}>{endless ? "Not playing it anymore" : "Finished"}</MenuItem>
        <MenuItem onSelected={() => markEndless(r.appid, !endless)}>
          {endless ? "Has a story to finish" : "Endless (no story to finish)"}
        </MenuItem>
      </Menu>,
    );
  const finishedNames = (est?.finished ?? []).map((id) => ({
    appid: id,
    name: appStore.GetAppOverviewByAppID(id)?.display_name ?? String(id),
  }));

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
      <PanelSection title="Closest to done">
        {state.ranked.slice(0, ROW_SIZE).map((r) => (
          <PanelSectionRow key={r.appid}>
            <ButtonItem
              layout="inline"
              label={r.name}
              description={
                r.hoursLeft !== undefined
                  ? `${hours(r.hoursLeft)} left · ${Math.round((r.progress ?? 0) * 100)}%`
                  : "No estimate"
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
              <ButtonItem layout="inline" label={f.name} onClick={() => mark(f.appid, false)}>
                Not finished
              </ButtonItem>
            </PanelSectionRow>
          ))}
        </PanelSection>
      )}
    </>
  );
}

export default definePlugin(() => {
  shared.patch = patch;
  const rehook = setInterval(hookSteam, 2000);
  hookSteam();
  let timer: ReturnType<typeof setTimeout> | undefined;
  const loop = async () => {
    let ready = false;
    try {
      ready = await refresh();
    } catch (e) {
      console.error("Time Left: refresh failed", e);
    }
    // soon while Steam is starting, quick while lookups run, then pick up
    // new playtime now and then
    timer = setTimeout(loop, !ready ? 3_000 : (state.estimates?.pending ?? 1) > 0 ? 20_000 : 300_000);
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
      // the wrapper stays and passes everything through
      if (shared.patch === patch) shared.patch = null;
    },
  };
});
