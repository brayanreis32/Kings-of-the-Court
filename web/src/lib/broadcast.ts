import { useEffect, useRef, useState } from "react";
import { supabase } from "./supabase";
import { appBaseUrl } from "./rpc";

/* ---------- types (shape of public.get_broadcast) ---------- */
export interface BSide { id: string | null; name: string | null; short: string | null; logo: string | null; score: number }
export interface BMatch { id: string; status: string; number: number | null; round: string | null; group: string | null; venue: string | null; scheduled_at: string | null;
  home_penalties: number | null; away_penalties: number | null; winner_team_id: string | null; home: BSide; away: BSide }
export interface BEvent { id: string; type: string; team_id: string; minute: number | null; player: string | null; number: number | null; photo: string | null; assist: string | null }
export interface BPlayer { id: string; name: string; number: number | null; position: string | null; photo: string | null }
export interface BSponsor { id: string; name: string; tagline: string | null; phone: string | null; link: string | null; logo: string | null; art: string | null; color: string; seconds: number }
export interface BPoll { id: string; question: string; status: "draft" | "open" | "closed"; chat_votes: boolean; closes_at: string | null; total: number; options: { label: string; sub?: string; photo?: string | null; votes: number }[] }
export interface BStanding { team: string; logo: string | null; group: string | null; position: number; played: number; wins: number; draws: number; losses: number; gd: number; points: number }

export type Scene = "starting" | "break" | "brb" | "fulltime" | "lineup_home" | "lineup_away" | "standings" | "scorers" | "schedule" | "poll";
export interface BState {
  board?: boolean; live_tag?: boolean; sponsor_bug?: boolean; ticker?: boolean; ticker_text?: string; poll_bar?: boolean; likes?: boolean;
  period?: string; added?: number | null; scene?: Scene | null; scene_at?: string | null; countdown_to?: string | null;
  lower?: { kind?: "name" | "sub"; title: string; subtitle?: string; until?: string } | null;
  comment?: { author: string; text: string; photo?: string | null; until?: string } | null;
  spot?: { id: string; mode: "full" | "L" | "bar"; until?: string } | null;
  fouls?: { home: number; away: number } | null;
  shootout?: { home: number[]; away: number[] } | null;
}
export interface BStyle {
  board?: string; position?: string; accent?: string; bg?: string; goal?: "full" | "bar"; colors?: Record<string, string>;
  half_minutes?: number; clock_down?: boolean; show_fouls?: boolean;
}
export interface BData {
  now: string; state: BState; style: BStyle; clock: { base_ms: number; started_at: string | null };
  youtube: { likes?: number | null; viewers?: number | null; likes_goal?: number | null; chat_at?: string };
  tournament: { name: string; edition: number; slug: string; logo: string | null; timezone: string | null };
  match: BMatch | null; events: BEvent[]; lineups: { home: BPlayer[]; away: BPlayer[] };
  standings: BStanding[]; scorers: { player: string; photo: string | null; team: string; logo: string | null; goals: number }[];
  schedule: BMatch[]; sponsors: BSponsor[]; poll: BPoll | null;
}
export interface BroadcastRow {
  id: string; tournament_id: string; output_key: string; match_id: string | null; poll_id: string | null; state: BState; style: BStyle;
  clock_base_ms: number; clock_started_at: string | null; youtube_video_id: string | null; likes_goal: number | null; youtube_stats: BData["youtube"];
}

/* ---------- pure helpers ---------- */
export const outputUrl = (key: string) => `${appBaseUrl()}#/saida/${key}`;
export const liveUrl = (slug: string) => `${appBaseUrl()}#/ao-vivo/${slug}`;

