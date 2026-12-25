import { FormEvent, useState } from "react";
import { Link, useParams } from "react-router-dom";
import { supabase } from "../../lib/supabase";
import { q, useLoad, useTournamentRealtime } from "../../lib/hooks";
import { friendlyError, rpc } from "../../lib/rpc";
import { useTournament } from "../../lib/tournament";
import { useAuth, isAdmin } from "../../lib/auth";
import type { Team, VEvent, VMatch, VPlayerStats } from "../../lib/types";
import { EVENT_LABEL, fmtDateTime, FORMAT_LABEL, fromLocalInput, STATUS_LABEL, toLocalInput } from "../../lib/format";
import { Async, ConfirmDialog, Empty, Modal, StandingsTable, StatusBadge, TeamLogo, useToast } from "../../components/ui";
import { PageHead } from "../../components/layouts";
import { DrawReveal } from "../../components/DrawReveal";
import { EventList, groupBy, loadMatches, loadStandings } from "../public";

/* ================================ DRAW =============================== */
const DRAW_STATUS: Record<string, [string, string]> = { pending: ["Aguardando confirmação", "paused"], confirmed: ["Confirmado", "ok"], published: ["Publicado", "gold"], cancelled: ["Cancelado", "bad"] };

export function DrawAdmin() {
  const { current } = useTournament();
  const toast = useToast();
  const tid = current?.id;
  const st = useLoad(async () => {
    if (!tid) return null;
    const [teams, draws] = await Promise.all([
      q<Team[]>(supabase.from("teams").select("*").eq("tournament_id", tid).order("name")),
      q<any[]>(supabase.from("draws").select("*").eq("tournament_id", tid).order("performed_at", { ascending: false })),
    ]);
    return { teams, draws };
  }, [tid]);
  const [sel, setSel] = useState<Set<string> | null>(null);
  const [byes, setByes] = useState<Set<string>>(new Set());
  const [groups, setGroups] = useState<string>("");
  const [cancel, setCancel] = useState<any>(null);
  const [busy, setBusy] = useState(false);
  const [mode, setMode] = useState<"system" | "manual">("system");
  const [manual, setManual] = useState<Record<string, string>>({});
  if (!current) return <Empty title="Crie um campeonato primeiro" />;

  return (
    <>
      <PageHead over={`Edição ${current.edition} · ${FORMAT_LABEL[current.format]}`} title="Sorteio" />
      <Async state={st}>{(d) => {
        if (!d) return null;
        const eligible = d.teams.filter((t) => ["registered", "confirmed"].includes(t.status));
        const chosen = sel ?? new Set(eligible.map((t) => t.id));
        const active = d.draws.find((x) => x.status !== "cancelled");
        const size = 2 ** Math.ceil(Math.log2(Math.max(chosen.size, 2)));
        const nByes = size - chosen.size;
        const isGroups = current.format.startsWith("groups");
        const groupCount = Number(groups) || Number(current.settings?.groups?.count ?? 2);
        const letters = Array.from({ length: Math.max(1, groupCount) }, (_, i) => String.fromCharCode(65 + i));
        const manualMode = isGroups && mode === "manual";
        const manualCounts = letters.map((l) => [...chosen].filter((id) => manual[id] === l).length);
        const manualMissing = [...chosen].filter((id) => !letters.includes(manual[id] ?? "")).length;
        const manualOk = manualMissing === 0 && manualCounts.every((c) => c >= 2);
        const run = async (live: boolean) => {
          setBusy(true);
          const opts: any = {};
          if (manualMode) {
            opts.group_count = groupCount;
            opts.manual_groups = Object.fromEntries([...chosen].map((id) => [id, manual[id]]));
          } else {
          if (current.format === "knockout" && byes.size) opts.bye_team_ids = [...byes].filter((x) => chosen.has(x));
          if (current.format.startsWith("groups")) { if (groups) opts.group_count = Number(groups); if (byes.size) opts.seeded_team_ids = [...byes]; }
          }
          const r = await rpc<{ id: string }>("perform_draw", { p_tournament_id: current.id, p_team_ids: [...chosen], p_options: opts });
          if (!r.ok) { setBusy(false); return toast(r.error, "error"); }
          if (live) {
            const c = await rpc("confirm_draw", { p_draw_id: r.data.id });
            const p = c.ok ? await rpc("publish_draw", { p_draw_id: r.data.id }) : c;
            setBusy(false);
            if (!p.ok) { st.reload(true); return toast(p.error, "error"); }
            toast("Sorteio realizado e publicado ao vivo. Jogos criados."); return st.reload(true);
          }
          setBusy(false);
          toast("Sorteio realizado. Confira e confirme."); st.reload(true);
        };
        const act = async (fn: string, msg: string) => { setBusy(true); const r = await rpc(fn, { p_draw_id: active.id }); setBusy(false); if (!r.ok) return toast(r.error, "error"); toast(msg); st.reload(true); };

        return (
          <div className="stack lg">
            {active ? (
              <div className="stack lg">
                <div className="row between">
                  <div className="row"><span className={`badge ${DRAW_STATUS[active.status][1]}`}>{DRAW_STATUS[active.status][0]}</span><span className="muted small">Realizado em {fmtDateTime(active.performed_at)}</span></div>
                  <div className="row">
                    {active.status === "pending" && <button className="btn" disabled={busy} onClick={() => act("confirm_draw", "Sorteio confirmado. Jogos gerados.")}>Confirmar e gerar jogos</button>}
                    {active.status === "confirmed" && <button className="btn" disabled={busy} onClick={() => act("publish_draw", "Sorteio publicado no portal.")}>Publicar no portal</button>}
                    {active.status !== "published" || true ? <button className="btn ghost" onClick={() => setCancel(active)}>Cancelar sorteio</button> : null}
                    {active.status !== "pending" && <Link className="btn secondary" to="/admin/jogos">Ver jogos</Link>}
                  </div>
                </div>
                {active.draw_data?.manual && <div className="notice">Grupos definidos manualmente (sorteio feito fora do sistema).</div>}
                {active.status === "pending" && <div className="notice">Confira o resultado. Ao confirmar, as fases e os jogos são criados. O resultado nunca pode ser editado; só cancelado com justificativa.</div>}
                <DrawReveal drawData={active.draw_data} teams={d.teams} />
              </div>
            ) : (
              <div className="card stack lg">
                <h2>Novo sorteio</h2>
                {d.teams.some((t) => t.status === "pending") && (
                  <div className="notice">
                    <b>{d.teams.filter((t) => t.status === "pending").length} time(s) aguardando o pagamento do sinal</b> — não entram no sorteio até você aprovar o comprovante em <Link to="/admin/inscricoes">Inscrições e pagamentos</Link>:{" "}
                    {d.teams.filter((t) => t.status === "pending").map((t) => t.name).join(", ")}.
                  </div>)}
                {eligible.length < 2 ? <p className="muted">O sorteio precisa de pelo menos 2 times com o sinal aprovado (status "Inscrito" ou "Pago"). Hoje há {eligible.length}.</p> : <>
                  {isGroups && (
                    <div className="tabs" role="tablist" aria-label="Como fazer o sorteio">
                      <button role="tab" aria-selected={mode === "system"} className={mode === "system" ? "active" : ""} onClick={() => setMode("system")}>Sorteio pelo sistema</button>
                      <button role="tab" aria-selected={mode === "manual"} className={mode === "manual" ? "active" : ""} onClick={() => setMode("manual")}>Sorteio feito por fora</button>
                    </div>)}
                  {manualMode && <div className="notice">Fez o sorteio por fora (papel, potinho, ao vivo no local)? Escolha aqui o grupo de cada time. O sistema monta os grupos e gera os jogos igualzinho ao sorteio automático. Cada grupo precisa de pelo menos 2 times.</div>}
                  <p className="muted">Entram só os times inscritos/confirmados (com o sinal aprovado). Selecione as equipes participantes{current.format === "knockout" ? " e, se quiser, as que entram direto na fase seguinte" : manualMode ? " e escolha o grupo de cada uma" : current.format.startsWith("groups") ? " e os cabeças de chave (um por grupo)" : ""}.</p>
                  <div className="table-wrap"><table>
                    <thead><tr><th>Participa</th><th>Time</th>{current.format !== "league" && !manualMode && <th>{current.format === "knockout" ? "Entrada direta" : "Cabeça de chave"}</th>}{manualMode && <th>Grupo</th>}</tr></thead>
                    <tbody>{eligible.map((t) => (
                      <tr key={t.id}>
                        <td><input type="checkbox" aria-label={`Incluir ${t.name}`} checked={chosen.has(t.id)} onChange={(e) => { const n = new Set(chosen); e.target.checked ? n.add(t.id) : n.delete(t.id); setSel(n); }} /></td>
                        <td><div className="row nowrap" style={{ gap: 8 }}><TeamLogo url={t.logo_url} name={t.name} size={26} />{t.name}</div></td>
                        {manualMode && <td>
                          <select className="input" style={{ maxWidth: 140 }} aria-label={`Grupo de ${t.name}`} disabled={!chosen.has(t.id)} value={manual[t.id] ?? ""} onChange={(e) => setManual({ ...manual, [t.id]: e.target.value })}>
                            <option value="">Escolher…</option>
                            {letters.map((l) => <option key={l} value={l}>Grupo {l}</option>)}
                          </select></td>}
                        {current.format !== "league" && !manualMode && <td><input type="checkbox" aria-label={`Destaque ${t.name}`} checked={byes.has(t.id)} disabled={!chosen.has(t.id)} onChange={(e) => { const n = new Set(byes); e.target.checked ? n.add(t.id) : n.delete(t.id); setByes(n); }} /></td>}
                      </tr>))}</tbody>
                  </table></div>
                  {current.format === "knockout" && <p className="muted">{chosen.size} times → chave de {size}: {nByes > 0 ? `${nByes} entram direto na 2ª fase e ${chosen.size - nByes} disputam a preliminar (${(chosen.size - nByes) / 2} jogos).` : "todos jogam a primeira fase."} {byes.size > 0 && `Marcados para entrada direta: ${byes.size}${byes.size > nByes ? " (mais que o número de vagas; os excedentes viram cabeças de chave)" : ""}.`}</p>}
                  {current.format.startsWith("groups") && <div className="field" style={{ maxWidth: 220 }}><label htmlFor="gc">Número de grupos</label><input id="gc" className="input" type="number" min={1} placeholder={String(current.settings?.groups?.count ?? 2)} value={groups} onChange={(e) => setGroups(e.target.value)} /></div>}
                  {manualMode && <p className="muted">{letters.map((l, i) => `Grupo ${l}: ${manualCounts[i]}`).join(" · ")}{manualMissing > 0 ? ` · faltam ${manualMissing} time(s) sem grupo` : ""}</p>}
                  {manualMode ? (
                  <div className="row">
                    <button className="btn lg" disabled={busy || chosen.size < 2 || !manualOk} onClick={() => run(true)}>{busy ? "Salvando…" : "Salvar grupos e publicar"}</button>
                    <button className="btn secondary lg" disabled={busy || chosen.size < 2 || !manualOk} onClick={() => run(false)}>Salvar para conferir antes</button>
                  </div>
                  ) : <>
                  <div className="row">
                    <button className="btn lg" disabled={busy || chosen.size < 2} onClick={() => run(true)}>{busy ? "Sorteando…" : "Sortear ao vivo (já publica para todos)"}</button>
                    <button className="btn secondary lg" disabled={busy || chosen.size < 2} onClick={() => run(false)}>Sortear para conferir antes</button>
                  </div>
                  <p className="hint">"Ao vivo" sorteia, confirma e publica de uma vez: quem estiver com a página Sorteio aberta (capitães, jogadores, público) vê a animação na hora. Link: {`${window.location.origin}${window.location.pathname}#/sorteio`}</p>
                  </>}
                </>}
              </div>
            )}
            {d.draws.filter((x) => x.status === "cancelled").length > 0 && (
              <div className="section"><h2>Histórico</h2>
                {d.draws.filter((x) => x.status === "cancelled").map((x) => <div key={x.id} className="card row between"><span>Sorteio de {fmtDateTime(x.performed_at)} — cancelado em {fmtDateTime(x.cancelled_at)}<br /><span className="muted small">Motivo: {x.cancellation_reason}</span></span><span className="badge bad">Cancelado</span></div>)}
              </div>)}
            {cancel && <ConfirmDialog title="Cancelar sorteio" requireReason destructive confirmLabel="Cancelar sorteio"
              message={cancel.status === "pending" ? "O sorteio pendente será anulado. O registro fica no histórico com o motivo." : "Os jogos gerados por este sorteio serão removidos (só é possível se nenhum jogo começou). O registro fica no histórico."}
              onClose={() => setCancel(null)} onConfirm={async (reason) => {
                const r = await rpc("cancel_draw", { p_draw_id: cancel.id, p_reason: reason }); setCancel(null);
                toast(r.ok ? "Sorteio cancelado." : r.error, r.ok ? "ok" : "error"); st.reload(true);
              }} />}
          </div>
        );
      }}</Async>
    </>
  );
}

