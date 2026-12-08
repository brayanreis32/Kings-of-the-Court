import { FormEvent, useState } from "react";
import { Link, useParams } from "react-router-dom";
import { supabase } from "../../lib/supabase";
import { q, useLoad } from "../../lib/hooks";
import { friendlyError, rpc, sendInvitation } from "../../lib/rpc";
import { uploadFile } from "../../lib/upload";
import { useTournament } from "../../lib/tournament";
import { useAuth, isAdmin } from "../../lib/auth";
import type { Team } from "../../lib/types";
import { POSITION_LABEL, relative } from "../../lib/format";
import { Async, ConfirmDialog, Empty, Modal, TeamLogo, useToast } from "../../components/ui";
import { PageHead } from "../../components/layouts";

const TEAM_STATUS: Record<string, string> = { pending: "Pendente", registered: "Inscrito", confirmed: "Confirmado", withdrawn: "Desistente", disqualified: "Desclassificado" };

export function TeamsAdmin() {
  const { current } = useTournament();
  const tid = current?.id;
  const st = useLoad(async () => tid ? q<(Team & { team_captains: { profile_id: string; is_primary: boolean }[] })[]>(
    supabase.from("teams").select("*, team_captains(profile_id, is_primary)").eq("tournament_id", tid).order("name")) : [], [tid]);
  const [edit, setEdit] = useState<Partial<Team> | null>(null);
  if (!current) return <Empty title="Crie um campeonato primeiro" action={<Link className="btn" to="/admin/campeonato/novo">Nova edição</Link>} />;
  return (
    <>
      <PageHead over={`Edição ${current.edition} · ${(st.data ?? []).length}/${current.max_teams} times`} title="Times"
        actions={<button className="btn" onClick={() => setEdit({ status: "registered" })} disabled={(st.data ?? []).length >= current.max_teams}>Novo time</button>} />
      <Async state={st} empty={<Empty title="Nenhum time" message="Cadastre os times desta edição." />}>
        {(teams) => (
          <div className="table-wrap"><table>
            <thead><tr><th>Time</th><th>Sigla</th><th>Status</th><th>Grupo / Seed</th><th>Capitão</th><th /></tr></thead>
            <tbody>{teams.map((t) => (
              <tr key={t.id}>
                <td><div className="row nowrap" style={{ gap: 10 }}><TeamLogo url={t.logo_url} name={t.name} size={34} ring /><b>{t.name}</b></div></td>
                <td className="muted">{t.short_name}</td>
                <td><span className="badge">{TEAM_STATUS[t.status]}</span></td>
                <td className="muted">{t.group_name ? `Grupo ${t.group_name}` : ""}{t.seed ? ` #${t.seed}` : ""}</td>
                <td>{t.team_captains.length ? <span className="badge ok">Definido</span> : <span className="badge paused">Sem capitão</span>}</td>
                <td className="r"><div className="row nowrap" style={{ justifyContent: "flex-end" }}>
                  <Link className="btn ghost sm" to={`/admin/participantes/${t.id}`}>Elenco</Link>
                  <button className="btn secondary sm" onClick={() => setEdit(t)}>Editar</button></div></td>
              </tr>))}</tbody>
          </table></div>
        )}
      </Async>
      {edit && <TeamEditor team={edit} tournamentId={current.id} onClose={() => setEdit(null)} onSaved={() => st.reload(true)} />}
    </>
  );
}

