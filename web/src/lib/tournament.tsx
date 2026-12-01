import { createContext, ReactNode, useCallback, useContext, useEffect, useMemo, useState } from "react";
import { supabase } from "./supabase";
import { useAuth } from "./auth";
import type { Tournament } from "./types";
import { setTimeZone } from "./format";

interface TState { list: Tournament[]; current: Tournament | null; setCurrentId: (id: string) => void; reload: () => Promise<void>; loading: boolean; }
const Ctx = createContext<TState>({ list: [], current: null, setCurrentId: () => {}, reload: async () => {}, loading: true });
const KEY = "kotc_tournament";

function readKey() { try { return localStorage.getItem(KEY); } catch { return null; } }

export function TournamentProvider({ children }: { children: ReactNode }) {
  const { session } = useAuth();
  const [list, setList] = useState<Tournament[]>([]);
  const [currentId, setCurrent] = useState<string | null>(readKey());
  const [loading, setLoading] = useState(true);

  const reload = useCallback(async () => {
    // RLS decides what is visible: published editions for everyone, more for staff/participants.
    const { data } = await supabase.from("tournaments").select("*").order("edition", { ascending: false });
    setList((data as Tournament[]) ?? []);
    setLoading(false);
  }, []);
  useEffect(() => { reload(); }, [reload, session?.user.id]);

  const current = useMemo(() => {
    if (!list.length) return null;
    return list.find((t) => t.id === currentId)
      ?? list.find((t) => t.status === "live")
      ?? list.find((t) => t.is_published && t.status !== "archived")
      ?? list[0];
  }, [list, currentId]);

  setTimeZone(current?.settings?.timezone);
  const setCurrentId = (id: string) => { setCurrent(id); try { localStorage.setItem(KEY, id); } catch { /* ignore */ } };
  return <Ctx.Provider value={{ list, current, setCurrentId, reload, loading }}>{children}</Ctx.Provider>;
}
export const useTournament = () => useContext(Ctx);

export function TournamentSwitcher() {
  const { list, current, setCurrentId } = useTournament();
  if (list.length < 2 || !current) return null;
  return (
    <select className="input" style={{ height: 36, width: "auto", maxWidth: 220 }} aria-label="Edição" value={current.id} onChange={(e) => setCurrentId(e.target.value)}>
      {list.map((t) => <option key={t.id} value={t.id}>Edição {t.edition}{t.is_published ? "" : " (privada)"}</option>)}
    </select>
  );
}