/* =============================== MATCHES ============================= */
export function MatchesAdmin() {
  const { current } = useTournament();
  const { ctx } = useAuth();
  const admin = isAdmin(ctx);
  const toast = useToast();
  const tid = current?.id;
  const st = useLoad(() => (tid ? loadMatches(tid) : Promise.resolve([])), [tid]);
  useTournamentRealtime(tid, () => st.reload(true));
  const [sched, setSched] = useState(false);
  const [resch, setResch] = useState<VMatch | null>(null);
  const [creating, setCreating] = useState(false);
  const [status, setStatus] = useState("open");
  if (!current) return <Empty title="Crie um campeonato primeiro" />;
  const rows = (st.data ?? []).filter((m) => status === "all" || (status === "open" ? !["completed", "cancelled"].includes(m.status) : m.status === status));
  const groupsDone = current.format === "groups_knockout" && (st.data ?? []).some((m) => m.stage === "group") && !(st.data ?? []).some((m) => m.stage === "knockout");
  return (
    <>
      <PageHead over={`Edição ${current.edition}`} title="Jogos e calendário" actions={admin ? <>
        {groupsDone && <button className="btn secondary" onClick={async () => { const r = await rpc("generate_knockout_from_groups", { p_tournament_id: current.id }); toast(r.ok ? "Mata-mata gerado com os classificados." : r.error, r.ok ? "ok" : "error"); st.reload(true); }}>Gerar mata-mata</button>}
        <button className="btn secondary" onClick={() => setCreating(true)}>Jogo avulso</button>
        <button className="btn" onClick={() => setSched(true)} disabled={!(st.data ?? []).length}>Gerar calendário</button>
      </> : undefined} />
      <div className="tabs">{[["open", "A jogar"], ["live", "Ao vivo"], ["completed", "Encerrados"], ["all", "Todos"]].map(([k, l]) => <button key={k} className={status === k ? "active" : ""} onClick={() => setStatus(k)}>{l}</button>)}</div>
      <Async state={st} empty={<Empty title="Nenhum jogo" message="Os jogos são criados ao confirmar o sorteio." action={admin ? <Link className="btn" to="/admin/sorteio">Ir para o sorteio</Link> : undefined} />}>
        {() => rows.length ? (
          <div className="table-wrap"><table>
            <thead><tr><th className="c">Nº</th><th>Fase</th><th>Confronto</th><th>Data / quadra</th><th>Status</th><th /></tr></thead>
            <tbody>{rows.map((m) => (
              <tr key={m.id}>
                <td className="c muted">{m.match_number}</td>
                <td className="muted small">{m.round_name}{m.group_name ? ` · G${m.group_name}` : ""}</td>
                <td><div className="row nowrap" style={{ gap: 8 }}>
                  <TeamLogo url={m.home_team_logo} name={m.home_team_name ?? "?"} size={22} /><span className={m.home_team_id ? "" : "tbd"}>{m.home_team_short ?? m.home_source ?? "?"}</span>
                  <b className="num">{m.home_score ?? ""}{m.home_score != null ? " x " : " x "}{m.away_score ?? ""}</b>
                  <span className={m.away_team_id ? "" : "tbd"}>{m.away_team_short ?? m.away_source ?? "?"}</span><TeamLogo url={m.away_team_logo} name={m.away_team_name ?? "?"} size={22} /></div></td>
                <td className="small">{fmtDateTime(m.scheduled_at)}<div className="muted">{m.venue ?? ""}</div></td>
                <td><StatusBadge status={m.status} /></td>
                <td className="r"><div className="row nowrap" style={{ justifyContent: "flex-end" }}>
                  {admin && !["completed", "live", "paused"].includes(m.status) && <button className="btn ghost sm" onClick={() => setResch(m)}>Reagendar</button>}
                  <Link className="btn sm" to={`/admin/jogo/${m.id}`}>{m.status === "completed" ? "Ver" : "Operar"}</Link></div></td>
              </tr>))}</tbody>
          </table></div>
        ) : <Empty title="Nenhum jogo neste filtro" />}
      </Async>
      {sched && <ScheduleModal tournament={current} onClose={() => setSched(false)} onDone={() => st.reload(true)} />}
      {resch && <RescheduleModal m={resch} onClose={() => setResch(null)} onDone={() => st.reload(true)} />}
      {creating && <CreateMatchModal tournamentId={current.id} onClose={() => setCreating(false)} onDone={() => st.reload(true)} />}
    </>
  );
}