function TeamEditor({ team, tournamentId, onClose, onSaved }: { team: Partial<Team>; tournamentId: string; onClose: () => void; onSaved: () => void }) {
  const toast = useToast();
  const [t, setT] = useState<Partial<Team>>(team);
  const [priv, setPriv] = useState<{ contact_email?: string; contact_phone?: string; notes?: string }>({});
  const [file, setFile] = useState<File | null>(null);
  const [preview, setPreview] = useState<string | null>(null);
  const [captainEmail, setCaptainEmail] = useState("");
  const [busy, setBusy] = useState(false);
  const [del, setDel] = useState(false);
  useLoad(async () => {
    if (!team.id) return null;
    const { data } = await supabase.from("team_private").select("*").eq("team_id", team.id).maybeSingle();
    if (data) setPriv(data);
    return data;
  }, [team.id]);

  const save = async (e: FormEvent) => {
    e.preventDefault(); setBusy(true);
    const row = { tournament_id: tournamentId, name: t.name?.trim(), short_name: (t.short_name ?? "").toUpperCase().trim(), status: t.status ?? "registered", seed: t.seed || null };
    const res = t.id ? await supabase.from("teams").update(row).eq("id", t.id).select().single() : await supabase.from("teams").insert(row).select().single();
    if (res.error) { setBusy(false); return toast(friendlyError(res.error.message, res.error.code), "error"); }
    const id = res.data.id as string;
    await supabase.from("team_private").upsert({ team_id: id, contact_email: priv.contact_email || null, contact_phone: priv.contact_phone || null, notes: priv.notes || null });
    if (file) {
      const up = await uploadFile("team-logos", id, "crest", file);
      if (!up.ok) toast(up.error, "error"); else await supabase.from("teams").update({ logo_url: up.url }).eq("id", id);
    }
    if (captainEmail.trim()) {
      const r = await rpc<{ invitation_id: string | null; needs_invite_email: boolean }>("set_team_captain", { p_team_id: id, p_email: captainEmail.trim() });
      if (!r.ok) toast(r.error, "error");
      else if (r.data.needs_invite_email && r.data.invitation_id) {
        const s = await sendInvitation(r.data.invitation_id);
        toast(s.ok ? "Convite enviado ao capitão." : `Capitão registrado, mas o e-mail falhou: ${s.error}`, s.ok ? "ok" : "error");
      } else toast("Capitão vinculado.");
    }
    setBusy(false); toast("Time salvo."); onSaved(); onClose();
  };

  return (
    <Modal title={t.id ? "Editar time" : "Novo time"} onClose={onClose} wide>
      <form className="stack lg" onSubmit={save}>
        <div className="row" style={{ alignItems: "center" }}>
          <TeamLogo url={preview ?? t.logo_url} name={t.name ?? "?"} size={88} ring />
          <div className="stack" style={{ gap: 6 }}>
            <span className="label">Escudo (PNG, JPG, WEBP ou SVG até 2 MB)</span>
            <input type="file" accept="image/png,image/jpeg,image/webp,image/svg+xml" onChange={(e) => { const f = e.target.files?.[0] ?? null; setFile(f); setPreview(f ? URL.createObjectURL(f) : null); }} />
            {t.id && t.logo_url && <button type="button" className="btn ghost sm" onClick={async () => { await supabase.from("teams").update({ logo_url: null }).eq("id", t.id!); setT({ ...t, logo_url: null }); onSaved(); }}>Remover escudo</button>}
          </div>
        </div>
        <div className="form-grid">
          <div className="field"><label htmlFor="tn">Nome</label><input id="tn" className="input" required minLength={2} value={t.name ?? ""} onChange={(e) => setT({ ...t, name: e.target.value })} /></div>
          <div className="field"><label htmlFor="ts">Sigla (2 a 5)</label><input id="ts" className="input" required pattern="[A-Za-z0-9]{2,5}" value={t.short_name ?? ""} onChange={(e) => setT({ ...t, short_name: e.target.value.toUpperCase() })} /></div>
          <div className="field"><label htmlFor="tst">Status</label><select id="tst" className="input" value={t.status} onChange={(e) => setT({ ...t, status: e.target.value })}>{Object.entries(TEAM_STATUS).map(([k, v]) => <option key={k} value={k}>{v}</option>)}</select></div>
          <div className="field"><label htmlFor="tse">Cabeça de chave (opcional)</label><input id="tse" className="input" type="number" min={1} value={t.seed ?? ""} onChange={(e) => setT({ ...t, seed: e.target.value ? Number(e.target.value) : null })} /></div>
          <div className="field"><label htmlFor="ce">E-mail de contato</label><input id="ce" className="input" type="email" value={priv.contact_email ?? ""} onChange={(e) => setPriv({ ...priv, contact_email: e.target.value })} /></div>
          <div className="field"><label htmlFor="cp">Telefone</label><input id="cp" className="input" value={priv.contact_phone ?? ""} onChange={(e) => setPriv({ ...priv, contact_phone: e.target.value })} /></div>
        </div>
        <div className="field"><label htmlFor="cap">Definir capitão por e-mail (opcional)</label><input id="cap" className="input" type="email" placeholder="capitao@email.com" value={captainEmail} onChange={(e) => setCaptainEmail(e.target.value)} />
          <span className="hint">Se a pessoa ainda não tiver conta, recebe um convite individual por e-mail.</span></div>
        <div className="field"><label htmlFor="nt">Observações internas</label><textarea id="nt" className="input" style={{ minHeight: 70 }} value={priv.notes ?? ""} onChange={(e) => setPriv({ ...priv, notes: e.target.value })} /></div>
        <div className="row between">
          {t.id ? <button type="button" className="btn ghost" onClick={() => setDel(true)}>Excluir time</button> : <span />}
          <button className="btn" disabled={busy}>{busy ? "Salvando…" : "Salvar time"}</button>
        </div>
      </form>
      {del && <ConfirmDialog title="Excluir time" destructive requireReason confirmLabel="Excluir" message="Apaga o time, o elenco desta edição e os pagamentos dele. Fica registrado na auditoria. Se o time já jogou, use antes 'Zerar jogos e sorteio' no campeonato."
        onClose={() => setDel(false)} onConfirm={async (reason) => {
          const r = await rpc("delete_team", { p_team_id: t.id, p_reason: reason });
          if (!r.ok) return toast(r.error, "error");
          toast("Time excluído."); onSaved(); onClose();
        }} />}
    </Modal>
  );
}

