import { useEffect, useState } from "react";
import { Link, useParams } from "react-router-dom";
import { supabase } from "../../lib/supabase";
import { q, useLoad, useTournamentRealtime } from "../../lib/hooks";
import { useTournament } from "../../lib/tournament";
import { isStaff, useAuth } from "../../lib/auth";
import type { Announcement, Team, VEvent, VMatch, VPlayerStats, VScorer, VStanding } from "../../lib/types";
import { CATEGORY_LABEL, EVENT_LABEL, fmtDate, fmtDateTime, FORMAT_LABEL, POSITION_LABEL, relative, TOURNAMENT_STATUS, usd } from "../../lib/format";
import { Async, Bracket, Empty, Loading, Markdown, MatchCard, StandingsTable, StatCard, StatusBadge, TeamLogo } from "../../components/ui";
import { PageHead } from "../../components/layouts";
import { DrawReveal } from "../../components/DrawReveal";
import { Terms, TermsView } from "../../components/Terms";
import { rpc } from "../../lib/rpc";

/* shared loaders ------------------------------------------------------ */
export const loadMatches = (tid: string) => q<VMatch[]>(supabase.from("v_matches").select("*").eq("tournament_id", tid)
  .order("scheduled_at", { ascending: true, nullsFirst: false }).order("match_number"));
export const loadStandings = (tid: string) => q<VStanding[]>(supabase.from("v_standings").select("*").eq("tournament_id", tid)
  .order("group_name", { nullsFirst: true }).order("position"));
export const loadScorers = (tid: string, limit = 100) => q<VScorer[]>(supabase.from("v_top_scorers").select("*").eq("tournament_id", tid)
  .order("rank").order("player_name").limit(limit));

/** Teams stay secret until the draw is published (or the tournament is live). RLS enforces it; this only adapts the screens. */
export async function loadTeamsRevealed(t: { id: string; status: string }): Promise<boolean> {
  if (["live", "completed", "archived"].includes(t.status)) return true;
  const { count } = await supabase.from("draws").select("id", { count: "exact", head: true }).eq("tournament_id", t.id).eq("status", "published");
  return (count ?? 0) > 0;
}
const StaffPreview = () => <div className="notice">Só a organização está vendo os times agora. O público e os outros capitães veem quando o sorteio for publicado.</div>;
const Secret = () => <Empty title="Times revelados no sorteio" message="Os times participantes aparecem aqui quando o sorteio dos grupos for realizado ao vivo." />;

function NoTournament() {
  const { loading } = useTournament();
  if (loading) return <Loading />;
  return <Empty title="Nenhuma edição publicada" message="Assim que a organização publicar o campeonato, tudo aparece aqui." />;
}

export function groupBy<T>(rows: T[], key: (r: T) => string) {
  const m = new Map<string, T[]>();
  for (const r of rows) { const k = key(r); m.set(k, [...(m.get(k) ?? []), r]); }
  return [...m.entries()];
}