function ScheduleModal({ tournament, onClose, onDone }: { tournament: any; onClose: () => void; onDone: () => void }) {
  const toast = useToast();
  const s = tournament.settings ?? {};
  const [start, setStart] = useState(tournament.start_date ? `${tournament.start_date}T${s.daily_start_time ?? "09:00"}` : "");
  const [o, setO] = useState({ match_duration_minutes: s.match_duration_minutes ?? 20, half_time_minutes: s.half_time_minutes ?? 5, break_between_matches_minutes: s.break_between_matches_minutes ?? 10,
    min_rest_minutes: s.min_rest_minutes ?? 30, courts: s.courts ?? 1, daily_start_time: s.daily_start_time ?? "09:00", daily_end_time: s.daily_end_time ?? "22:00" });
  const [all, setAll] = useState(false);
  const [busy, setBusy] = useState(false);
  const submit = async (e: FormEvent) => {
    e.preventDefault(); setBusy(true);
    const r = await rpc("generate_schedule", { p_tournament_id: tournament.id, p_start_at: fromLocalInput(start), p_options: o, p_only_unscheduled: !all });
    setBusy(false);
    if (!r.ok) return toast(r.error, "error");
    toast("Calendário gerado. Ajuste horários individuais em Reagendar."); onDone(); onClose();
  };
  const n = (k: keyof typeof o, label: string) => <div className="field"><label htmlFor={k}>{label}</label><input id={k} className="input" type={k.includes("time") ? "time" : "number"} min={0} value={o[k] as any} onChange={(e) => setO({ ...o, [k]: k.includes("time") ? e.target.value : Number(e.target.value) })} /></div>;
  return (
    <Modal title="Gerar calendário" onClose={onClose} wide>
      <form className="stack lg" onSubmit={submit}>
        <div className="field"><label htmlFor="st">Início (horário local da quadra)</label><input id="st" className="input" type="datetime-local" required value={start} onChange={(e) => setStart(e.target.value)} /></div>
        <div className="form-grid">
          {n("match_duration_minutes", "Tempo de jogo (min)")}{n("half_time_minutes", "Intervalo (min)")}{n("break_between_matches_minutes", "Entre jogos (min)")}
          {n("min_rest_minutes", "Descanso mínimo (min)")}{n("courts", "Quadras")}{n("daily_start_time", "Início do dia")}{n("daily_end_time", "Fim do dia")}
        </div>
        <label className="check"><input type="checkbox" checked={all} onChange={(e) => setAll(e.target.checked)} />Refazer também os jogos que já têm horário</label>
        <p className="hint">Os tempos por fase (tempo de tabela, intervalo e espera antes de cada fase) vêm da aba "Partidas e calendário" do campeonato e têm prioridade sobre os valores acima. Jogos já marcados não mudam: o mata-mata continua depois do último jogo dos grupos. Cada time descansa o mínimo configurado.</p>
        <button className="btn" disabled={busy}>{busy ? "Gerando…" : "Gerar"}</button>
      </form>
    </Modal>
  );
}

