import { FormEvent, useState } from "react";
import { Link } from "react-router-dom";
import { supabase } from "../../lib/supabase";
import { q, useLoad } from "../../lib/hooks";
import { friendlyError, rpc, sendInvitation } from "../../lib/rpc";
import { useTournament } from "../../lib/tournament";
import { useAuth } from "../../lib/auth";
import type { Announcement, Team } from "../../lib/types";
import { AUDIENCE_LABEL, CATEGORY_LABEL, fmtDateTime, relative, ROLE_LABEL } from "../../lib/format";
import { Async, ConfirmDialog, Empty, Modal, useToast } from "../../components/ui";
import { PageHead } from "../../components/layouts";

/* ============================ ANNOUNCEMENTS ========================== */
export function AnnouncementsAdmin() {
  const { current } = useTournament();
  const toast = useToast();
  const tid = current?.id;
  const st = useLoad(async () => {
    const [ann, teams] = await Promise.all([
      q<Announcement[]>(supabase.from("announcements").select("*").or(tid ? `tournament_id.eq.${tid},tournament_id.is.null` : "tournament_id.is.null").order("created_at", { ascending: false })),
      tid ? q<Team[]>(supabase.from("teams").select("*").eq("tournament_id", tid).order("name")) : Promise.resolve([] as Team[]),
    ]);
    return { ann, teams };
  }, [tid]);
  const [edit, setEdit] = useState<Partial<Announcement> | null>(null);
  const [del, setDel] = useState<Announcement | null>(null);
  const save = async (e: FormEvent) => {
    e.preventDefault();
    if (!edit) return;
    const row = { tournament_id: tid ?? null, title: edit.title, content: edit.content, category: edit.category ?? "general", audience: edit.audience ?? "public",
      team_id: edit.audience === "team" ? edit.team_id : null, pinned: !!edit.pinned, published: !!edit.published };
    const r = edit.id ? await supabase.from("announcements").update(row).eq("id", edit.id) : await supabase.from("announcements").insert(row);
    if (r.error) return toast(friendlyError(r.error.message), "error");
    toast(row.published ? "Aviso publicado." : "Rascunho salvo."); setEdit(null); st.reload(true);
  };
  return (
    <>
      <PageHead over={current ? `Edição ${current.edition}` : "Geral"} title="Avisos" actions={<button className="btn" onClick={() => setEdit({ category: "general", audience: "public", published: true })}>Novo aviso</button>} />
      <Async state={st}>{({ ann, teams }) => (
        <>
          {!ann.length ? <Empty title="Nenhum aviso" message="Avisos publicados aparecem para o público, capitães ou jogadores, conforme o público escolhido." /> : (
            <div className="stack">{ann.map((a) => (
              <div key={a.id} className="card stack" style={{ gap: 8 }}>
                <div className="row between"><div className="row"><span className="badge">{CATEGORY_LABEL[a.category]}</span><span className="badge">{AUDIENCE_LABEL[a.audience]}{a.audience === "team" ? `: ${teams.find((t) => t.id === a.team_id)?.name ?? ""}` : ""}</span>
                  {a.published ? <span className="badge ok">Publicado</span> : <span className="badge paused">Rascunho</span>}{a.pinned && <span className="badge gold">Fixado</span>}</div>
                  <span className="muted small">{relative(a.published_at ?? a.created_at)}</span></div>
                <h3>{a.title}</h3><p className="muted" style={{ whiteSpace: "pre-wrap" }}>{a.content}</p>
                <div className="row"><button className="btn secondary sm" onClick={() => setEdit(a)}>Editar</button><button className="btn ghost sm" onClick={() => setDel(a)}>Excluir</button></div>
              </div>))}</div>
          )}
          {edit && <Modal title={edit.id ? "Editar aviso" : "Novo aviso"} onClose={() => setEdit(null)} wide>
            <form className="stack" onSubmit={save}>
              <div className="field"><label htmlFor="at">Título</label><input id="at" className="input" required minLength={3} value={edit.title ?? ""} onChange={(e) => setEdit({ ...edit, title: e.target.value })} /></div>
              <div className="field"><label htmlFor="ac">Mensagem</label><textarea id="ac" className="input" required value={edit.content ?? ""} onChange={(e) => setEdit({ ...edit, content: e.target.value })} /></div>
              <div className="form-grid">
                <div className="field"><label htmlFor="acat">Tipo</label><select id="acat" className="input" value={edit.category} onChange={(e) => setEdit({ ...edit, category: e.target.value })}>{Object.entries(CATEGORY_LABEL).map(([k, v]) => <option key={k} value={k}>{v}</option>)}</select></div>
                <div className="field"><label htmlFor="aaud">Quem vê</label><select id="aaud" className="input" value={edit.audience} onChange={(e) => setEdit({ ...edit, audience: e.target.value })}>{Object.entries(AUDIENCE_LABEL).map(([k, v]) => <option key={k} value={k}>{v}</option>)}</select></div>
                {edit.audience === "team" && <div className="field"><label htmlFor="ateam">Time</label><select id="ateam" className="input" required value={edit.team_id ?? ""} onChange={(e) => setEdit({ ...edit, team_id: e.target.value })}><option value="">Selecione…</option>{teams.map((t) => <option key={t.id} value={t.id}>{t.name}</option>)}</select></div>}
              </div>
              <div className="row"><label className="check"><input type="checkbox" checked={!!edit.published} onChange={(e) => setEdit({ ...edit, published: e.target.checked })} />Publicar agora</label>
                <label className="check"><input type="checkbox" checked={!!edit.pinned} onChange={(e) => setEdit({ ...edit, pinned: e.target.checked })} />Fixar no topo</label></div>
              <button className="btn">Salvar</button>
            </form>
          </Modal>}
          {del && <ConfirmDialog title="Excluir aviso" destructive confirmLabel="Excluir" message={`"${del.title}" será removido.`} onClose={() => setDel(null)}
            onConfirm={async () => { await supabase.from("announcements").delete().eq("id", del.id); setDel(null); st.reload(true); toast("Aviso excluído."); }} />}
        </>
      )}</Async>
    </>
  );
}

