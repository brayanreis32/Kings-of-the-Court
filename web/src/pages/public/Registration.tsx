import { FormEvent, useEffect, useState } from "react";
import { Link, useNavigate, useParams } from "react-router-dom";
import { supabase } from "../../lib/supabase";
import { friendlyError, rpc } from "../../lib/rpc";
import { uploadFile } from "../../lib/upload";
import { useAuth } from "../../lib/auth";
import { fmtDate, usd } from "../../lib/format";
import { Empty, Loading, TeamLogo, useToast } from "../../components/ui";
import { Terms, TermsView } from "../../components/Terms";

interface RegInfo {
  tournament_id: string; name: string; edition: number; slug: string; venue: string | null; start_date: string | null;
  logo_url: string | null; modality: string | null; registration_fee: number | null; prize_amount: number | null; open: boolean;
  zelle: string | null; zelle_name: string | null; min_deposit_percent: number; instructions: string | null;
  max_players: number | null; min_players: number; spots_available: boolean;
}
type PlayerRow = { name: string; jersey: string; email: string };

function Shell({ info, children }: { info?: RegInfo | null; children: React.ReactNode }) {
  return (
    <div className="container" style={{ maxWidth: 820 }}>
      <div className="hero">
        <img className="logo" src={info?.logo_url || "./logo-512.png"} alt="Kings of the Court" />
        <div className="stack" style={{ gap: 6, minWidth: 0 }}>
          <span className="over">Inscrição de equipe{info ? ` · Edição ${info.edition}` : ""}</span>
          <h1>{info?.name ?? "Kings of the Court"}</h1>
          {info && <div className="row" style={{ gap: 8 }}>
            {info.start_date && <span className="badge">{fmtDate(info.start_date)}</span>}
            {info.venue && <span className="badge">{info.venue}</span>}
            {info.modality && <span className="badge gold">Futebol {info.modality}</span>}
            {info.registration_fee != null && <span className="badge">Inscrição {usd(info.registration_fee)}</span>}
            {info.prize_amount != null && <span className="badge gold">Premiação {usd(info.prize_amount)}</span>}
          </div>}
        </div>
      </div>
      {children}
    </div>
  );
}

/** Step 1: team + captain account + roster.  Step 2: payment.  Step 3: done. */
export function RegistrationPage() {
  const { slug } = useParams();
  const [info, setInfo] = useState<RegInfo | null | undefined>(undefined);
  const [teamId, setTeamId] = useState<string | null>(null);
  const [step, setStep] = useState<1 | 2 | 3>(1);
  useEffect(() => {
    rpc<RegInfo>("get_registration_info", { p_slug: slug }).then((r) => setInfo(r.ok ? r.data : null));
  }, [slug]);

  if (info === undefined) return <Shell><Loading /></Shell>;
  if (info === null) return <Shell><Empty title="Link de inscrição inválido" message="Confira o link com a organização." /></Shell>;
  if (step === 1 && !info.open) return <Shell info={info}><Empty title="Inscrições fechadas" message="As inscrições deste campeonato não estão abertas no momento." action={<Link className="btn secondary" to="/">Ver o portal</Link>} /></Shell>;
  if (step === 1 && !info.spots_available) return <Shell info={info}><Empty title="Vagas esgotadas" message="Todas as vagas deste campeonato já foram preenchidas." /></Shell>;

  return (
    <Shell info={info}>
      <div className="row" style={{ gap: 6 }}>
        {["Time e elenco", "Pagamento", "Pronto"].map((l, i) => (
          <span key={l} className={`badge ${step === i + 1 ? "gold" : step > i + 1 ? "ok" : ""}`}>{i + 1}. {l}</span>
        ))}
      </div>
      {step === 1 && <TeamStep info={info} onDone={(id) => { setTeamId(id); setStep(2); }} />}
      {step === 2 && teamId && <PaymentStep info={info} teamId={teamId} onDone={() => setStep(3)} />}
      {step === 3 && <DoneStep />}
    </Shell>
  );
}