function RescheduleModal({ m, onClose, onDone }: { m: VMatch; onClose: () => void; onDone: () => void }) {
  const toast = useToast();
  const [at, setAt] = useState(toLocalInput(m.scheduled_at));
  const [venue, setVenue] = useState(m.venue ?? "");
  const [reason, setReason] = useState("");
  const [announce, setAnnounce] = useState(true);
  const submit = async (e: FormEvent) => {
    e.preventDefault();
    const r = await rpc("reschedule_match", { p_match_id: m.id, p_scheduled_at: fromLocalInput(at), p_venue: venue || null, p_reason: reason || null, p_announce: announce });
    if (!r.ok) return toast(r.error, "error");
    toast("Jogo reagendado."); onDone(); onClose();
  };
  return (
    <Modal title={`Reagendar jogo ${m.match_number ?? ""}`} onClose={onClose}>
      <form className="stack" onSubmit={submit}>
        <div className="field"><label htmlFor="ra">Data e hora</label><input id="ra" className="input" type="datetime-local" required value={at} onChange={(e) => setAt(e.target.value)} /></div>
        <div className="field"><label htmlFor="rv">Quadra</label><input id="rv" className="input" value={venue} onChange={(e) => setVenue(e.target.value)} /></div>
        <div className="field"><label htmlFor="rr">Motivo</label><input id="rr" className="input" value={reason} onChange={(e) => setReason(e.target.value)} /></div>
        <label className="check"><input type="checkbox" checked={announce} onChange={(e) => setAnnounce(e.target.checked)} />Publicar aviso de alteração de horário</label>
        <button className="btn">Salvar</button>
      </form>
    </Modal>
  );
}

function CreateMatchModal({ tournamentId, onClose, onDone }: { tournamentId: string; onClose: () => void; onDone: () => void }) {
  const toast = useToast();
  const teams = useLoad(() => q<Team[]>(supabase.from("teams").select("*").eq("tournament_id", tournamentId).order("name")), [tournamentId]);
  const [f, setF] = useState({ home: "", away: "", at: "", venue: "", stage: "league", group: "" });
  const submit = async (e: FormEvent) => {
    e.preventDefault();
    if (f.home === f.away) return toast("Escolha dois times diferentes.", "error");
    const { data: mx } = await supabase.from("matches").select("match_number").eq("tournament_id", tournamentId).order("match_number", { ascending: false }).limit(1);
    const r = await supabase.from("matches").insert({ tournament_id: tournamentId, home_team_id: f.home, away_team_id: f.away, stage: f.stage, group_name: f.group || null,
      scheduled_at: f.at ? fromLocalInput(f.at) : null, venue: f.venue || null, match_number: (mx?.[0]?.match_number ?? 0) + 1 });
    if (r.error) return toast(friendlyError(r.error.message), "error");
    toast("Jogo criado."); onDone(); onClose();
  };
  return (
    <Modal title="Jogo avulso" onClose={onClose}>
      <form className="stack" onSubmit={submit}>
        {(["home", "away"] as const).map((k) => <div key={k} className="field"><label htmlFor={k}>{k === "home" ? "Time da casa" : "Visitante"}</label>
          <select id={k} className="input" required value={f[k]} onChange={(e) => setF({ ...f, [k]: e.target.value })}><option value="">Selecione…</option>{(teams.data ?? []).map((t) => <option key={t.id} value={t.id}>{t.name}</option>)}</select></div>)}
        <div className="form-grid">
          <div className="field"><label htmlFor="cs">Tipo</label><select id="cs" className="input" value={f.stage} onChange={(e) => setF({ ...f, stage: e.target.value })}><option value="league">Pontos corridos</option><option value="group">Grupo</option><option value="knockout">Amistoso / extra</option></select></div>
          <div className="field"><label htmlFor="cg">Grupo</label><input id="cg" className="input" value={f.group} onChange={(e) => setF({ ...f, group: e.target.value.toUpperCase() })} /></div>
        </div>
        <div className="field"><label htmlFor="ca">Data e hora</label><input id="ca" className="input" type="datetime-local" value={f.at} onChange={(e) => setF({ ...f, at: e.target.value })} /></div>
        <div className="field"><label htmlFor="cv">Quadra</label><input id="cv" className="input" value={f.venue} onChange={(e) => setF({ ...f, venue: e.target.value })} /></div>
        <button className="btn">Criar jogo</button>
      </form>
    </Modal>
  );
}