/* ============================== REQUESTS ============================= */
export function RequestsAdmin() {
  const toast = useToast();
  const st = useLoad(async () => {
    const [reopen, roster] = await Promise.all([
      q<any[]>(supabase.from("match_reopen_requests").select("*, matches(match_number, tournament_id)").order("created_at", { ascending: false }).limit(50)),
      q<any[]>(supabase.from("roster_change_requests").select("*, teams(name), players(full_name)").order("created_at", { ascending: false }).limit(50)),
    ]);
    return { reopen, roster };
  }, []);
  const [review, setReview] = useState<{ kind: "reopen" | "roster"; id: string; approve: boolean } | null>(null);
  const REQ: Record<string, string> = { add_player: "Adicionar jogador", remove_player: "Remover jogador", update_player: "Alterar dados", change_jersey: "Trocar número" };
  const badge = (s: string) => <span className={`badge ${s === "approved" ? "ok" : s === "rejected" ? "bad" : "paused"}`}>{s === "approved" ? "Aprovado" : s === "rejected" ? "Recusado" : s === "cancelled" ? "Cancelado" : "Pendente"}</span>;
  return (
    <>
      <PageHead over="Aprovações" title="Solicitações" />
      <Async state={st}>{({ reopen, roster }) => (
        <div className="stack lg">
          <div className="section"><h2>Reabertura de jogos</h2>
            {!reopen.length ? <p className="muted">Nenhuma solicitação.</p> : reopen.map((r) => (
              <div key={r.id} className="card row between">
                <div><b>Jogo {r.matches?.match_number}</b> <span className="muted small">· {relative(r.created_at)}</span><p className="muted">{r.reason}</p></div>
                <div className="row">{badge(r.status)}{r.status === "pending" && <>
                  <Link className="btn ghost sm" to={`/admin/jogo/${r.match_id}`}>Ver jogo</Link>
                  <button className="btn sm" onClick={() => setReview({ kind: "reopen", id: r.id, approve: true })}>Aprovar</button>
                  <button className="btn secondary sm" onClick={() => setReview({ kind: "reopen", id: r.id, approve: false })}>Recusar</button></>}</div>
              </div>))}
          </div>
          <div className="section"><h2>Alterações de elenco (capitães)</h2>
            {!roster.length ? <p className="muted">Nenhuma solicitação.</p> : roster.map((r) => (
              <div key={r.id} className="card row between">
                <div><b>{r.teams?.name}</b> — {REQ[r.request_type]} {r.players?.full_name ? `· ${r.players.full_name}` : ""} {r.payload?.jersey_number ? `→ nº ${r.payload.jersey_number}` : ""} {r.payload?.full_name && r.request_type !== "remove_player" ? `→ ${r.payload.full_name}` : ""}
                  <div className="muted small">{relative(r.created_at)}{r.notes ? ` · ${r.notes}` : ""}</div>
                  {r.payload?.photo_url && <img src={r.payload.photo_url} alt="Foto enviada" style={{ width: 56, height: 56, objectFit: "cover", borderRadius: 8, marginTop: 6 }} />}</div>
                <div className="row">{badge(r.status)}{r.status === "pending" && <>
                  <button className="btn sm" onClick={() => setReview({ kind: "roster", id: r.id, approve: true })}>Aprovar</button>
                  <button className="btn secondary sm" onClick={() => setReview({ kind: "roster", id: r.id, approve: false })}>Recusar</button></>}</div>
              </div>))}
          </div>
          {review && <ConfirmDialog title={review.approve ? "Aprovar solicitação" : "Recusar solicitação"} confirmLabel={review.approve ? "Aprovar" : "Recusar"} requireReason={!review.approve}
            message={review.approve ? (review.kind === "reopen" ? "O jogo será reaberto e os dados derivados recalculados." : "A alteração será aplicada ao elenco.") : "Explique ao solicitante o motivo."}
            onClose={() => setReview(null)} onConfirm={async (notes) => {
              const r = await rpc(review.kind === "reopen" ? "review_match_reopen" : "review_roster_change", { p_request_id: review.id, p_approve: review.approve, p_notes: notes || null });
              setReview(null); toast(r.ok ? "Solicitação revisada." : r.error, r.ok ? "ok" : "error"); st.reload(true);
            }} />}
        </div>
      )}</Async>
    </>
  );
}