/* HOME ---------------------------------------------------------------- */
export function Home() {
  const { current } = useTournament();
  const { ctx } = useAuth();
  const staff = isStaff(ctx);
  const tid = current?.id;
  const data = useLoad(async () => {
    if (!tid) return null;
    const revealed = await loadTeamsRevealed(current!);
    const [matches, standings, scorers, ann, stats, teams] = await Promise.all([
      loadMatches(tid), loadStandings(tid), loadScorers(tid, 5),
      q<Announcement[]>(supabase.from("announcements").select("*").eq("tournament_id", tid).eq("published", true).order("pinned", { ascending: false }).order("published_at", { ascending: false }).limit(4)),
      q<any>(supabase.from("v_tournament_stats").select("*").eq("tournament_id", tid).maybeSingle()),
      q<Team[]>(supabase.from("teams").select("*").eq("tournament_id", tid).neq("status", "withdrawn").order("name")),
    ]);
    return { matches, standings, scorers, ann, stats, teams, revealed };
  }, [tid, current?.status, staff]);
  useTournamentRealtime(tid, () => data.reload(true));
  if (!current) return <NoTournament />;
  const d = data.data;
  const live = d?.matches.filter((m) => m.status === "live" || m.status === "paused") ?? [];
  const next = d?.matches.filter((m) => m.status === "scheduled" || m.status === "postponed").slice(0, 4) ?? [];
  const last = d ? [...d.matches].filter((m) => m.status === "completed").sort((a, b) => (b.finalized_at ?? "").localeCompare(a.finalized_at ?? "")).slice(0, 4) : [];
  const ko = d?.matches.filter((m) => m.stage === "knockout") ?? [];
  return (
    <>
      <section className="hero">
        <img className="logo" src={current.logo_url || "./logo-512.png"} alt="Kings of the Court" />
        <div className="stack" style={{ gap: 8, minWidth: 0 }}>
          <span className="over">Edição {current.edition}{current.venue ? ` · ${current.venue}` : ""}</span>
          <h1>{current.name}</h1>
          <span className="muted" style={{ letterSpacing: ".28em", fontFamily: "var(--display)", textTransform: "uppercase", fontSize: 12 }}>The battle for the crown</span>
          <div className="row" style={{ gap: 8 }}>
            <span className="badge gold">{TOURNAMENT_STATUS[current.status]}</span>
            {current.settings?.modality && <span className="badge gold">Futebol {current.settings.modality}</span>}
            <span className="badge">{FORMAT_LABEL[current.format]}</span>
            {current.registration_fee != null && <span className="badge">Inscrição {usd(current.registration_fee)} por equipe</span>}
            {current.settings?.prize_amount != null && <span className="badge gold">Premiação {usd(current.settings.prize_amount)}</span>}
            {current.start_date && <span className="badge">{fmtDate(current.start_date)}{current.end_date && current.end_date !== current.start_date ? ` a ${fmtDate(current.end_date)}` : ""}</span>}
          </div>
        </div>
        {d?.stats && (d.revealed || staff) && (
          <div className="facts num">
            <div><b>{d.stats.teams}</b><span className="muted">times</span></div>
            <div><b>{d.stats.completed_matches}/{d.stats.total_matches}</b><span className="muted">jogos</span></div>
            <div><b>{d.stats.total_goals}</b><span className="muted">gols</span></div>
          </div>
        )}
      </section>

      {current.champion_team_id && (
        <Link to="/campeao" className="card hl row" style={{ color: "inherit" }}>
          <span className="over">Campeão</span>
          <TeamLogo url={d?.teams.find((t) => t.id === current.champion_team_id)?.logo_url} name={d?.teams.find((t) => t.id === current.champion_team_id)?.name} size={40} ring />
          <h2 className="gold">{d?.teams.find((t) => t.id === current.champion_team_id)?.name}</h2>
          <span className="muted" style={{ marginLeft: "auto" }}>Ver página do campeão →</span>
        </Link>
      )}

      {data.loading && !d ? <Loading /> : d && (
        <div className="main-side">
          <div className="stack lg">
            {live.length > 0 && <div className="section"><div className="card-head"><h2>Ao vivo</h2></div><div className="grid g2">{live.map((m) => <MatchCard key={m.id} m={m} to={`/jogo/${m.id}`} />)}</div></div>}
            <div className="section">
              <div className="card-head"><h2>Próximos jogos</h2><Link to="/jogos">Todos os jogos</Link></div>
              {next.length ? <div className="grid g2">{next.map((m) => <MatchCard key={m.id} m={m} to={`/jogo/${m.id}`} />)}</div> : <p className="muted">Nenhum jogo agendado.</p>}
            </div>
            <div className="section">
              <div className="card-head"><h2>Últimos resultados</h2></div>
              {last.length ? <div className="grid g2">{last.map((m) => <MatchCard key={m.id} m={m} to={`/jogo/${m.id}`} />)}</div> : <p className="muted">Os resultados aparecem aqui em tempo real.</p>}
            </div>
            {ko.length > 0 && <div className="section"><div className="card-head"><h2>Chaveamento</h2><Link to="/chaveamento">Abrir</Link></div><Bracket matches={ko} linkTo={(id) => `/jogo/${id}`} /></div>}
          </div>
          <div className="stack lg">
            <div className="section">
              <div className="card-head"><h2>Classificação</h2><Link to="/classificacao">Completa</Link></div>
              <StandingsTable rows={d.standings.filter((s) => !s.group_name).slice(0, 8).length ? d.standings.filter((s) => !s.group_name).slice(0, 8) : d.standings.slice(0, 8)} compact teamLink={(id) => `/time/${id}`} />
            </div>
            <div className="section">
              <div className="card-head"><h2>Artilharia</h2><Link to="/artilharia">Ranking</Link></div>
              <ScorerList rows={d.scorers} />
            </div>
            {d.ann.length > 0 && <div className="section"><div className="card-head"><h2>Avisos</h2></div>{d.ann.map((a) => <AnnouncementCard key={a.id} a={a} />)}</div>}
            {(d.revealed || staff) && <div className="section">
              <div className="card-head"><h2>Times</h2><Link to="/times">Todos</Link></div>
              {!d.revealed && <StaffPreview />}
              <div className="row" style={{ gap: 10 }}>{d.teams.map((t) => <Link key={t.id} to={`/time/${t.id}`} title={t.name}><TeamLogo url={t.logo_url} name={t.name} size={44} /></Link>)}</div>
            </div>}
          </div>
        </div>
      )}
    </>
  );
}

export function AnnouncementCard({ a }: { a: Announcement }) {
  const color = a.category === "schedule_change" || a.category === "final" ? "var(--gold)" : a.category === "rules" ? "var(--blue)" : "var(--line)";
  return (
    <div className="card" style={{ borderLeft: `3px solid ${color}` }}>
      <div className="row between"><span className="over" style={{ color: "var(--silver)" }}>{CATEGORY_LABEL[a.category]}{a.pinned ? " · fixado" : ""}</span><span className="muted small">{relative(a.published_at ?? a.created_at)}</span></div>
      <h3 style={{ margin: "6px 0" }}>{a.title}</h3>
      <p className="muted" style={{ whiteSpace: "pre-wrap" }}>{a.content}</p>
    </div>
  );
}

