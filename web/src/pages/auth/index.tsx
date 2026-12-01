import { FormEvent, useState } from "react";
import { Link, Navigate, useNavigate } from "react-router-dom";
import { supabase } from "../../lib/supabase";
import { useAuth } from "../../lib/auth";
import { appBaseUrl } from "../../lib/rpc";
import { Loading } from "../../components/ui";

function Shell({ title, children }: { title: string; children: React.ReactNode }) {
  return (
    <div className="center-page">
      <div className="auth-card stack lg">
        <Link to="/" className="stack" style={{ alignItems: "center", color: "inherit", gap: 10 }}>
          <img src="./logo-192.png" alt="Kings of the Court" width={96} height={96} style={{ borderRadius: 14 }} />
          <span className="over">The battle for the crown</span>
        </Link>
        <div className="card stack lg"><h2>{title}</h2>{children}</div>
      </div>
    </div>
  );
}

export function LoginPage() {
  const { session, ctx } = useAuth();
  const nav = useNavigate();
  const [email, setEmail] = useState("");
  const [password, setPassword] = useState("");
  const [err, setErr] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  if (session && ctx) return <Navigate to="/painel" replace />;
  const submit = async (e: FormEvent) => {
    e.preventDefault(); setBusy(true); setErr(null);
    const { error } = await supabase.auth.signInWithPassword({ email: email.trim(), password });
    setBusy(false);
    if (error) setErr(error.message.includes("Invalid login") ? "E-mail ou senha incorretos." : error.message.includes("not confirmed") ? "Ative sua conta pelo link enviado ao seu e-mail." : error.message);
    else nav("/painel");
  };
  return (
    <Shell title="Entrar">
      <form className="stack" onSubmit={submit}>
        <div className="field"><label htmlFor="email">E-mail</label><input id="email" className="input" type="email" autoComplete="email" required value={email} onChange={(e) => setEmail(e.target.value)} /></div>
        <div className="field"><label htmlFor="pw">Senha</label><input id="pw" className="input" type="password" autoComplete="current-password" required value={password} onChange={(e) => setPassword(e.target.value)} /></div>
        {err && <div className="notice bad">{err}</div>}
        <button className="btn block" disabled={busy}>{busy ? "Entrando…" : "Entrar"}</button>
      </form>
      <div className="row between small"><Link to="/recuperar-senha">Esqueci minha senha</Link><Link to="/">Voltar ao portal</Link></div>
      <p className="muted small">O acesso é individual. Jogadores e capitães recebem um convite por e-mail da organização.</p>
    </Shell>
  );
}

export function ForgotPage() {
  const [email, setEmail] = useState("");
  const [sent, setSent] = useState(false);
  const [err, setErr] = useState<string | null>(null);
  const submit = async (e: FormEvent) => {
    e.preventDefault(); setErr(null);
    const { error } = await supabase.auth.resetPasswordForEmail(email.trim(), { redirectTo: appBaseUrl() });
    if (error) setErr(error.message); else setSent(true);
  };
  return (
    <Shell title="Recuperar senha">
      {sent ? <div className="notice ok">Se este e-mail tiver uma conta, você vai receber um link para criar uma nova senha.</div> : (
        <form className="stack" onSubmit={submit}>
          <div className="field"><label htmlFor="email">E-mail da conta</label><input id="email" className="input" type="email" required value={email} onChange={(e) => setEmail(e.target.value)} /></div>
          {err && <div className="notice bad">{err}</div>}
          <button className="btn block">Enviar link</button>
        </form>
      )}
      <Link to="/entrar" className="small">Voltar para entrar</Link>
    </Shell>
  );
}

export function SetPasswordPage() {
  const { session, loading, refresh } = useAuth();
  const nav = useNavigate();
  const [pw, setPw] = useState("");
  const [pw2, setPw2] = useState("");
  const [err, setErr] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  if (loading) return <div className="center-page"><Loading /></div>;
  if (!session) return <Shell title="Link expirado"><p className="muted">Este link de convite ou recuperação expirou ou já foi usado.</p><Link className="btn" to="/recuperar-senha">Pedir novo link</Link></Shell>;
  const submit = async (e: FormEvent) => {
    e.preventDefault(); setErr(null);
    if (pw.length < 8) return setErr("A senha precisa ter pelo menos 8 caracteres.");
    if (pw !== pw2) return setErr("As senhas não conferem.");
    setBusy(true);
    const { error } = await supabase.auth.updateUser({ password: pw });
    setBusy(false);
    if (error) return setErr(error.message);
    sessionStorage.removeItem("kotc_need_password");
    await refresh();
    nav("/painel", { replace: true });
  };
  return (
    <Shell title="Criar sua senha">
      <p className="muted">Conta: <b style={{ color: "var(--white)" }}>{session.user.email}</b></p>
      <form className="stack" onSubmit={submit}>
        <div className="field"><label htmlFor="pw">Nova senha</label><input id="pw" className="input" type="password" autoComplete="new-password" value={pw} onChange={(e) => setPw(e.target.value)} /></div>
        <div className="field"><label htmlFor="pw2">Repita a senha</label><input id="pw2" className="input" type="password" autoComplete="new-password" value={pw2} onChange={(e) => setPw2(e.target.value)} /></div>
        {err && <div className="notice bad">{err}</div>}
        <button className="btn block" disabled={busy}>{busy ? "Salvando…" : "Salvar e entrar"}</button>
      </form>
    </Shell>
  );
}

/** Sends each role to its area. */
export function PanelRouter() {
  const { session, ctx, loading } = useAuth();
  if (loading) return <div className="center-page"><Loading /></div>;
  if (!session) return <Navigate to="/entrar" replace />;
  if (!ctx) return <div className="center-page"><Loading /></div>;
  if (!ctx.profile.is_active) return <Navigate to="/entrar" replace />;
  if (ctx.role === "admin" || ctx.role === "operator") return <Navigate to="/admin" replace />;
  return <Navigate to="/area" replace />;
}
