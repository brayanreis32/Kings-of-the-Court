import { useState } from "react";
import { Link } from "react-router-dom";
import { supabase } from "../../lib/supabase";
import { q, useLoad, useTournamentRealtime } from "../../lib/hooks";
import { friendlyError, rpc } from "../../lib/rpc";
import { useTournament } from "../../lib/tournament";
import { fmtDateTime, relative, usd } from "../../lib/format";
import { Async, ConfirmDialog, Empty, Modal, StatCard, TeamLogo, useToast } from "../../components/ui";
import { PageHead } from "../../components/layouts";
import { CopyBox } from "./Teams";
import { TermsView } from "../../components/Terms";

const STATUS: Record<string, [string, string]> = {
  pending: ["Aguardando pagamento", "paused"], registered: ["Inscrito (sinal pago)", "ok"], confirmed: ["Pago", "ok"],
  withdrawn: ["Desistente", "bad"], disqualified: ["Desclassificado", "bad"],
};

export function RegistrationsAdmin() {
  const { current, reload: reloadT } = useTournament();
  const toast = useToast();
  const tid = current?.id;
  const st = useLoad(async () => {
    if (!tid) return null;
    const [teams, pays, roster, accs] = await Promise.all([
      q<any[]>(supabase.from("teams").select("*, team_private(contact_email, contact_phone), team_captains(profile_id, profiles(full_name))").eq("tournament_id", tid).order("registered_at")),
      q<any[]>(supabase.from("team_payments").select("*").eq("tournament_id", tid).order("created_at", { ascending: false })),
      q<any[]>(supabase.from("team_rosters").select("team_id").eq("tournament_id", tid).neq("status", "removed")),
      q<any[]>(supabase.from("rule_acceptances").select("*").eq("tournament_id", tid).order("accepted_at", { ascending: false })),
    ]);
    return { teams, pays, roster, accs };
  }, [tid]);
  useTournamentRealtime(tid, () => st.reload(true));
  const [review, setReview] = useState<{ pay: any; approve: boolean } | null>(null);
  const [cash, setCash] = useState<any>(null);
  const [delTeam, setDelTeam] = useState<any>(null);
  const [delPay, setDelPay] = useState<any>(null);
  const [proof, setProof] = useState<any>(null);
  const [cashAmount, setCashAmount] = useState("");
  if (!current) return <Empty title="Crie um campeonato primeiro" action={<Link className="btn" to="/admin/campeonato/novo">Nova edição</Link>} />;

  const reg = current.settings?.registration ?? {};
  const link = `${window.location.origin}${window.location.pathname}#/inscricao/${current.slug}`;
  const fee = Number(current.registration_fee ?? 0);
  const minPct = Number(reg.min_deposit_percent ?? 25);
  const toggleOpen = async () => {
    const settings = { ...current.settings, registration: { ...reg, open: !reg.open } };
    const r = await supabase.from("tournaments").update({ settings }).eq("id", current.id);
    if (r.error) return toast(friendlyError(r.error.message), "error");
    toast(!reg.open ? "Inscrições abertas." : "Inscrições fechadas."); reloadT();
  };
  const openReceipt = async (path: string) => {
    const { data, error } = await supabase.storage.from("payment-receipts").createSignedUrl(path, 600);
    if (error || !data) return toast("Não foi possível abrir o comprovante.", "error");
    window.open(data.signedUrl, "_blank", "noopener");
  };

  return (
    <>
      <PageHead over={`Edição ${current.edition}`} title="Inscrições"
        actions={<button className={`btn ${reg.open ? "secondary" : ""}`} onClick={toggleOpen}>{reg.open ? "Fechar inscrições" : "Abrir inscrições"}</button>} />
      <div className="card stack">
        <div className="row between"><span className="over">Link de inscrição para enviar aos times</span>
          {reg.open ? <span className="badge ok">Aberto</span> : <span className="badge bad">Fechado</span>}</div>
        <CopyBox text={link} />
        <p className="hint">
          Zelle exibido: <b>{reg.zelle || "não configurado"}</b>{reg.zelle_name ? ` (${reg.zelle_name})` : ""} · sinal mínimo {minPct}% = {usd(fee * minPct / 100)} · inscrição {usd(fee)}.{" "}
          <Link to={`/admin/campeonato/${current.id}`}>Alterar no campeonato (aba Geral)</Link>
        </p>
      </div>
      <Async state={st}>{(d) => {
        if (!d) return null;
        const paidBy = (team: string, s: string) => d.pays.filter((p) => p.team_id === team && p.status === s).reduce((a, p) => a + Number(p.amount), 0);
        const pendingPays = d.pays.filter((p) => p.status === "pending");
        const active = d.teams.filter((t) => !["withdrawn", "disqualified"].includes(t.status));
        return (
          <div className="stack lg">
            <div className="grid g4">
              <StatCard label="Times inscritos" value={`${active.length}/${current.max_teams}`} />
              <StatCard label="Aguardando pagamento" value={active.filter((t) => t.status === "pending").length} />
              <StatCard label="Comprovantes para conferir" value={pendingPays.length} hl={pendingPays.length > 0} />
              <StatCard label="Total recebido" value={usd(d.pays.filter((p) => p.status === "confirmed").reduce((a, p) => a + Number(p.amount), 0))} />
            </div>
            {pendingPays.length > 0 && <div className="section"><h2>Comprovantes para conferir</h2>
              {pendingPays.map((p) => { const t = d.teams.find((x) => x.id === p.team_id); return (
                <div key={p.id} className="card row between">
                  <div className="row"><TeamLogo url={t?.logo_url} name={t?.name} size={36} /><div><b>{t?.name}</b> — {usd(p.amount)} via {p.method}<div className="muted small">{relative(p.created_at)}{p.note ? ` · ${p.note}` : ""}</div></div></div>
                  <div className="row">
                    {p.receipt_path && <button className="btn secondary sm" onClick={() => openReceipt(p.receipt_path)}>Ver comprovante</button>}
                    <button className="btn sm" onClick={() => setReview({ pay: p, approve: true })}>Aprovar</button>
                    <button className="btn ghost sm" onClick={() => setReview({ pay: p, approve: false })}>Recusar</button>
                  </div>
                </div>); })}
            </div>}
            <div className="section"><h2>Times</h2>
              {!d.teams.length ? <Empty title="Nenhuma inscrição ainda" message="Envie o link acima para os capitães." /> : (
                <div className="table-wrap"><table>
                  <thead><tr><th>Time</th><th>Capitão / contato</th><th className="c">Jogadores</th><th>Pago</th><th>Regulamento</th><th>Status</th><th /></tr></thead>
                  <tbody>{d.teams.map((t) => {
                    const conf = paidBy(t.id, "confirmed"), pend = paidBy(t.id, "pending");
                    return (
                      <tr key={t.id}>
                        <td><div className="row nowrap" style={{ gap: 8 }}><TeamLogo url={t.logo_url} name={t.name} size={32} ring /><div><b>{t.name}</b><div className="muted small">{t.short_name} · {fmtDateTime(t.registered_at)}</div></div></div></td>
                        <td className="small">{t.team_captains?.[0]?.profiles?.full_name ?? "—"}<div className="muted">{t.team_private?.contact_email}{t.team_private?.contact_phone ? ` · ${t.team_private.contact_phone}` : ""}</div></td>
                        <td className="c">{d.roster.filter((r) => r.team_id === t.id).length}</td>
                        <td className="small"><b>{usd(conf)}</b> de {usd(fee)}{pend > 0 && <div className="muted">+ {usd(pend)} em análise</div>}</td>
                        <td className="small">{(() => { const a = d.accs.find((x) => x.team_id === t.id); return a
                          ? <button className="btn ghost sm" onClick={() => setProof(a)}>Aceitou em {fmtDateTime(a.accepted_at)}</button>
                          : <span className="badge paused">Pendente</span>; })()}</td>
                        <td><span className={`badge ${STATUS[t.status]?.[1] ?? ""}`}>{STATUS[t.status]?.[0] ?? t.status}</span></td>
                        <td className="r"><div className="row nowrap" style={{ justifyContent: "flex-end" }}>
                          <Link className="btn ghost sm" to={`/admin/participantes/${t.id}`}>Elenco</Link>
                          <button className="btn secondary sm" onClick={() => { setCash(t); setCashAmount(String(Math.max(fee - conf, 0))); }}>Registrar pagamento</button>
                          <button className="btn ghost sm" onClick={() => setDelTeam(t)}>Excluir</button>
                        </div></td>
                      </tr>);
                  })}</tbody>
                </table></div>)}
            </div>
            {d.pays.length > 0 && <div className="section"><h2>Histórico de pagamentos</h2>
              <div className="table-wrap"><table>
                <thead><tr><th>Quando</th><th>Time</th><th>Valor</th><th>Meio</th><th>Status</th><th /></tr></thead>
                <tbody>{d.pays.map((p) => (
                  <tr key={p.id}><td className="small">{fmtDateTime(p.created_at)}</td><td>{d.teams.find((x) => x.id === p.team_id)?.name}</td>
                    <td className="num">{usd(p.amount)}</td><td className="muted">{p.method}</td>
                    <td><span className={`badge ${p.status === "confirmed" ? "ok" : p.status === "rejected" ? "bad" : "paused"}`}>{p.status === "confirmed" ? "Confirmado" : p.status === "rejected" ? "Recusado" : "Em análise"}</span></td>
                    <td className="r"><div className="row nowrap" style={{ justifyContent: "flex-end" }}>
                      {p.receipt_path && <button className="btn ghost sm" onClick={() => openReceipt(p.receipt_path)}>Comprovante</button>}
                      <button className="btn ghost sm" onClick={() => setDelPay(p)}>Excluir</button></div></td></tr>))}</tbody>
              </table></div></div>}
            {delTeam && <ConfirmDialog title={`Excluir ${delTeam.name}`} destructive requireReason confirmLabel="Excluir"
              message="Apaga a inscrição, o elenco e os pagamentos deste time. A conta do capitão continua (exclua em Usuários, se quiser)."
              onClose={() => setDelTeam(null)} onConfirm={async (reason) => {
                const r = await rpc("delete_team", { p_team_id: delTeam.id, p_reason: reason });
                setDelTeam(null); toast(r.ok ? "Time excluído." : r.error, r.ok ? "ok" : "error"); st.reload(true);
              }} />}
            {delPay && <ConfirmDialog title="Excluir pagamento" destructive requireReason confirmLabel="Excluir"
              message={`Remove o lançamento de ${usd(delPay.amount)}. O status do time é recalculado.`}
              onClose={() => setDelPay(null)} onConfirm={async (reason) => {
                const r = await rpc("delete_payment", { p_payment_id: delPay.id, p_reason: reason });
                setDelPay(null); toast(r.ok ? "Pagamento excluído." : r.error, r.ok ? "ok" : "error"); st.reload(true);
              }} />}
            {review && <ConfirmDialog title={review.approve ? "Aprovar pagamento" : "Recusar pagamento"} requireReason={!review.approve} destructive={!review.approve}
              confirmLabel={review.approve ? "Aprovar" : "Recusar"}
              message={review.approve ? `Confirma o recebimento de ${usd(review.pay.amount)}? Com o sinal mínimo pago o time passa a "Inscrito".` : "Explique o motivo (ex.: comprovante ilegível). O capitão poderá enviar outro."}
              onClose={() => setReview(null)} onConfirm={async (note) => {
                const r = await rpc("review_payment", { p_payment_id: review.pay.id, p_approve: review.approve, p_note: note || null });
                setReview(null); toast(r.ok ? "Pagamento revisado." : r.error, r.ok ? "ok" : "error"); st.reload(true);
              }} />}
            {proof && <Modal title="Comprovante de aceite do regulamento" onClose={() => setProof(null)} wide>
              <div className="card stack" style={{ gap: 6 }}>
                <p><b>{proof.accepted_name}</b>{proof.accepted_email ? ` · ${proof.accepted_email}` : ""}</p>
                <p className="muted small">Aceito em {fmtDateTime(proof.accepted_at)}{proof.ip ? ` · IP ${proof.ip}` : ""}</p>
                {proof.user_agent && <p className="muted small">Aparelho: {proof.user_agent}</p>}
                <p className="muted small">Código de verificação: {proof.terms_hash} · versão do regulamento: {proof.terms?.version}</p>
              </div>
              <p className="muted">Texto exato que foi aceito:</p>
              <div style={{ maxHeight: 480, overflowY: "auto", border: "1px solid var(--line)", borderRadius: 10, padding: 20 }}><TermsView t={proof.terms} /></div>
            </Modal>}
            {cash && <Modal title={`Registrar pagamento — ${cash.name}`} onClose={() => setCash(null)}>
              <p className="muted">Para pagamentos recebidos em mão, Zelle sem comprovante ou outro meio. Fica confirmado na hora.</p>
              <div className="field"><label htmlFor="ca">Valor (US$)</label><input id="ca" className="input" type="number" min={1} value={cashAmount} onChange={(e) => setCashAmount(e.target.value)} /></div>
              <button className="btn" onClick={async () => {
                const r = await rpc("submit_payment", { p_team_id: cash.id, p_amount: Number(cashAmount), p_method: "cash", p_note: "Registrado pela organização" });
                setCash(null); toast(r.ok ? "Pagamento registrado." : r.error, r.ok ? "ok" : "error"); st.reload(true);
              }}>Registrar</button>
            </Modal>}
          </div>
        );
      }}</Async>
    </>
  );
}