function TeamStep({ info, onDone }: { info: RegInfo; onDone: (teamId: string) => void }) {
  const toast = useToast();
  const { refresh } = useAuth();
  const [f, setF] = useState({ team: "", short: "", captain: "", email: "", phone: "", pw: "", pw2: "", plays: true, capJersey: "" });
  const [crest, setCrest] = useState<File | null>(null);
  const [preview, setPreview] = useState<string | null>(null);
  const [players, setPlayers] = useState<PlayerRow[]>(Array.from({ length: Math.min(Math.max(info.min_players - 1, 4), info.max_players ?? 99) }, () => ({ name: "", jersey: "", email: "" })));
  const [busy, setBusy] = useState(false);
  const [err, setErr] = useState<string | null>(null);
  const [terms, setTerms] = useState<Terms | null>(null);
  const [acceptTerms, setAcceptTerms] = useState(false);
  const [acceptLiability, setAcceptLiability] = useState(false);
  useEffect(() => { rpc<Terms>("get_terms", { p_slug: info.slug }).then((r) => r.ok && setTerms(r.data)); }, [info.slug]);
  const filled = players.filter((p) => p.name.trim().length >= 2);
  const total = filled.length + (f.plays ? 1 : 0);
  // Who wears each number (captain first), to point at the exact rows that clash.
  const norm = (x: string) => x.normalize("NFD").replace(/[\u0300-\u036f]/g, "").trim().toLowerCase().replace(/\s+/g, " ");
  const owners = new Map<number, string[]>();
  const addOwner = (j: string, who: string) => { if (j === "") return; const n = Number(j); owners.set(n, [...(owners.get(n) ?? []), who]); };
  if (f.plays) addOwner(f.capJersey, "você (capitão)");
  players.forEach((p, i) => { if (p.name.trim().length >= 2) addOwner(p.jersey, `linha ${i + 1}${p.name.trim() ? ` (${p.name.trim()})` : ""}`); });
  const dups = [...owners.entries()].filter(([, w]) => w.length > 1);
  const dupNumbers = new Set(dups.map(([n]) => n));
  const dupMsg = dups.length ? dups.map(([n, w]) => `O número ${n} está em: ${w.join(" e ")}.`).join(" ") : null;
  const captainTwice = f.plays && f.captain.trim().length >= 2 ? players.findIndex((p) => norm(p.name) === norm(f.captain)) : -1;
  const isDup = (j: string) => j !== "" && dupNumbers.has(Number(j));

  const setP = (i: number, k: keyof PlayerRow, v: string) => setPlayers(players.map((p, j) => (j === i ? { ...p, [k]: v } : p)));

  const submit = async (e: FormEvent) => {
    e.preventDefault(); setErr(null);
    if (f.pw.length < 8) return setErr("A senha precisa ter pelo menos 8 caracteres.");
    if (f.pw !== f.pw2) return setErr("As senhas não conferem.");
    if (!acceptTerms || !acceptLiability) return setErr("Leia e marque as duas caixas de aceite no fim do formulário.");
    if (captainTwice >= 0) return setErr(`Você já entra no elenco como capitão. Apague a linha ${captainTwice + 1} (${players[captainTwice].name}).`);
    if (dupMsg) return setErr(`${dupMsg} Cada jogador precisa de um número diferente.`);
    if (info.max_players != null && total > info.max_players) return setErr(`O elenco pode ter no máximo ${info.max_players} jogadores.`);
    if (total < info.min_players) return setErr(`O elenco precisa ter pelo menos ${info.min_players} jogadores.`);
    setBusy(true);
    const { data, error } = await supabase.functions.invoke("register-team", {
      body: { slug: info.slug, team_name: f.team, short_name: f.short, captain_name: f.captain, email: f.email, phone: f.phone,
        password: f.pw, accept_terms: acceptTerms, accept_liability: acceptLiability, captain_plays: f.plays, captain_jersey: f.capJersey || null,
        players: filled.map((p) => ({ name: p.name, jersey: p.jersey || null, email: p.email })) },
    });
    if (error) {
      let msg = error.message;
      try { const ctx = (error as { context?: Response }).context; if (ctx) msg = (await ctx.json()).error ?? msg; } catch { /* keep */ }
      setBusy(false); return setErr(friendlyError(msg));
    }
    const { error: signErr } = await supabase.auth.signInWithPassword({ email: f.email.trim(), password: f.pw });
    if (signErr) { setBusy(false); return setErr("Time inscrito, mas não foi possível entrar automaticamente. Use Entrar com seu e-mail e senha."); }
    if (crest) {
      const up = await uploadFile("team-logos", data.team_id, "crest", crest);
      if (up.ok) await rpc("update_my_team", { p_team_id: data.team_id, p_logo_url: up.url });
      else toast(`Escudo não enviado: ${up.error}. Você pode enviar depois.`, "error");
    }
    await refresh();
    setBusy(false);
    toast("Time inscrito! Agora o pagamento.");
    onDone(data.team_id);
  };

  return (
    <form className="stack lg" onSubmit={submit}>
      <div className="card stack lg">
        <h2>1. O time</h2>
        <div className="row" style={{ alignItems: "center" }}>
          <TeamLogo url={preview} name={f.team || "?"} size={88} ring />
          <div className="field"><span className="label">Escudo (opcional · PNG, JPG ou WEBP até 2 MB)</span>
            <input type="file" accept="image/png,image/jpeg,image/webp,image/svg+xml" onChange={(e) => { const x = e.target.files?.[0] ?? null; setCrest(x); setPreview(x ? URL.createObjectURL(x) : null); }} /></div>
        </div>
        <div className="form-grid">
          <div className="field"><label htmlFor="rt">Nome do time</label><input id="rt" className="input" required minLength={2} maxLength={60} value={f.team} onChange={(e) => setF({ ...f, team: e.target.value })} /></div>
          <div className="field"><label htmlFor="rs">Sigla (2 a 5 letras)</label><input id="rs" className="input" maxLength={5} placeholder="ex.: FLN" value={f.short} onChange={(e) => setF({ ...f, short: e.target.value.toUpperCase().replace(/[^A-Z0-9]/g, "") })} /></div>
        </div>
      </div>

      <div className="card stack lg">
        <h2>2. Capitão (seu acesso)</h2>
        <p className="muted">Com este e-mail e senha você entra no sistema para ver tabela, horários e resultados do seu time.</p>
        <div className="form-grid">
          <div className="field"><label htmlFor="rc">Seu nome</label><input id="rc" className="input" required minLength={2} value={f.captain} onChange={(e) => setF({ ...f, captain: e.target.value })} /></div>
          <div className="field"><label htmlFor="rp">Telefone / WhatsApp</label><input id="rp" className="input" type="tel" required value={f.phone} onChange={(e) => setF({ ...f, phone: e.target.value })} /></div>
          <div className="field"><label htmlFor="re">E-mail</label><input id="re" className="input" type="email" autoComplete="email" required value={f.email} onChange={(e) => setF({ ...f, email: e.target.value })} /></div>
          <div className="field"><label htmlFor="rw">Crie uma senha (mín. 8)</label><input id="rw" className="input" type="password" autoComplete="new-password" required minLength={8} value={f.pw} onChange={(e) => setF({ ...f, pw: e.target.value })} /></div>
          <div className="field"><label htmlFor="rw2">Repita a senha</label><input id="rw2" className="input" type="password" autoComplete="new-password" required value={f.pw2} onChange={(e) => setF({ ...f, pw2: e.target.value })} /></div>
        </div>
        <label className="check"><input type="checkbox" checked={f.plays} onChange={(e) => setF({ ...f, plays: e.target.checked })} />Eu também jogo (você entra na lista de jogadores abaixo, na primeira linha)</label>
      </div>

      <div className="card stack">
        <div className="row between"><h2>3. Jogadores</h2><span className="muted small">{total} jogador(es){info.max_players != null ? ` de ${info.max_players}` : ""}{info.min_players > 1 ? ` · mínimo ${info.min_players}` : ""}{f.plays ? ", contando você" : ""}</span></div>
        <div className="table-wrap"><table>
          <thead><tr><th style={{ width: 40 }}>#</th><th>Nome completo</th><th style={{ width: 110 }}>Camisa</th><th>E-mail (opcional)</th><th /></tr></thead>
          <tbody>
            {f.plays && <tr style={{ background: "rgba(201,162,39,.08)" }}>
              <td className="gold">C</td>
              <td><span style={{ fontWeight: 600 }}>{f.captain.trim() || "Você"}</span> <span className="badge gold">Capitão</span></td>
              <td><input className="input" aria-label="Seu número de camisa" type="number" min={0} max={99} value={f.capJersey}
                style={isDup(f.capJersey) ? { borderColor: "var(--bad)", boxShadow: "0 0 0 1px var(--bad)" } : undefined}
                onChange={(e) => setF({ ...f, capJersey: e.target.value })} /></td>
              <td className="muted small">{f.email || "seu e-mail acima"}</td><td />
            </tr>}
            {players.map((p, i) => (
            <tr key={i}>
              <td className="muted">{i + 1}</td>
              <td><input className="input" aria-label={`Nome do jogador ${i + 1}`} value={p.name} onChange={(e) => setP(i, "name", e.target.value)}
                style={i === captainTwice ? { borderColor: "var(--bad)", boxShadow: "0 0 0 1px var(--bad)" } : undefined} /></td>
              <td><input className="input" aria-label={`Camisa do jogador ${i + 1}`} type="number" min={0} max={99} value={p.jersey} onChange={(e) => setP(i, "jersey", e.target.value)}
                style={p.name.trim().length >= 2 && isDup(p.jersey) ? { borderColor: "var(--bad)", boxShadow: "0 0 0 1px var(--bad)" } : undefined} /></td>
              <td><input className="input" aria-label={`E-mail do jogador ${i + 1}`} type="email" value={p.email} onChange={(e) => setP(i, "email", e.target.value)} /></td>
              <td><button type="button" className="btn ghost sm" aria-label="Remover linha" onClick={() => setPlayers(players.filter((_, j) => j !== i))}>✕</button></td>
            </tr>))}</tbody>
        </table></div>
        <div><button type="button" className="btn secondary sm" disabled={info.max_players != null && players.length + (f.plays ? 1 : 0) >= info.max_players} onClick={() => setPlayers([...players, { name: "", jersey: "", email: "" }])}>+ Adicionar jogador</button></div>
        {captainTwice >= 0 && <div className="notice bad">Você já está no elenco como capitão (linha C). Apague a linha {captainTwice + 1}, senão você entra duas vezes.</div>}
        {dupMsg && <div className="notice bad">{dupMsg} Troque um dos números.</div>}
      </div>

      <div className="card stack lg">
        <h2>4. Regulamento e termos</h2>
        <p className="muted">Leia com atenção. O seu aceite fica registrado com data, hora e uma cópia deste texto.</p>
        <div style={{ maxHeight: 460, overflowY: "auto", border: "1px solid var(--line)", borderRadius: 10, padding: 20, background: "var(--input)" }}>
          {terms ? <TermsView t={terms} /> : <Loading lines={2} />}
        </div>
        <label className="check" style={{ alignItems: "flex-start" }}><input type="checkbox" checked={acceptTerms} onChange={(e) => setAcceptTerms(e.target.checked)} style={{ marginTop: 3 }} />
          <span>Li e aceito o regulamento, os <b>critérios de desempate</b>, a regra de <b>W.O.</b> e o <b>código de conduta (tolerância zero)</b>, em nome do meu time.</span></label>
        <label className="check" style={{ alignItems: "flex-start" }}><input type="checkbox" checked={acceptLiability} onChange={(e) => setAcceptLiability(e.target.checked)} style={{ marginTop: 3 }} />
          <span>Aceito o <b>termo de responsabilidade e uso de imagem</b> e as regras de <b>pagamento</b>, e confirmo que vou informar todos os jogadores do meu elenco.</span></label>
      </div>

      {err && <div className="notice bad">{err}</div>}
      <button className="btn lg" disabled={busy || !acceptTerms || !acceptLiability}>{busy ? "Enviando…" : "Inscrever time e ir para o pagamento"}</button>
      <p className="hint">Já se inscreveu? <Link to="/entrar">Entre com seu e-mail e senha</Link> para ver o seu time e enviar comprovantes.</p>
    </form>
  );
}