/* =============================== USERS =============================== */
const PERMS: [string, string][] = [["match_status", "Mudar status dos jogos"], ["match_score", "Editar placar"], ["match_events", "Lançar gols e cartões"], ["match_finalize", "Finalizar jogos"], ["broadcast", "Operar a transmissão ao vivo"], ["request_reopen", "Pedir reabertura"], ["match_reopen", "Reabrir jogos (sem aprovação)"]];
const PERM_DEFAULT: Record<string, boolean> = { match_status: true, match_score: true, match_events: true, match_finalize: true, broadcast: true, request_reopen: true, match_reopen: false };

export function UsersAdmin() {
  const { ctx } = useAuth();
  const toast = useToast();
  const st = useLoad(() => q<any[]>(supabase.from("profiles").select("*").order("role").order("full_name")), []);
  const [inv, setInv] = useState(false);
  const [perm, setPerm] = useState<any>(null);
  const [roleChange, setRoleChange] = useState<{ p: any; role: string } | null>(null);
  const [delUser, setDelUser] = useState<any>(null);
  const [filter, setFilter] = useState("");
  return (
    <>
      <PageHead over="Acessos" title="Usuários e permissões" actions={<button className="btn" onClick={() => setInv(true)}>Convidar organizador</button>} />
      <input className="input" placeholder="Buscar por nome ou e-mail" value={filter} onChange={(e) => setFilter(e.target.value)} aria-label="Buscar" style={{ maxWidth: 360 }} />
      <Async state={st}>{(rows) => (
        <div className="table-wrap"><table>
          <thead><tr><th>Nome</th><th>E-mail</th><th>Papel</th><th>Status</th><th /></tr></thead>
          <tbody>{rows.filter((p) => !filter || `${p.full_name} ${p.email}`.toLowerCase().includes(filter.toLowerCase())).map((p) => (
            <tr key={p.id}>
              <td>{p.full_name}{p.id === ctx?.profile.id && <span className="muted small"> (você)</span>}</td>
              <td className="muted small">{p.email}</td>
              <td><select className="input" style={{ height: 34, width: "auto" }} aria-label={`Papel de ${p.full_name}`} value={p.role} disabled={p.id === ctx?.profile.id}
                onChange={(e) => setRoleChange({ p, role: e.target.value })}>{Object.entries(ROLE_LABEL).map(([k, v]) => <option key={k} value={k}>{v}</option>)}</select></td>
              <td>{p.is_active ? <span className="badge ok">Ativo</span> : <span className="badge bad">Desativado</span>}</td>
              <td className="r"><div className="row nowrap" style={{ justifyContent: "flex-end" }}>
                {p.role === "operator" && <button className="btn ghost sm" onClick={() => setPerm({ ...p, permissions: { ...PERM_DEFAULT, ...p.permissions } })}>Permissões</button>}
                {p.id !== ctx?.profile.id && <button className="btn ghost sm" onClick={async () => { const r = await rpc("set_account_active", { p_profile_id: p.id, p_active: !p.is_active, p_reason: p.is_active ? "Desativado pelo administrador" : "Reativado pelo administrador" }); toast(r.ok ? "Conta atualizada." : r.error, r.ok ? "ok" : "error"); st.reload(true); }}>{p.is_active ? "Desativar" : "Reativar"}</button>}
                {p.id !== ctx?.profile.id && <button className="btn ghost sm" onClick={() => setDelUser(p)}>Excluir</button>}
              </div></td>
            </tr>))}</tbody>
        </table></div>
      )}</Async>
      {roleChange && <ConfirmDialog title="Alterar papel" requireReason confirmLabel="Alterar"
        message={`${roleChange.p.full_name}: ${ROLE_LABEL[roleChange.p.role]} → ${ROLE_LABEL[roleChange.role]}. A alteração fica registrada na auditoria.`}
        onClose={() => setRoleChange(null)} onConfirm={async (reason) => { const r = await rpc("set_user_role", { p_profile_id: roleChange.p.id, p_role: roleChange.role, p_reason: reason }); setRoleChange(null); toast(r.ok ? "Papel alterado." : r.error, r.ok ? "ok" : "error"); st.reload(true); }} />}
      {delUser && <ConfirmDialog title={`Excluir conta de ${delUser.full_name || delUser.email}`} destructive requireReason confirmLabel="Excluir conta"
        message="Apaga o login desta pessoa. Gols e participações dela continuam no histórico, sem a conta. Para entrar de novo, ela precisa de um novo convite ou inscrição."
        onClose={() => setDelUser(null)} onConfirm={async (reason) => {
          const r = await rpc("delete_user_account", { p_profile_id: delUser.id, p_reason: reason });
          setDelUser(null); toast(r.ok ? "Conta excluída." : r.error, r.ok ? "ok" : "error"); st.reload(true);
        }} />}
      {perm && <Modal title={`Permissões de ${perm.full_name}`} onClose={() => setPerm(null)}>
        <div className="stack">{PERMS.map(([k, l]) => <label key={k} className="check"><input type="checkbox" checked={!!perm.permissions[k]} onChange={(e) => setPerm({ ...perm, permissions: { ...perm.permissions, [k]: e.target.checked } })} />{l}</label>)}</div>
        <button className="btn" onClick={async () => { const r = await rpc("set_operator_permissions", { p_profile_id: perm.id, p_permissions: perm.permissions }); toast(r.ok ? "Permissões salvas." : r.error, r.ok ? "ok" : "error"); setPerm(null); st.reload(true); }}>Salvar</button>
      </Modal>}
      {inv && <InviteStaff onClose={() => setInv(false)} />}
    </>
  );
}
function InviteStaff({ onClose }: { onClose: () => void }) {
  const toast = useToast();
  const [email, setEmail] = useState("");
  const [role, setRole] = useState("operator");
  const [busy, setBusy] = useState(false);
  return (
    <Modal title="Convidar organizador" onClose={onClose}>
      <form className="stack" onSubmit={async (e) => {
        e.preventDefault(); setBusy(true);
        const r = await rpc<{ id: string }>("create_staff_invitation", { p_email: email.trim(), p_role: role });
        if (!r.ok) { setBusy(false); return toast(r.error, "error"); }
        const s = await sendInvitation(r.data.id); setBusy(false);
        toast(s.ok ? "Convite enviado." : s.error, s.ok ? "ok" : "error"); if (s.ok) onClose();
      }}>
        <div className="field"><label htmlFor="ie">E-mail</label><input id="ie" className="input" type="email" required value={email} onChange={(e) => setEmail(e.target.value)} /></div>
        <div className="field"><label htmlFor="ir">Papel</label><select id="ir" className="input" value={role} onChange={(e) => setRole(e.target.value)}><option value="operator">Operador (lança resultados)</option><option value="admin">Administrador (acesso total)</option></select></div>
        <button className="btn" disabled={busy}>{busy ? "Enviando…" : "Enviar convite"}</button>
      </form>
    </Modal>
  );
}

