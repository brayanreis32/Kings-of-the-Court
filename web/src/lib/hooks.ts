import { useCallback, useEffect, useRef, useState } from "react";
import { supabase } from "./supabase";

/** Runs an async loader, exposes data/loading/error and a reload function. */
export function useLoad<T>(loader: () => Promise<T>, deps: unknown[]) {
  const [data, setData] = useState<T | null>(null);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<string | null>(null);
  const seq = useRef(0);
  const reload = useCallback(async (silent = false) => {
    const n = ++seq.current;
    if (!silent) setLoading(true);
    try {
      const d = await loader();
      if (n === seq.current) { setData(d); setError(null); }
    } catch (e) {
      if (n === seq.current) setError(e instanceof Error ? e.message : String(e));
    } finally {
      if (n === seq.current) setLoading(false);
    }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, deps);
  useEffect(() => { reload(); }, [reload]);
  return { data, loading, error, reload, setData };
}

/** Throws on Supabase errors so useLoad can display them. */
export async function q<T>(p: PromiseLike<{ data: T | null; error: { message: string } | null }>): Promise<T> {
  const { data, error } = await p;
  if (error) throw new Error(error.message);
  return data as T;
}

/**
 * Realtime: re-run `onChange` (debounced) whenever matches, events, standings,
 * draws, announcements or awards of the tournament change. RLS applies.
 */
export function useTournamentRealtime(tournamentId: string | null | undefined, onChange: () => void) {
  const cb = useRef(onChange);
  cb.current = onChange;
  useEffect(() => {
    if (!tournamentId) return;
    let timer: number | undefined;
    const fire = () => { window.clearTimeout(timer); timer = window.setTimeout(() => cb.current(), 400); };
    const filter = `tournament_id=eq.${tournamentId}`;
    const ch = supabase.channel(`kotc-${tournamentId}-${Math.random().toString(36).slice(2)}`);
    for (const table of ["matches", "match_events", "standings", "draws", "announcements", "tournament_awards", "teams", "team_payments"]) {
      ch.on("postgres_changes", { event: "*", schema: "public", table, filter }, fire);
    }
    ch.on("postgres_changes", { event: "UPDATE", schema: "public", table: "tournaments", filter: `id=eq.${tournamentId}` }, fire);
    ch.subscribe();
    return () => { window.clearTimeout(timer); supabase.removeChannel(ch); };
  }, [tournamentId]);
}