/* ------------------------------------------------------------------ */
/* PARTICIPANTS (admin: any team · captain: own team)                  */
/* ------------------------------------------------------------------ */
interface Participant {
  roster_id: string; player_id: string; full_name: string; photo_url: string | null; jersey_number: number | null; position: string | null;
  roster_status: string; email: string | null; profile_id: string | null; access_status: string; invitation_id: string | null;
  invitation_status: string | null; invited_at: string | null; last_sign_in_at: string | null; is_captain: boolean;
}
const ACCESS: Record<string, [string, string]> = { active: ["Ativo", "ok"], invited: ["Convidado", "paused"], not_invited: ["Sem convite", ""], no_email: ["Sem e-mail", "bad"] };

export function ParticipantsAdmin() {
  const { teamId } = useParams();
  const { current } = useTournament();
  const teams = useLoad(async () => current ? q<Team[]>(supabase.from("teams").select("*").eq("tournament_id", current.id).order("name")) : [], [current?.id]);
  const selected = teamId ?? teams.data?.[0]?.id;
  return (
    <>
      <PageHead over={current ? `Edição ${current.edition}` : ""} title="Participantes"
        actions={teams.data && teams.data.length > 0 ? (
          <select className="input" style={{ width: "auto" }} aria-label="Time" value={selected} onChange={(e) => (window.location.hash = `#/admin/participantes/${e.target.value}`)}>
            {teams.data.map((t) => <option key={t.id} value={t.id}>{t.name}</option>)}
          </select>) : undefined} />
      {selected ? <TeamParticipants teamId={selected} /> : <Empty title="Nenhum time cadastrado" action={<Link className="btn" to="/admin/times">Cadastrar times</Link>} />}
    </>
  );
}