export function ScorerList({ rows }: { rows: VScorer[] }) {
  if (!rows.length) return <p className="muted">Nenhum gol registrado ainda.</p>;
  return (
    <div className="stack" style={{ gap: 0 }}>
      {rows.map((s) => (
        <div key={s.player_id + s.team_id} className="row nowrap" style={{ padding: "8px 0", borderTop: "1px solid var(--line)" }}>
          <span className="muted num" style={{ width: 22 }}>{s.rank}</span>
          <TeamLogo url={s.player_photo ?? s.team_logo} name={s.player_name} size={30} />
          <div className="grow"><div className="ellipsis" style={{ fontWeight: 600 }}>{s.player_name}</div><div className="muted small ellipsis">{s.team_name}{s.jersey_number != null ? ` · #${s.jersey_number}` : ""}</div></div>
          <b className="gold" style={{ fontFamily: "var(--display)", fontSize: 22 }}>{s.goals}</b>
        </div>
      ))}
    </div>
  );
}

/* MATCHES ------------------------------------------------------------- */
export function MatchesPage({ teamId, base = "" }: { teamId?: string; base?: string }) {
  const { current } = useTournament();
  const tid = current?.id;
  const st = useLoad(() => (tid ? loadMatches(tid) : Promise.resolve([])), [tid]);
  useTournamentRealtime(tid, () => st.reload(true));
  const [filter, setFilter] = useState("all");
  if (!current) return <NoTournament />;
  const rows = (st.data ?? []).filter((m) => !teamId || m.home_team_id === teamId || m.away_team_id === teamId)
    .filter((m) => filter === "all" || (filter === "open" ? m.status !== "completed" && m.status !== "cancelled" : m.status === "completed"));
  return (
    <>
      <PageHead over={`Edição ${current.edition}`} title={teamId ? "Meus jogos" : "Jogos"} actions={
        <div className="tabs">{[["all", "Todos"], ["open", "A jogar"], ["done", "Resultados"]].map(([k, l]) => <button key={k} className={filter === k ? "active" : ""} onClick={() => setFilter(k)}>{l}</button>)}</div>} />
      <Async state={st} empty={<Empty title="Sem jogos" message="Os jogos aparecem depois do sorteio." />}>
        {() => rows.length ? (
          <div className="stack lg">
            {groupBy(rows, (m) => m.scheduled_at ? fmtDate(m.scheduled_at) : "Data a definir").map(([day, ms]) => (
              <div key={day} className="section"><h3 className="muted">{day}</h3><div className="grid g3">{ms.map((m) => <MatchCard key={m.id} m={m} to={`${base}/jogo/${m.id}`} />)}</div></div>
            ))}
          </div>
        ) : <Empty title="Nenhum jogo neste filtro" />}
      </Async>
    </>
  );
}

export function MatchPage() {
  const { id } = useParams();
  const st = useLoad(async () => {
    const [m, ev] = await Promise.all([
      q<VMatch>(supabase.from("v_matches").select("*").eq("id", id!).single()),
      q<VEvent[]>(supabase.from("v_match_events").select("*").eq("match_id", id!).order("minute", { nullsFirst: true }).order("created_at")),
    ]);
    return { m, ev };
  }, [id]);
  useTournamentRealtime(st.data?.m.tournament_id, () => st.reload(true));
  return (
    <Async state={st}>
      {({ m, ev }) => <MatchView m={m} ev={ev} />}
    </Async>
  );
}

export function MatchView({ m, ev }: { m: VMatch; ev: VEvent[] }) {
  return (
    <div className="stack lg">
      <div className="scoreboard">
        <div className="row between" style={{ marginBottom: 12 }}>
          <span className="over" style={{ color: "var(--silver)" }}>{[m.round_name, m.group_name && `Grupo ${m.group_name}`, m.match_number && `Jogo ${m.match_number}`].filter(Boolean).join(" · ")}</span>
          <StatusBadge status={m.status} />
        </div>
        <div className="teams">
          <div className="tm"><TeamLogo url={m.home_team_logo} name={m.home_team_name ?? m.home_source} size={64} ring={m.winner_team_id === m.home_team_id && !!m.winner_team_id} />
            {m.home_team_id ? <Link to={`/time/${m.home_team_id}`} style={{ color: "inherit" }}>{m.home_team_name}</Link> : <span className="tbd">{m.home_source ?? "A definir"}</span>}</div>
          <div>
            <div className="big num">{m.home_score ?? "–"}<span className="muted"> : </span>{m.away_score ?? "–"}</div>
            {m.home_penalties != null && <div className="muted">Pênaltis {m.home_penalties} x {m.away_penalties}</div>}
            {m.decided_by === "walkover" && <div className="muted">W.O.</div>}
          </div>
          <div className="tm"><TeamLogo url={m.away_team_logo} name={m.away_team_name ?? m.away_source} size={64} ring={m.winner_team_id === m.away_team_id && !!m.winner_team_id} />
            {m.away_team_id ? <Link to={`/time/${m.away_team_id}`} style={{ color: "inherit" }}>{m.away_team_name}</Link> : <span className="tbd">{m.away_source ?? "A definir"}</span>}</div>
        </div>
        <div className="row" style={{ justifyContent: "center", marginTop: 12 }}><span className="muted">{fmtDateTime(m.scheduled_at)}{m.venue ? ` · ${m.venue}` : ""}</span></div>
      </div>
      <div className="card">
        <div className="card-head"><h2>Lances</h2></div>
        <EventList ev={ev} homeId={m.home_team_id} />
        {m.notes && <p className="muted" style={{ marginTop: 12 }}>Obs.: {m.notes}</p>}
      </div>
    </div>
  );
}