/* ============================ LIVE ENTRY ============================= */
export function LiveMatch() {
  const { id } = useParams();
  const { ctx } = useAuth();
  const admin = isAdmin(ctx);
  const toast = useToast();
  const st = useLoad(async () => {
    const m = await q<VMatch>(supabase.from("v_matches").select("*").eq("id", id!).single());
    const [ev, players, t] = await Promise.all([
      q<VEvent[]>(supabase.from("v_match_events").select("*").eq("match_id", id!).order("minute", { nullsFirst: true }).order("created_at")),
      q<VPlayerStats[]>(supabase.from("v_player_stats").select("*").in("team_id", [m.home_team_id, m.away_team_id].filter(Boolean) as string[]).order("jersey_number")),
      q<any>(supabase.from("tournaments").select("settings").eq("id", m.tournament_id).single()),
    ]);
    return { m, ev, players, settings: t.settings };
  }, [id]);
  useTournamentRealtime(st.data?.m.tournament_id, () => st.reload(true));
  const [eventFor, setEventFor] = useState<{ team: string; type: string } | null>(null);
  const [finalizing, setFinalizing] = useState(false);
  const [quick, setQuick] = useState(false);
  const [reopen, setReopen] = useState(false);
  const [confirmStatus, setConfirmStatus] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);

  const call = async (fn: string, params: Record<string, unknown>, ok: string) => {
    setBusy(true); const r = await rpc(fn, params); setBusy(false);
    toast(r.ok ? ok : r.error, r.ok ? "ok" : "error"); if (r.ok) st.reload(true);
    return r.ok;
  };

  return (
    <Async state={st}>{({ m, ev, players }) => {
      const running = m.status === "live" || m.status === "paused";
      const teamName = (tid: string) => (tid === m.home_team_id ? m.home_team_name : m.away_team_name) ?? "";
      return (
        <div className="stack lg">
          <div className="row between"><Link to="/admin/jogos" className="small">← Jogos</Link><span className="muted small">{fmtDateTime(m.scheduled_at)}{m.venue ? ` · ${m.venue}` : ""}</span></div>
          <div className="scoreboard" style={{ position: "sticky", top: 72, zIndex: 5 }}>
            <div className="row between" style={{ marginBottom: 10 }}><span className="over" style={{ color: "var(--silver)" }}>{m.round_name}{m.match_number ? ` · Jogo ${m.match_number}` : ""}</span><StatusBadge status={m.status} /></div>
            <div className="teams">
              <div className="tm"><TeamLogo url={m.home_team_logo} name={m.home_team_name ?? m.home_source} size={56} ring />{m.home_team_name ?? <span className="tbd">{m.home_source}</span>}</div>
              <div><div className="big num">{m.home_score ?? 0}–{m.away_score ?? 0}</div>{m.home_penalties != null && <div className="muted">pên. {m.home_penalties}–{m.away_penalties}</div>}</div>
              <div className="tm"><TeamLogo url={m.away_team_logo} name={m.away_team_name ?? m.away_source} size={56} ring />{m.away_team_name ?? <span className="tbd">{m.away_source}</span>}</div>
            </div>
          </div>

          {admin && ["scheduled", "postponed", "live", "paused"].includes(m.status) && m.home_team_id && m.away_team_id && (
            <div className="card hl row between">
              <div><b>Jogo já aconteceu?</b><div className="muted small">Lance gols, assistências, cartões e o placar de uma vez, sem iniciar o jogo.</div></div>
              <button className="btn lg" onClick={() => setQuick(true)}>Lançar resultado</button>
            </div>)}
          {quick && <QuickResultModal m={m} players={players} onClose={() => setQuick(false)} onDone={() => { setQuick(false); st.reload(true); }} />}
          {m.status === "scheduled" || m.status === "postponed" ? (
            <div className="grid g2">
              {m.status === "scheduled" && <button className="btn lg" disabled={busy || !m.home_team_id || !m.away_team_id} onClick={() => call("set_match_status", { p_match_id: m.id, p_status: "live" }, "Jogo iniciado.")}>Iniciar jogo</button>}
              {m.status === "postponed" && admin && <button className="btn lg" onClick={() => call("set_match_status", { p_match_id: m.id, p_status: "scheduled" }, "Jogo voltou para agendado.")}>Voltar para agendado</button>}
              {m.status === "scheduled" && <button className="btn secondary lg" onClick={() => setConfirmStatus("postponed")}>Adiar</button>}
              {m.home_team_id && m.away_team_id && <button className="btn secondary lg" onClick={() => setFinalizing(true)}>Lançar resultado direto / W.O.</button>}
              {admin && <button className="btn ghost lg" onClick={() => setConfirmStatus("cancelled")}>Cancelar jogo</button>}
            </div>
          ) : running ? (
            <div className="stack">
              <div className="grid g2">
                <button className="btn lg" disabled={busy} onClick={() => setEventFor({ team: m.home_team_id!, type: "goal" })}>+ Gol {m.home_team_short}</button>
                <button className="btn lg" disabled={busy} onClick={() => setEventFor({ team: m.away_team_id!, type: "goal" })}>+ Gol {m.away_team_short}</button>
                <button className="btn secondary lg" onClick={() => setEventFor({ team: m.home_team_id!, type: "yellow_card" })}>Cartão / outro — {m.home_team_short}</button>
                <button className="btn secondary lg" onClick={() => setEventFor({ team: m.away_team_id!, type: "yellow_card" })}>Cartão / outro — {m.away_team_short}</button>
              </div>
              <div className="grid g2">
                {m.status === "live"
                  ? <button className="btn secondary lg" disabled={busy} onClick={() => call("set_match_status", { p_match_id: m.id, p_status: "paused" }, "Jogo pausado.")}>Pausar / intervalo</button>
                  : <button className="btn secondary lg" disabled={busy} onClick={() => call("set_match_status", { p_match_id: m.id, p_status: "live" }, "Jogo retomado.")}>Retomar</button>}
                <button className="btn lg" style={{ background: "var(--ok)", color: "var(--white)" }} onClick={() => setFinalizing(true)}>Finalizar jogo</button>
              </div>
            </div>
          ) : m.status === "completed" ? (
            <div className="notice row between"><span>Jogo finalizado{m.decided_by === "penalties" ? " nos pênaltis" : m.decided_by === "walkover" ? " por W.O." : ""}. Resultado travado.</span>
              <button className="btn secondary sm" onClick={() => setReopen(true)}>{admin ? "Reabrir jogo" : "Solicitar reabertura"}</button></div>
          ) : <div className="notice bad">Jogo {STATUS_LABEL[m.status].toLowerCase()}.</div>}

          <div className="card"><div className="card-head"><h2>Lances</h2></div>
            <EventList ev={ev} homeId={m.home_team_id} onRemove={running ? async (e) => { await call("remove_match_event", { p_event_id: e.id, p_reason: "Correção pelo operador" }, "Lance removido."); } : undefined} />
          </div>

          {eventFor && <EventModal m={m} team={eventFor.team} teamName={teamName(eventFor.team)} defaultType={eventFor.type} players={players.filter((p) => p.team_id === eventFor.team)}
            onClose={() => setEventFor(null)} onSave={async (type, player, minute, desc, assist) => {
              const ok = await call("add_match_event", { p_match_id: m.id, p_team_id: eventFor.team, p_event_type: type, p_player_id: player || null, p_minute: minute === "" ? null : Number(minute), p_description: desc || null, p_assist_player_id: assist || null }, `${EVENT_LABEL[type]} registrado.`);
              if (ok) setEventFor(null);
            }} />}
          {finalizing && <FinalizeModal m={m} onClose={() => setFinalizing(false)} onDone={() => { setFinalizing(false); st.reload(true); }} />}
          {reopen && <ConfirmDialog title={admin ? "Reabrir jogo" : "Solicitar reabertura"} requireReason confirmLabel={admin ? "Reabrir" : "Enviar pedido"}
            message={admin ? "O resultado volta a ser editável. Classificação e chaveamento são recalculados; se o vencedor já jogou a fase seguinte, reabra aquele jogo primeiro." : "O administrador vai analisar o pedido."}
            onClose={() => setReopen(false)} onConfirm={async (reason) => { await call(admin ? "reopen_match" : "request_match_reopen", { p_match_id: m.id, p_reason: reason }, admin ? "Jogo reaberto." : "Pedido enviado."); setReopen(false); }} />}
          {confirmStatus && <ConfirmDialog title={confirmStatus === "cancelled" ? "Cancelar jogo" : "Adiar jogo"} requireReason destructive={confirmStatus === "cancelled"}
            message="Informe o motivo. Ele fica registrado." onClose={() => setConfirmStatus(null)}
            onConfirm={async (reason) => { await call("set_match_status", { p_match_id: m.id, p_status: confirmStatus, p_reason: reason }, "Status atualizado."); setConfirmStatus(null); }} />}
        </div>
      );
    }}</Async>
  );
}

