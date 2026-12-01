import { createContext, ReactNode, useCallback, useContext, useEffect, useState } from "react";
import type { Session } from "@supabase/supabase-js";
import { supabase } from "./supabase";
import { rpc } from "./rpc";
import type { MyContext } from "./types";

interface AuthState {
  session: Session | null;
  ctx: MyContext | null;
  loading: boolean;
  refresh: () => Promise<void>;
  signOut: () => Promise<void>;
}

const AuthCtx = createContext<AuthState>({ session: null, ctx: null, loading: true, refresh: async () => {}, signOut: async () => {} });

export function AuthProvider({ children }: { children: ReactNode }) {
  const [session, setSession] = useState<Session | null>(null);
  const [ctx, setCtx] = useState<MyContext | null>(null);
  const [loading, setLoading] = useState(true);

  const loadCtx = useCallback(async (s: Session | null) => {
    if (!s) { setCtx(null); return; }
    await rpc("link_my_account");               // applies pending invitations for this e-mail
    const r = await rpc<MyContext>("get_my_context");
    setCtx(r.ok ? r.data : null);
  }, []);

  useEffect(() => {
    supabase.auth.getSession().then(async ({ data }) => {
      setSession(data.session);
      await loadCtx(data.session);
      setLoading(false);
    });
    const { data: sub } = supabase.auth.onAuthStateChange((event, s) => {
      setSession(s);
      if (event === "PASSWORD_RECOVERY") sessionStorage.setItem("kotc_need_password", "1");
      if (event === "SIGNED_IN" || event === "SIGNED_OUT" || event === "USER_UPDATED") {
        setTimeout(() => loadCtx(s), 0);       // never await Supabase calls inside this callback
      }
    });
    return () => sub.subscription.unsubscribe();
  }, [loadCtx]);

  const value: AuthState = {
    session, ctx, loading,
    refresh: () => loadCtx(session),
    signOut: async () => { await supabase.auth.signOut(); setCtx(null); },
  };
  return <AuthCtx.Provider value={value}>{children}</AuthCtx.Provider>;
}

export const useAuth = () => useContext(AuthCtx);

export function isStaff(ctx: MyContext | null) { return ctx?.role === "admin" || ctx?.role === "operator"; }
export function isAdmin(ctx: MyContext | null) { return ctx?.role === "admin"; }