/* =============================== AUDIT =============================== */
const ACTION_LABEL: Record<string, string> = {
  "match.finalized": "Jogo finalizado", "match.reopened": "Jogo reaberto", "match.reopen_requested": "Reabertura solicitada", "draw.performed": "Sorteio realizado",
  "draw.confirmed": "Sorteio confirmado", "draw.published": "Sorteio publicado", "draw.cancelled": "Sorteio cancelado", "calendar.generated": "Calendário gerado",
  "knockout.generated": "Mata-mata gerado", "standings.recalculated": "Classificação recalculada", "standings.draw_lot": "Sorteio de desempate",
  "staff.invited": "Organizador convidado", "roster_request.reviewed": "Solicitação de elenco revisada", insert: "Criação", update: "Alteração", delete: "Remoção",
};
const ENTITY_LABEL: Record<string, string> = { match: "Jogo", match_event: "Lance", draw: "Sorteio", team: "Time", roster: "Elenco", team_captain: "Capitão", profile: "Usuário", tournament: "Campeonato", award: "Premiação", invitation: "Convite", roster_change_request: "Solicitação" };

export function AuditAdmin() {
  const [entity, setEntity] = useState("");
  const [page, setPage] = useState(0);
  const PAGE = 50;
  const st = useLoad(async () => {
    let query = supabase.from("audit_logs").select("*, profiles:actor_id(full_name)", { count: "exact" }).order("created_at", { ascending: false }).range(page * PAGE, page * PAGE + PAGE - 1);
    if (entity) query = query.eq("entity_type", entity);
    const { data, error, count } = await query;
    if (error) throw new Error(error.message);
    return { rows: data ?? [], count: count ?? 0 };
  }, [entity, page]);
  const [open, setOpen] = useState<any>(null);
  return (
    <>
      <PageHead over="Registro imutável" title="Auditoria" actions={
        <select className="input" style={{ width: "auto" }} aria-label="Filtrar" value={entity} onChange={(e) => { setEntity(e.target.value); setPage(0); }}>
          <option value="">Todas as entidades</option>{Object.entries(ENTITY_LABEL).map(([k, v]) => <option key={k} value={k}>{v}</option>)}</select>} />
      <Async state={st}>{({ rows, count }) => (
        <>
          <div className="table-wrap"><table>
            <thead><tr><th>Quando</th><th>Quem</th><th>Ação</th><th>Entidade</th><th>Motivo</th><th /></tr></thead>
            <tbody>{rows.map((r: any) => (
              <tr key={r.id}><td className="small">{fmtDateTime(r.created_at)}</td><td className="small">{r.profiles?.full_name ?? (r.actor_role === "system" ? "Sistema" : "—")}</td>
                <td>{ACTION_LABEL[r.action] ?? r.action}</td><td className="muted">{ENTITY_LABEL[r.entity_type] ?? r.entity_type}</td>
                <td className="muted small" style={{ maxWidth: 280 }}>{r.reason ?? ""}</td><td className="r"><button className="btn ghost sm" onClick={() => setOpen(r)}>Detalhes</button></td></tr>))}</tbody>
          </table></div>
          <div className="row between"><span className="muted small">{count} registros</span>
            <div className="row"><button className="btn secondary sm" disabled={page === 0} onClick={() => setPage(page - 1)}>Anterior</button><span className="muted small">Página {page + 1} de {Math.max(1, Math.ceil(count / PAGE))}</span><button className="btn secondary sm" disabled={(page + 1) * PAGE >= count} onClick={() => setPage(page + 1)}>Próxima</button></div></div>
        </>
      )}</Async>
      {open && <Modal title={ACTION_LABEL[open.action] ?? open.action} onClose={() => setOpen(null)} wide>
        <div className="grid g2">
          <div className="field"><span className="label">Antes</span><pre className="card small" style={{ overflow: "auto", maxHeight: 360, margin: 0 }}>{JSON.stringify(open.old_data, null, 2) ?? "—"}</pre></div>
          <div className="field"><span className="label">Depois</span><pre className="card small" style={{ overflow: "auto", maxHeight: 360, margin: 0 }}>{JSON.stringify(open.new_data, null, 2) ?? "—"}</pre></div>
        </div>
      </Modal>}
    </>
  );
}