export function EventList({ ev, homeId, onRemove }: { ev: VEvent[]; homeId: string | null; onRemove?: (e: VEvent) => void }) {
  if (!ev.length) return <p className="muted">Nenhum lance registrado.</p>;
  return (
    <div>
      {ev.map((e) => (
        <div key={e.id} className="ev">
          <span className="m num">{e.minute != null ? `${e.minute}'` : "—"}</span>
          {e.event_type.includes("card") ? <i className={`ico-card${e.event_type === "red_card" ? " red" : ""}`} /> : e.event_type.includes("goal") ? <i className="ico-ball" /> : <i />}
          <span className="ellipsis">{e.player_name ?? "Jogador não informado"}{e.jersey_number != null ? ` #${e.jersey_number}` : ""} <span className="muted">· {e.team_short}{e.team_id === homeId ? " (casa)" : ""}</span>
            {e.assist_player_name && <span className="muted small"> · assist. {e.assist_player_name}{e.assist_jersey_number != null ? ` #${e.assist_jersey_number}` : ""}</span>}</span>
          <span className="row nowrap" style={{ gap: 8 }}><span className="muted small">{EVENT_LABEL[e.event_type]}</span>
            {onRemove && <button className="btn ghost sm" onClick={() => onRemove(e)} aria-label="Remover lance">✕</button>}</span>
        </div>
      ))}
    </div>
  );
}

/* STANDINGS ------------------------------------------------------------ */
const TB_LABEL: Record<string, string> = { points: "Pontos", wins: "Vitórias", goal_difference: "Saldo de gols", goals_for: "Gols marcados", goals_against: "Menos gols sofridos", head_to_head: "Confronto direto", head_to_head_goal_difference: "Saldo no confronto direto", fair_play: "Disciplina (cartões)", red_cards: "Menos cartões vermelhos", yellow_cards: "Menos cartões amarelos", draw_lot: "Sorteio" };
export function StandingsPage() {
  const { current } = useTournament();
  const tid = current?.id;
  const st = useLoad(() => (tid ? loadStandings(tid) : Promise.resolve([])), [tid]);
  useTournamentRealtime(tid, () => st.reload(true));
  if (!current) return <NoTournament />;
  const q2 = Number(current.settings?.groups?.qualifiers_per_group ?? 2);
  const tb: string[] = current.settings?.tiebreakers ?? ["points", "wins", "goal_difference", "goals_for", "head_to_head", "fair_play", "draw_lot"];
  const pts = current.settings?.points ?? { win: 3, draw: 1, loss: 0 };
  return (
    <>
      <PageHead over={`Edição ${current.edition}`} title="Classificação" />
      {current.format === "knockout" && <div className="notice">Campeonato em mata-mata: esta é a tabela geral de desempenho, considerando todos os jogos.</div>}
      <Async state={st} empty={<Empty title="Classificação vazia" message="A tabela aparece depois do sorteio." />}>
        {(rows) => <div className="stack lg">{groupBy(rows, (r) => r.group_name ?? "").map(([g, rs]) => (
          <div key={g} className="section">{g && <h2>Grupo {g}</h2>}<StandingsTable rows={rs} qualify={current.format.startsWith("groups") ? q2 : 0} teamLink={(id) => `/time/${id}`} /></div>
        ))}</div>}
      </Async>
      <div className="card">
        <h3>Critérios</h3>
        <p className="muted" style={{ marginTop: 6 }}>Vitória {pts.win} pts · Empate {pts.draw} pt · Derrota {pts.loss}. Desempate, nesta ordem: {tb.map((t) => TB_LABEL[t] ?? t).join(" → ")}.</p>
      </div>
    </>
  );
}