export function PaymentStep({ info, teamId, onDone, compact }: { info?: RegInfo; teamId: string; onDone?: () => void; compact?: boolean }) {
  const toast = useToast();
  const [sum, setSum] = useState<any>(null);
  const [amount, setAmount] = useState("");
  const [file, setFile] = useState<File | null>(null);
  const [busy, setBusy] = useState(false);
  const [copied, setCopied] = useState(false);
  const load = () => rpc<any>("get_team_payment_summary", { p_team_id: teamId }).then((r) => r.ok && setSum(r.data));
  useEffect(() => { load(); // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [teamId]);
  useEffect(() => { if (sum && !amount) setAmount(String(sum.confirmed + sum.pending > 0 ? sum.balance : sum.min_deposit)); // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [sum]);
  if (!sum) return <Loading lines={2} />;
  const zelle = sum.zelle ?? info?.zelle;
  const submit = async (e: FormEvent) => {
    e.preventDefault();
    if (!file) return toast("Anexe o comprovante do pagamento.", "error");
    setBusy(true);
    const up = await uploadFile("payment-receipts", teamId, "comprovante", file);
    if (!up.ok) { setBusy(false); return toast(up.error, "error"); }
    const r = await rpc("submit_payment", { p_team_id: teamId, p_amount: Number(amount), p_receipt_path: up.path, p_method: "zelle" });
    setBusy(false);
    if (!r.ok) return toast(r.error, "error");
    toast("Comprovante enviado. A organização vai conferir.");
    setFile(null); load(); onDone?.();
  };
  return (
    <div className="card stack lg">
      {!compact && <h2>Pagamento da inscrição</h2>}
      <div className="grid g4">
        <div className="stat"><span className="muted small">Inscrição</span><b className="num">{usd(sum.fee)}</b></div>
        <div className="stat"><span className="muted small">Mínimo para garantir a vaga ({sum.min_deposit_percent}%)</span><b className="num gold">{usd(sum.min_deposit)}</b></div>
        <div className="stat"><span className="muted small">Confirmado</span><b className="num">{usd(sum.confirmed)}</b></div>
        <div className="stat"><span className="muted small">Falta pagar</span><b className="num">{usd(sum.balance)}</b></div>
      </div>
      {sum.pending > 0 && <div className="notice">{usd(sum.pending)} em análise pela organização.</div>}
      {sum.balance > 0 ? <>
        {zelle ? (
          <div className="card hl stack" style={{ gap: 8 }}>
            <span className="over">Pague pelo Zelle</span>
            <div className="row"><b style={{ fontFamily: "var(--display)", fontSize: 28, letterSpacing: ".04em" }}>{zelle}</b>
              <button type="button" className="btn secondary sm" onClick={async () => { try { await navigator.clipboard.writeText(zelle.replace(/\D/g, "")); setCopied(true); setTimeout(() => setCopied(false), 2000); } catch { /* ignore */ } }}>{copied ? "Copiado" : "Copiar"}</button></div>
            {sum.zelle_name && <span className="muted">Em nome de: {sum.zelle_name}</span>}
            <span className="muted small">Pague pelo menos {usd(sum.min_deposit)} ({sum.min_deposit_percent}% da inscrição) agora para garantir a vaga. Envie o comprovante abaixo no ato da inscrição.</span>
            {info?.instructions && <span className="muted small" style={{ whiteSpace: "pre-wrap" }}>{info.instructions}</span>}
          </div>
        ) : <div className="notice">A organização vai informar como pagar.</div>}
        <form className="stack" onSubmit={submit}>
          <div className="form-grid">
            <div className="field"><label htmlFor="pa">Valor que você pagou (US$)</label><input id="pa" className="input" type="number" min={1} step="0.01" required value={amount} onChange={(e) => setAmount(e.target.value)} /></div>
            <div className="field"><label htmlFor="pf">Comprovante (foto, print ou PDF)</label><input id="pf" type="file" accept="image/*,application/pdf" onChange={(e) => setFile(e.target.files?.[0] ?? null)} /></div>
          </div>
          {Number(amount) > 0 && Number(amount) < sum.min_deposit && sum.confirmed + sum.pending === 0 && <div className="notice bad">O mínimo para garantir a vaga é {usd(sum.min_deposit)}.</div>}
          <button className="btn" disabled={busy}>{busy ? "Enviando…" : "Enviar comprovante"}</button>
        </form>
      </> : <div className="notice ok">Inscrição paga. Obrigado!</div>}
    </div>
  );
}

function DoneStep() {
  const nav = useNavigate();
  return (
    <div className="card stack lg" style={{ textAlign: "center", alignItems: "center" }}>
      <div className="state"><div className="ico">♛</div><h3>Inscrição recebida!</h3>
        <p>A organização vai conferir o comprovante. Quando o pagamento mínimo for confirmado, seu time aparece como inscrito.</p>
        <p>Você já pode entrar com seu e-mail e senha para acompanhar o time, a tabela, os horários e os resultados.</p></div>
      <button className="btn lg" onClick={() => nav("/area")}>Ir para a área do meu time</button>
    </div>
  );
}