function EventModal({ m, teamName, defaultType, players, onClose, onSave }: { m: VMatch; team: string; teamName: string; defaultType: string; players: VPlayerStats[]; onClose: () => void; onSave: (type: string, player: string, minute: string, desc: string, assist: string) => void }) {
  const [type, setType] = useState(defaultType);
  const [player, setPlayer] = useState("");
  const [assist, setAssist] = useState("");
  const isGoal = type === "goal" || type === "penalty_goal";
  const [minute, setMinute] = useState(m.status === "live" && m.scheduled_at ? "" : "");
  const [desc, setDesc] = useState("");
  return (
    <Modal title={`${teamName}`} onClose={onClose}>
      <form className="stack" onSubmit={(e) => { e.preventDefault(); onSave(type, player, minute, desc, isGoal ? assist : ""); }}>
        <div className="row">{Object.entries(EVENT_LABEL).map(([k, v]) => <button type="button" key={k} className={`btn sm ${type === k ? "" : "secondary"}`} onClick={() => setType(k)}>{v}</button>)}</div>
        {type === "own_goal" && <p className="hint">Gol contra: escolha o jogador deste time que marcou contra. O gol conta para o adversário.</p>}
        <div className="field"><label htmlFor="ep">Jogador</label>
          <select id="ep" className="input" value={player} onChange={(e) => setPlayer(e.target.value)}><option value="">Não informado</option>
            {players.map((p) => <option key={p.player_id} value={p.player_id}>{p.jersey_number != null ? `#${p.jersey_number} ` : ""}{p.player_name}</option>)}</select></div>
        {isGoal && <div className="field"><label htmlFor="ea">Assistência (opcional)</label>
          <select id="ea" className="input" value={assist} onChange={(e) => setAssist(e.target.value)}><option value="">Sem assistência</option>
            {players.filter((p) => p.player_id !== player).map((p) => <option key={p.player_id} value={p.player_id}>{p.jersey_number != null ? `#${p.jersey_number} ` : ""}{p.player_name}</option>)}</select></div>}
        <div className="form-grid">
          <div className="field"><label htmlFor="em">Minuto</label><input id="em" className="input" type="number" min={0} max={200} inputMode="numeric" value={minute} onChange={(e) => setMinute(e.target.value)} /></div>
          <div className="field"><label htmlFor="ed">Observação</label><input id="ed" className="input" value={desc} onChange={(e) => setDesc(e.target.value)} /></div>
        </div>
        <button className="btn lg">Registrar</button>
      </form>
    </Modal>
  );
}

const QUICK_TYPES: [string, string][] = [["goal", "Gol"], ["penalty_goal", "Gol de pênalti"], ["own_goal", "Gol contra"], ["yellow_card", "Cartão amarelo"], ["red_card", "Cartão vermelho"]];
type QuickRow = { k: number; team: string; type: string; player: string; assist: string };