export function TeamParticipants({ teamId }: { teamId: string }) {
  const { ctx } = useAuth();
  const admin = isAdmin(ctx);
  const toast = useToast();
  const st = useLoad(async () => {
    const [rows, team, reqs] = await Promise.all([
      rpc<Participant[]>("get_team_participants", { p_team_id: teamId }),
      q<Team & { tournaments: { settings: any } }>(supabase.from("teams").select("*, tournaments!teams_tournament_id_fkey(settings)").eq("id", teamId).single()),
      q<any[]>(supabase.from("roster_change_requests").select("*").eq("team_id", teamId).order("created_at", { ascending: false }).limit(20)),
    ]);
    if (!rows.ok) throw new Error(rows.error);
    return { rows: rows.data, team, reqs };
  }, [teamId]);
  const [adding, setAdding] = useState(false);
  const [editing, setEditing] = useState<Participant | null>(null);
  const [removing, setRemoving] = useState<Participant | null>(null);

  const invite = async (p: Participant) => {
    let invId = p.invitation_id;
    if (!invId || !["pending", "sent", "accepted"].includes(p.invitation_status ?? "")) {
      const c = await rpc<{ id: string }>("create_invitation", { p_roster_id: p.roster_id });
      if (!c.ok) return toast(c.error, "error");
      invId = c.data.id;
    }
    const s = await sendInvitation(invId!);
    toast(s.ok ? `Convite enviado para ${p.email}.` : s.error, s.ok ? "ok" : "error");
    st.reload(true);
  };

  return (
    <Async state={st}>{({ rows, team, reqs }) => {
      const canAdd = admin || team.tournaments?.settings?.captains_can_add_players;
      const max: number | null = team.tournaments?.settings?.max_players_per_team || null;
      const active = rows.filter((r) => r.access_status === "active").length;
      return (
        <div className="stack lg">
          <div className="row between">
            <div className="row"><TeamLogo url={team.logo_url} name={team.name} size={48} ring /><div><h2>{team.name}</h2><span className="muted small">{rows.length}{max ? `/${max}` : ""} jogadores · {active} com acesso ativo</span></div></div>
            {canAdd && <button className="btn" onClick={() => setAdding(true)} disabled={max != null && rows.length >= max}>Adicionar jogador</button>}
          </div>
          {!rows.length ? <Empty title="Elenco vazio" message="Adicione os jogadores com e-mail para que cada um receba seu próprio acesso." /> : (
            <div className="table-wrap"><table>
              <thead><tr><th className="c">Nº</th><th>Jogador</th><th>Posição</th><th>E-mail</th><th>Acesso</th><th /></tr></thead>
              <tbody>{rows.map((p) => (
                <tr key={p.roster_id}>
                  <td className="c gold" style={{ fontFamily: "var(--display)", fontSize: 16 }}>{p.jersey_number ?? "—"}</td>
                  <td><div className="row nowrap" style={{ gap: 8 }}><TeamLogo url={p.photo_url} name={p.full_name} size={28} /><span className="ellipsis">{p.full_name}</span>
                    {p.is_captain && <span className="badge gold">Capitão</span>}{p.roster_status === "pending" && <span className="badge paused">Aguardando aprovação</span>}</div></td>
                  <td className="muted">{p.position ? POSITION_LABEL[p.position] : "—"}</td>
                  <td className="muted small">{p.email ?? "—"}</td>
                  <td><span className={`badge ${ACCESS[p.access_status][1]}`}>{ACCESS[p.access_status][0]}</span>
                    {p.access_status === "invited" && p.invited_at && <div className="muted small">{relative(p.invited_at)}</div>}</td>
                  <td className="r"><div className="row nowrap" style={{ justifyContent: "flex-end" }}>
                    {admin && p.roster_status === "pending" && <button className="btn sm" onClick={async () => { const r = await rpc("approve_roster_entry", { p_roster_id: p.roster_id }); toast(r.ok ? "Jogador aprovado." : r.error, r.ok ? "ok" : "error"); st.reload(true); }}>Aprovar</button>}
                    {p.access_status !== "active" && p.email && <button className="btn secondary sm" onClick={() => invite(p)}>{p.access_status === "invited" ? "Reenviar convite" : "Enviar convite"}</button>}
                    <button className="btn ghost sm" onClick={() => setEditing(p)}>Editar</button>
                    <button className="btn ghost sm" onClick={() => setRemoving(p)}>{admin ? "Remover" : "Pedir remoção"}</button>
                  </div></td>
                </tr>))}</tbody>
            </table></div>
          )}
          <div className="card"><span className="over">Compartilhar convite</span>
            <p className="muted" style={{ marginTop: 6 }}>Cada jogador recebe um link individual por e-mail (não existe senha compartilhada). Mensagem para avisar o grupo:</p>
            <CopyBox text={`Você foi inscrito no ${team.name} — Kings of the Court. Procure o e-mail "convite" na sua caixa de entrada (e no spam), clique no link e crie sua senha. Acesso: ${window.location.origin}${window.location.pathname}`} />
          </div>
          {reqs.length > 0 && <div className="section"><h2>Solicitações</h2>{reqs.map((r) => (
            <div key={r.id} className="card row between"><span>{REQ[r.request_type]} {r.payload?.jersey_number ? `→ nº ${r.payload.jersey_number}` : ""} {r.payload?.full_name ?? ""}<span className="muted small"> · {relative(r.created_at)}{r.notes ? ` · ${r.notes}` : ""}</span></span>
              <span className={`badge ${r.status === "approved" ? "ok" : r.status === "rejected" ? "bad" : "paused"}`}>{REQ_STATUS[r.status]}</span></div>))}</div>}
          {adding && <AddParticipant teamId={teamId} onClose={() => setAdding(false)} onDone={() => st.reload(true)} />}
          {editing && <EditParticipant p={editing} teamId={teamId} admin={admin} onClose={() => setEditing(null)} onDone={() => st.reload(true)} />}
          {removing && <ConfirmDialog title={admin ? "Remover do elenco" : "Pedir remoção"} requireReason destructive={admin}
            message={`${removing.full_name} ${admin ? "sai do elenco desta edição. O histórico dele é preservado." : "— a organização vai analisar o pedido."}`}
            confirmLabel={admin ? "Remover" : "Enviar pedido"} onClose={() => setRemoving(null)}
            onConfirm={async (reason) => {
              const r = admin ? await rpc("remove_roster_entry", { p_roster_id: removing.roster_id, p_reason: reason })
                : await rpc("request_roster_change", { p_team_id: teamId, p_request_type: "remove_player", p_player_id: removing.player_id, p_notes: reason });
              setRemoving(null);
              toast(r.ok ? (admin ? "Jogador removido." : "Pedido enviado à organização.") : r.error, r.ok ? "ok" : "error"); st.reload(true);
            }} />}
        </div>
      );
    }}</Async>
  );
}
const REQ: Record<string, string> = { add_player: "Adicionar jogador", remove_player: "Remover jogador", update_player: "Alterar dados", change_jersey: "Trocar número" };
const REQ_STATUS: Record<string, string> = { pending: "Pendente", approved: "Aprovado", rejected: "Recusado", cancelled: "Cancelado" };