/* BRACKET -------------------------------------------------------------- */
export function BracketPage() {
  const { current } = useTournament();
  const tid = current?.id;
  const st = useLoad(() => (tid ? loadMatches(tid) : Promise.resolve([])), [tid]);
  useTournamentRealtime(tid, () => st.reload(true));
  if (!current) return <NoTournament />;
  return (
    <>
      <PageHead over={`Edição ${current.edition}`} title="Chaveamento" />
      <Async state={st}>{(ms) => <Bracket matches={ms.filter((m) => m.stage === "knockout")} linkTo={(id) => `/jogo/${id}`} />}</Async>
    </>
  );
}

/* TOP SCORERS ---------------------------------------------------------- */
export function ScorersPage() {
  const { current } = useTournament();
  const tid = current?.id;
  const [tab, setTab] = useState<"goals" | "assists">("goals");
  const st = useLoad(async () => {
    if (!tid) return { goals: [] as VScorer[], assists: [] as any[] };
    const [goals, assists] = await Promise.all([
      loadScorers(tid),
      q<any[]>(supabase.from("v_top_assists").select("*").eq("tournament_id", tid).order("rank").order("player_name").limit(100)),
    ]);
    return { goals, assists };
  }, [tid]);
  useTournamentRealtime(tid, () => st.reload(true));
  if (!current) return <NoTournament />;
  return (
    <>
      <PageHead over={`Edição ${current.edition}`} title={tab === "goals" ? "Artilharia" : "Assistências"} actions={
        <div className="tabs"><button className={tab === "goals" ? "active" : ""} onClick={() => setTab("goals")}>Gols</button><button className={tab === "assists" ? "active" : ""} onClick={() => setTab("assists")}>Assistências</button></div>} />
      <Async state={st}>
        {(d) => {
          const rows: any[] = tab === "goals" ? d.goals : d.assists;
          if (!rows.length) return <Empty title={tab === "goals" ? "Nenhum gol ainda" : "Nenhuma assistência ainda"} />;
          return (
            <div className="table-wrap"><table>
              <thead><tr><th className="c">#</th><th>Jogador</th><th>Time</th><th className="c">{tab === "goals" ? "Gols" : "Assist."}</th>{tab === "goals" && <th className="c">Pênaltis</th>}</tr></thead>
              <tbody>{rows.map((s) => (
                <tr key={s.player_id + s.team_id} className={s.rank === 1 ? "leader" : ""}>
                  <td className="c">{s.rank}</td>
                  <td><div className="row nowrap" style={{ gap: 8 }}><TeamLogo url={s.player_photo} name={s.player_name} size={30} /><span className="ellipsis">{s.player_name}{s.jersey_number != null && <span className="muted"> #{s.jersey_number}</span>}</span></div></td>
                  <td><div className="row nowrap" style={{ gap: 8 }}><TeamLogo url={s.team_logo} name={s.team_name} size={22} /><span className="ellipsis">{s.team_name}</span></div></td>
                  <td className="c pts">{tab === "goals" ? s.goals : s.assists}</td>{tab === "goals" && <td className="c muted">{s.penalty_goals}</td>}
                </tr>))}</tbody>
            </table></div>
          );
        }}
      </Async>
    </>
  );
}

/* TEAMS ---------------------------------------------------------------- */
export function TeamsPage() {
  const { current } = useTournament();
  const tid = current?.id;
  const { ctx } = useAuth();
  const staff = isStaff(ctx);
  const [revealed, setRevealed] = useState(true);
  const st = useLoad(async () => {
    if (!current) return [] as Team[];
    const r = await loadTeamsRevealed(current);
    setRevealed(r);
    if (!r && !staff) return null;
    return q<Team[]>(supabase.from("teams").select("*").eq("tournament_id", current.id).neq("status", "withdrawn").order("name"));
  }, [tid, current?.status, staff]);
  if (!current) return <NoTournament />;
  return (
    <>
      <PageHead over={`Edição ${current.edition}`} title="Times" />
      {!revealed && staff && <StaffPreview />}
      <Async state={st} empty={st.data === null ? <Secret /> : <Empty title="Nenhum time inscrito" />}>
        {(teams) => <div className="grid g4">{teams.map((t) => (
          <Link key={t.id} to={`/time/${t.id}`} className="card stack" style={{ alignItems: "center", textAlign: "center", color: "inherit" }}>
            <TeamLogo url={t.logo_url} name={t.name} size={72} ring />
            <h3>{t.name}</h3><span className="muted small">{t.short_name}{t.group_name ? ` · Grupo ${t.group_name}` : ""}</span>
            {t.status === "pending" && <span className="badge paused">Aguardando pagamento</span>}
          </Link>))}</div>}
      </Async>
    </>
  );
}

export function TeamPage({ idOverride }: { idOverride?: string }) {
  const params = useParams();
  const id = idOverride ?? params.id!;
  const st = useLoad(async () => {
    const team = await q<Team>(supabase.from("teams").select("*").eq("id", id).single());
    const [roster, stats, matches, t] = await Promise.all([
      q<VPlayerStats[]>(supabase.from("v_player_stats").select("*").eq("team_id", id).order("jersey_number", { nullsFirst: false })),
      q<any>(supabase.from("v_team_stats").select("*").eq("team_id", id).maybeSingle()),
      q<VMatch[]>(supabase.from("v_matches").select("*").or(`home_team_id.eq.${id},away_team_id.eq.${id}`).order("scheduled_at", { nullsFirst: false })),
      q<any>(supabase.from("tournaments").select("name, edition").eq("id", team.tournament_id).single()),
    ]);
    return { team, roster, stats, matches, t };
  }, [id]);
  useTournamentRealtime(st.data?.team.tournament_id, () => st.reload(true));
  return (
    <Async state={st}>
      {({ team, roster, stats, matches, t }) => (
        <div className="stack lg">
          <div className="hero">
            <TeamLogo url={team.logo_url} name={team.name} size={110} ring />
            <div className="stack" style={{ gap: 6 }}>
              <span className="over">{t.name}</span><h1>{team.name}</h1>
              <span className="muted">{team.short_name}{team.group_name ? ` · Grupo ${team.group_name}` : ""}{stats?.eliminated ? " · Eliminado" : ""}</span>
            </div>
            {stats && <div className="facts num"><div><b>{stats.played}</b><span className="muted">jogos</span></div><div><b>{stats.wins}</b><span className="muted">vitórias</span></div><div><b>{stats.goals_for}</b><span className="muted">gols</span></div><div><b>{stats.efficiency}%</b><span className="muted">aproveit.</span></div></div>}
          </div>
          <div className="main-side">
            <div className="section">
              <h2>Jogos</h2>
              {matches.length ? <div className="grid g2">{matches.map((m) => <MatchCard key={m.id} m={m} to={`/jogo/${m.id}`} />)}</div> : <p className="muted">Sem jogos ainda.</p>}
            </div>
            <div className="section">
              <h2>Elenco</h2>
              <RosterTable rows={roster} />
              {stats && <div className="grid g4">
                <StatCard label="Vitórias / Empates / Derrotas" value={`${stats.wins} / ${stats.draws} / ${stats.losses}`} />
                <StatCard label="Saldo" value={stats.goal_difference} />
                <StatCard label="Cartões (am. / verm.)" value={`${stats.yellow_cards} / ${stats.red_cards}`} />
              </div>}
            </div>
          </div>
        </div>
      )}
    </Async>
  );
}

export function RosterTable({ rows, actions }: { rows: VPlayerStats[]; actions?: (r: VPlayerStats) => JSX.Element }) {
  if (!rows.length) return <p className="muted">Elenco ainda não cadastrado.</p>;
  return (
    <div className="table-wrap"><table>
      <thead><tr><th className="c">Nº</th><th>Jogador</th><th>Posição</th><th className="c">J</th><th className="c">Gols</th><th className="c">Assist.</th><th className="c">CA</th><th className="c">CV</th>{actions && <th />}</tr></thead>
      <tbody>{rows.map((r) => (
        <tr key={r.roster_id}>
          <td className="c gold" style={{ fontFamily: "var(--display)", fontSize: 16 }}>{r.jersey_number ?? "—"}</td>
          <td><div className="row nowrap" style={{ gap: 8 }}><TeamLogo url={r.player_photo} name={r.player_name} size={28} /><span className="ellipsis">{r.player_name}</span>{r.roster_status === "pending" && <span className="badge paused">pendente</span>}</div></td>
          <td className="muted">{r.position ? POSITION_LABEL[r.position] : "—"}</td>
          <td className="c">{r.matches_played}</td><td className="c">{r.goals}</td><td className="c">{r.assists ?? 0}</td><td className="c">{r.yellow_cards}</td><td className="c">{r.red_cards}</td>
          {actions && <td className="r">{actions(r)}</td>}
        </tr>))}</tbody>
    </table></div>
  );
}

/* STATISTICS ----------------------------------------------------------- */
export function StatsPage() {
  const { current } = useTournament();
  const tid = current?.id;
  const st = useLoad(async () => {
    if (!tid) return null;
    const [t, teams, players] = await Promise.all([
      q<any>(supabase.from("v_tournament_stats").select("*").eq("tournament_id", tid).maybeSingle()),
      q<any[]>(supabase.from("v_team_stats").select("*").eq("tournament_id", tid).order("goals_for", { ascending: false })),
      q<VPlayerStats[]>(supabase.from("v_player_stats").select("*").eq("tournament_id", tid).or("goals.gt.0,assists.gt.0,yellow_cards.gt.0,red_cards.gt.0").order("goals", { ascending: false }).limit(30)),
    ]);
    return { t, teams, players };
  }, [tid]);
  useTournamentRealtime(tid, () => st.reload(true));
  if (!current) return <NoTournament />;
  return (
    <>
      <PageHead over={`Edição ${current.edition}`} title="Estatísticas" />
      <Async state={st}>{(d) => d && (
        <div className="stack lg">
          {d.t && <div className="grid g4">
            <StatCard label="Jogos" value={d.t.total_matches} /><StatCard label="Finalizados" value={d.t.completed_matches} />
            <StatCard label="Pendentes" value={d.t.pending_matches} /><StatCard label="Gols" value={d.t.total_goals} hl />
            <StatCard label="Média de gols" value={String(d.t.avg_goals).replace(".", ",")} /><StatCard label="Cartões amarelos" value={d.t.yellow_cards} />
            <StatCard label="Cartões vermelhos" value={d.t.red_cards} />{d.t.total_matches > 0 && <StatCard label="Jogadores" value={d.t.players} />}
          </div>}
          <div className="section"><h2>Times</h2>
            <div className="table-wrap"><table>
              <thead><tr><th>Time</th><th className="c">J</th><th className="c">V</th><th className="c">E</th><th className="c">D</th><th className="c">GP</th><th className="c">GC</th><th className="c">SG</th><th className="c">Aprov.</th></tr></thead>
              <tbody>{d.teams.map((t) => <tr key={t.team_id}><td><div className="row nowrap" style={{ gap: 8 }}><TeamLogo url={t.team_logo} name={t.team_name} size={24} /><Link to={`/time/${t.team_id}`} style={{ color: "inherit" }}>{t.team_name}</Link></div></td>
                <td className="c">{t.played}</td><td className="c">{t.wins}</td><td className="c">{t.draws}</td><td className="c">{t.losses}</td><td className="c">{t.goals_for}</td><td className="c">{t.goals_against}</td><td className="c">{t.goal_difference}</td><td className="c gold">{t.efficiency}%</td></tr>)}</tbody>
            </table></div>
          </div>
          <div className="section"><h2>Jogadores</h2><RosterTable rows={d.players} /></div>
        </div>
      )}</Async>
    </>
  );
}

/* RULES ---------------------------------------------------------------- */
export function RulesPage() {
  const { current } = useTournament();
  const [docUrl, setDocUrl] = useState<string | null>(null);
  const [terms, setTerms] = useState<Terms | null>(null);
  useEffect(() => { if (current) rpc<Terms>("get_terms", { p_slug: current.slug }).then((r) => setTerms(r.ok ? r.data : null)); }, [current?.slug, current?.rules?.content]);
  useEffect(() => {
    const path = current?.rules?.document_path;
    if (!path) { setDocUrl(null); return; }
    supabase.storage.from("documents").createSignedUrl(path, 3600).then(({ data }) => setDocUrl(data?.signedUrl ?? null));
  }, [current?.rules?.document_path]);
  if (!current) return <NoTournament />;
  return (
    <>
      <PageHead over={`Edição ${current.edition}`} title="Regulamento" actions={docUrl ? <a className="btn secondary" href={docUrl} target="_blank" rel="noreferrer">Abrir PDF</a> : undefined} />
      <div className="card">{terms ? <TermsView t={terms} /> : current.rules?.content ? <Markdown text={current.rules.content} /> : <p className="muted">Regulamento ainda não publicado.</p>}</div>
    </>
  );
}

/* CHAMPION ------------------------------------------------------------- */
export function ChampionPage() {
  const { current } = useTournament();
  const tid = current?.id;
  const st = useLoad(() => (tid ? q<any>(supabase.from("v_tournament_champions").select("*").eq("tournament_id", tid).maybeSingle()) : Promise.resolve(null)), [tid]);
  if (!current) return <NoTournament />;
  return (
    <Async state={st}>{(c) => !c?.champion_team_id ? <Empty title="O campeão ainda não foi definido" message="A coroa está em disputa." /> : (
      <div className="stack lg">
        <div className="hero" style={{ justifyContent: "center", textAlign: "center", flexDirection: "column" }}>
          <span className="over">Campeão · Edição {c.edition}</span>
          <TeamLogo url={c.champion_logo} name={c.champion_name} size={140} ring />
          <h1 className="gold" style={{ fontSize: "clamp(32px,6vw,52px)" }}>{c.champion_name}</h1>
          {c.final_home_score != null && <p className="muted">Final: {c.final_home_score} x {c.final_away_score}{c.final_home_penalties != null ? ` (pênaltis ${c.final_home_penalties} x ${c.final_away_penalties})` : ""}</p>}
        </div>
        <div className="grid g4">
          <Award label="Vice-campeão" name={c.runner_up_name} img={c.runner_up_logo} />
          <Award label="Artilheiro" name={c.top_scorer_name} img={c.top_scorer_photo} extra={c.top_scorer_goals ? `${c.top_scorer_goals} gols` : undefined} />
          <Award label="Melhor jogador" name={c.best_player_name} img={c.best_player_photo} />
          <Award label="Melhor goleiro" name={c.best_goalkeeper_name} img={c.best_goalkeeper_photo} />
        </div>
      </div>
    )}</Async>
  );
}
function Award({ label, name, img, extra }: { label: string; name?: string | null; img?: string | null; extra?: string }) {
  return <div className="card stack" style={{ alignItems: "center", textAlign: "center" }}><span className="over">{label}</span><TeamLogo url={img} name={name ?? "?"} size={64} /><h3>{name ?? "A definir"}</h3>{extra && <span className="muted">{extra}</span>}</div>;
}

/* HISTORY -------------------------------------------------------------- */
export function HistoryPage() {
  const st = useLoad(async () => {
    const [eds, players] = await Promise.all([
      q<any[]>(supabase.from("v_tournament_champions").select("*").order("edition", { ascending: false })),
      q<any[]>(supabase.from("v_player_history").select("*").order("goals", { ascending: false }).limit(20)),
    ]);
    return { eds, players };
  }, []);
  return (
    <>
      <PageHead over="Kings of the Court" title="Histórico" />
      <Async state={st}>{({ eds, players }) => (
        <div className="stack lg">
          <div className="table-wrap"><table>
            <thead><tr><th>Edição</th><th className="c">Ano</th><th>Campeão</th><th>Vice</th><th>Artilheiro</th><th className="c">Times</th></tr></thead>
            <tbody>{eds.map((e) => <tr key={e.tournament_id}><td>{e.name}</td><td className="c">{e.year}</td>
              <td>{e.champion_name ? <div className="row nowrap" style={{ gap: 8 }}><TeamLogo url={e.champion_logo} name={e.champion_name} size={24} ring /><b className="gold">{e.champion_name}</b></div> : <span className="muted">{TOURNAMENT_STATUS[e.status]}</span>}</td>
              <td>{e.runner_up_name ?? "—"}</td><td>{e.top_scorer_name ? `${e.top_scorer_name} (${e.top_scorer_goals})` : "—"}</td><td className="c">{e.team_count}</td></tr>)}</tbody>
          </table></div>
          <div className="section"><h2>Maiores artilheiros de todas as edições</h2>
            {players.length ? <div className="table-wrap"><table>
              <thead><tr><th>Jogador</th><th className="c">Edições</th><th>Times</th><th className="c">Jogos</th><th className="c">Gols</th><th className="c">Títulos</th></tr></thead>
              <tbody>{players.map((p) => <tr key={p.player_id}><td><div className="row nowrap" style={{ gap: 8 }}><TeamLogo url={p.photo_url} name={p.full_name} size={26} />{p.full_name}</div></td>
                <td className="c">{p.editions}</td><td className="muted">{(p.teams ?? []).join(", ")}</td><td className="c">{p.matches}</td><td className="c pts">{p.goals}</td><td className="c">{p.titles}</td></tr>)}</tbody>
            </table></div> : <p className="muted">Sem dados ainda.</p>}
          </div>
        </div>
      )}</Async>
    </>
  );
}

/* PUBLISHED DRAW (live) ----------------------------------------------- */
export function DrawPublicPage() {
  const { current } = useTournament();
  const tid = current?.id;
  const st = useLoad(async () => {
    if (!tid) return null;
    const [draw, teams] = await Promise.all([
      q<any>(supabase.from("draws").select("*").eq("tournament_id", tid).eq("status", "published").order("performed_at", { ascending: false }).limit(1).maybeSingle()),
      q<Team[]>(supabase.from("teams").select("*").eq("tournament_id", tid)),
    ]);
    return { draw, teams };
  }, [tid]);
  // A draw that is published while this page is open is revealed live.
  const [seenId, setSeenId] = useState<string | null | undefined>(undefined);
  const [liveId, setLiveId] = useState<string | null>(null);
  useEffect(() => {
    if (st.loading || !st.data) return;
    const id = st.data.draw?.id ?? null;
    if (seenId === undefined) { setSeenId(id); return; }
    if (id && id !== seenId) { setLiveId(id); setSeenId(id); }
  }, [st.data, st.loading, seenId]);
  useTournamentRealtime(tid, () => st.reload(true));
  if (!current) return <NoTournament />;
  return (
    <>
      <PageHead over={`Edição ${current.edition}`} title="Sorteio oficial" />
      <Async state={st}>{(d) => d?.draw ? (
        <div className="stack">
          {liveId === d.draw.id ? <div className="notice"><span className="badge live">Ao vivo</span> O sorteio acabou de ser realizado.</div>
            : <p className="muted">Realizado em {fmtDateTime(d.draw.performed_at)}. O resultado é gravado no servidor e não pode ser alterado.</p>}
          <DrawReveal key={d.draw.id} drawData={d.draw.draw_data} teams={d.teams} autoplay={liveId === d.draw.id} />
        </div>
      ) : (
        <div className="card state">
          <span className="badge live">Aguardando</span>
          <h3>O sorteio ainda não foi realizado</h3>
          <p>Deixe esta página aberta: quando a organização sortear, os grupos aparecem aqui na hora, bolinha por bolinha.</p>
        </div>
      )}</Async>
    </>
  );
}