function QuickResultModal({ m, players, onClose, onDone }: { m: VMatch; players: VPlayerStats[]; onClose: () => void; onDone: () => void }) {
  const toast = useToast();
  const [rows, setRows] = useState<QuickRow[]>([]);
  const [h, setH] = useState<string | null>(null);
  const [a, setA] = useState<string | null>(null);
  const [ph, setPh] = useState("");
  const [pa, setPa] = useState("");
  const [busy, setBusy] = useState(false);
  const home = m.home_team_id!, away = m.away_team_id!;
  const isGoal = (t: string) => t === "goal" || t === "penalty_goal";
  const goalsFor = (team: string) => rows.filter((r) => (isGoal(r.type) && r.team === team) || (r.type === "own_goal" && r.team !== team)).length;
  const hs = h ?? String(goalsFor(home));
  const as = a ?? String(goalsFor(away));
  const tied = m.stage === "knockout" && hs === as;
  const add = (team: string, type: string) => setRows((r) => [...r, { k: Date.now() + Math.random(), team, type, player: "", assist: "" }]);
  const upd = (k: number, patch: Partial<QuickRow>) => setRows((r) => r.map((x) => (x.k === k ? { ...x, ...patch } : x)));
  const name = (t: string) => (t === home ? m.home_team_name : m.away_team_name) ?? "";
  const teamPlayers = (t: string) => players.filter((p) => p.team_id === t);
  const label = (p: VPlayerStats) => `${p.jersey_number != null ? `#${p.jersey_number} ` : ""}${p.player_name}`;
  const submit = async (e: FormEvent) => {
    e.preventDefault(); setBusy(true);
    const r = await rpc("record_match_result", {
      p_match_id: m.id,
      p_events: rows.map((x) => ({ team_id: x.team, type: x.type, player_id: x.player || null, assist_player_id: isGoal(x.type) ? x.assist || null : null })),
      p_home_score: Number(hs), p_away_score: Number(as),
      p_home_penalties: tied ? Number(ph) : null, p_away_penalties: tied ? Number(pa) : null,
    });
    setBusy(false);
    if (!r.ok) return toast(r.error, "error");
    toast("Resultado lançado. Classificação, artilharia e cartões atualizados."); onDone();
  };
  const side = (team: string) => (
    <div className="stack" style={{ gap: 8 }}>
      <b>{name(team)}</b>
      <div className="row" style={{ gap: 6 }}>
        <button type="button" className="btn sm" onClick={() => add(team, "goal")}>+ Gol</button>
        <button type="button" className="btn secondary sm" onClick={() => add(team, "yellow_card")}>+ Amarelo</button>
        <button type="button" className="btn secondary sm" onClick={() => add(team, "red_card")}>+ Vermelho</button>
      </div>
      {rows.filter((x) => x.team === team).map((x) => (
        <div key={x.k} className="card stack" style={{ gap: 6, padding: 10 }}>
          <div className="row between" style={{ gap: 6 }}>
            <select className="input" aria-label="Tipo" value={x.type} onChange={(e) => upd(x.k, { type: e.target.value })}>{QUICK_TYPES.map(([k, l]) => <option key={k} value={k}>{l}</option>)}</select>
            <button type="button" className="btn ghost sm" aria-label="Remover" onClick={() => setRows((r) => r.filter((y) => y.k !== x.k))}>Remover</button>
          </div>
          <select className="input" aria-label="Jogador" value={x.player} onChange={(e) => upd(x.k, { player: e.target.value })}>
            <option value="">Jogador (não informado)</option>{teamPlayers(team).map((p) => <option key={p.player_id} value={p.player_id}>{label(p)}</option>)}</select>
          {isGoal(x.type) && <select className="input" aria-label="Assistência" value={x.assist} onChange={(e) => upd(x.k, { assist: e.target.value })}>
            <option value="">Sem assistência</option>{teamPlayers(team).filter((p) => p.player_id !== x.player).map((p) => <option key={p.player_id} value={p.player_id}>{label(p)}</option>)}</select>}
        </div>))}
    </div>
  );
  return (
    <Modal title={`Lançar resultado — Jogo ${m.match_number ?? ""}`} onClose={onClose}>
      <form className="stack lg" onSubmit={submit}>
        <p className="muted">Adicione cada gol e cada cartão com o jogador. O placar é somado sozinho pelos gols (dá para ajustar). Gol contra: lance no time do jogador que fez contra.</p>
        <div className="grid g2">{side(home)}{side(away)}</div>
        <div className="form-grid">
          <div className="field"><label htmlFor="qh">Placar {m.home_team_name}</label><input id="qh" className="input" type="number" min={0} inputMode="numeric" value={hs} onChange={(e) => setH(e.target.value)} /></div>
          <div className="field"><label htmlFor="qa">Placar {m.away_team_name}</label><input id="qa" className="input" type="number" min={0} inputMode="numeric" value={as} onChange={(e) => setA(e.target.value)} /></div>
        </div>
        {tied && <div className="form-grid">
          <div className="field"><label htmlFor="qph">Pênaltis {m.home_team_short}</label><input id="qph" className="input" type="number" min={0} required value={ph} onChange={(e) => setPh(e.target.value)} /></div>
          <div className="field"><label htmlFor="qpa">Pênaltis {m.away_team_short}</label><input id="qpa" className="input" type="number" min={0} required value={pa} onChange={(e) => setPa(e.target.value)} /></div>
        </div>}
        <button className="btn lg" disabled={busy}>{busy ? "Salvando…" : `Salvar resultado ${hs} x ${as}`}</button>
      </form>
    </Modal>
  );
}