export function parseYouTubeId(text: string): string | null {
  const t = text.trim();
  if (/^[A-Za-z0-9_-]{11}$/.test(t)) return t;
  const m = /(?:youtu\.be\/|[?&]v=|\/(?:live|embed|shorts|video)\/)([A-Za-z0-9_-]{11})(?![A-Za-z0-9_-])/.exec(t);
  return m ? m[1] : null;
}
export function elapsedMs(clock: BData["clock"], serverNow: number): number {
  return clock.base_ms + (clock.started_at ? Math.max(0, serverNow - Date.parse(clock.started_at)) : 0);
}
export function formatClock(ms: number): string {
  const s = Math.floor(Math.max(0, ms) / 1000);
  return `${String(Math.floor(s / 60)).padStart(2, "0")}:${String(s % 60).padStart(2, "0")}`;
}
/** Where the second half starts counting. */
export const periodStartMs = (period: string | undefined, halfMin: number) => (period === "2T" || period === "FIM" ? halfMin * 60000 : 0);
export function clockText(d: Pick<BData, "clock" | "state" | "style">, serverNow: number, halfMin = d.style.half_minutes ?? 10): string {
  const e = elapsedMs(d.clock, serverNow);
  if (!d.style.clock_down) return formatClock(e);
  const left = halfMin * 60000 - (e - periodStartMs(d.state.period, halfMin));
  return formatClock(Math.ceil(Math.max(0, left) / 1000) * 1000);
}
/** Which item is on air in a rotation. Derived from the time, so a page reload does not restart it. */
export function rotate<T extends { seconds: number }>(items: T[], sinceMs: number): { item: T; index: number } | null {
  const total = items.reduce((a, x) => a + x.seconds * 1000, 0);
  if (!total) return null;
  let t = ((sinceMs % total) + total) % total;
  for (let index = 0; index < items.length; index++) {
    t -= items[index].seconds * 1000;
    if (t < 0) return { item: items[index], index };
  }
  return { item: items[0], index: 0 };
}
export const active = (x: { until?: string } | null | undefined, serverNow: number) => Boolean(x && (!x.until || Date.parse(x.until) > serverNow));
/** Black or white text over a background colour. */
export function ink(hex: string): string {
  const n = parseInt(hex.replace("#", ""), 16);
  const lum = 0.299 * ((n >> 16) & 255) + 0.587 * ((n >> 8) & 255) + 0.114 * (n & 255);
  return lum > 150 ? "#0B0B0D" : "#FFFFFF";
}

/* ---------- live data ---------- */
const PING = "changed";

/**
 * Data of the graphics page. Two independent paths: an instant "changed" ping from
 * the panel and a check every 2.5 s. If the internet drops, the last state stays on
 * screen (the clock keeps running) and it catches up by itself.
 */
export function useBroadcast(key: string | null | undefined, every = 2500) {
  const [data, setData] = useState<BData | null>(null);
  const [missing, setMissing] = useState(false);
  const [online, setOnline] = useState(true);
  const offset = useRef<{ value: number; rtt: number } | null>(null);
  const load = useRef<() => Promise<void>>(async () => {});
  const channel = useRef<ReturnType<typeof supabase.channel> | null>(null);
  useEffect(() => {
    if (!key) return;
    let dead = false, timer = 0, newest = "", busy = false, again = false;
    const run = async () => {
      if (busy) { again = true; return; }
      busy = true;
      const sent = Date.now();
      const ctl = new AbortController();
      const abort = window.setTimeout(() => ctl.abort(), 7000);
      try {
        const { data: d, error } = await supabase.rpc("get_broadcast", { p_key: key }).abortSignal(ctl.signal);
        if (dead) return;
        if (error) setOnline(false);
        else if (!d) { setMissing(true); setOnline(true); setData(null); }
        else {
          const rtt = Date.now() - sent;
          // keep the most precise clock measure
          if (!offset.current || rtt <= offset.current.rtt + 20) offset.current = { value: Date.parse(d.now) + rtt / 2 - Date.now(), rtt };
          else offset.current.rtt += 5;
          setMissing(false); setOnline(true);
          if (d.now >= newest) { newest = d.now; setData(d as BData); }
        }
      } catch { if (!dead) setOnline(false); }
      finally {
        window.clearTimeout(abort); busy = false;
        if (!dead) { window.clearTimeout(timer); if (again) { again = false; run(); } else timer = window.setTimeout(run, every); }
      }
    };
    load.current = run;
    run();
    const ch = supabase.channel(`kotc-out-${key}`).on("broadcast", { event: PING }, () => run()).subscribe();
    channel.current = ch;
    return () => { dead = true; window.clearTimeout(timer); supabase.removeChannel(ch); };
  }, [key, every]);
  /** Tells every open graphics page (and this one) to refresh right now. */
  const ping = () => { channel.current?.send({ type: "broadcast", event: PING, payload: {} }).catch(() => undefined); return load.current(); };
  return { data, missing, online, ping, serverNow: () => Date.now() + (offset.current?.value ?? 0) };
}

/** Re-renders on a fixed beat (clock, rotations, items that expire). */
export function useTick(ms = 250) {
  const [, set] = useState(0);
  useEffect(() => { const t = window.setInterval(() => set((n) => n + 1), ms); return () => window.clearInterval(t); }, [ms]);
}