export function CopyBox({ text }: { text: string }) {
  const [copied, setCopied] = useState(false);
  return (
    <div className="row nowrap" style={{ marginTop: 8 }}>
      <input className="input grow" readOnly value={text} onFocus={(e) => e.target.select()} aria-label="Texto para compartilhar" />
      <button className="btn secondary" onClick={async () => { try { await navigator.clipboard.writeText(text); setCopied(true); setTimeout(() => setCopied(false), 2000); } catch { /* select fallback */ } }}>{copied ? "Copiado" : "Copiar"}</button>
    </div>
  );
}

function AddParticipant({ teamId, onClose, onDone }: { teamId: string; onClose: () => void; onDone: () => void }) {
  const toast = useToast();
  const [f, setF] = useState({ name: "", email: "", jersey: "", position: "", phone: "", invite: true });
  const [busy, setBusy] = useState(false);
  const submit = async (e: FormEvent) => {
    e.preventDefault(); setBusy(true);
    const r = await rpc<{ invitation_id: string | null; needs_invite_email: boolean; roster_status: string }>("add_participant", {
      p_team_id: teamId, p_full_name: f.name.trim(), p_email: f.email.trim() || null, p_jersey_number: f.jersey ? Number(f.jersey) : null,
      p_position: f.position || null, p_phone: f.phone || null });
    if (!r.ok) { setBusy(false); return toast(r.error, "error"); }
    let msg = r.data.roster_status === "pending" ? "Jogador adicionado (aguardando aprovação da organização)." : "Jogador adicionado.";
    if (f.invite && r.data.needs_invite_email && r.data.invitation_id) {
      const s = await sendInvitation(r.data.invitation_id);
      msg += s.ok ? " Convite enviado por e-mail." : ` O convite não foi enviado: ${s.error}`;
    }
    setBusy(false); toast(msg); onDone(); onClose();
  };
  return (
    <Modal title="Adicionar jogador" onClose={onClose}>
      <form className="stack" onSubmit={submit}>
        <div className="field"><label htmlFor="pn">Nome completo</label><input id="pn" className="input" required minLength={2} value={f.name} onChange={(e) => setF({ ...f, name: e.target.value })} /></div>
        <div className="field"><label htmlFor="pe">E-mail (para o acesso individual)</label><input id="pe" className="input" type="email" value={f.email} onChange={(e) => setF({ ...f, email: e.target.value })} /></div>
        <div className="form-grid">
          <div className="field"><label htmlFor="pj">Número da camisa</label><input id="pj" className="input" type="number" min={0} max={99} value={f.jersey} onChange={(e) => setF({ ...f, jersey: e.target.value })} /></div>
          <div className="field"><label htmlFor="pp">Posição</label><select id="pp" className="input" value={f.position} onChange={(e) => setF({ ...f, position: e.target.value })}><option value="">—</option>{Object.entries(POSITION_LABEL).map(([k, v]) => <option key={k} value={k}>{v}</option>)}</select></div>
          <div className="field"><label htmlFor="ph">Telefone</label><input id="ph" className="input" value={f.phone} onChange={(e) => setF({ ...f, phone: e.target.value })} /></div>
        </div>
        <label className="check"><input type="checkbox" checked={f.invite} onChange={(e) => setF({ ...f, invite: e.target.checked })} />Enviar convite por e-mail agora</label>
        <button className="btn" disabled={busy}>{busy ? "Salvando…" : "Adicionar"}</button>
      </form>
    </Modal>
  );
}