function FinalizeModal({ m, onClose, onDone }: { m: VMatch; onClose: () => void; onDone: () => void }) {
  const toast = useToast();
  const [h, setH] = useState(String(m.home_score ?? 0));
  const [a, setA] = useState(String(m.away_score ?? 0));
  const [ph, setPh] = useState("");
  const [pa, setPa] = useState("");
  const [mode, setMode] = useState<"regular" | "walkover">("regular");
  const [wo, setWo] = useState("");
  const [notes, setNotes] = useState("");
  const [busy, setBusy] = useState(false);
  const tied = mode === "regular" && h === a && m.stage === "knockout";
  const submit = async (e: FormEvent) => {
    e.preventDefault(); setBusy(true);
    const params: any = { p_match_id: m.id, p_notes: notes || null };
    if (mode === "walkover") { params.p_decided_by = "walkover"; params.p_winner_team_id = wo; }
    else { params.p_home_score = Number(h); params.p_away_score = Number(a); if (tied) { params.p_home_penalties = Number(ph); params.p_away_penalties = Number(pa); } }
    const r = await rpc("finalize_match", params);
    setBusy(false);
    if (!r.ok) return toast(r.error, "error");
    toast("Jogo finalizado. Classificação e chaveamento atualizados."); onDone();
  };
  return (
    <Modal title="Finalizar jogo" onClose={onClose}>
      <form className="stack lg" onSubmit={submit}>
        <div className="tabs"><button type="button" className={mode === "regular" ? "active" : ""} onClick={() => setMode("regular")}>Placar</button><button type="button" className={mode === "walkover" ? "active" : ""} onClick={() => setMode("walkover")}>W.O.</button></div>
        {mode === "regular" ? <>
          <div className="form-grid">
            <div className="field"><label htmlFor="fh">{m.home_team_name}</label><input id="fh" className="input" type="number" min={0} inputMode="numeric" value={h} onChange={(e) => setH(e.target.value)} /></div>
            <div className="field"><label htmlFor="fa">{m.away_team_name}</label><input id="fa" className="input" type="number" min={0} inputMode="numeric" value={a} onChange={(e) => setA(e.target.value)} /></div>
          </div>
          {tied && <div className="stack"><div className="notice">Empate no mata-mata: informe a disputa de pênaltis.</div>
            <div className="form-grid">
              <div className="field"><label htmlFor="ph">Pênaltis {m.home_team_short}</label><input id="ph" className="input" type="number" min={0} required value={ph} onChange={(e) => setPh(e.target.value)} /></div>
              <div className="field"><label htmlFor="pa">Pênaltis {m.away_team_short}</label><input id="pa" className="input" type="number" min={0} required value={pa} onChange={(e) => setPa(e.target.value)} /></div>
            </div></div>}
        </> : (
          <div className="field"><label htmlFor="wo">Vencedor por W.O.</label><select id="wo" className="input" required value={wo} onChange={(e) => setWo(e.target.value)}><option value="">Selecione…</option><option value={m.home_team_id!}>{m.home_team_name}</option><option value={m.away_team_id!}>{m.away_team_name}</option></select></div>
        )}
        <div className="field"><label htmlFor="fn">Observações</label><input id="fn" className="input" value={notes} onChange={(e) => setNotes(e.target.value)} /></div>
        <p className="hint">Depois de finalizado, o resultado fica travado. Só um administrador pode reabrir, informando o motivo.</p>
        <button className="btn lg" disabled={busy}>{busy ? "Finalizando…" : "Confirmar resultado"}</button>
      </form>
    </Modal>
  );
}

/* ========================= STANDINGS (admin) ========================= */
export function StandingsAdmin() {
  const { current } = useTournament();
  const { ctx } = useAuth();
  const toast = useToast();
  const tid = current?.id;
  const st = useLoad(async () => {
    if (!tid) return null;
    const [rows, ties] = await Promise.all([loadStandings(tid), rpc<any[]>("get_unresolved_ties", { p_tournament_id: tid })]);
    return { rows, ties: ties.ok ? ties.data : [] };
  }, [tid]);
  useTournamentRealtime(tid, () => st.reload(true));
  const [lot, setLot] = useState<any>(null);
  if (!current) return <Empty title="Crie um campeonato primeiro" />;
  return (
    <>
      <PageHead over={`Edição ${current.edition}`} title="Classificação" actions={<button className="btn secondary" onClick={async () => { const r = await rpc("recalculate_standings", { p_tournament_id: current.id }); toast(r.ok ? "Classificação recalculada." : r.error, r.ok ? "ok" : "error"); st.reload(true); }}>Recalcular</button>} />
      <Async state={st}>{(d) => d && <>
        {d.ties.length > 0 && <div className="notice stack">
          <b>Empates sem critério de desempate restante</b>
          {d.ties.map((t: any, i: number) => <div key={i} className="row between"><span>{t.group_name ? `Grupo ${t.group_name}: ` : ""}{t.team_names.join(", ")}</span>
            {isAdmin(ctx) && <button className="btn sm secondary" onClick={() => setLot(t)}>Registrar sorteio</button>}</div>)}
        </div>}
        <div className="stack lg">{groupBy(d.rows, (r) => r.group_name ?? "").map(([g, rs]) => <div key={g} className="section">{g && <h2>Grupo {g}</h2>}<StandingsTable rows={rs} qualify={current.format.startsWith("groups") ? current.settings?.groups?.qualifiers_per_group ?? 2 : 0} /></div>)}</div>
      </>}</Async>
      {lot && <LotModal tie={lot} tournamentId={current.id} onClose={() => setLot(null)} onDone={() => st.reload(true)} />}
    </>
  );
}
function LotModal({ tie, tournamentId, onClose, onDone }: { tie: any; tournamentId: string; onClose: () => void; onDone: () => void }) {
  const toast = useToast();
  const [order, setOrder] = useState<number[]>(tie.team_ids.map((_: string, i: number) => i));
  const [reason, setReason] = useState("");
  const move = (i: number, d: number) => { const a = [...order]; const j = i + d; if (j < 0 || j >= a.length) return; [a[i], a[j]] = [a[j], a[i]]; setOrder(a); };
  return (
    <Modal title="Resultado do sorteio de desempate" onClose={onClose}>
      <p className="muted">Ordene do melhor para o pior colocado conforme o sorteio realizado.</p>
      {order.map((idx, i) => <div key={idx} className="row nowrap card" style={{ padding: "8px 12px" }}><b className="gold" style={{ width: 20 }}>{i + 1}</b><span className="grow">{tie.team_names[idx]}</span>
        <button className="btn ghost sm" onClick={() => move(i, -1)}>↑</button><button className="btn ghost sm" onClick={() => move(i, 1)}>↓</button></div>)}
      <div className="field"><label htmlFor="lr">Motivo / como foi feito o sorteio</label><input id="lr" className="input" value={reason} onChange={(e) => setReason(e.target.value)} /></div>
      <button className="btn" disabled={reason.trim().length < 5} onClick={async () => {
        const r = await rpc("set_draw_lot_order", { p_tournament_id: tournamentId, p_team_ids: order.map((i) => tie.team_ids[i]), p_reason: reason });
        toast(r.ok ? "Sorteio de desempate registrado." : r.error, r.ok ? "ok" : "error"); if (r.ok) { onDone(); onClose(); }
      }}>Salvar</button>
    </Modal>
  );
}