function EditParticipant({ p, teamId, admin, onClose, onDone }: { p: Participant; teamId: string; admin: boolean; onClose: () => void; onDone: () => void }) {
  const toast = useToast();
  const [jersey, setJersey] = useState(p.jersey_number?.toString() ?? "");
  const [position, setPosition] = useState(p.position ?? "");
  const [name, setName] = useState(p.full_name);
  const [file, setFile] = useState<File | null>(null);
  const submit = async (e: FormEvent) => {
    e.preventDefault();
    const r = await rpc("update_roster_entry", { p_roster_id: p.roster_id, p_jersey_number: jersey ? Number(jersey) : null, p_position: position || null });
    if (!r.ok) return toast(r.error, "error");
    if (name.trim() !== p.full_name) {
      if (admin) { const u = await supabase.from("players").update({ full_name: name.trim() }).eq("id", p.player_id); if (u.error) toast(friendlyError(u.error.message), "error"); }
      else await rpc("request_roster_change", { p_team_id: teamId, p_request_type: "update_player", p_player_id: p.player_id, p_payload: { full_name: name.trim() }, p_notes: "Correção de nome" });
    }
    if (file) {
      const up = await uploadFile("player-photos", p.player_id, "photo", file);
      if (!up.ok) toast(up.error, "error"); else if (admin) await supabase.from("players").update({ photo_url: up.url }).eq("id", p.player_id);
      else await rpc("request_roster_change", { p_team_id: teamId, p_request_type: "update_player", p_player_id: p.player_id, p_payload: { photo_url: up.url }, p_notes: "Nova foto" });
    }
    toast("Alterações salvas."); onDone(); onClose();
  };
  return (
    <Modal title={`Editar ${p.full_name}`} onClose={onClose}>
      <form className="stack" onSubmit={submit}>
        <div className="field"><label htmlFor="en">Nome {admin ? "" : "(vai para aprovação)"}</label><input id="en" className="input" value={name} onChange={(e) => setName(e.target.value)} /></div>
        <div className="form-grid">
          <div className="field"><label htmlFor="ej">Número</label><input id="ej" className="input" type="number" min={0} max={99} value={jersey} onChange={(e) => setJersey(e.target.value)} /></div>
          <div className="field"><label htmlFor="ep">Posição</label><select id="ep" className="input" value={position} onChange={(e) => setPosition(e.target.value)}><option value="">—</option>{Object.entries(POSITION_LABEL).map(([k, v]) => <option key={k} value={k}>{v}</option>)}</select></div>
        </div>
        <div className="field"><span className="label">Foto</span><input type="file" accept="image/png,image/jpeg,image/webp" onChange={(e) => setFile(e.target.files?.[0] ?? null)} /></div>
        <button className="btn">Salvar</button>
      </form>
    </Modal>
  );
}
